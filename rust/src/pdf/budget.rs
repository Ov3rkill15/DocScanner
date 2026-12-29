use crate::api::pdf_api::PdfSizeEstimate;
use crate::error::DocError;
use crate::imaging::codec::{encode_jpeg, get_image_dimensions_impl, is_gray};
use crate::imaging::geometry::downscale_to_max_dim;
use crate::pipeline::executor::{execute_recipe, FULL_PHOTOS_AT_ONCE};
use crate::pipeline::recipe::{DocumentFilter, PageEditRecipe};
use rayon::prelude::*;

pub struct PreparedPdfPage {
    pub jpeg_bytes: Vec<u8>,
    pub width: u32,
    pub height: u32,
    /// Stored as a grayscale JPEG.
    pub gray: bool,
}

/// Maps target PDF size in MB (0.5..=8.0) to effective DPI rounded to nearest 10 (70..=300).
pub fn effective_dpi_for_target_mb(target_mb: f32) -> u32 {
    let clamped = target_mb.clamp(0.5, 8.0);
    let raw = 72.0 + ((clamped - 0.5) / 7.5) * 228.0;
    (((raw / 10.0).round() as u32) * 10).clamp(70, 300)
}

/// Maps effective DPI onto maximum A4 long-edge pixel resolution (11.6929 in * dpi).
pub fn max_pixel_dim_for_dpi(dpi: u32) -> u32 {
    ((11.6929 * dpi as f32).round() as u32).clamp(800, 3600)
}

/// Maps target MB to initial JPEG quality matching ExportScreen presets (Ringan / Seimbang / HD).
pub fn initial_quality_for_target_mb(target_mb: f32) -> u8 {
    if target_mb <= 1.0 {
        60
    } else if target_mb <= 3.5 {
        78
    } else {
        90
    }
}

/// Computes per-page JPEG byte budget after reserving 8% (min 32 KB, max 64 KB cap floor) for PDF/OCR overhead.
pub fn per_page_byte_budget(target_mb: f32, page_count: usize) -> usize {
    let target_bytes = (target_mb.clamp(0.25, 32.0) as f64) * 1024.0 * 1024.0;
    let usable = (target_bytes * 0.92).max((target_bytes - 65536.0).max(16384.0));
    (usable / (page_count.max(1) as f64)).floor().max(8192.0) as usize
}

/// Fast header-based PDF output size & DPI estimator for live ExportScreen slider updates.
pub fn estimate_pdf_size_impl(
    recipes: &[PageEditRecipe],
    target_size_mb: f32,
    make_searchable: bool,
) -> Result<PdfSizeEstimate, DocError> {
    let clamped_mb = target_size_mb.clamp(0.5, 8.0);
    let dpi = effective_dpi_for_target_mb(clamped_mb);
    let max_dim = max_pixel_dim_for_dpi(dpi);
    let page_count = recipes.len() as u32;
    if page_count == 0 {
        return Ok(PdfSizeEstimate {
            estimated_bytes: 0,
            effective_dpi: dpi,
            page_count: 0,
        });
    }

    let q_init = initial_quality_for_target_mb(clamped_mb) as f64;
    let page_budget = per_page_byte_budget(clamped_mb, recipes.len()) as u64;
    // Approximate bits-per-pixel curve for scanned document JPEGs at q_init
    let base_bpp = 0.22 + 1.35 * ((q_init - 30.0).max(5.0) / 70.0).powf(1.55);

    let mut total_img_bytes = 0u64;
    for rec in recipes {
        let (src_w, src_h) = get_image_dimensions_impl(&rec.source_path).unwrap_or((1650, 2334));
        let (crop_w, crop_h) = if let Some(ref q) = rec.crop_quad {
            let w_frac = ((q[1].x - q[0].x).abs().max((q[2].x - q[3].x).abs())).clamp(0.15, 1.0);
            let h_frac = ((q[3].y - q[0].y).abs().max((q[2].y - q[1].y).abs())).clamp(0.15, 1.0);
            (
                (src_w as f32 * w_frac) as u32,
                (src_h as f32 * h_frac) as u32,
            )
        } else {
            (src_w, src_h)
        };

        let longest = crop_w.max(crop_h).max(1);
        let scale = if longest > max_dim {
            max_dim as f64 / longest as f64
        } else {
            1.0
        };
        let eff_pixels = (crop_w as f64 * scale) * (crop_h as f64 * scale);

        let filter_factor = match rec.filter {
            DocumentFilter::BwPro => 0.44,
            DocumentFilter::Grayscale => 0.72,
            DocumentFilter::ShadowRemoval => 0.84,
            DocumentFilter::MagicColor => 0.90,
            DocumentFilter::Original => 1.00,
        };

        let raw_est = ((eff_pixels * base_bpp * filter_factor) / 8.0) as u64;
        // Binary search caps each page at page_budget
        total_img_bytes += raw_est.min(page_budget).max(8192);
    }

    let pdf_structure_bytes = 2048u64 + (page_count as u64) * 950;
    let ocr_bytes = if make_searchable {
        (page_count as u64) * 2800
    } else {
        0
    };
    let target_cap = (clamped_mb as f64 * 1024.0 * 1024.0) as u64;
    let estimated_bytes = (total_img_bytes + pdf_structure_bytes + ocr_bytes).min(target_cap);

    Ok(PdfSizeEstimate {
        estimated_bytes,
        effective_dpi: dpi,
        page_count,
    })
}

