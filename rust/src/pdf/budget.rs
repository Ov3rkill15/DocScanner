use crate::api::pdf_api::PdfSizeEstimate;
use crate::error::DocError;
use crate::imaging::codec::{
    encode_jpeg, encode_jpeg_small, get_image_dimensions_impl, has_stored_view, is_gray,
    load_view_once, VIEW_SIDE,
};
use crate::imaging::geometry::{cropped_size, downscale_to_max_dim};
use crate::pipeline::executor::{execute_recipe_once, FULL_PHOTOS_AT_ONCE};
use crate::pipeline::recipe::{DocumentFilter, PageEditRecipe};
use image::RgbImage;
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

/// The largest allowed size of the whole file.
fn target_bytes(target_mb: f32) -> usize {
    (f64::from(target_mb.clamp(0.25, 32.0)) * 1024.0 * 1024.0) as usize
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
    // Approximate bits-per-pixel curve for scanned document JPEGs at q_init
    let base_bpp = 0.22 + 1.35 * ((q_init - 30.0).max(5.0) / 70.0).powf(1.55);

    let mut total_img_bytes = 0u64;
    let mut smallest_bytes = 0u64;
    let smallest_side = f64::from(READABLE_SIDE.min(max_dim));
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
        total_img_bytes += raw_est.max(8192);
        // Pages stay readable, even when the file gets larger than asked for.
        let shrink = (smallest_side / (longest as f64 * scale)).min(1.0);
        smallest_bytes += ((eff_pixels * shrink * shrink * 0.6) / 8.0) as u64;
    }

    let pdf_structure_bytes = 2048u64 + (page_count as u64) * 950;
    let ocr_bytes = if make_searchable {
        (page_count as u64) * 2800
    } else {
        0
    };
    let target_cap = (clamped_mb as f64 * 1024.0 * 1024.0) as u64;
    let estimated_bytes = (total_img_bytes + pdf_structure_bytes + ocr_bytes)
        .min(target_cap.max(smallest_bytes + pdf_structure_bytes + ocr_bytes));

    Ok(PdfSizeEstimate {
        estimated_bytes,
        effective_dpi: dpi,
        page_count,
    })
}

/// Long side of a page in pixels below which small print gets hard to read: 100 DPI on A4. A page
/// is never made smaller than this to save space, so a PDF can only be larger than its limit when
/// all its pages are this small and stored at `LOWEST_QUALITY`.
const READABLE_SIDE: u32 = 1170;
const LOWEST_QUALITY: u8 = 18;
/// Down to this JPEG quality a page keeps its full size. Below it, the page gets smaller too.
const FULL_SIZE_QUALITY: u8 = 55;
/// The quality at which a page has reached its smallest size.
const SMALL_SIZE_QUALITY: u8 = 32;

/// Long side of the small copy that shows how well a page compresses.
const PROBE_SIDE: u32 = 1000;
const PROBE_QUALITIES: [u8; 3] = [LOWEST_QUALITY, 60, 90];

/// Pages made at the same time from the working copies of the photos, which are small.
const VIEWS_AT_ONCE: usize = 4;

/// The best a page can get at this file size, and the worst.
#[derive(Clone, Copy)]
struct Limits {
    max_side: u32,
    max_quality: u8,
}

impl Limits {
    fn min_side(self) -> u32 {
        READABLE_SIDE.min(self.max_side)
    }

    /// Size and quality for a level from 0 (barely readable) to `BEST_LEVEL`. All pages of a PDF
    /// get about the same level, so that they look alike and an empty page leaves its space to the
    /// others.
    fn at(self, level: u32) -> (u32, u8) {
        let mix = |from: f64, to: f64, t: f64| from + (to - from) * t;
        let quality = |from: u8, to: u8, t: f64| mix(from.into(), to.into(), t).round() as u8;
        let part = |from: u32, to: u32| f64::from(level - from) / f64::from(to - from);
        let middle = FULL_SIZE_QUALITY.min(self.max_quality);
        if level >= FULL_SIZE_LEVEL {
            let t = part(FULL_SIZE_LEVEL, BEST_LEVEL);
            (self.max_side, quality(middle, self.max_quality, t))
        } else if level >= SMALL_SIZE_LEVEL {
            let t = part(SMALL_SIZE_LEVEL, FULL_SIZE_LEVEL);
            let (low, high) = (f64::from(self.min_side()), f64::from(self.max_side));
            let side = low * (high / low).powf(t);
            (side.round() as u32, quality(SMALL_SIZE_QUALITY, middle, t))
        } else {
            let t = part(0, SMALL_SIZE_LEVEL);
            (
                self.min_side(),
                quality(LOWEST_QUALITY, SMALL_SIZE_QUALITY, t),
            )
        }
    }
}

