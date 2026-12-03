//! Turns text documents (plain text, Word, OpenDocument, PDF) into passages, following
//! the same rules as the Mac app (Sources/HarkCore/Importer.swift) so a file splits the
//! same way on every platform.

use quick_xml::events::Event;
use quick_xml::Reader;
use regex::Regex;
use serde::Serialize;
use std::io::Read;
use std::path::Path;
use std::sync::LazyLock;

#[derive(Serialize, Debug, PartialEq)]
pub struct Passage {
    pub text: String,
    pub speaker: String,
    pub page: Option<u32>,
}

pub fn import(path: &Path) -> Result<Vec<Passage>, String> {
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let unreadable = || format!("Couldn't read “{name}”.");
    let ext = path.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    let passages = match ext.as_str() {
        "pdf" => pdf(path).map_err(|_| unreadable())?,
        "docx" => paragraphs(&office_text(path, "word/document.xml", b"p", b"t").map_err(|_| unreadable())?, None),
        "odt" => paragraphs(&office_text(path, "content.xml", b"p", b"span").map_err(|_| unreadable())?, None),
        _ => {
            let bytes = std::fs::read(path).map_err(|_| unreadable())?;
            let text = match String::from_utf8(bytes) {
                Ok(s) => s,
                Err(e) => e.into_bytes().iter().map(|&b| b as char).collect(), // Latin-1
            };
            paragraphs(&text, None)
        }
    };
    if passages.is_empty() {
        return Err(format!("“{name}” has no text Hark can import. If it's a scanned PDF, run OCR on it first."));
    }
    Ok(passages)
}

/// One passage per paragraph. Lines like "Interviewer: …" set the speaker.
pub fn paragraphs(text: &str, page: Option<u32>) -> Vec<Passage> {
    text.lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .map(|line| {
            let (speaker, text) = split_speaker(line);
            Passage { text, speaker, page }
        })
        .collect()
}

static SPEAKER: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^(?:\[[\d:.]+\]\s*)?([A-Z][\p{L}0-9 .'’-]{0,30}?|[A-Z]{1,3}\d{0,2})\s*:\s+(.+)$").unwrap()
});

pub fn split_speaker(line: &str) -> (String, String) {
    match SPEAKER.captures(line) {
        Some(c) => {
            let speaker = c[1].trim().to_string();
            // "Note: the meeting…" style prose isn't a speaker.
            if speaker.split(' ').filter(|w| !w.is_empty()).count() > 3 {
                return (String::new(), line.to_string());
            }
            (speaker, c[2].to_string())
        }
        None => (String::new(), line.to_string()),
    }
}

/// The paragraphs of a zipped XML office document: Word (`w:p` / `w:t`) or
/// OpenDocument (`text:p` / text inside it). Tabs and line breaks become spaces / newlines.
fn office_text(path: &Path, entry: &str, para: &[u8], _run: &[u8]) -> Result<String, Box<dyn std::error::Error>> {
    let file = std::fs::File::open(path)?;
    let mut zip = zip::ZipArchive::new(file)?;
    let mut xml = String::new();
    zip.by_name(entry)?.read_to_string(&mut xml)?;
    let is_word = entry.starts_with("word/");

    let mut reader = Reader::from_str(&xml);
    let mut out = String::new();
    let mut in_text = false;
    let mut depth_in_para = 0usize;
    loop {
        match reader.read_event()? {
            Event::Start(e) => {
                let n = e.local_name();
                if n.as_ref() == para || (!is_word && n.as_ref() == b"h") {
                    depth_in_para += 1;
                }
                in_text = if is_word { n.as_ref() == b"t" } else { depth_in_para > 0 };
            }
            Event::Empty(e) => {
                let n = e.local_name();
                match n.as_ref() {
                    b"tab" => out.push(' '),
                    b"br" | b"cr" | b"line-break" => out.push('\n'),
                    b"s" if !is_word => out.push(' '),
                    _ => {}
                }
            }
            Event::Text(t) if in_text => out.push_str(&t.unescape()?),
            Event::End(e) => {
                let n = e.local_name();
                if n.as_ref() == para || (!is_word && n.as_ref() == b"h") {
                    depth_in_para = depth_in_para.saturating_sub(1);
                    out.push('\n');
                }
                if is_word && n.as_ref() == b"t" {
                    in_text = false;
                }
            }
            Event::Eof => break,
            _ => {}
        }
    }
    Ok(out)
}

/// PDFs come out as hard-wrapped lines. Re-join them into paragraphs: a paragraph
/// ends at a blank line, or at a short line ending in sentence punctuation.
fn pdf(path: &Path) -> Result<Vec<Passage>, Box<dyn std::error::Error>> {
    let pages = pdf_extract::extract_text_by_pages(path)?;
    let mut out = Vec::new();
    for (i, raw) in pages.iter().enumerate() {
        let page = Some(i as u32 + 1);
        let lines: Vec<&str> = raw.lines().map(str::trim).collect();
        let longest = lines.iter().map(|l| l.chars().count()).max().unwrap_or(0);
        let mut current = String::new();
        let flush = |current: &mut String, out: &mut Vec<Passage>| {
            let p = current.trim();
            if !p.is_empty() && p.chars().any(char::is_alphabetic) {
                let (speaker, text) = split_speaker(p);
                out.push(Passage { text, speaker, page });
            }
            current.clear();
        };
        for line in lines {
            if line.is_empty() {
                flush(&mut current, &mut out);
                continue;
            }
            if !current.is_empty() && !split_speaker(line).0.is_empty() {
                flush(&mut current, &mut out);
            }
            if current.ends_with('-') && line.chars().next().is_some_and(char::is_lowercase) {
                current.pop();
                current.push_str(line);
            } else {
                if !current.is_empty() {
                    current.push(' ');
                }
                current.push_str(line);
            }
            let ends_sentence = line.chars().last().is_some_and(|c| ".?!:\"”)".contains(c));
            if ends_sentence && (line.chars().count() as f64) < longest as f64 * 0.75 {
                flush(&mut current, &mut out);
            }
        }
        flush(&mut current, &mut out);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn speakers() {
        assert_eq!(split_speaker("Interviewer: Hello there"), ("Interviewer".into(), "Hello there".into()));
        assert_eq!(split_speaker("P2: Fine"), ("P2".into(), "Fine".into()));
        assert_eq!(split_speaker("[00:12] Participant 1: Yes"), ("Participant 1".into(), "Yes".into()));
        assert_eq!(split_speaker("Just a sentence."), ("".into(), "Just a sentence.".into()));
        assert_eq!(split_speaker("This is a very long: thing"), ("".into(), "This is a very long: thing".into()));
    }

    #[test]
    fn paragraphs_skip_blank_lines() {
        let p = paragraphs("A: one\n\n  \nB: two\nthree", None);
        assert_eq!(p.len(), 3);
        assert_eq!(p[1].speaker, "B");
        assert_eq!(p[2].text, "three");
    }

    #[test]
    fn fixtures() {
        // The same interview as Word, PDF and text (made with macOS textutil/cupsfilter).
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../tests/fixtures");
        for f in ["interview.docx", "interview.pdf", "interview.txt"] {
            let p = import(&dir.join(f)).unwrap();
            assert_eq!(p.len(), 4, "{f}: {p:?}");
            assert_eq!(p[1].speaker, "Participant 1", "{f}");
            assert!(p[3].text.contains("trust management"), "{f}");
        }
    }
}
