use docscanner_core::api::imaging_api::store_missing_views;
use docscanner_core::api::imaging_api::{
    compose_id_card_a4, detect_document_quad, export_page_image, generate_thumbnails,
    render_filter_thumbnails, render_page_preview, DocumentFilter, PageEditRecipe, Point2D,
    SignaturePlacement, ThumbnailJob,
};
use image::{ImageBuffer, Rgb, Rgba};
use std::fs;
use std::path::Path;
use std::time::Instant;

fn create_synthetic_document_jpeg(path: &Path, width: u32, height: u32) {
    // Dark desk border + shaded cream/white paper interior + dark ink horizontal lines
    let img = ImageBuffer::from_fn(width, height, |x, y| {
        let nx = x as f32 / width as f32;
        let ny = y as f32 / height as f32;
        if !(0.10..=0.90).contains(&nx) || !(0.08..=0.92).contains(&ny) {
            // Desk surface
            Rgb([42u8, 38u8, 34u8])
        } else {
            // Simulated diagonal shadow across paper (140..240)
            let shade = (150.0 + 85.0 * ((nx + ny) * 0.5)).clamp(120.0, 242.0) as u8;
            // Simulated dark ink text bars
            let in_text_col = (0.18..=0.82).contains(&nx);
            let line_band = ((y / 18) % 4 == 0) && ((y % 18) < 5);
            if in_text_col && line_band && (0.15..=0.82).contains(&ny) {
                Rgb([24u8, 22u8, 20u8])
            } else {
                Rgb([shade, shade.saturating_sub(3), shade.saturating_sub(8)])
            }
        }
    });
    img.save(path).expect("save synthetic document jpeg");
}

fn create_synthetic_signature_png(path: &Path) {
    let sig = ImageBuffer::from_fn(180, 80, |x, y| {
        let dy = (y as i32 - 40).abs();
        if (20..160).contains(&x) && dy <= 3 {
            Rgba([20u8, 20u8, 20u8, 255u8])
        } else {
            Rgba([0u8, 0u8, 0u8, 0u8])
        }
    });
    sig.save(path).expect("save synthetic signature png");
}

#[test]
fn crop_rotate_and_bwpro_compose_non_destructively_in_one_pass() {
    let dir = tempfile::tempdir().expect("tempdir");
    let src_path = dir.path().join("orig_doc.jpg");
    create_synthetic_document_jpeg(&src_path, 800, 1000);
    let orig_bytes_before = fs::read(&src_path).expect("read original");

    let quad = [
        Point2D { x: 0.10, y: 0.08 },
        Point2D { x: 0.90, y: 0.08 },
        Point2D { x: 0.90, y: 0.92 },
        Point2D { x: 0.10, y: 0.92 },
    ];

    // Recipe 1: Crop (640x840 portrait) + Rotate 90 deg CW -> landscape (~840x640) + BwPro
    let recipe_rot_bw = PageEditRecipe {
        source_path: src_path.to_string_lossy().to_string(),
        crop_quad: Some(quad.clone()),
        rotation_quarters: 1,
        fine_angle_deg: 0.0,
        filter: DocumentFilter::BwPro,
        brightness: 0.0,
        contrast: 1.0,
        signatures: vec![],
    };

    let preview_bytes = render_page_preview(recipe_rot_bw.clone(), 640, 85).expect("preview");
    let decoded = image::load_from_memory(&preview_bytes)
        .expect("decode preview")
        .to_rgb8();

    // Rotation quarter = 1 turns tall portrait crop into landscape (width > height)!
    assert!(
        decoded.width() > decoded.height(),
        "Expected landscape after 90 deg rotation, got {}x{}",
        decoded.width(),
        decoded.height()
    );

    // Changing filter afterward preserves rotation, and changing rotation preserves BwPro!
    let mut recipe_magic = recipe_rot_bw.clone();
    recipe_magic.filter = DocumentFilter::MagicColor;
    let magic_bytes = render_page_preview(recipe_magic, 640, 85).expect("magic preview");
    let magic_img = image::load_from_memory(&magic_bytes).unwrap().to_rgb8();
    assert_eq!(
        (magic_img.width(), magic_img.height()),
        (decoded.width(), decoded.height()),
        "Filter switch must preserve 90-degree rotation"
    );

    // Original source image on disk must remain 100% untouched byte-for-byte
    let orig_bytes_after = fs::read(&src_path).expect("read original after");
    assert_eq!(orig_bytes_before, orig_bytes_after);
}

