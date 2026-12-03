//! Transcription on Windows and Linux: decodes a recording to 16 kHz mono, runs it through
//! whisper.cpp on this computer and streams back timed passages with per-word times, in
//! the same shape the Mac app stores. Nothing is uploaded; the only download is the speech
//! model itself, once, checked against its published SHA-256.

use serde::Serialize;
use sha2::{Digest, Sha256};
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

pub struct Model {
    pub id: &'static str,
    pub label: &'static str,
    pub detail: &'static str,
    file: &'static str,
    pub size: u64,
    sha256: &'static str,
    preset: whisper_rs::DtwModelPreset,
}

pub const MODELS: [Model; 3] = [
    Model {
        id: "base", label: "Quick", detail: "Fastest. Fine for clear recordings in English.",
        file: "ggml-base.bin", size: 147_951_465,
        sha256: "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe",
        preset: whisper_rs::DtwModelPreset::Base,
    },
    Model {
        id: "small", label: "Balanced", detail: "Good accuracy at a reasonable speed. Recommended.",
        file: "ggml-small.bin", size: 487_601_967,
        sha256: "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b",
        preset: whisper_rs::DtwModelPreset::Small,
    },
    Model {
        id: "large-v3-turbo", label: "Most accurate", detail: "Best with accents, noise and other languages. Slowest.",
        file: "ggml-large-v3-turbo-q5_0.bin", size: 574_041_195,
        sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2",
        preset: whisper_rs::DtwModelPreset::LargeV3Turbo,
    },
];

const MODEL_URL: &str = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/";

pub fn model(id: &str) -> Result<&'static Model, String> {
    MODELS.iter().find(|m| m.id == id).ok_or_else(|| format!("Unknown speech model {id}."))
}

pub fn model_path(dir: &Path, m: &Model) -> PathBuf {
    dir.join(m.file)
}

/// Downloads a model into `dir`, reporting progress from 0 to 1. The file only takes its
/// final name once its checksum matches, so a broken download is never used.
pub fn download(dir: &Path, m: &Model, cancel: &AtomicBool, progress: impl Fn(f64)) -> Result<(), String> {
    fs::create_dir_all(dir).map_err(|e| format!("Couldn't make the models folder: {e}"))?;
    let part = dir.join(format!("{}.part", m.file));
    let fail = |msg: String| {
        let _ = fs::remove_file(&part);
        msg
    };
    let resp = ureq::get(&format!("{MODEL_URL}{}", m.file))
        .call()
        .map_err(|e| format!("Couldn't download the speech model: {e}"))?;
    let mut body = resp.into_body().into_reader();
    let mut out = fs::File::create(&part).map_err(|e| format!("Couldn't save the speech model: {e}"))?;
    let mut hash = Sha256::new();
    let mut buf = vec![0u8; 1 << 16];
    let mut done: u64 = 0;
    let mut last_report = 0.0;
    loop {
        if cancel.load(Ordering::Relaxed) {
            return Err(fail("Cancelled.".into()));
        }
        let n = body.read(&mut buf).map_err(|e| fail(format!("The download stopped: {e}")))?;
        if n == 0 {
            break;
        }
        hash.update(&buf[..n]);
        out.write_all(&buf[..n]).map_err(|e| fail(format!("Couldn't save the speech model: {e}")))?;
        done += n as u64;
        let f = done as f64 / m.size as f64;
        if f - last_report >= 0.005 {
            last_report = f;
            progress(f.min(1.0));
        }
    }
    drop(out);
    let digest: String = hash.finalize().iter().map(|b| format!("{b:02x}")).collect();
    if digest != m.sha256 {
        return Err(fail("The speech model didn't match its checksum, so it wasn't used. Try again.".into()));
    }
    fs::rename(&part, model_path(dir, m)).map_err(|e| fail(format!("Couldn't save the speech model: {e}")))?;
    progress(1.0);
    Ok(())
}

// ── Audio ──────────────────────────────────────────────────────────────────

