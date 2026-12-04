//! Similar passages on Windows and Linux: passages that read like a code's quotations, found
//! by meaning with a small sentence model run on this computer (the Mac uses Apple's built-in
//! one). The model is downloaded once, checked against its published SHA-256; nothing is
//! uploaded. Ranking follows the Mac (Assistant.similarPassages in Sources/HarkCore).

use candle_core::{DType, Device, Tensor};
use candle_nn::VarBuilder;
use candle_transformers::models::bert::{BertModel, Config};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use tokenizers::{PaddingParams, Tokenizer, TruncationParams};

pub struct File {
    name: &'static str,
    size: u64,
    sha256: &'static str,
}

pub struct Model {
    pub id: &'static str,
    pub label: &'static str,
    pub detail: &'static str,
    /// A Hugging Face repository, pinned to a revision so the checksums stay right.
    repo: &'static str,
    revision: &'static str,
    files: [File; 3],
    /// Longer passages are cut to this many tokens, as the model was trained.
    max_tokens: usize,
}

pub const MODELS: [Model; 2] = [
    Model {
        id: "english", label: "English", detail: "Small and quick. For interviews in English.",
        repo: "sentence-transformers/all-MiniLM-L6-v2", revision: "1110a243fdf4706b3f48f1d95db1a4f5529b4d41",
        files: [
            File { name: "config.json", size: 612, sha256: "953f9c0d463486b10a6871cc2fd59f223b2c70184f49815e7efbcab5d8908b41" },
            File { name: "tokenizer.json", size: 466_247, sha256: "be50c3628f2bf5bb5e3a7f17b1f74611b2561a3a27eeab05e5aa30f411572037" },
            File { name: "model.safetensors", size: 90_868_376, sha256: "53aa51172d142c89d9012cce15ae4d6cc0ca6895895114379cacb4fab128d9db" },
        ],
        max_tokens: 256,
    },
    Model {
        id: "multilingual", label: "Many languages",
        detail: "Over 50 languages, and passages in different languages can match. Larger and slower.",
        repo: "sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2", revision: "e8f8c211226b894fcb81acc59f3b34ba3efd5f42",
        files: [
            File { name: "config.json", size: 645, sha256: "6300193cb75e01cf80c96decef7187dfb33094d97cc1490b7ead6ff134476e4e" },
            File { name: "tokenizer.json", size: 9_081_518, sha256: "2c3387be76557bd40970cec13153b3bbf80407865484b209e655e5e4729076b8" },
            File { name: "model.safetensors", size: 470_641_600, sha256: "eaa086f0ffee582aeb45b36e34cdd1fe2d6de2bef61f8a559a1bbc9bd955917b" },
        ],
        max_tokens: 128,
    },
];

pub fn model(id: &str) -> Result<&'static Model, String> {
    MODELS.iter().find(|m| m.id == id).ok_or_else(|| format!("Unknown sentence model {id}."))
}

impl Model {
    pub fn size(&self) -> u64 {
        self.files.iter().map(|f| f.size).sum()
    }
}

fn folder(dir: &Path, m: &Model) -> PathBuf {
    dir.join("similar").join(m.id)
}

pub fn downloaded(dir: &Path, m: &Model) -> bool {
    m.files.iter().all(|f| folder(dir, m).join(f.name).exists())
}

/// Downloads the model's files, reporting progress from 0 to 1 over all of them.
pub fn download(dir: &Path, m: &Model, cancel: &AtomicBool, progress: impl Fn(f64)) -> Result<(), String> {
    let total = m.size() as f64;
    let mut before = 0u64;
    let last = std::cell::Cell::new(0.0);
    for f in &m.files {
        let dest = folder(dir, m).join(f.name);
        if !dest.exists() {
            let url = format!("https://huggingface.co/{}/resolve/{}/{}", m.repo, m.revision, f.name);
            crate::download::fetch_verified(&url, &dest, f.sha256, "the sentence model", cancel, |done| {
                let frac = ((before + done) as f64 / total).min(1.0);
                if frac - last.get() >= 0.005 {
                    last.set(frac);
                    progress(frac);
                }
            })?;
        }
        before += f.size;
    }
    progress(1.0);
    Ok(())
}

