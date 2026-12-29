//! Measures the slow parts of the image and PDF code on made-up 12 MP photos of a page.
//!
//! Run with `cargo run --release --example benchmark` in `rust/`. Pass a number to change how
//! often each step is repeated (default 7). The table shows the median, the slowest run, and the
//! highest memory use of the whole process during the step (Linux and Android only).
use docscanner_core::api::imaging_api::{
    detect_document_quad, export_page_image, generate_thumbnails, render_filter_thumbnails,
    render_page_preview, store_missing_views, DocumentFilter, PageEditRecipe, Point2D,
    ThumbnailJob,
};
use docscanner_core::api::pdf_api::{build_pdf, merge_pdfs, PdfExportOptions};
use docscanner_core::camera::detect::detect_page;
use image::codecs::jpeg::JpegEncoder;
use image::{GrayImage, Rgb, RgbImage};
use std::fs;
use std::path::Path;
use std::time::Instant;

const WIDTH: u32 = 3024;
const HEIGHT: u32 = 4032;

/// A page with lines of print on a dark table, with uneven light and some noise.
fn photo(seed: u32) -> RgbImage {
    let (left, top, right, bottom) = (240, 300, WIDTH - 200, HEIGHT - 260);
    RgbImage::from_fn(WIDTH, HEIGHT, |x, y| {
        let hash = (x.wrapping_mul(374_761_393) ^ y.wrapping_mul(668_265_263) ^ seed)
            .wrapping_mul(1_274_126_177);
        let noise = (hash >> 29) as i32 - 4;
        let light = 255 - (x * 40 / WIDTH + y * 50 / HEIGHT) as i32;
        let on_page = (left..right).contains(&x) && (top..bottom).contains(&y);
        let (px, py) = (x.wrapping_sub(left), y.wrapping_sub(top));
        let word = (px / 26)
            .wrapping_mul(2_654_435_761)
            .wrapping_add(py / 78 * 97 + seed)
            >> 28;
        let ink = on_page
            && (200..2300).contains(&px)
            && py > 240
            && py % 78 < 34
            && word > 3
            && (px / 5 + py / 7) % 3 != 0;
        let shade = match (on_page, ink) {
            (false, _) => 60 + noise,
            (true, false) => light * 235 / 255 + noise,
            (true, true) => light * 60 / 255 + noise,
        };
        let v = |d: i32| (shade + d).clamp(0, 255) as u8;
        Rgb([v(0), v(-3), v(-9)])
    })
}

fn recipe(path: &str, filter: DocumentFilter) -> PageEditRecipe {
    let at = |x: u32, y: u32| Point2D {
        x: x as f32 / WIDTH as f32,
        y: y as f32 / HEIGHT as f32,
    };
    PageEditRecipe {
        source_path: path.to_string(),
        crop_quad: Some([
            at(240, 300),
            at(WIDTH - 200, 300),
            at(WIDTH - 200, HEIGHT - 260),
            at(240, HEIGHT - 260),
        ]),
        rotation_quarters: 0,
        fine_angle_deg: 0.0,
        filter,
        brightness: 0.0,
        contrast: 1.0,
        signatures: vec![],
    }
}

/// Highest memory use in MB since `reset_peak`.
fn peak_mb() -> u64 {
    let status = fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = status.lines().find(|line| line.starts_with("VmHWM"));
    line.and_then(|line| line.split_whitespace().nth(1)?.parse::<u64>().ok())
        .unwrap_or(0)
        / 1024
}

fn reset_peak() {
    let _ = fs::write("/proc/self/clear_refs", "5");
}

fn measure(name: &str, runs: usize, mut before: impl FnMut(), mut step: impl FnMut()) {
    let mut times = Vec::with_capacity(runs);
    let mut peak = 0;
    for _ in 0..runs {
        before();
        reset_peak();
        let start = Instant::now();
        step();
        times.push(start.elapsed().as_secs_f64() * 1000.0);
        peak = peak.max(peak_mb());
    }
    times.sort_by(f64::total_cmp);
    println!(
        "| {name} | {:.1} | {:.1} | {peak} |",
        times[runs / 2],
        times[runs - 1]
    );
}

