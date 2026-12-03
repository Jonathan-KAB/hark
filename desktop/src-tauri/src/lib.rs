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
        .invoke_handler(tauri::generate_handler![read_text, write_text, import_document, smoke_test_file, quit])
        .run(tauri::generate_context!())
        .expect("error while running Hark");
}