#[test]
fn render_filter_thumbnails_returns_all_five_filters_and_detects_quad() {
    let dir = tempfile::tempdir().expect("tempdir");
    let src_path = dir.path().join("desk_doc.jpg");
    create_synthetic_document_jpeg(&src_path, 640, 800);

    let detected = detect_document_quad(src_path.to_string_lossy().to_string()).expect("quad");
    assert_eq!(detected.len(), 4);
    assert!(detected[0].x < 0.25 && detected[0].y < 0.25);
    assert!(detected[2].x > 0.75 && detected[2].y > 0.75);

    let recipe = PageEditRecipe {
        source_path: src_path.to_string_lossy().to_string(),
        crop_quad: None,
        rotation_quarters: 0,
        fine_angle_deg: 0.0,
        filter: DocumentFilter::Original,
        brightness: 0.05,
        contrast: 1.05,
        signatures: vec![],
    };

    let thumbs = render_filter_thumbnails(recipe, 160).expect("filter thumbs");
    assert_eq!(thumbs.len(), 5);
    for t in &thumbs {
        assert!(!t.jpeg_bytes.is_empty());
    }
}

#[test]
fn signature_composite_and_batch_thumbnails_succeed() {
    let dir = tempfile::tempdir().expect("tempdir");
    let src_path = dir.path().join("page1.jpg");
    let sig_path = dir.path().join("sig.png");
    let out_export = dir.path().join("exported.jpg");
    let out_thumb = dir.path().join("thumb1.jpg");

    create_synthetic_document_jpeg(&src_path, 600, 800);
    create_synthetic_signature_png(&sig_path);

    let recipe = PageEditRecipe {
        source_path: src_path.to_string_lossy().to_string(),
        crop_quad: None,
        rotation_quarters: 0,
        fine_angle_deg: 1.5,
        filter: DocumentFilter::ShadowRemoval,
        brightness: 0.0,
        contrast: 1.0,
        signatures: vec![SignaturePlacement {
            id: "sig-1".to_string(),
            signature_png_path: sig_path.to_string_lossy().to_string(),
            center_x: 0.72,
            center_y: 0.84,
            width_ratio: 0.28,
            rotation_deg: -6.0,
            tint_argb: Some(0xFF24407A),
            opacity: 0.95,
        }],
    };

    let exported = export_page_image(
        recipe.clone(),
        out_export.to_string_lossy().to_string(),
        88,
        Some(800),
    )
    .expect("export signed image");
    assert!(Path::new(&exported).exists());

    let thumbs = generate_thumbnails(vec![ThumbnailJob {
        source_path: src_path.to_string_lossy().to_string(),
        recipe: Some(recipe),
        output_path: out_thumb.to_string_lossy().to_string(),
        max_size: 200,
    }])
    .expect("batch thumbnails");
    assert_eq!(thumbs.len(), 1);
    assert!(out_thumb.exists());
}

