//! Downloads a model file once, checked against its published SHA-256. The file only takes
//! its final name once the checksum matches, so a broken download is never used.

use sha2::{Digest, Sha256};
use std::fs;
use std::io::{Read, Write};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};

/// Fetches `url` to `dest`, calling `progress` with the bytes written so far.
/// `what` names the file in messages ("the speech model").
pub fn fetch_verified(
    url: &str,
    dest: &Path,
    sha256: &str,
    what: &str,
    cancel: &AtomicBool,
    progress: impl Fn(u64),
) -> Result<(), String> {
    if let Some(dir) = dest.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("Couldn't make the models folder: {e}"))?;
    }
    let part = dest.with_extension(match dest.extension() {
        Some(ext) => format!("{}.part", ext.to_string_lossy()),
        None => "part".into(),
    });
    let fail = |msg: String| {
        let _ = fs::remove_file(&part);
        msg
    };
    let resp = ureq::get(url).call().map_err(|e| format!("Couldn't download {what}: {e}"))?;
    let mut body = resp.into_body().into_reader();
    let mut out = fs::File::create(&part).map_err(|e| format!("Couldn't save {what}: {e}"))?;
    let mut hash = Sha256::new();
    let mut buf = vec![0u8; 1 << 16];
    let mut done: u64 = 0;
    loop {
        if cancel.load(Ordering::Relaxed) {
            return Err(fail("Cancelled.".into()));
        }
        let n = body.read(&mut buf).map_err(|e| fail(format!("The download stopped: {e}")))?;
        if n == 0 {
            break;
        }
        hash.update(&buf[..n]);
        out.write_all(&buf[..n]).map_err(|e| fail(format!("Couldn't save {what}: {e}")))?;
        done += n as u64;
        progress(done);
    }
    drop(out);
    let digest: String = hash.finalize().iter().map(|b| format!("{b:02x}")).collect();
    if digest != sha256 {
        return Err(fail(format!("{} didn't match its checksum, so it wasn't used. Try again.", capitalized(what))));
    }
    fs::rename(&part, dest).map_err(|e| fail(format!("Couldn't save {what}: {e}")))
}

fn capitalized(s: &str) -> String {
    let mut c = s.chars();
    c.next().map(|f| f.to_uppercase().chain(c).collect()).unwrap_or_default()
}
