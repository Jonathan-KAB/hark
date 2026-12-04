mod importer;
mod transcribe;

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use tauri::ipc::Channel;
use tauri::Manager;

/// Reads a project (or any text file) as UTF-8.
#[tauri::command]
fn read_text(path: String) -> Result<String, String> {
    fs::read_to_string(&path).map_err(|e| format!("Couldn't open {}: {e}", file_name(&path)))
}

/// Writes a project atomically: a temporary file next to it, then a rename,
/// so a crash mid-save never leaves a half-written project.
#[tauri::command]
fn write_text(path: String, contents: String) -> Result<(), String> {
    write_atomically(&path, contents.as_bytes())
}

/// Writes a binary file (a Word report), atomically like a project.
#[tauri::command]
fn write_bytes(path: String, contents: Vec<u8>) -> Result<(), String> {
    write_atomically(&path, &contents)
}

fn write_atomically(path: &str, contents: &[u8]) -> Result<(), String> {
    let tmp = format!("{path}.saving");
    fs::write(&tmp, contents)
        .and_then(|_| fs::rename(&tmp, path))
        .map_err(|e| {
            let _ = fs::remove_file(&tmp);
            format!("Couldn't save {}: {e}", file_name(path))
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

/// For automated checks: HARK_SMOKE_AUDIO=<recording> also transcribes it (with the model
/// named by HARK_SMOKE_MODEL, found in HARK_MODELS_DIR).
#[tauri::command]
fn smoke_test_audio() -> Option<(String, String)> {
    let audio = std::env::var("HARK_SMOKE_AUDIO").ok().filter(|s| !s.is_empty())?;
    Some((audio, std::env::var("HARK_SMOKE_MODEL").unwrap_or_else(|_| "base".into())))
}

/// Prints a line from an automated check to the terminal.
#[tauri::command]
fn smoke_log(message: String) {
    eprintln!("{message}");
}

#[tauri::command]
fn quit(app: tauri::AppHandle, code: i32) {
    app.exit(code);
}

// ── Transcription ──────────────────────────────────────────────────────────

/// Set to stop the current model download or transcription.
#[derive(Default)]
struct Cancel(Arc<AtomicBool>);

fn models_dir(app: &tauri::AppHandle) -> Result<PathBuf, String> {
    if let Some(dir) = std::env::var_os("HARK_MODELS_DIR") {
        return Ok(PathBuf::from(dir)); // for automated checks
    }
    app.path().app_local_data_dir().map(|d| d.join("models")).map_err(|e| e.to_string())
}

#[derive(serde::Serialize)]
struct SpeechModel {
    id: &'static str,
    label: &'static str,
    detail: &'static str,
    size: u64,
    downloaded: bool,
}

#[tauri::command]
fn speech_models(app: tauri::AppHandle) -> Result<Vec<SpeechModel>, String> {
    let dir = models_dir(&app)?;
    Ok(transcribe::MODELS
        .iter()
        .map(|m| SpeechModel {
            id: m.id, label: m.label, detail: m.detail, size: m.size,
            downloaded: transcribe::model_path(&dir, m).exists(),
        })
        .collect())
}

#[tauri::command]
async fn download_model(app: tauri::AppHandle, id: String, on_progress: Channel<f64>) -> Result<(), String> {
    let m = transcribe::model(&id)?;
    let dir = models_dir(&app)?;
    let cancel = app.state::<Cancel>().0.clone();
    cancel.store(false, Ordering::Relaxed);
    tauri::async_runtime::spawn_blocking(move || {
        transcribe::download(&dir, m, &cancel, |f| { let _ = on_progress.send(f); })
    })
    .await
    .map_err(|e| e.to_string())?
}

#[derive(serde::Serialize, Clone)]
#[serde(tag = "kind", rename_all = "camelCase")]
enum TranscribeEvent {
    Stage { stage: &'static str },
    Progress { fraction: f64 },
    Preview { start: f64, text: String },
    Passage { passage: transcribe::Passage },
}

/// Transcribes a recording, streaming events to the page. Returns the language heard.
#[tauri::command]
async fn transcribe_media(
    app: tauri::AppHandle,
    path: String,
    model: String,
    language: String,
    on_event: Channel<TranscribeEvent>,
) -> Result<String, String> {
    let m = transcribe::model(&model)?;
    let file = transcribe::model_path(&models_dir(&app)?, m);
    if !file.exists() {
        return Err("The speech model isn't downloaded yet.".into());
    }
    let cancel = app.state::<Cancel>().0.clone();
    cancel.store(false, Ordering::Relaxed);
    tauri::async_runtime::spawn_blocking(move || {
        let send = |e: TranscribeEvent| { let _ = on_event.send(e); };
        send(TranscribeEvent::Stage { stage: "reading" });
        let audio = transcribe::decode_16k_mono(Path::new(&path))?;
        if cancel.load(Ordering::Relaxed) {
            return Err("Cancelled.".into());
        }
        send(TranscribeEvent::Stage { stage: "transcribing" });
        let (progress, preview) = (on_event.clone(), on_event.clone());
        transcribe::transcribe(
            &file, m, &audio, &language, cancel,
            move |f| { let _ = progress.send(TranscribeEvent::Progress { fraction: f }); },
            move |start, text| { let _ = preview.send(TranscribeEvent::Preview { start, text }); },
            |passage| send(TranscribeEvent::Passage { passage }),
        )
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
fn cancel_work(app: tauri::AppHandle) {
    app.state::<Cancel>().0.store(true, Ordering::Relaxed);
}

/// The first of `candidates` that exists, made playable by the page (and only that file).
#[tauri::command]
fn allow_media(app: tauri::AppHandle, candidates: Vec<String>) -> Option<String> {
    let found = candidates.into_iter().find(|p| !p.is_empty() && Path::new(p).is_file())?;
    app.asset_protocol_scope().allow_file(&found).ok()?;
    Some(found)
}

fn file_name(path: &str) -> String {
    Path::new(path).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| path.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    whisper_rs::install_logging_hooks(); // keep whisper.cpp's console chatter quiet
    tauri::Builder::default()
        .manage(Cancel::default())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![read_text, write_text, write_bytes, import_document, smoke_test_file, smoke_test_audio, smoke_log, app_info, quit,
            speech_models, download_model, transcribe_media, cancel_work, allow_media])
        .run(tauri::generate_context!())
        .expect("error while running Hark");
}