/// Renders and compresses all pages in parallel in a single pass, using up to 4 steps of
/// in-RAM JPEG quality binary search per page to stay within target_size_mb.
pub fn prepare_pages_for_pdf(
    recipes: &[PageEditRecipe],
    target_size_mb: f32,
) -> Result<Vec<PreparedPdfPage>, DocError> {
    let dpi = effective_dpi_for_target_mb(target_size_mb);
    let max_dim = max_pixel_dim_for_dpi(dpi);
    let q_init = initial_quality_for_target_mb(target_size_mb);
    let budget = per_page_byte_budget(target_size_mb, recipes.len());

    let mut pages = Vec::with_capacity(recipes.len());
    for batch in recipes.chunks(FULL_PHOTOS_AT_ONCE) {
        let done: Result<Vec<_>, DocError> = batch
            .par_iter()
            .map(|recipe| encode_single_page_within_budget(recipe, max_dim, q_init, budget))
            .collect();
        pages.extend(done?);
    }
    Ok(pages)
}

fn encode_single_page_within_budget(
    recipe: &PageEditRecipe,
    max_dim: u32,
    q_init: u8,
    budget_bytes: usize,
) -> Result<PreparedPdfPage, DocError> {
    let img = execute_recipe(recipe, Some(max_dim))?;
    let gray = is_gray(&img);
    let initial_bytes = encode_jpeg(&img, q_init, gray)?;
    if initial_bytes.len() <= budget_bytes {
        return Ok(PreparedPdfPage {
            width: img.width(),
            height: img.height(),
            gray,
            jpeg_bytes: initial_bytes,
        });
    }

    // Up to 4 steps of binary search on quality in 38..q_init in memory (zero disk I/O)
    let mut low: u8 = 38;
    let mut high: u8 = q_init.saturating_sub(1).max(38);
    let mut best_fit: Option<Vec<u8>> = None;
    let mut smallest_seen = initial_bytes;

    for _ in 0..4 {
        if low > high {
            break;
        }
        let mid = low + (high - low) / 2;
        let candidate = encode_jpeg(&img, mid, gray)?;
        if candidate.len() < smallest_seen.len() {
            smallest_seen = candidate.clone();
        }
        if candidate.len() <= budget_bytes {
            best_fit = Some(candidate);
            if mid == high {
                break;
            }
            low = mid.saturating_add(1);
        } else {
            if mid <= 38 {
                break;
            }
            high = mid.saturating_sub(1);
        }
    }

    if let Some(fit_bytes) = best_fit {
        return Ok(PreparedPdfPage {
            width: img.width(),
            height: img.height(),
            gray,
            jpeg_bytes: fit_bytes,
        });
    }

    // Guarantee q=38 check before falling back to single in-RAM resolution downscale
    let q38_bytes = if smallest_seen.len() <= budget_bytes {
        smallest_seen
    } else {
        let b38 = encode_jpeg(&img, 38, gray)?;
        if b38.len() <= budget_bytes {
            return Ok(PreparedPdfPage {
                width: img.width(),
                height: img.height(),
                gray,
                jpeg_bytes: b38,
            });
        }
        b38
    };

    let ratio = (budget_bytes as f64 / q38_bytes.len().max(1) as f64)
        .sqrt()
        .mul_add(0.92, 0.0)
        .clamp(0.25, 0.92);
    let scaled_max = ((img.width().max(img.height()) as f64 * ratio).round() as u32).max(320);
    let downscaled = downscale_to_max_dim(&img, scaled_max);
    let mut final_bytes = encode_jpeg(&downscaled, 55, gray)?;
    if final_bytes.len() > budget_bytes {
        final_bytes = encode_jpeg(&downscaled, 38, gray)?;
    }

    Ok(PreparedPdfPage {
        width: downscaled.width(),
        height: downscaled.height(),
        gray,
        jpeg_bytes: final_bytes,
    })
}
