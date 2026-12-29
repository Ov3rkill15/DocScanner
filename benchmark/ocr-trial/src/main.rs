//! Uji coba OCR di Rust. Satu mesin per rakitan (fitur ocrs, mnn, atau tract).
//!
//! ocr-trial <folder-halaman> <hasil.json> <ulangan> <sisi-deteksi> <benang> <model...>
//!   ocrs  : deteksi.onnx pengenal.onnx          (jumlah benang lewat RTEN_NUM_THREADS)
//!   mnn   : deteksi.mnn pengenal.mnn huruf.txt [arah-dokumen.mnn]
//!   tract : deteksi.onnx pengenal.onnx huruf.txt
use image::RgbImage;
use serde_json::{json, Value};
use std::{error::Error, fs, path::Path, time::Instant};

type Res<T> = Result<T, Box<dyn Error>>;

struct Line {
    text: String,
    /// kiri, atas, lebar, tinggi dalam piksel gambar masukan
    bbox: [f32; 4],
}

#[cfg(feature = "ocrs")]
mod engine {
    use super::*;
    use ocrs::{ImageSource, OcrEngine, OcrEngineParams, TextItem};
    pub struct Engine(OcrEngine);
    impl Engine {
        pub fn new(_side: u32, _threads: usize, m: &[String]) -> Res<Self> {
            Ok(Self(OcrEngine::new(OcrEngineParams {
                detection_model: Some(rten::Model::load_file(&m[0])?),
                recognition_model: Some(rten::Model::load_file(&m[1])?),
                ..Default::default()
            })?))
        }
        pub fn read(&self, img: RgbImage) -> Res<Vec<Line>> {
            let input = self
                .0
                .prepare_input(ImageSource::from_bytes(img.as_raw(), img.dimensions())?)?;
            let words = self.0.detect_words(&input)?;
            let lines = self.0.find_text_lines(&input, &words);
            Ok(self
                .0
                .recognize_text(&input, &lines)?
                .into_iter()
                .flatten()
                .map(|l| {
                    let r = l.bounding_rect();
                    Line {
                        text: l.to_string(),
                        bbox: [r.left(), r.top(), r.width(), r.height()].map(|v| v as f32),
                    }
                })
                .collect())
        }
        pub fn angle(&self, _: RgbImage) -> Res<Option<i32>> {
            Ok(None)
        }
    }
}

#[cfg(feature = "mnn")]
mod engine {
    use super::*;
    use ocr_rs::{DetOptions, OcrEngine, OcrEngineConfig, OriModel, OriOptions};
    pub struct Engine(OcrEngine, Option<OriModel>);
    impl Engine {
        pub fn new(side: u32, threads: usize, m: &[String]) -> Res<Self> {
            let config = OcrEngineConfig::new()
                .with_threads(threads as i32)
                .with_det_options(DetOptions::new().with_max_side_len(side));
            let ori = match m.get(3) {
                Some(p) => Some(OriModel::from_file(p, None)?.with_options(OriOptions::doc())),
                None => None,
            };
            Ok(Self(
                OcrEngine::new(&m[0], &m[1], &m[2], Some(config))?,
                ori,
            ))
        }
        pub fn read(&self, img: RgbImage) -> Res<Vec<Line>> {
            Ok(self
                .0
                .recognize(&img.into())?
                .into_iter()
                .map(|r| {
                    let b = r.bbox.rect;
                    Line {
                        text: r.text,
                        bbox: [
                            b.left() as f32,
                            b.top() as f32,
                            b.width() as f32,
                            b.height() as f32,
                        ],
                    }
                })
                .collect())
        }
        pub fn angle(&self, img: RgbImage) -> Res<Option<i32>> {
            Ok(match &self.1 {
                Some(m) => Some(m.classify(&img.into())?.angle),
                None => None,
            })
        }
    }
}

#[cfg(feature = "tract")]
mod engine {
    use super::*;
    use pure_onnx_ocr::{OcrEngine, OcrEngineBuilder};
    pub struct Engine(OcrEngine);
    impl Engine {
        pub fn new(side: u32, threads: usize, m: &[String]) -> Res<Self> {
            Ok(Self(
                OcrEngineBuilder::new()
                    .det_model_path(&m[0])
                    .rec_model_path(&m[1])
                    .dictionary_path(&m[2])
                    .det_limit_side_len(side)
                    .inference_threads(threads)
                    .build()?,
            ))
        }
        pub fn read(&self, img: RgbImage) -> Res<Vec<Line>> {
            Ok(self
                .0
                .run_from_image(&img.into())?
                .into_iter()
                .map(|r| {
                    let (mut a, mut b) = ([f32::MAX; 2], [f32::MIN; 2]);
                    for p in r.bounding_box.exterior().points() {
                        a = [a[0].min(p.x() as f32), a[1].min(p.y() as f32)];
                        b = [b[0].max(p.x() as f32), b[1].max(p.y() as f32)];
                    }
                    Line {
                        text: r.text,
                        bbox: [a[0], a[1], b[0] - a[0], b[1] - a[1]],
                    }
                })
                .collect())
        }
        pub fn angle(&self, _: RgbImage) -> Res<Option<i32>> {
            Ok(None)
        }
    }
}

/// Memori puncak proses dalam MB (VmHWM).
fn peak_mb() -> f64 {
    fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|s| {
            let l = s.lines().find(|l| l.starts_with("VmHWM"))?;
            l.split_whitespace().nth(1)?.parse::<f64>().ok()
        })
        .unwrap_or(0.0)
        / 1024.0
}

fn main() -> Res<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() < 7 {
        return Err(
            "pakai: ocr-trial <folder> <hasil.json> <ulangan> <sisi> <benang> <model...>".into(),
        );
    }
    let (repeats, side, threads) = (
        args[2].parse::<usize>()?,
        args[3].parse()?,
        args[4].parse()?,
    );

    let start = Instant::now();
    let engine = engine::Engine::new(side, threads, &args[5..])?;
    let load_ms = start.elapsed().as_secs_f64() * 1e3;

    let mut files: Vec<_> = fs::read_dir(Path::new(&args[0]))?
        .filter_map(|e| Some(e.ok()?.path()))
        .filter(|p| p.extension().is_some_and(|e| e == "jpg"))
        .collect();
    files.sort();

    let mut pages = Vec::<Value>::new();
    for file in &files {
        let (mut times, mut lines, mut angle) = (vec![], vec![], None);
        for _ in 0..repeats.max(1) {
            // Waktu mencakup membuka JPEG, seperti ML Kit yang menerima path berkas.
            let start = Instant::now();
            lines = engine.read(image::open(file)?.into_rgb8())?;
            times.push(start.elapsed().as_secs_f64() * 1e3);
        }
        if let Some(a) = engine.angle(image::open(file)?.into_rgb8())? {
            angle = Some(a);
        }
        pages.push(json!({
            "file": file.file_name().unwrap().to_string_lossy(),
            "ms": times, "angle": angle,
            "lines": lines.iter().map(|l| json!({"text": l.text, "box": l.bbox})).collect::<Vec<_>>(),
        }));
    }
    let out = json!({"load_ms": load_ms, "peak_mb": peak_mb(), "pages": pages});
    fs::write(&args[1], serde_json::to_string_pretty(&out)?)?;
    Ok(())
}