#[test]
fn high_res_12mp_preview_renders_fast() {
    let dir = tempfile::tempdir().expect("tempdir");
    let src_path = dir.path().join("photo_12mp.jpg");
    // 3000 x 4000 = 12 MP synthetic document JPEG
    create_synthetic_document_jpeg(&src_path, 3000, 4000);

    let recipe = PageEditRecipe {
        source_path: src_path.to_string_lossy().to_string(),
        crop_quad: None,
        rotation_quarters: 1,
        fine_angle_deg: 0.0,
        filter: DocumentFilter::BwPro,
        brightness: 0.0,
        contrast: 1.0,
        signatures: vec![],
    };

    // Measure BOTH cold first-decode 12MP preview and warm interactive preview
    let t_cold = Instant::now();
    let cold_preview = render_page_preview(recipe.clone(), 1280, 82).expect("cold preview");
    let cold_ms = t_cold.elapsed().as_millis();

    let t_warm = Instant::now();
    let warm_preview = render_page_preview(recipe, 1280, 82).expect("warm preview");
    let warm_ms = t_warm.elapsed().as_millis();

    assert!(!cold_preview.is_empty() && !warm_preview.is_empty());
    println!(
        "12MP -> 1280px BwPro+Rotate preview: cold = {} ms, warm = {} ms",
        cold_ms, warm_ms
    );
    #[cfg(not(debug_assertions))]
    {
        assert!(
            cold_ms < 100,
            "Expected cold release preview < 100ms, got {} ms",
            cold_ms
        );
        assert!(
            warm_ms < 50,
            "Expected warm release preview < 50ms, got {} ms",
            warm_ms
        );
    }
}

#[test]
fn compose_id_card_a4_produces_200dpi_a4_with_front_and_back() {
    let dir = tempfile::tempdir().expect("tempdir");
    let front_path = dir.path().join("ktp_front.jpg");
    let back_path = dir.path().join("ktp_back.jpg");
    let out_a4 = dir.path().join("ktp_a4.jpg");

    create_synthetic_document_jpeg(&front_path, 856, 540);
    create_synthetic_document_jpeg(&back_path, 856, 540);

    let front = PageEditRecipe {
        source_path: front_path.to_string_lossy().to_string(),
        crop_quad: None,
        rotation_quarters: 0,
        fine_angle_deg: 0.0,
        filter: DocumentFilter::Original,
        brightness: 0.0,
        contrast: 1.0,
        signatures: vec![],
    };
    let back = PageEditRecipe {
        source_path: back_path.to_string_lossy().to_string(),
        crop_quad: None,
        rotation_quarters: 0,
        fine_angle_deg: 0.0,
        filter: DocumentFilter::MagicColor,
        brightness: 0.0,
        contrast: 1.0,
        signatures: vec![],
    };

    let result = compose_id_card_a4(front, Some(back), out_a4.to_string_lossy().to_string())
        .expect("compose a4 id card");

    assert!(Path::new(&result).exists());
    let dims = image::image_dimensions(&result).expect("read a4 dimensions");
    assert_eq!(dims, (1654, 2339));
}

#[test]
fn missing_views_are_stored_for_large_photos_only() {
    let dir = tempfile::tempdir().unwrap();
    let path = |name: &str| dir.path().join(name).to_string_lossy().to_string();
    let photo = |w, h| image::RgbImage::from_pixel(w, h, image::Rgb([200; 3]));
    photo(3000, 2200).save(path("large.jpg")).unwrap();
    photo(1200, 900).save(path("small.jpg")).unwrap();
    docscanner_core::api::imaging_api::store_missing_views(vec![
        path("large.jpg"),
        path("small.jpg"),
        path("gone.jpg"),
    ]);
    assert_eq!(
        image::image_dimensions(path("large.jpg.view.jpg"))
            .unwrap()
            .0,
        2048
    );
    assert!(!dir.path().join("small.jpg.view.jpg").exists());
}

#[test]
fn storing_views_reports_only_the_blurred_photo() {
    let dir = std::env::temp_dir().join(format!("docscanner_blur_{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let sharp = image::RgbImage::from_fn(2400, 3000, |x, y| {
        let is_print = y % 60 < 24 && (x / 7 + y / 60 * 3) % 3 != 0;
        image::Rgb([if is_print { 40 } else { 225 }; 3])
    });
    let save = |name: &str, photo: &image::RgbImage| {
        let path = dir.join(name);
        photo.save(&path).unwrap();
        path.to_string_lossy().into_owned()
    };
    let paths = vec![
        save("sharp.jpg", &sharp),
        save("blurred.jpg", &image::imageops::blur(&sharp, 9.0)),
    ];
    assert_eq!(store_missing_views(paths.clone()), paths[1..]);
    // Photos that already have their small copy are not opened again.
    assert!(store_missing_views(paths).is_empty());
    std::fs::remove_dir_all(dir).unwrap();
}
