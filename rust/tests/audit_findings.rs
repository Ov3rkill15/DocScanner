//! Reproduces findings of docs/AUDIT.md in the Rust code. The number in each name is the finding.
use docscanner_core::api::imaging_api::{DocumentFilter, PageEditRecipe};
use docscanner_core::api::pdf_api::{build_pdf, merge_pdfs, reorder_pdf_pages, PdfExportOptions};
use image::{Rgb, RgbImage};
use lopdf::{decode_text_string, Document};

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
    for name in [
        "Tugas (1)",
        "Tugas 1) a\\b (",
        "Résumé",
        "Berkas Ma\u{2019}ruf \u{2013} \u{201C}asli\u{201D}",
        "Rapor 🎓",
    ] {
        let document = pdf(name, DocumentFilter::Original);
        let info = document
            .trailer
            .get(b"Info")
            .and_then(|id| id.as_reference())
            .unwrap();
        let title = document.get_dictionary(info).unwrap().get(b"Title");
        assert_eq!(decode_text_string(title.unwrap()).unwrap(), name);
    }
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

/// A photo fills its page, whatever its shape: no white border around it.
#[test]
fn a_page_has_the_shape_of_its_photo() {
    for (w, h) in [(600, 800), (800, 600), (300, 1500), (1240, 1754)] {
        let dir = tempfile::tempdir().unwrap();
        let photo = dir.path().join("page.jpg").to_string_lossy().into_owned();
        RgbImage::from_pixel(w, h, Rgb([90, 120, 160]))
            .save(&photo)
            .unwrap();
        let recipe = PageEditRecipe {
            source_path: photo,
            crop_quad: None,
            rotation_quarters: 0,
            fine_angle_deg: 0.0,
            filter: DocumentFilter::Original,
            brightness: 0.0,
            contrast: 1.0,
            signatures: vec![],
        };
        let options = PdfExportOptions {
            title: "Foto".into(),
            target_size_mb: 2.0,
            show_page_numbers: true,
            watermark_text: Some("SALINAN".into()),
            make_searchable: false,
        };
        let out = dir.path().join("out.pdf").to_string_lossy().into_owned();
        build_pdf(vec![recipe], None, options, out.clone()).unwrap();
        let document = Document::load(out).unwrap();
        let page = *document.get_pages().get(&1).unwrap();
        let media = document.get_dictionary(page).unwrap();
        let side = |i: usize| {
            media.get(b"MediaBox").unwrap().as_array().unwrap()[i]
                .as_float()
                .unwrap()
        };
        let (page_w, page_h) = (side(2), side(3));
        assert!((page_w / page_h - w as f32 / h as f32).abs() < 0.01);
        assert!(page_w.max(page_h) <= 842.0 && page_w.min(page_h) <= 595.5);
        let content = String::from_utf8(document.get_page_content(page)).unwrap();
        assert!(
            content.contains(&format!("{page_w:.2} 0 0 {page_h:.2} 0 0 cm")),
            "{content}"
        );
    }
}

#[test]
fn a_pdf_with_a_password_is_not_left_out_silently() {
    let folder = tempfile::tempdir().unwrap();
    let locked = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/data/locked.pdf");
    let out = folder.path().join("out.pdf").to_string_lossy().into_owned();
    let error = merge_pdfs(vec![locked.into()], out.clone()).unwrap_err();
    assert!(error.to_string().contains("locked.pdf terkunci kata sandi"));
    let error = reorder_pdf_pages(locked.into(), vec![0], out).unwrap_err();
    assert!(error.to_string().contains("locked.pdf terkunci kata sandi"));
}