/// A loaded sentence model, kept between searches with the vectors it has worked out.
pub struct Embedder {
    pub id: &'static str,
    bert: BertModel,
    tokenizer: Tokenizer,
    cache: HashMap<String, Vec<f32>>,
}

const BATCH: usize = 16;

impl Embedder {
    pub fn load(dir: &Path, m: &'static Model) -> Result<Self, String> {
        let base = folder(dir, m);
        let err = |e: &dyn std::fmt::Display| format!("Couldn't load the sentence model: {e}");
        let config: Config = serde_json::from_str(&std::fs::read_to_string(base.join("config.json")).map_err(|e| err(&e))?)
            .map_err(|e| err(&e))?;
        let mut tokenizer = Tokenizer::from_file(base.join("tokenizer.json")).map_err(|e| err(&e))?;
        tokenizer
            .with_truncation(Some(TruncationParams { max_length: m.max_tokens, ..Default::default() }))
            .map_err(|e| err(&e))?;
        let pad = tokenizer.get_padding().cloned().unwrap_or_default();
        tokenizer.with_padding(Some(PaddingParams { strategy: tokenizers::PaddingStrategy::BatchLongest, ..pad }));
        // SAFETY: the file is ours, verified when downloaded, and isn't changed while mapped.
        let vb = unsafe {
            VarBuilder::from_mmaped_safetensors(&[base.join("model.safetensors")], DType::F32, &Device::Cpu)
        }
        .map_err(|e| err(&e))?;
        let bert = BertModel::load(vb, &config).map_err(|e| err(&e))?;
        Ok(Self { id: m.id, bert, tokenizer, cache: HashMap::new() })
    }

    /// Unit-length vectors for some texts (mean of the token vectors, as the models were trained),
    /// calling `progress` with how many are done.
    pub fn embed(&mut self, texts: &[&str], progress: impl Fn(usize)) -> Result<Vec<Vec<f32>>, String> {
        let todo: Vec<&str> = {
            let mut seen = std::collections::HashSet::new();
            texts.iter().copied().filter(|t| !self.cache.contains_key(*t) && seen.insert(*t)).collect()
        };
        let mut done = texts.len() - todo.len();
        progress(done);
        for chunk in todo.chunks(BATCH) {
            let vectors = self.embed_batch(chunk).map_err(|e| format!("The sentence model failed: {e}"))?;
            for (t, v) in chunk.iter().zip(vectors) {
                self.cache.insert((*t).to_string(), v);
            }
            done += chunk.len();
            progress(done);
        }
        Ok(texts.iter().map(|t| self.cache[*t].clone()).collect())
    }

    fn embed_batch(&self, texts: &[&str]) -> Result<Vec<Vec<f32>>, Box<dyn std::error::Error + Send + Sync>> {
        let enc = self.tokenizer.encode_batch(texts.to_vec(), true)?;
        let rows = enc.len();
        let width = enc.first().map(|e| e.get_ids().len()).unwrap_or(0);
        let ids: Vec<u32> = enc.iter().flat_map(|e| e.get_ids().to_vec()).collect();
        let mask: Vec<u32> = enc.iter().flat_map(|e| e.get_attention_mask().to_vec()).collect();
        let dev = Device::Cpu;
        let ids = Tensor::from_vec(ids, (rows, width), &dev)?;
        let mask = Tensor::from_vec(mask, (rows, width), &dev)?;
        let types = ids.zeros_like()?;
        let hidden = self.bert.forward(&ids, &types, Some(&mask))?; // (rows, width, dim)
        let m = mask.to_dtype(DType::F32)?.unsqueeze(2)?;
        let summed = hidden.broadcast_mul(&m)?.sum(1)?;
        let counts = m.sum(1)?.clamp(1e-9, f64::MAX)?;
        let mean = summed.broadcast_div(&counts)?;
        let norm = mean.sqr()?.sum_keepdim(1)?.sqrt()?.clamp(1e-12, f64::MAX)?;
        Ok(mean.broadcast_div(&norm)?.to_vec2::<f32>()?)
    }
}