/// Decodes any supported recording (MP3, M4A/MP4/MOV with AAC or ALAC, WAV, FLAC, OGG,
/// WebM/MKV) to 16 kHz mono, which is what Whisper expects.
pub fn decode_16k_mono(path: &Path) -> Result<Vec<f32>, String> {
    use symphonia::core::audio::SampleBuffer;
    use symphonia::core::codecs::{DecoderOptions, CODEC_TYPE_NULL};
    use symphonia::core::errors::Error;
    use symphonia::core::formats::FormatOptions;
    use symphonia::core::io::MediaSourceStream;
    use symphonia::core::meta::MetadataOptions;
    use symphonia::core::probe::Hint;

    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let unreadable = || format!("Hark can't read the audio in {name}. Try converting it to MP3, M4A or WAV.");
    let file = fs::File::open(path).map_err(|e| format!("Couldn't open {name}: {e}"))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }
    let probed = symphonia::default::get_probe()
        .format(&hint, mss, &FormatOptions::default(), &MetadataOptions::default())
        .map_err(|_| unreadable())?;
    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != CODEC_TYPE_NULL && t.codec_params.sample_rate.is_some())
        .ok_or_else(unreadable)?;
    let track_id = track.id;
    let rate = track.codec_params.sample_rate.unwrap_or(16_000) as usize;
    let mut decoder = symphonia::default::get_codecs()
        .make(&track.codec_params, &DecoderOptions::default())
        .map_err(|_| unreadable())?;

    let mut mono: Vec<f32> = Vec::new();
    let mut sample_buf: Option<SampleBuffer<f32>> = None;
    loop {
        let packet = match format.next_packet() {
            Ok(p) => p,
            Err(Error::IoError(e)) if e.kind() == std::io::ErrorKind::UnexpectedEof => break,
            Err(Error::ResetRequired) => break,
            Err(_) if !mono.is_empty() => break, // a damaged tail: keep what we have
            Err(_) => return Err(unreadable()),
        };
        if packet.track_id() != track_id {
            continue;
        }
        let decoded = match decoder.decode(&packet) {
            Ok(d) => d,
            Err(Error::DecodeError(_)) => continue,
            Err(_) => break,
        };
        let spec = *decoded.spec();
        let channels = spec.channels.count().max(1);
        let buf = sample_buf.get_or_insert_with(|| SampleBuffer::new(decoded.capacity() as u64, spec));
        if buf.capacity() < decoded.capacity() * channels {
            *buf = SampleBuffer::new(decoded.capacity() as u64, spec);
        }
        buf.copy_interleaved_ref(decoded);
        for frame in buf.samples().chunks(channels) {
            mono.push(frame.iter().sum::<f32>() / channels as f32);
        }
    }
    if mono.is_empty() {
        return Err(format!("{name} has no audio Hark can read."));
    }
    resample(&mono, rate, 16_000)
}

fn resample(input: &[f32], from: usize, to: usize) -> Result<Vec<f32>, String> {
    use rubato::{FftFixedIn, Resampler};
    if from == to {
        return Ok(input.to_vec());
    }
    let mut r = FftFixedIn::<f32>::new(from, to, 4096, 2, 1).map_err(|e| e.to_string())?;
    let delay = r.output_delay();
    let mut out = Vec::with_capacity(input.len() * to / from + 4096);
    let mut pos = 0;
    while pos + r.input_frames_next() <= input.len() {
        let n = r.input_frames_next();
        let chunk = r.process(&[&input[pos..pos + n]], None).map_err(|e| e.to_string())?;
        out.extend_from_slice(&chunk[0]);
        pos += n;
    }
    let tail = r.process_partial(Some(&[&input[pos..]]), None).map_err(|e| e.to_string())?;
    out.extend_from_slice(&tail[0]);
    // Flush what the filter still holds, then drop its delay from the front.
    let flush = r.process_partial::<&[f32]>(None, None).map_err(|e| e.to_string())?;
    out.extend_from_slice(&flush[0]);
    let want = input.len() * to / from;
    Ok(out.into_iter().skip(delay).take(want).collect())
}

// ── Whisper ────────────────────────────────────────────────────────────────

#[derive(Serialize, Clone, Debug, PartialEq)]
pub struct Word {
    pub w: String,
    pub s: f64,
    pub e: f64,
}

#[derive(Serialize, Clone, Debug)]
pub struct Passage {
    pub start: f64,
    pub end: f64,
    pub text: String,
    pub words: Vec<Word>,
}

/// Lines Whisper writes for silence or music rather than speech.
fn is_non_speech(text: &str) -> bool {
    let t = text.trim();
    t.is_empty()
        || (t.starts_with('[') && t.ends_with(']'))
        || (t.starts_with('(') && t.ends_with(')'))
        || (t.starts_with('*') && t.ends_with('*'))
        || t.chars().all(|c| c.is_ascii_punctuation() || c.is_whitespace() || c == '♪')
}

