mod importer;

use std::fs;
use std::path::Path;

/// Reads a project (or any text file) as UTF-8.
#[tauri::command]
fn read_text(path: String) -> Result<String, String> {
    fs::read_to_string(&path).map_err(|e| format!("Couldn't open {}: {e}", file_name(&path)))
}

/// Writes a project atomically: a temporary file next to it, then a rename,
/// so a crash mid-save never leaves a half-written project.
#[tauri::command]
fn write_text(path: String, contents: String) -> Result<(), String> {
    let tmp = format!("{path}.saving");
    fs::write(&tmp, contents.as_bytes())
        .and_then(|_| fs::rename(&tmp, &path))
        .map_err(|e| {
            let _ = fs::remove_file(&tmp);
            format!("Couldn't save {}: {e}", file_name(&path))
        })
}

#[tauri::command]
fn import_document(path: String) -> Result<Vec<importer::Passage>, String> {
    importer::import(Path::new(&path))
}

/// For automated checks: HARK_SMOKE_TEST=<document> makes the app import it, code it,
/// save a project next to it and quit (see scripts/test-desktop.sh and CI).
#[tauri::command]
fn smoke_test_file() -> Option<String> {
    std::env::var("HARK_SMOKE_TEST").ok().filter(|s| !s.is_empty())
}

/// The running version, and how Hark was installed, so the update check can point at
/// the right installer: "nsis" or "msi" on Windows, "appimage", "deb" or "rpm" on Linux.
#[derive(serde::Serialize)]
struct AppInfo {
    version: String,
    install: &'static str,
}

#[tauri::command]
fn app_info(app: tauri::AppHandle) -> AppInfo {
    AppInfo { version: app.package_info().version.to_string(), install: install_kind() }
}

fn install_kind() -> &'static str {
    let arch_ok = cfg!(target_arch = "x86_64");
    if !arch_ok {
        return "other";
    }
    if cfg!(target_os = "windows") {
        // The NSIS installer leaves an uninstaller next to the app; the MSI doesn't.
        let exe = std::env::current_exe().ok();
        let nsis = exe.as_deref().and_then(Path::parent).is_some_and(|d| d.join("uninstall.exe").exists());
        return if nsis { "nsis" } else { "msi" };
    }
    if cfg!(target_os = "linux") {
        if std::env::var_os("APPIMAGE").is_some() {
            return "appimage";
        }
        if Path::new("/var/lib/dpkg/info/hark.list").exists() {
            return "deb";
        }
        if Path::new("/usr/bin/rpm").exists() || Path::new("/var/lib/rpm").exists() {
            return "rpm";
        }
        return "deb";
    }
    "other"
}

#[tauri::command]
fn quit(app: tauri::AppHandle, code: i32) {
    app.exit(code);
}

fn file_name(path: &str) -> String {
    Path::new(path).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| path.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![read_text, write_text, import_document, smoke_test_file, app_info, quit])
        .run(tauri::generate_context!())
        .expect("error while running Hark");
}