/// Levels in `Limits::at` where a page stops getting smaller, and where it gets its full size.
const SMALL_SIZE_LEVEL: u32 = 20;
const FULL_SIZE_LEVEL: u32 = 100;
const BEST_LEVEL: u32 = 200;

/// What is known about a page without opening the photo.
#[derive(Clone, Copy)]
struct PageSource {
    /// Long side of the page in the full photo, and in its working copy.
    full_side: u32,
    view_side: u32,
    has_view: bool,
    /// Short side divided by the long side.
    shape: f64,
}

impl PageSource {
    fn of(recipe: &PageEditRecipe) -> Result<Self, DocError> {
        let (w, h) = get_image_dimensions_impl(&recipe.source_path)
            .or_else(|_| load_view_once(&recipe.source_path).map(|view| view.dimensions()))?;
        let (page_w, page_h) = cropped_size(w, h, recipe.crop_quad.as_ref())?;
        let full_side = page_w.max(page_h);
        let shrink = (f64::from(VIEW_SIDE) / f64::from(w.max(h).max(1))).min(1.0);
        Ok(Self {
            full_side,
            view_side: (f64::from(full_side) * shrink).round() as u32,
            has_view: has_stored_view(&recipe.source_path),
            shape: f64::from(page_w.min(page_h)) / f64::from(full_side.max(1)),
        })
    }

    /// Whether a page of this size gets sharper from the full photo than from the working copy.
    fn needs_full_photo(&self, side: u32) -> bool {
        self.view_side < self.full_side
            && f64::from(side.min(self.full_side)) > f64::from(self.view_side) * 0.9
    }

    /// Whether making the page means decoding the full photo.
    fn opens_full_photo(&self, filter_side: u32) -> bool {
        self.needs_full_photo(filter_side) || !self.has_view
    }
}

/// The size at which to apply the filters to a page that is stored at `side`. Black-and-white has
/// hard edges, which look jagged at a low resolution. They get smooth when a larger page is made
/// smaller.
fn filter_side(recipe: &PageEditRecipe, side: u32, limits: Limits) -> u32 {
    let larger = (side * 2).min(limits.max_side);
    if recipe.filter == DocumentFilter::BwPro && larger * 2 >= side * 3 {
        larger
    } else {
        side
    }
}

fn render_page(
    recipe: &PageEditRecipe,
    source: &PageSource,
    side: u32,
    limits: Limits,
) -> Result<RgbImage, DocError> {
    let filter_side = filter_side(recipe, side, limits);
    let full = source.needs_full_photo(filter_side);
    let img = execute_recipe_once(recipe, filter_side, full)?;
    Ok(scale_down(img, side))
}

fn scale_down(img: RgbImage, side: u32) -> RgbImage {
    if long_side(&img) > side {
        downscale_to_max_dim(&img, side)
    } else {
        img
    }
}

/// Predicts the JPEG size of a page from a few small versions of it.
struct Probe {
    side: f64,
    /// Logarithm of the size for each of `PROBE_QUALITIES`.
    ln_bytes: [f64; 3],
    /// The size grows with this power of the side. It is about 2 for noise, and less for print,
    /// whose edges only get longer.
    growth: f64,
}

impl Probe {
    fn new(recipe: &PageEditRecipe, limits: Limits) -> Result<Self, DocError> {
        let filter_side = filter_side(recipe, PROBE_SIDE, limits);
        let img = scale_down(execute_recipe_once(recipe, filter_side, false)?, PROBE_SIDE);
        let gray = is_gray(&img);
        let mut ln_bytes = [0.0; 3];
        for (ln, quality) in ln_bytes.iter_mut().zip(PROBE_QUALITIES) {
            *ln = (encode_jpeg_small(&img, quality, gray)?.len() as f64).ln();
        }
        // Noise disappears quickly when the quality goes down, unlike print. The numbers were
        // measured on photos of pages with and without print, at different light.
        let noise = (ln_bytes[2] - ln_bytes[1]).exp() - 2.0;
        Ok(Self {
            side: long_side(&img).into(),
            ln_bytes,
            growth: (1.45 + 0.55 * noise).clamp(1.45, 2.4),
        })
    }

