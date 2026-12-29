use docscanner_core::api::imaging_api::{DocumentFilter, PageEditRecipe};
use docscanner_core::api::pdf_api::{
    build_pdf, estimate_pdf_size, merge_pdfs, reorder_pdf_pages, OcrLineInput, OcrPageInput,
    PdfExportOptions,
};
use image::{ImageBuffer, Rgb};
use lopdf::Document;
use std::path::Path;

/// Generates a high-detail textured synthetic document scan so JPEG compression exercises
/// the choice of size and quality under tight target_size_mb budgets.
fn create_detailed_scan_jpeg(path: &Path, width: u32, height: u32, seed: u32) {
    let img = ImageBuffer::from_fn(width, height, |x, y| {
        // Deterministic pseudo-random paper texture + dense simulated text glyphs
        let h = x
            .wrapping_mul(374761393)
            .wrapping_add(y.wrapping_mul(668265263))
            .wrapping_add(seed.wrapping_mul(2246822519));
        let grain = ((h ^ (h >> 13)).wrapping_mul(1274126177) >> 24) as u8;
        let in_glyph =
            ((x / 6 + y / 14 + seed) % 3 == 0) && ((y % 18) < 11) && (x > 60 && x + 60 < width);
        if in_glyph {
            let ink = 18u8.saturating_add(grain % 35);
            Rgb([ink, ink, ink.saturating_add(8)])
        } else {
            let paper = 215u8.saturating_add(grain % 38);
            Rgb([paper, paper.saturating_sub(4), paper.saturating_sub(10)])
        }
    });
    img.save(path).expect("save detailed scan jpeg");
}

#[test]
fn single_pass_pdf_respects_target_mb_and_embeds_searchable_tr3_ocr() {
    let dir = tempfile::tempdir().expect("tempdir");
    let mut recipes = Vec::new();
    let mut ocr_pages = Vec::new();

    for i in 0..6u32 {
        let img_path = dir.path().join(format!("scan_page_{}.jpg", i));
        create_detailed_scan_jpeg(&img_path, 1600, 2200, i + 1);
        recipes.push(PageEditRecipe {
            source_path: img_path.to_string_lossy().to_string(),
            crop_quad: None,
            rotation_quarters: 0,
            fine_angle_deg: 0.0,
            filter: DocumentFilter::MagicColor,
            brightness: 0.0,
            contrast: 1.0,
            signatures: vec![],
        });
        ocr_pages.push(OcrPageInput {
            source_width: 1600,
            source_height: 2200,
            lines: vec![
                OcrLineInput {
                    text: format!("KONTRAK SEWA HALAMAN {}", i + 1),
                    left: 120.0,
                    top: 100.0,
                    width: 820.0,
                    height: 48.0,
                },
                OcrLineInput {
                    text: "Dokumen resmi diproses offline di perangkat (Pasal 1)".to_string(),
                    left: 120.0,
                    top: 190.0,
                    width: 1100.0,
                    height: 36.0,
                },
            ],
        });
    }

    let target_mb = 0.8f32;
    let est = estimate_pdf_size(recipes.clone(), target_mb, true).expect("estimate size");
    assert_eq!(est.page_count, 6);
    assert!((70..=300).contains(&est.effective_dpi));
    assert!(est.estimated_bytes > 0);

    let out_pdf = dir.path().join("kontrak_searchable.pdf");
    let res = build_pdf(
        recipes,
        Some(ocr_pages),
        PdfExportOptions {
            title: "Kontrak Sewa Apartemen".to_string(),
            target_size_mb: target_mb,
            show_page_numbers: true,
            watermark_text: Some("SALINAN".to_string()),
            make_searchable: true,
        },
        out_pdf.to_string_lossy().to_string(),
    )
    .expect("build single-pass pdf");

    assert_eq!(res.page_count, 6);
    let max_allowed_bytes = ((target_mb as f64) * 1024.0 * 1024.0 * 1.03) as u64;
    assert!(
        res.final_bytes <= max_allowed_bytes,
        "Expected final PDF ({} bytes) <= target*1.03 ({} bytes)",
        res.final_bytes,
        max_allowed_bytes
    );

    // Load generated PDF with lopdf and verify page count + invisible 3 Tr OCR stream + watermark + page numbers
    let loaded = Document::load(&out_pdf).expect("load built pdf via lopdf");
    let pages = loaded.get_pages();
    assert_eq!(pages.len(), 6);

    let first_page_id = *pages.get(&1).expect("page 1 id");
    let content_bytes = loaded.get_page_content(first_page_id);
    let content_str = String::from_utf8_lossy(&content_bytes);

    assert!(
        content_str.contains("3 Tr"),
        "Expected invisible rendering mode '3 Tr' in content stream, got:\n{}",
        content_str
    );
    assert!(
        content_str.contains("KONTRAK SEWA HALAMAN 1"),
        "Expected searchable OCR string in page 1 stream"
    );
    assert!(
        content_str.contains("SALINAN"),
        "Expected diagonal watermark in page 1 stream"
    );
    assert!(
        content_str.contains("1 / 6"),
        "Expected page number label '1 / 6' in page 1 stream"
    );
}

