use crate::camera::sharpness::is_blurry;
pub use crate::error::DocError;
use crate::imaging::codec::{
    encode_jpeg_bytes, has_stored_view, load_view, store_view, write_jpeg_to_path, VIEW_SIDE,
};
use crate::imaging::geometry::downscale_to_max_dim;
use crate::pipeline::executor::{execute_geometry_stage, execute_recipe, FULL_PHOTOS_AT_ONCE};
pub use crate::pipeline::recipe::{
    DocumentFilter, PageEditRecipe, Point2D, SignaturePlacement, ThumbnailJob,
};
use image::{imageops, ImageBuffer, Rgb, RgbImage};
use rayon::prelude::*;

#[derive(Clone, Debug)]
pub struct FilterPreviewThumb {
    pub filter: DocumentFilter,
    pub jpeg_bytes: Vec<u8>,
}

/// Fast header-only image dimensions (EXIF-orientation adjusted).
pub fn get_image_dimensions(path: String) -> Result<(u32, u32), DocError> {
    crate::imaging::codec::get_image_dimensions_impl(&path)
}

/// Detects outer document paper corners [TL, TR, BR, BL] normalized 0.0..=1.0.
pub fn detect_document_quad(source_path: String) -> Result<Vec<Point2D>, DocError> {
    crate::imaging::geometry::detect_document_quad_impl(&source_path)
}

/// Renders a non-destructive preview JPEG bounded by max_dimension.
pub fn render_page_preview(
    recipe: PageEditRecipe,
    max_dimension: u32,
    jpeg_quality: u8,
) -> Result<Vec<u8>, DocError> {
    let bound = if max_dimension == 0 {
        Some(1280)
    } else {
        Some(max_dimension)
    };
    let img = execute_recipe(&recipe, bound)?;
    encode_jpeg_bytes(&img, jpeg_quality)
}

/// Decodes + crops + rotates once, then evaluates all 5 DocumentFilters in parallel via rayon.
pub fn render_filter_thumbnails(
    recipe: PageEditRecipe,
    thumb_width: u32,
) -> Result<Vec<FilterPreviewThumb>, DocError> {
    let bound = thumb_width.clamp(64, 512);
    let geo_img = execute_geometry_stage(&recipe, Some(bound))?;

    let all_filters = [
        DocumentFilter::Original,
        DocumentFilter::BwPro,
        DocumentFilter::MagicColor,
        DocumentFilter::ShadowRemoval,
        DocumentFilter::Grayscale,
    ];

    all_filters
        .par_iter()
        .map(|&flt| {
            let mut filtered = crate::imaging::filters::apply_document_filter(geo_img.clone(), flt);
            crate::imaging::filters::apply_brightness_contrast(
                &mut filtered,
                recipe.brightness,
                recipe.contrast,
            );
            let jpeg_bytes = encode_jpeg_bytes(&filtered, 80)?;
            Ok(FilterPreviewThumb {
                filter: flt,
                jpeg_bytes,
            })
        })
        .collect()
}

/// Renders full-resolution (or optionally max_dimension-capped) processed JPEG to disk.
pub fn export_page_image(
    recipe: PageEditRecipe,
    output_path: String,
    quality: u8,
    max_dimension: Option<u32>,
) -> Result<String, DocError> {
    let img = execute_recipe(&recipe, max_dimension)?;
    write_jpeg_to_path(&img, &output_path, quality)?;
    Ok(output_path)
}

/// Batch parallel thumbnail generation to cache_dir.
pub fn generate_thumbnails(jobs: Vec<ThumbnailJob>) -> Result<Vec<String>, DocError> {
    let run = |job: &ThumbnailJob| -> Result<(), DocError> {
        let max_dim = job.max_size.max(64);
        let img = match &job.recipe {
            Some(recipe) => execute_recipe(recipe, Some(max_dim))?,
            None => downscale_to_max_dim(&*load_view(&job.source_path)?, max_dim),
        };
        write_jpeg_to_path(&img, &job.output_path, 82)
    };
    let source = |job: &ThumbnailJob| match &job.recipe {
        Some(recipe) => recipe.source_path.clone(),
        None => job.source_path.clone(),
    };
    let (light, heavy): (Vec<_>, Vec<_>) =
        jobs.iter().partition(|job| has_stored_view(&source(job)));
    light.par_iter().try_for_each(|job| run(job))?;
    for batch in heavy.chunks(FULL_PHOTOS_AT_ONCE) {
        batch.par_iter().try_for_each(|job| run(job))?;
    }
    Ok(jobs.into_iter().map(|job| job.output_path).collect())
}