    /// Logarithm of the size at the probe's own side.
    fn ln_at(&self, quality: f64) -> f64 {
        let [low, middle, high] = PROBE_QUALITIES.map(f64::from);
        let line = |a: usize, b: usize, from: f64, to: f64| {
            self.ln_bytes[a]
                + (self.ln_bytes[b] - self.ln_bytes[a]) * (quality - from) / (to - from)
        };
        if quality < middle {
            line(0, 1, low, middle)
        } else {
            line(1, 2, middle, high)
        }
    }

    fn bytes(&self, side: u32, quality: u8, more_growth: f64) -> f64 {
        let larger = (f64::from(side) / self.side).ln();
        (self.ln_at(quality.into()) + (self.growth + more_growth) * larger).exp()
    }

    /// The highest quality that should give `wanted` bytes, when `quality` gave `bytes`.
    fn quality_for(&self, wanted: f64, quality: u8, bytes: f64) -> u8 {
        let goal = self.ln_at(quality.into()) + (wanted / bytes).ln();
        (LOWEST_QUALITY..=100)
            .rev()
            .find(|&q| self.ln_at(q.into()) <= goal)
            .unwrap_or(LOWEST_QUALITY)
    }
}

fn long_side(img: &RgbImage) -> u32 {
    img.width().max(img.height())
}

/// How many bytes a page should take, and how many it may take.
struct Share {
    wanted: f64,
    limit: f64,
    /// Below this size the page is encoded again at a higher quality.
    too_small: f64,
}

/// A page, and what is needed to make it smaller afterwards.
struct MadePage {
    page: PreparedPdfPage,
    quality: u8,
    /// Size of its first JPEG, before any correction.
    first_size: f64,
}

/// Makes one page. When its first JPEG does not fit the share, the quality is corrected, usually
/// once.
fn make_page(
    mut img: RgbImage,
    probe: &Probe,
    first_quality: u8,
    limits: Limits,
    share: &Share,
) -> Result<MadePage, DocError> {
    let gray = is_gray(&img);
    let encode = |img: &RgbImage, quality: u8| -> Result<MadePage, DocError> {
        let jpeg_bytes = encode_jpeg_small(img, quality, gray)?;
        Ok(MadePage {
            first_size: jpeg_bytes.len() as f64,
            page: PreparedPdfPage {
                jpeg_bytes,
                width: img.width(),
                height: img.height(),
                gray,
            },
            quality,
        })
    };
    let mut made = encode(&img, first_quality)?;
    let first_size = made.first_size;

    if first_size <= share.limit {
        let better = probe
            .quality_for(share.wanted * 0.97, first_quality, first_size)
            .min(limits.max_quality);
        if first_size < share.too_small && better > first_quality {
            let larger = encode(&img, better)?;
            if larger.page.jpeg_bytes.len() as f64 <= share.limit {
                made = larger;
            }
        }
    } else {
        // Two corrections are enough unless the page has to become smaller too.
        for _ in 0..6 {
            let size = made.page.jpeg_bytes.len() as f64;
            if size <= share.limit {
                break;
            }
            let mut quality = made.quality;
            if quality > LOWEST_QUALITY {
                let lower = probe.quality_for(share.limit * 0.97, quality, size);
                quality = lower.min(quality - 1).max(LOWEST_QUALITY);
            } else {
                let side = long_side(&img);
                let shrink = (share.limit * 0.95 / size).powf(1.0 / probe.growth);
                let smaller = ((f64::from(side) * shrink) as u32).max(limits.min_side());
                if smaller >= side {
                    break;
                }
                img = downscale_to_max_dim(&img, smaller);
            }
            made = encode(&img, quality)?;
        }
    }
    Ok(MadePage { first_size, ..made })
}