#[test]
fn lossless_merge_and_reorder_preserve_pages_and_content() {
    let dir = tempfile::tempdir().expect("tempdir");

    let make_doc = |name: &str, labels: &[&str]| -> String {
        let mut recipes = Vec::new();
        let mut ocr = Vec::new();
        for (idx, &lbl) in labels.iter().enumerate() {
            let p = dir.path().join(format!("{}_p{}.jpg", name, idx));
            create_detailed_scan_jpeg(&p, 600, 800, (idx as u32) + 10);
            recipes.push(PageEditRecipe {
                source_path: p.to_string_lossy().to_string(),
                crop_quad: None,
                rotation_quarters: 0,
                fine_angle_deg: 0.0,
                filter: DocumentFilter::BwPro,
                brightness: 0.0,
                contrast: 1.0,
                signatures: vec![],
            });
            ocr.push(OcrPageInput {
                source_width: 600,
                source_height: 800,
                lines: vec![OcrLineInput {
                    text: lbl.to_string(),
                    left: 50.0,
                    top: 50.0,
                    width: 400.0,
                    height: 30.0,
                }],
            });
        }
        let out = dir.path().join(format!("{}.pdf", name));
        let out_str = out.to_string_lossy().to_string();
        build_pdf(
            recipes,
            Some(ocr),
            PdfExportOptions {
                title: name.to_string(),
                target_size_mb: 2.0,
                show_page_numbers: false,
                watermark_text: None,
                make_searchable: true,
            },
            out_str.clone(),
        )
        .expect("build sub pdf");
        out_str
    };

    let pdf_a = make_doc("doc_a", &["ALPHA_ONE", "ALPHA_TWO"]);
    let pdf_b = make_doc("doc_b", &["BETA_ONE", "BETA_TWO"]);

    let merged_path = dir.path().join("merged.pdf").to_string_lossy().to_string();
    let merged_res = merge_pdfs(vec![pdf_a, pdf_b], merged_path.clone()).expect("merge pdfs");
    assert_eq!(merged_res.page_count, 4);

    let merged_doc = Document::load(&merged_path).expect("load merged");
    assert_eq!(merged_doc.get_pages().len(), 4);

    // Reorder + delete pages: keep [3, 0, 2] -> BETA_TWO, ALPHA_ONE, BETA_ONE (3 pages, dropping ALPHA_TWO)
    let reordered_path = dir
        .path()
        .join("reordered.pdf")
        .to_string_lossy()
        .to_string();
    let reorder_res =
        reorder_pdf_pages(merged_path, vec![3, 0, 2], reordered_path.clone()).expect("reorder pdf");
    assert_eq!(reorder_res.page_count, 3);
    assert!(
        reorder_res.final_bytes < merged_res.final_bytes,
        "Pruning deleted page should reduce PDF byte size ({} < {})",
        reorder_res.final_bytes,
        merged_res.final_bytes
    );

    let reordered_doc = Document::load(&reordered_path).expect("load reordered");
    let r_pages = reordered_doc.get_pages();
    assert_eq!(r_pages.len(), 3);

    let p1_text =
        String::from_utf8_lossy(&reordered_doc.get_page_content(*r_pages.get(&1).unwrap()))
            .into_owned();
    let p2_text =
        String::from_utf8_lossy(&reordered_doc.get_page_content(*r_pages.get(&2).unwrap()))
            .into_owned();
    let p3_text =
        String::from_utf8_lossy(&reordered_doc.get_page_content(*r_pages.get(&3).unwrap()))
            .into_owned();

    assert!(p1_text.contains("BETA_TWO"), "Page 1 should be BETA_TWO");
    assert!(p2_text.contains("ALPHA_ONE"), "Page 2 should be ALPHA_ONE");
    assert!(p3_text.contains("BETA_ONE"), "Page 3 should be BETA_ONE");
}

/// Left edge and baseline of the watermark on the first page.
fn watermark_position(text: &str) -> (f32, f32) {
    let dir = tempfile::tempdir().expect("tempdir");
    let photo = dir.path().join("page.jpg");
    create_detailed_scan_jpeg(&photo, 300, 400, 1);
    let out = dir.path().join("out.pdf").to_string_lossy().to_string();
    build_pdf(
        vec![PageEditRecipe {
            source_path: photo.to_string_lossy().to_string(),
            crop_quad: None,
            rotation_quarters: 0,
            fine_angle_deg: 0.0,
            filter: DocumentFilter::Original,
            brightness: 0.0,
            contrast: 1.0,
            signatures: vec![],
        }],
        None,
        PdfExportOptions {
            title: "x".to_string(),
            target_size_mb: 1.0,
            show_page_numbers: false,
            watermark_text: Some(text.to_string()),
            make_searchable: false,
        },
        out.clone(),
    )
    .expect("build pdf");
    let document = Document::load(&out).expect("load");
    let content = document.get_page_content(document.get_pages()[&1]);
    let content = String::from_utf8_lossy(&content).into_owned();
    let line = content.lines().find(|l| l.ends_with(" Tm")).expect("Tm");
    let numbers: Vec<f32> = line
        .split_whitespace()
        .filter_map(|n| n.parse().ok())
        .collect();
    (numbers[4], numbers[5])
}

#[test]
fn escaped_letters_do_not_move_the_watermark() {
    assert_eq!(watermark_position("RAHASIA"), watermark_position("(RÉSUMÉ"));
}
