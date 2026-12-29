//! The size of a PDF against its limit, on made-up pages that compress in different ways.
use docscanner_core::api::imaging_api::{
    DocumentFilter, PageEditRecipe, Point2D, SignaturePlacement,
};
use docscanner_core::api::pdf_api::{build_pdf, OcrLineInput, OcrPageInput, PdfExportOptions};
use image::{Rgb, RgbImage, Rgba, RgbaImage};
use lopdf::Document;
use std::fs;
use std::path::Path;

#[derive(Clone, Copy)]
enum Kind {
    Blank,
    Print,
    Texture,
}

/// A page of 2400 x 3300 pixels with some noise, like a photo.
fn photo(dir: &Path, name: &str, kind: Kind) -> String {
    let img = RgbImage::from_fn(2400, 3300, |x, y| {
        let hash =
            (x.wrapping_mul(374_761_393) ^ y.wrapping_mul(668_265_263)).wrapping_mul(1_274_126_177);
        let word = (x / 90)
            .wrapping_mul(2_654_435_761)
            .wrapping_add(y / 60 * 97)
            >> 28;
        let ink = y % 60 < 30 && word > 3 && (x / 5 + y / 7) % 3 == 0;
        let (light, noise) = match kind {
            Kind::Texture => (120, hash >> 25),
            Kind::Print if ink => (40, hash >> 30),
            _ => (225, hash >> 30),
        };
        let v = (light + noise) as u8;
        Rgb([v, v, v - 10])
    });
    let path = dir.join(name).to_string_lossy().into_owned();
    img.save(&path).unwrap();
    path
}

fn recipe(path: &str, filter: DocumentFilter) -> PageEditRecipe {
    PageEditRecipe {
        source_path: path.to_string(),
        crop_quad: None,
        rotation_quarters: 0,
        fine_angle_deg: 0.0,
        filter,
        brightness: 0.0,
        contrast: 1.0,
        signatures: vec![],
    }
}

struct Picture {
    long_side: i64,
    bytes: usize,
    gray: bool,
}

/// Builds the PDF twice, and returns its size as a part of the limit, with its pictures.
fn build(
    dir: &Path,
    recipes: &[PageEditRecipe],
    ocr: Option<Vec<OcrPageInput>>,
    limit_mb: f32,
) -> (f64, Vec<Picture>) {
    let options = PdfExportOptions {
        title: "Batas (ukuran)".into(),
        target_size_mb: limit_mb,
        show_page_numbers: true,
        watermark_text: Some("SALINAN".into()),
        make_searchable: ocr.is_some(),
    };
    let make = |name: &str| {
        let out = dir.join(name).to_string_lossy().into_owned();
        build_pdf(recipes.to_vec(), ocr.clone(), options.clone(), out.clone()).unwrap();
        fs::read(out).unwrap()
    };
    let bytes = make("a.pdf");
    assert!(bytes == make("b.pdf"), "the same pages give the same file");

    let document = Document::load_mem(&bytes).unwrap();
    let pictures = document
        .get_pages()
        .values()
        .map(|&page| {
            let images = document.get_page_images(page).unwrap();
            assert_eq!(images.len(), 1);
            Picture {
                long_side: images[0].width.max(images[0].height),
                bytes: images[0].content.len(),
                gray: images[0].color_space.as_deref() == Some("DeviceGray"),
            }
        })
        .collect();
    let limit = f64::from(limit_mb) * 1024.0 * 1024.0;
    (bytes.len() as f64 / limit, pictures)
}

#[test]
fn p04_pages_full_of_texture_stay_within_the_limit() {
    let dir = tempfile::tempdir().unwrap();
    let texture = photo(dir.path(), "texture.jpg", Kind::Texture);
    let page = recipe(&texture, DocumentFilter::Original);
    for (count, limit) in [(4, 8.0), (13, 8.0), (5, 2.0)] {
        let (part, _) = build(dir.path(), &vec![page.clone(); count], None, limit);
        assert!((0.8..=1.0).contains(&part), "{count} pages: {part:.3}");
    }
}