fn main() {
    let runs = std::env::args()
        .nth(1)
        .and_then(|n| n.parse().ok())
        .unwrap_or(7)
        .max(1);
    let dir = tempfile::tempdir().expect("tempdir");
    let file = |name: &str| dir.path().join(name).to_string_lossy().into_owned();
    // More pages than the view cache holds, so going round them is always a cold start.
    let photos: Vec<String> = (0..8).map(|i| file(&format!("photo_{i}.jpg"))).collect();
    for (i, path) in photos.iter().enumerate() {
        let out = fs::File::create(path).expect("create photo");
        JpegEncoder::new_with_quality(out, 92)
            .encode_image(&photo(i as u32))
            .expect("encode");
    }
    let views: Vec<String> = photos
        .iter()
        .map(|path| format!("{path}.view.jpg"))
        .collect();
    let mut turn = 0;
    let mut next = || {
        turn += 1;
        photos[turn % photos.len()].clone()
    };

    println!("{} cores, {} runs, 12 MP photos", rayon_threads(), runs);
    println!("| Step | Median ms | Slowest ms | Peak MB |");
    println!("| --- | ---: | ---: | ---: |");

    let small = image::imageops::resize(
        &image::imageops::grayscale(&photo(1)),
        480,
        640,
        image::imageops::FilterType::Triangle,
    );
    let live: &GrayImage = &small;
    measure(
        "Live outline, one camera frame (480 x 640)",
        runs * 10,
        || {},
        || {
            assert!(detect_page(live.as_raw(), 480, 640, 480, None)
                .page
                .is_some());
        },
    );

    measure(
        "Store the working copy of a new photo",
        runs,
        || views.iter().for_each(|view| drop(fs::remove_file(view))),
        || drop(store_missing_views(vec![next()])),
    );
    store_missing_views(photos.clone());
    measure(
        "Find the outline of a photo",
        runs,
        || {},
        || {
            detect_document_quad(next()).expect("quad");
        },
    );
    let filters = [
        DocumentFilter::Original,
        DocumentFilter::MagicColor,
        DocumentFilter::ShadowRemoval,
        DocumentFilter::Grayscale,
        DocumentFilter::BwPro,
    ];
    for filter in filters {
        measure(
            &format!("Preview 1280 px, other page, {filter:?}"),
            runs,
            || {},
            || {
                render_page_preview(recipe(&next(), filter), 1280, 84).expect("preview");
            },
        );
    }
    measure(
        "Preview 1280 px, same page, MagicColor",
        runs,
        || {},
        || {
            render_page_preview(recipe(&photos[0], DocumentFilter::MagicColor), 1280, 84)
                .expect("ok");
        },
    );
    measure(
        "Five filter thumbnails, other page",
        runs,
        || {},
        || {
            render_filter_thumbnails(recipe(&next(), DocumentFilter::Original), 160)
                .expect("thumbs");
        },
    );
    measure(
        "Thumbnails of 8 pages",
        runs,
        || {},
        || {
            let job = |(i, path): (usize, &String)| ThumbnailJob {
                source_path: path.clone(),
                recipe: Some(recipe(path, DocumentFilter::MagicColor)),
                output_path: file(&format!("thumb_{i}.jpg")),
                max_size: 360,
            };
            generate_thumbnails(photos.iter().enumerate().map(job).collect()).expect("thumbs");
        },
    );
    for filter in filters {
        measure(
            &format!("Full photo to JPEG, 3400 px, {filter:?}"),
            runs,
            || {},
            || {
                export_page_image(recipe(&next(), filter), file("out.jpg"), 90, Some(3400))
                    .expect("export");
            },
        );
    }

    let options = |mb: f32| PdfExportOptions {
        title: "Benchmark".into(),
        target_size_mb: mb,
        show_page_numbers: false,
        watermark_text: None,
        make_searchable: false,
    };
    let few = runs.div_ceil(2);
    for (pages, mb, filter) in [
        (4, 2.0, DocumentFilter::MagicColor),
        (4, 2.0, DocumentFilter::BwPro),
        (4, 8.0, DocumentFilter::MagicColor),
        (40, 8.0, DocumentFilter::MagicColor),
    ] {
        let recipes: Vec<_> = photos
            .iter()
            .cycle()
            .take(pages)
            .map(|p| recipe(p, filter))
            .collect();
        let out = file("bench.pdf");
        measure(
            &format!("PDF, {pages} pages, at most {mb} MB, {filter:?}"),
            few,
            || {},
            || {
                build_pdf(recipes.clone(), None, options(mb), out.clone()).expect("pdf");
            },
        );
        eprintln!("  {pages} pages {mb} MB {filter:?}: {} KB", size_kb(&out));
    }
    let parts: Vec<String> = (0..10)
        .map(|i| {
            let part = file(&format!("part_{i}.pdf"));
            fs::copy(file("bench.pdf"), &part).expect("copy");
            part
        })
        .collect();
    measure(
        "Merge 10 PDFs of 40 pages",
        few,
        || {},
        || {
            merge_pdfs(parts.clone(), file("merged.pdf")).expect("merge");
        },
    );
}

fn size_kb(path: &str) -> u64 {
    fs::metadata(Path::new(path)).map_or(0, |meta| meta.len() / 1024)
}

fn rayon_threads() -> usize {
    std::thread::available_parallelism().map_or(1, usize::from)
}