/// Makes every page at the best size and quality, unless they would take more than `usable` bytes.
fn make_best_pages(
    recipes: &[PageEditRecipe],
    sources: &[PageSource],
    limits: Limits,
    usable: usize,
) -> Result<Option<Vec<PreparedPdfPage>>, DocError> {
    let side = limits.max_side;
    let mut pages = Vec::with_capacity(recipes.len());
    let mut total = 0;
    while pages.len() < recipes.len() {
        let start = pages.len();
        let count = batch_size(recipes.len() - start, |i| {
            sources[start + i].opens_full_photo(side)
        });
        let done: Result<Vec<_>, DocError> = (start..start + count)
            .into_par_iter()
            .map(|i| {
                let img = render_page(&recipes[i], &sources[i], side, limits)?;
                let gray = is_gray(&img);
                Ok(PreparedPdfPage {
                    jpeg_bytes: encode_jpeg(&img, limits.max_quality, gray)?,
                    width: img.width(),
                    height: img.height(),
                    gray,
                })
            })
            .collect();
        let done = done?;
        total += done.iter().map(|page| page.jpeg_bytes.len()).sum::<usize>();
        if total > usable {
            return Ok(None);
        }
        pages.extend(done);
    }
    Ok(Some(pages))
}

/// How many of the next pages to make at the same time. It does not depend on the number of
/// processor cores, because the result of one group decides the size of the next.
fn batch_size(left: usize, opens_full_photo: impl Fn(usize) -> bool) -> usize {
    let count = left.min(VIEWS_AT_ONCE);
    if (0..count).any(opens_full_photo) {
        count.min(FULL_PHOTOS_AT_ONCE)
    } else {
        count
    }
}

/// Makes the pages of a PDF of at most `target_size_mb`, of which `overhead` bytes are not pictures.
///
/// If the pages may not fit at the best quality, a small copy of each page shows how well it
/// compresses. From that follows the highest level (see `Limits::at`) at which all pages fit. Then
/// each page is made once, at that size. After every few pages the prediction is corrected with the
/// sizes they really got, and the level for the remaining pages is chosen again.
pub fn prepare_pages_for_pdf(
    recipes: &[PageEditRecipe],
    target_size_mb: f32,
    overhead: usize,
) -> Result<Vec<PreparedPdfPage>, DocError> {
    let limits = Limits {
        max_side: max_pixel_dim_for_dpi(effective_dpi_for_target_mb(target_size_mb)),
        max_quality: initial_quality_for_target_mb(target_size_mb),
    };
    let usable = target_bytes(target_size_mb).saturating_sub(overhead);
    let sources: Vec<_> = recipes
        .iter()
        .map(PageSource::of)
        .collect::<Result<_, _>>()?;

    // Try the best quality first when that costs little or will probably work. It stops as soon as
    // the space is used up.
    let bytes_per_pixel = if limits.max_side > 1600 {
        0.55 // Full of noise. Large pages take long, so this has to be certain.
    } else if sources.iter().all(|source| source.has_view) {
        0.0
    } else if limits.max_quality <= 60 {
        0.17 // Dense print.
    } else {
        0.25
    };
    let pixels: f64 = sources
        .iter()
        .map(|s| f64::from(s.full_side.min(limits.max_side)).powi(2) * s.shape)
        .sum();
    if pixels * bytes_per_pixel <= usable as f64 {
        if let Some(pages) = make_best_pages(recipes, &sources, limits, usable)? {
            return Ok(pages);
        }
    }

    let mut probes = Vec::with_capacity(recipes.len());
    while probes.len() < recipes.len() {
        let start = probes.len();
        let count = batch_size(recipes.len() - start, |i| !sources[start + i].has_view);
        let done: Result<Vec<_>, DocError> = recipes[start..start + count]
            .par_iter()
            .map(|recipe| Probe::new(recipe, limits))
            .collect();
        probes.extend(done?);
    }

    let mut pages: Vec<MadePage> = Vec::with_capacity(recipes.len());
    let mut used = 0.0;
    // How much faster the pages grew with their side than the probes said, summed and counted.
    let (mut growth_error, mut measured) = (0.0, 0.0);
    while pages.len() < recipes.len() {
        let start = pages.len();
        let left = (usable as f64 - used).max(1.0);
        let more_growth = growth_error / f64::max(measured, 1.0);
        let predict = |i: usize, level: u32| {
            let (side, quality) = limits.at(level);
            probes[i].bytes(side.min(sources[i].full_side), quality, more_growth)
        };
        let all = |level: u32| {
            (start..recipes.len())
                .map(|i| predict(i, level))
                .sum::<f64>()
        };
        let (mut level, mut above) = (0, BEST_LEVEL + 1);
        while above - level > 1 {
            let middle = (level + above) / 2;
            if all(middle) <= left {
                level = middle;
            } else {
                above = middle;
            }
        }
        let (side, quality) = limits.at(level);
        let count = batch_size(recipes.len() - start, |i| {
            sources[start + i].opens_full_photo(filter_side(&recipes[start + i], side, limits))
        });
        let last_batch = start + count == recipes.len();
        let scale = left / all(level);
        // The first pages may take somewhat more than predicted, because the later ones can still
        // make up for it.
        let batch: f64 = (start..start + count)
            .map(|i| predict(i, level) * scale)
            .sum();
        let extra = (left - batch).max(0.0) * 0.15 / count as f64;
        let average = left / (recipes.len() - start) as f64;

        let done: Result<Vec<_>, DocError> = (start..start + count)
            .into_par_iter()
            .map(|i| {
                let wanted = predict(i, level) * scale;
                let share = Share {
                    wanted,
                    limit: wanted + extra.min(wanted.max(average) * 0.5),
                    too_small: wanted * if last_batch { 0.9 } else { 0.7 },
                };
                let img = render_page(&recipes[i], &sources[i], side, limits)?;
                let larger = (f64::from(long_side(&img)) / probes[i].side).ln();
                let predicted = probes[i].bytes(long_side(&img), quality, 0.0);
                let made = make_page(img, &probes[i], quality, limits, &share)?;
                let error = (larger > 0.3).then(|| (made.first_size / predicted).ln() / larger);
                Ok((made, error))
            })
            .collect();
        for (made, error) in done? {
            used += made.page.jpeg_bytes.len() as f64;
            if let Some(error) = error {
                growth_error += error;
                measured += 1.0;
            }
            pages.push(made);
        }
    }

    shrink_to_fit(&mut pages, recipes, &sources, &probes, limits, usable)?;
    Ok(pages.into_iter().map(|made| made.page).collect())
}