#[test]
fn an_empty_page_leaves_its_space_to_the_others() {
    let dir = tempfile::tempdir().unwrap();
    let blank = photo(dir.path(), "blank.jpg", Kind::Blank);
    let print = photo(dir.path(), "print.jpg", Kind::Print);
    for filter in [DocumentFilter::MagicColor, DocumentFilter::BwPro] {
        let recipes: Vec<_> = [&blank, &print, &blank, &print, &print, &blank, &print]
            .map(|path| recipe(path, filter))
            .into();
        let (part, pictures) = build(dir.path(), &recipes, None, 4.0);
        assert!((0.8..=1.0).contains(&part), "{filter:?}: {part:.3}");
        let share = 4 * 1024 * 1024 / recipes.len();
        assert!(pictures[0].bytes < share / 2);
        assert!(pictures[1].bytes > share);
    }
}

#[test]
fn recognized_text_counts_towards_the_limit() {
    let dir = tempfile::tempdir().unwrap();
    let texture = photo(dir.path(), "texture.jpg", Kind::Texture);
    let line = |i: u32| OcrLineInput {
        // Letters in no pattern, which do not compress well.
        text: (0..60u32)
            .map(|c| char::from(b'a' + ((i * 61 + c).wrapping_mul(2_654_435_761) >> 24) as u8 % 26))
            .collect(),
        left: 100.0,
        top: 40.0 * i as f32,
        width: 1900.0,
        height: 30.0,
    };
    let ocr = OcrPageInput {
        source_width: 2400,
        source_height: 3300,
        lines: (0..80).map(line).collect(),
    };
    let recipes = vec![recipe(&texture, DocumentFilter::Grayscale); 5];
    let (part, _) = build(dir.path(), &recipes, Some(vec![ocr; 5]), 3.0);
    assert!((0.8..=1.0).contains(&part), "{part:.3}");
}

#[test]
fn pages_stay_readable_when_there_are_too_many_for_the_limit() {
    let dir = tempfile::tempdir().unwrap();
    let print = photo(dir.path(), "print.jpg", Kind::Print);
    let recipes = vec![recipe(&print, DocumentFilter::MagicColor); 30];
    let (part, pictures) = build(dir.path(), &recipes, None, 2.0);
    assert!(part > 1.0);
    // 100 DPI on A4.
    assert!(pictures.iter().all(|p| p.long_side == 1170));
}

#[test]
fn a_page_that_fits_keeps_its_full_size() {
    let dir = tempfile::tempdir().unwrap();
    let print = photo(dir.path(), "print.jpg", Kind::Print);
    let (part, pictures) = build(
        dir.path(),
        &[recipe(&print, DocumentFilter::MagicColor)],
        None,
        8.0,
    );
    assert!(part <= 1.0);
    assert_eq!(pictures[0].long_side, 3300);
}

#[test]
fn a_small_crop_is_taken_from_the_full_photo() {
    let dir = tempfile::tempdir().unwrap();
    let print = photo(dir.path(), "print.jpg", Kind::Print);
    let mut card = recipe(&print, DocumentFilter::Original);
    card.crop_quad =
        Some([(0.3, 0.3), (0.6, 0.3), (0.6, 0.6), (0.3, 0.6)].map(|(x, y)| Point2D { x, y }));
    let (part, pictures) = build(dir.path(), &[card], None, 2.0);
    assert!(part <= 1.0);
    assert_eq!(pictures[0].long_side, 990);
}

#[test]
fn a_coloured_signature_keeps_the_colour_of_a_black_and_white_page() {
    let dir = tempfile::tempdir().unwrap();
    let print = photo(dir.path(), "print.jpg", Kind::Print);
    let signature = dir.path().join("sign.png").to_string_lossy().into_owned();
    RgbaImage::from_pixel(60, 30, Rgba([20, 40, 200, 255]))
        .save(&signature)
        .unwrap();
    let plain = recipe(&print, DocumentFilter::BwPro);
    let mut signed = plain.clone();
    signed.signatures.push(SignaturePlacement {
        id: "1".into(),
        signature_png_path: signature,
        center_x: 0.7,
        center_y: 0.8,
        width_ratio: 0.2,
        rotation_deg: 0.0,
        tint_argb: None,
        opacity: 1.0,
    });
    let (_, pictures) = build(dir.path(), &[plain, signed], None, 2.0);
    assert!(pictures[0].gray);
    assert!(!pictures[1].gray);
}