/// Joins Whisper's sub-word tokens into words. A token that starts with a space starts a
/// new word; punctuation stays on the word before it. Times are in seconds.
pub fn words_from_tokens(tokens: &[(Vec<u8>, f64, f64)], seg_start: f64, seg_end: f64) -> Vec<Word> {
    let mut words: Vec<(Vec<u8>, f64, f64)> = Vec::new();
    for (bytes, s, e) in tokens {
        let starts_word = bytes.first() == Some(&b' ') || words.is_empty();
        if starts_word {
            words.push((bytes.clone(), *s, *e));
        } else if let Some(last) = words.last_mut() {
            last.0.extend_from_slice(bytes);
            last.2 = last.2.max(*e);
        }
    }
    let mut out: Vec<Word> = words
        .into_iter()
        .filter_map(|(b, s, e)| {
            let w = String::from_utf8_lossy(&b).trim().to_string();
            (!w.is_empty()).then(|| Word { w, s: s.clamp(seg_start, seg_end), e: e.clamp(seg_start, seg_end) })
        })
        .collect();
    // Keep times in order and each word ending no later than the next begins.
    for i in 0..out.len() {
        if i > 0 && out[i].s < out[i - 1].s {
            out[i].s = out[i - 1].s;
        }
        if i + 1 < out.len() && out[i].e > out[i + 1].s.max(out[i].s) {
            out[i].e = out[i + 1].s.max(out[i].s);
        }
        // Whisper's end times are often the same as the start: let a word last until the
        // next one begins (at most a second, so a pause isn't counted as speech).
        let until = if i + 1 < out.len() { out[i + 1].s } else { seg_end };
        out[i].e = out[i].e.max((out[i].s + 1.0).min(until)).max(out[i].s);
        out[i].s = (out[i].s * 1000.0).round() / 1000.0;
        out[i].e = (out[i].e * 1000.0).round() / 1000.0;
    }
    out
}

