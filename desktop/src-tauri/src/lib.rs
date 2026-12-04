mod download;
mod importer;
mod similar;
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

// ── Similar passages ───────────────────────────────────────────────────────

/// The sentence model, once loaded, with the passage vectors it has worked out, and a flag
/// to stop its download (separate from transcription's, which may be running meanwhile).
#[derive(Default)]
struct Sentences(std::sync::Mutex<Option<similar::Embedder>>, Arc<AtomicBool>);

#[derive(serde::Serialize)]
struct SentenceModel {
    id: &'static str,
    label: &'static str,
    detail: &'static str,
    size: u64,
    downloaded: bool,
}

#[tauri::command]
fn similar_models(app: tauri::AppHandle) -> Result<Vec<SentenceModel>, String> {
    let dir = models_dir(&app)?;
    Ok(similar::MODELS
        .iter()
        .map(|m| SentenceModel {
            id: m.id, label: m.label, detail: m.detail, size: m.size(),
            downloaded: similar::downloaded(&dir, m),
        })
        .collect())
}

#[tauri::command]
async fn download_similar_model(app: tauri::AppHandle, id: String, on_progress: Channel<f64>) -> Result<(), String> {
    let m = similar::model(&id)?;
    let dir = models_dir(&app)?;
    let cancel = app.state::<Sentences>().1.clone();
    cancel.store(false, Ordering::Relaxed);
    tauri::async_runtime::spawn_blocking(move || {
        similar::download(&dir, m, &cancel, |f| { let _ = on_progress.send(f); })
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
fn cancel_similar_download(app: tauri::AppHandle) {
    app.state::<Sentences>().1.store(true, Ordering::Relaxed);
}

#[derive(serde::Deserialize)]
struct Candidate {
    id: String,
    text: String,
}

#[derive(serde::Serialize)]
struct Ranked {
    id: String,
    distance: f64,
}

/// Ranks candidate passages by how close in meaning they are to any example quotation,
/// streaming the fraction of passages read.
#[tauri::command]
async fn similar_passages(
    app: tauri::AppHandle,
    model: String,
    examples: Vec<String>,
    candidates: Vec<Candidate>,
    limit: usize,
    on_progress: Channel<f64>,
) -> Result<Vec<Ranked>, String> {
    let m = similar::model(&model)?;
    let dir = models_dir(&app)?;
    if !similar::downloaded(&dir, m) {
        return Err("The sentence model isn't downloaded yet.".into());
    }
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<Sentences>();
        let mut slot = state.0.lock().map_err(|_| "The sentence model stopped working. Restart Hark.".to_string())?;
        if slot.as_ref().map(|e| e.id) != Some(m.id) {
            *slot = None; // free the other model first
            *slot = Some(similar::Embedder::load(&dir, m)?);
        }
        let embedder = slot.as_mut().expect("loaded above");
        let candidates: Vec<Candidate> = candidates.into_iter().filter(|c| similar::long_enough(&c.text)).collect();
        let texts: Vec<&str> = examples.iter().map(String::as_str).chain(candidates.iter().map(|c| c.text.as_str())).collect();
        let total = texts.len().max(1) as f64;
        let vectors = embedder.embed(&texts, |done| { let _ = on_progress.send(done as f64 / total); })?;
        let (ex, cand) = vectors.split_at(examples.len());
        let cand: Vec<(String, Vec<f32>)> = candidates.into_iter().map(|c| c.id).zip(cand.iter().cloned()).collect();
        Ok(similar::rank(ex, &cand, limit).into_iter().map(|(id, distance)| Ranked { id, distance }).collect())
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
        .manage(Sentences::default())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![read_text, write_text, write_bytes, import_document, smoke_test_file, smoke_test_audio, smoke_log, app_info, quit,
            speech_models, download_model, transcribe_media, cancel_work, allow_media,
            similar_models, download_similar_model, cancel_similar_download, similar_passages])
        .run(tauri::generate_context!())
        .expect("error while running Hark");
}
