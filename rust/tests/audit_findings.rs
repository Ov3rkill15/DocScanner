//! Reproduces findings of docs/AUDIT.md in the Rust code. The number in each name is the finding.
//! These tests describe the wanted behaviour and FAIL on the current code.
use docscanner_core::api::imaging_api::{DocumentFilter, PageEditRecipe};
use docscanner_core::api::pdf_api::{build_pdf, PdfExportOptions};
use image::{Rgb, RgbImage};
use lopdf::Document;

fn pdf(title: &str, filter: DocumentFilter) -> Document {
    let dir = tempfile::tempdir().unwrap();
    let photo = dir.path().join("page.jpg").to_string_lossy().into_owned();
    RgbImage::from_fn(600, 800, |x, y| {
        Rgb([if (x / 9 + y / 14) % 4 == 0 { 30 } else { 235 }; 3])
    })
    .save(&photo)
    .unwrap();
    let recipe = PageEditRecipe {
        source_path: photo,
        crop_quad: None,
        rotation_quarters: 0,
        fine_angle_deg: 0.0,
        filter,
        brightness: 0.0,
        contrast: 1.0,
        signatures: vec![],
    };
    let options = PdfExportOptions {
        title: title.into(),
        target_size_mb: 2.0,
        show_page_numbers: false,
        watermark_text: None,
        make_searchable: false,
    };
    let out = dir.path().join("out.pdf").to_string_lossy().into_owned();
    build_pdf(vec![recipe], None, options, out.clone()).unwrap();
    Document::load(out).unwrap()
}

#[test]
fn b08_the_title_of_a_pdf_reads_like_its_name() {
    let document = pdf("Tugas (1)", DocumentFilter::Original);
    let info = document
        .trailer
        .get(b"Info")
        .and_then(|id| id.as_reference())
        .unwrap();
    let title = document
        .get_dictionary(info)
        .unwrap()
        .get(b"Title")
        .unwrap()
        .as_str()
        .unwrap();
    assert_eq!(String::from_utf8_lossy(title), "Tugas (1)");
}

#[test]
fn p03_a_black_and_white_page_is_stored_without_color() {
    let document = pdf("Hitam putih", DocumentFilter::BwPro);
    let colors: Vec<String> = document
        .objects
        .values()
        .filter_map(|object| {
            object
                .as_stream()
                .ok()?
                .dict
                .get(b"ColorSpace")
                .ok()?
                .as_name()
                .ok()
        })
        .map(|name| String::from_utf8_lossy(name).into_owned())
        .collect();
    assert_eq!(colors, ["DeviceGray"]);
}