/// Candidates ranked by cosine distance to the nearest example, closest first. Passages
/// under four words are left out (too little to go on), as on the Mac.
pub fn rank(examples: &[Vec<f32>], candidates: &[(String, Vec<f32>)], limit: usize) -> Vec<(String, f64)> {
    if examples.is_empty() {
        return vec![];
    }
    let mut scored: Vec<(String, f64)> = candidates
        .iter()
        .map(|(id, v)| {
            let best = examples
                .iter()
                .map(|e| 1.0 - e.iter().zip(v).map(|(a, b)| (a * b) as f64).sum::<f64>())
                .fold(f64::INFINITY, f64::min);
            (id.clone(), best)
        })
        .collect();
    scored.sort_by(|a, b| a.1.total_cmp(&b.1));
    scored.truncate(limit);
    scored
}

pub fn long_enough(text: &str) -> bool {
    text.split(' ').filter(|w| !w.is_empty()).count() >= 4
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ranks_by_nearest_example() {
        let examples = vec![vec![1.0, 0.0], vec![0.0, 1.0]];
        let candidates = vec![
            ("far".to_string(), vec![-1.0, 0.0]),
            ("near".to_string(), vec![0.0, 1.0]),
            ("between".to_string(), vec![0.7071, 0.7071]),
        ];
        let ranked = rank(&examples, &candidates, 2);
        assert_eq!(ranked.iter().map(|r| r.0.as_str()).collect::<Vec<_>>(), ["near", "between"]);
        assert!(ranked[0].1.abs() < 1e-6);
    }

    #[test]
    fn short_passages_are_left_out() {
        assert!(!long_enough("Yes, I  think"));
        assert!(long_enough("I relied on my colleagues"));
    }

    #[test]
    fn catalog_sizes_add_up() {
        assert_eq!(model("english").unwrap().size(), 91_335_235);
        assert!(model("nope").is_err());
    }

    /// With HARK_MODELS_DIR holding similar/english (or with network access and
    /// HARK_DOWNLOAD_MODELS=1), checks the model finds the passage that means the same.
    #[test]
    fn finds_passages_by_meaning() {
        let Some(dir) = std::env::var_os("HARK_MODELS_DIR").map(PathBuf::from) else { return };
        let m = model("english").unwrap();
        if !downloaded(&dir, m) {
            if std::env::var_os("HARK_DOWNLOAD_MODELS").is_none() {
                return;
            }
            download(&dir, m, &AtomicBool::new(false), |_| {}).unwrap();
        }
        let mut e = Embedder::load(&dir, m).unwrap();
        let examples = e.embed(&["Nobody at work ever explained how things were done here."], |_| {}).unwrap();
        let texts = [
            "My manager never showed me how the scheduling system worked.",
            "We usually go hiking in the mountains on weekends.",
            "The canteen serves soup every Tuesday and Thursday.",
        ];
        let vectors = e.embed(&texts, |_| {}).unwrap();
        let norm: f32 = vectors[0].iter().map(|x| x * x).sum();
        assert!((norm - 1.0).abs() < 1e-3, "vectors are unit length");
        let candidates: Vec<(String, Vec<f32>)> = texts.iter().map(|t| t.to_string()).zip(vectors).collect();
        let ranked = rank(&examples, &candidates, 3);
        assert_eq!(ranked[0].0, texts[0], "{ranked:?}");
    }
}

#[cfg(test)]
mod tokenizer_tests {
    use super::*;

    /// The multilingual model's tokenizer (Unigram, unlike the English WordPiece one) loads
    /// with the pure-Rust regex engine. Runs when HARK_MODELS_DIR holds its tokenizer.json.
    #[test]
    fn multilingual_tokenizer_loads() {
        let Some(dir) = std::env::var_os("HARK_MODELS_DIR").map(PathBuf::from) else { return };
        let file = folder(&dir, model("multilingual").unwrap()).join("tokenizer.json");
        if !file.exists() {
            return;
        }
        let t = Tokenizer::from_file(file).unwrap();
        let enc = t.encode("Ich habe meinen Kollegen vertraut. 我信任我的同事。", true).unwrap();
        assert!(enc.get_ids().len() > 8, "{:?}", enc.get_tokens());
    }
}