/// Makes pages smaller when the last ones turned out larger than predicted, and could not shrink
/// enough themselves. This is rare.
fn shrink_to_fit(
    pages: &mut [MadePage],
    recipes: &[PageEditRecipe],
    sources: &[PageSource],
    probes: &[Probe],
    limits: Limits,
    usable: usize,
) -> Result<(), DocError> {
    for _ in 0..4 {
        let size = |made: &MadePage| made.page.jpeg_bytes.len() as f64;
        let over = pages.iter().map(size).sum::<f64>() - usable as f64;
        let can_shrink: Vec<usize> = (0..pages.len())
            .filter(|&i| {
                let page = &pages[i].page;
                pages[i].quality > LOWEST_QUALITY || page.width.max(page.height) > limits.min_side()
            })
            .collect();
        if over <= 0.0 || can_shrink.is_empty() {
            break;
        }
        let shrinking: f64 = can_shrink.iter().map(|&i| size(&pages[i])).sum();
        let part = (1.0 - over / shrinking).max(0.1);
        for group in can_shrink.chunks(FULL_PHOTOS_AT_ONCE) {
            let done: Result<Vec<_>, DocError> = group
                .par_iter()
                .map(|&i| {
                    let MadePage { page, quality, .. } = &pages[i];
                    let old_side = page.width.max(page.height);
                    let shrink = part.powf(1.0 / probes[i].growth);
                    let side = (f64::from(old_side) * shrink) as u32;
                    let side = side.max(limits.min_side()).min(old_side);
                    let wanted = size(&pages[i]) * part;
                    let share = Share {
                        wanted,
                        limit: wanted,
                        too_small: 0.0,
                    };
                    let img = render_page(&recipes[i], &sources[i], side, limits)?;
                    make_page(img, &probes[i], *quality, limits, &share)
                })
                .collect();
            for (&i, made) in group.iter().zip(done?) {
                pages[i] = made;
            }
        }
    }
    Ok(())
}