/// Runs Whisper over 16 kHz mono audio. Calls `on_passage` for each passage as it's
/// recognised, `on_preview` with each line's text as soon as it's heard (before word times
/// are ready), and `on_progress` with 0…1. Returns the language it heard. When `cancel` is
/// set it stops early and still hands back the passages it finished.
#[allow(clippy::too_many_arguments)]
pub fn transcribe(
    model_file: &Path,
    m: &Model,
    audio: &[f32],
    language: &str,
    cancel: Arc<AtomicBool>,
    on_progress: impl Fn(f64) + Send + 'static,
    on_preview: impl Fn(f64, String) + Send + 'static,
    mut on_passage: impl FnMut(Passage),
) -> Result<String, String> {
    use whisper_rs::{DtwMode, FullParams, SamplingStrategy, WhisperContext, WhisperContextParameters};

    let mut cp = WhisperContextParameters::default();
    cp.dtw_parameters.mode = DtwMode::ModelPreset { model_preset: m.preset.clone() };
    let path = model_file.to_str().ok_or("The speech model's folder has a name Hark can't use.")?;
    let ctx = WhisperContext::new_with_params(path, cp).map_err(|e| format!("Couldn't load the speech model: {e}"))?;
    let mut state = ctx.create_state().map_err(|e| format!("Couldn't start transcribing: {e}"))?;

    let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).min(8) as i32;
    let mut params = FullParams::new(SamplingStrategy::BeamSearch { beam_size: 5, patience: -1.0 });
    params.set_n_threads(threads);
    params.set_language(Some(if language.is_empty() { "auto" } else { language }));
    params.set_token_timestamps(true);
    params.set_suppress_nst(true);
    params.set_print_special(false);
    params.set_print_progress(false);
    params.set_print_realtime(false);
    params.set_print_timestamps(false);
    params.set_progress_callback_safe(move |p: i32| on_progress(p as f64 / 100.0));
    params.set_segment_callback_safe_lossy(move |d: whisper_rs::SegmentCallbackData| {
        if !is_non_speech(&d.text) {
            on_preview(d.start_timestamp as f64 / 100.0, d.text.trim().to_string());
        }
    });
    // Stop when asked. (whisper-rs's set_abort_callback_safe misreads its closure, so this
    // reads the flag directly; `cancel` outlives the call to `full`.)
    unsafe extern "C" fn should_abort(flag: *mut std::ffi::c_void) -> bool {
        unsafe { (*(flag as *const AtomicBool)).load(Ordering::Relaxed) }
    }
    unsafe {
        params.set_abort_callback(Some(should_abort));
        params.set_abort_callback_user_data(Arc::as_ptr(&cancel) as *mut std::ffi::c_void);
    }

    let result = state.full(params, audio);
    if !cancel.load(Ordering::Relaxed) {
        result.map_err(|e| format!("Transcription failed: {e}"))?;
    }

    let eot = ctx.token_eot();
    for seg in state.as_iter() {
        let text = seg.to_str_lossy().map(|t| t.trim().to_string()).unwrap_or_default();
        if is_non_speech(&text) {
            continue;
        }
        let (s0, s1) = (seg.start_timestamp() as f64 / 100.0, seg.end_timestamp() as f64 / 100.0);
        let mut tokens = Vec::new();
        for i in 0..seg.n_tokens() {
            let Some(tok) = seg.get_token(i) else { continue };
            if tok.token_id() >= eot {
                continue; // timestamps, language and other special tokens
            }
            let d = tok.token_data();
            let start = if d.t_dtw >= 0 { d.t_dtw } else { d.t0 } as f64 / 100.0;
            let bytes = tok.to_bytes().map(|b| b.to_vec()).unwrap_or_default();
            tokens.push((bytes, start, d.t1 as f64 / 100.0));
        }
        on_passage(Passage { start: s0, end: s1.max(s0), words: words_from_tokens(&tokens, s0, s1.max(s0)), text });
    }
    Ok(whisper_rs::get_lang_str(state.full_lang_id_from_state()).unwrap_or("").to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tokens_become_words() {
        let t = |s: &str, a: f64, b: f64| (s.as_bytes().to_vec(), a, b);
        let words = words_from_tokens(
            &[t(" Hon", 0.0, 0.2), t("estly", 0.2, 0.5), t(",", 0.5, 0.5), t(" it", 0.6, 0.7), t(" was", 0.65, 1.0)],
            0.0, 1.2,
        );
        assert_eq!(words.iter().map(|w| w.w.as_str()).collect::<Vec<_>>(), ["Honestly,", "it", "was"]);
        assert_eq!((words[0].s, words[0].e), (0.0, 0.6), "lasts until the next word");
        assert!(words[1].e <= words[2].s, "a word ends before the next begins");
    }

    #[test]
    fn multibyte_characters_split_across_tokens() {
        let bytes = " café".as_bytes();
        let (a, b) = bytes.split_at(4); // splits the é
        let words = words_from_tokens(&[(a.to_vec(), 0.0, 0.3), (b.to_vec(), 0.3, 0.6)], 0.0, 1.0);
        assert_eq!(words[0].w, "café");
    }

    #[test]
    fn silence_markers_are_not_speech() {
        assert!(is_non_speech("[BLANK_AUDIO]"));
        assert!(is_non_speech(" (music) "));
        assert!(is_non_speech("♪ ♪"));
        assert!(!is_non_speech("I relied on my colleagues."));
    }

    #[test]
    fn resampling_keeps_length() {
        let input: Vec<f32> = (0..44_100).map(|i| (i as f32 * 0.01).sin()).collect();
        let out = resample(&input, 44_100, 16_000).unwrap();
        assert_eq!(out.len(), 16_000);
    }

    /// Transcribes tests/fixtures/speech.wav with a real model when HARK_WHISPER_MODEL
    /// names one (a ggml-base.bin file); skipped otherwise.
    #[test]
    fn transcribes_a_recording() {
        let Ok(path) = std::env::var("HARK_WHISPER_MODEL") else { return };
        let audio = decode_16k_mono(Path::new("../tests/fixtures/speech.m4a")).unwrap();
        let mut passages = Vec::new();
        let lang = transcribe(Path::new(&path), &MODELS[0], &audio, "auto", Arc::new(AtomicBool::new(false)), |_| {}, |_, _| {}, |p| passages.push(p)).unwrap();
        let text = passages.iter().map(|p| p.text.as_str()).collect::<Vec<_>>().join(" ").to_lowercase();
        eprintln!("{lang}: {text}");
        for p in &passages { eprintln!("{:.2}-{:.2} {:?}", p.start, p.end, p.words.iter().map(|w| format!("{}@{:.2}-{:.2}", w.w, w.s, w.e)).collect::<Vec<_>>()); }
        let w = &passages[0].words;
        assert!(w.windows(2).all(|p| p[0].s <= p[1].s && p[0].e <= p[1].s + 1e-9), "words are in order");
        assert!(w.iter().all(|x| x.e > x.s), "every word lasts a moment");
        assert_eq!(lang, "en");
        assert!(text.contains("colleagues"), "{text}");
        assert!(passages.iter().all(|p| !p.words.is_empty()));
    }
}