/// Stores the small working copy of photos that have none yet, such as gallery photos and
/// documents saved by an older version. One at a time, because it runs beside the open page.
///
/// Returns the paths of those that are clearly blurred, since the photo is open anyway.
pub fn store_missing_views(paths: Vec<String>) -> Vec<String> {
    let mut blurred = Vec::new();
    for path in paths {
        if has_stored_view(&path) {
            continue;
        }
        let too_small =
            get_image_dimensions(path.clone()).map_or(true, |(w, h)| w.max(h) <= VIEW_SIDE);
        if too_small {
            continue;
        }
        if let Ok(view) = load_view(&path) {
            if is_blurry(&image::imageops::grayscale(&*view), None) {
                blurred.push(path.clone());
            }
            // The document may have been deleted meanwhile; storing would bring its folder back.
            if std::path::Path::new(&path).exists() {
                let _ = store_view(&path, &view);
            }
        }
    }
    blurred
}

/// Composes 1 or 2 cropped/enhanced ID card sides onto a single crisp white A4 page (1654 x 2339 px at 200 DPI).
pub fn compose_id_card_a4(
    front_recipe: PageEditRecipe,
    back_recipe: Option<PageEditRecipe>,
    output_path: String,
) -> Result<String, DocError> {
    const A4_W: u32 = 1654;
    const A4_H: u32 = 2339;
    const BOX_W: u32 = 960;
    const BOX_H: u32 = 606;
    const FRONT_TOP: u32 = 340;
    const BACK_TOP: u32 = 1220;

    let mut canvas: RgbImage = ImageBuffer::from_pixel(A4_W, A4_H, Rgb([255u8, 255u8, 255u8]));

    let place_card =
        |canvas: &mut RgbImage, recipe: &PageEditRecipe, top_y: u32| -> Result<(), DocError> {
            let rendered = execute_recipe(recipe, Some(1100))?;
            let sw = rendered.width().max(1);
            let sh = rendered.height().max(1);

            let scale_w = BOX_W as f64 / sw as f64;
            let scale_h = BOX_H as f64 / sh as f64;
            let scale = scale_w.min(scale_h);

            let dw = ((sw as f64 * scale).round() as u32).clamp(1, BOX_W);
            let dh = ((sh as f64 * scale).round() as u32).clamp(1, BOX_H);

            let fitted = if dw == sw && dh == sh {
                rendered
            } else {
                imageops::resize(&rendered, dw, dh, imageops::FilterType::Triangle)
            };

            let left_x = (A4_W - dw) / 2;
            let box_top = top_y + (BOX_H - dh) / 2;

            // Draw 2px hairline border Rgb([214, 207, 196]) around card frame
            let border_color = Rgb([214u8, 207u8, 196u8]);
            let b_left = left_x.saturating_sub(2);
            let b_top = box_top.saturating_sub(2);
            let b_right = (left_x + dw + 2).min(A4_W);
            let b_bottom = (box_top + dh + 2).min(A4_H);
            for y in b_top..b_bottom {
                for x in b_left..b_right {
                    if x < left_x || x >= left_x + dw || y < box_top || y >= box_top + dh {
                        canvas.put_pixel(x, y, border_color);
                    }
                }
            }

            imageops::replace(canvas, &fitted, left_x as i64, box_top as i64);
            Ok(())
        };

    place_card(&mut canvas, &front_recipe, FRONT_TOP)?;
    if let Some(ref back) = back_recipe {
        place_card(&mut canvas, back, BACK_TOP)?;
    }

    write_jpeg_to_path(&canvas, &output_path, 92)?;
    Ok(output_path)
}
