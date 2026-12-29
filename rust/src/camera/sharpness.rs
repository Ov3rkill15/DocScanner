//! Tells a blurred page from a sharp one. Blurring a sharp edge again changes it a lot, while
//! blurring an already soft edge changes little (after Crété et al., "The blur effect", 2007).

use image::GrayImage;

use super::detect::Quad;

/// Half the width of the box that blurs again.
const REACH: usize = 4;
/// Brightness step that counts as print rather than noise or paper texture.
const MIN_STEP: i32 = 30;
/// With fewer edge pixels than this there is not enough print to judge.
const MIN_EDGE_PIXELS: u32 = 2_000;
/// Print at this level is hard to read. Set on drawn test pages, not real photos, and only meant
/// to catch clear cases: a slightly shaken photo still passes.
const TOO_SOFT: f32 = 0.6;

/// True when the print on the page is clearly blurred. `page` is about 2000 pixels long.
pub fn is_blurry(page: &GrayImage, quad: Option<&Quad>) -> bool {
    softness(page, quad).is_some_and(|softness| softness > TOO_SOFT)
}

/// 0.0 for perfectly sharp print, 1.0 for fully blurred; None without enough print.
fn softness(page: &GrayImage, quad: Option<&Quad>) -> Option<f32> {
    let (width, height) = (page.width() as usize, page.height() as usize);
    let [left, right, top, bottom] = inner_box(quad);
    let columns = (left * width as f32) as usize..(right * width as f32) as usize;
    let rows = (top * height as f32) as usize..(bottom * height as f32) as usize;
    let luma = page.as_raw();

    let mut line = Vec::with_capacity(width.max(height));
    let mut across = Tally::default();
    for y in rows.clone().step_by(3) {
        line.clear();
        line.extend(
            luma[y * width..][columns.clone()]
                .iter()
                .map(|&v| i32::from(v)),
        );
        across.add(&line);
    }
    let mut down = Tally::default();
    for x in columns.step_by(3) {
        line.clear();
        line.extend(rows.clone().map(|y| i32::from(luma[y * width + x])));
        down.add(&line);
    }
    // A shaken photo is soft in one direction only.
    match (across.softness(), down.softness()) {
        (Some(a), Some(b)) => Some(a.max(b)),
        (a, b) => a.or(b),
    }
}

/// The page without its outer tenth, so the paper's own edge is not measured.
fn inner_box(quad: Option<&Quad>) -> [f32; 4] {
    let Some(quad) = quad else {
        return [0.1, 0.9, 0.1, 0.9];
    };
    let range = |values: [f32; 4]| {
        let low = values.iter().copied().fold(1.0, f32::min);
        let high = values.iter().copied().fold(0.0, f32::max);
        let margin = (high - low) * 0.1;
        (low + margin, high - margin)
    };
    let (left, right) = range([0, 1, 2, 3].map(|i| quad[i].x));
    let (top, bottom) = range([0, 1, 2, 3].map(|i| quad[i].y));
    [left, right, top, bottom]
}

#[derive(Default)]
struct Tally {
    pixels: u32,
    change: f32,
    lost: f32,
}

impl Tally {
    fn add(&mut self, line: &[i32]) {
        let size = 2 * REACH + 1;
        // Evens out camera noise, which would otherwise pass for sharp detail. Scaled by 4.
        let smooth: Vec<i32> = line.windows(3).map(|w| w[0] + 2 * w[1] + w[2]).collect();
        for window in smooth.windows(size + 1) {
            let (mut low, mut high) = (i32::MAX, i32::MIN);
            for &v in window {
                low = low.min(v);
                high = high.max(v);
            }
            if high - low < 4 * MIN_STEP {
                continue;
            }
            let change = (window[REACH + 1] - window[REACH]).abs() as f32;
            // The two box averages share all but their outermost pixels.
            let after = (window[size] - window[0]).abs() as f32 / size as f32;
            self.pixels += 1;
            self.change += change;
            self.lost += (change - after).max(0.0);
        }
    }

    fn softness(&self) -> Option<f32> {
        (self.pixels >= MIN_EDGE_PIXELS && self.change > 0.0).then(|| 1.0 - self.lost / self.change)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{imageops, Luma};

    /// Rows of letter-like strokes, 2 to 3 pixels thick, with camera noise.
    fn printed_page(blur: f32, noise: i32) -> GrayImage {
        let mut page = GrayImage::from_pixel(1500, 2000, Luma([225]));
        let mut seed = 5u32;
        let mut next = |n: u32| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 16) % n
        };
        for row in 0..55 {
            for letter in 0..85 {
                if next(6) == 0 {
                    continue;
                }
                let (x, y) = (190 + letter * 13, 230 + row * 28);
                let (bar, thick) = (next(12), 2 + next(2));
                for d in 0..15 {
                    for t in 0..thick {
                        page.put_pixel(x + t, y + d, Luma([45]));
                        page.put_pixel(x + d.min(9), y + bar + t, Luma([45]));
                    }
                }
            }
        }
        let mut page = if blur > 0.0 {
            imageops::blur(&page, blur)
        } else {
            page
        };
        for pixel in page.pixels_mut() {
            let shake = next((2 * noise + 1) as u32) as i32 - noise;
            pixel[0] = (i32::from(pixel[0]) + shake).clamp(0, 255) as u8;
        }
        page
    }

    #[test]
    fn only_clearly_blurred_print_is_flagged() {
        for noise in [0, 6, 10] {
            for blur in [0.0, 0.8, 1.5] {
                assert!(
                    !is_blurry(&printed_page(blur, noise), None),
                    "blur {blur} noise {noise}"
                );
            }
            for blur in [2.5, 3.5] {
                assert!(
                    is_blurry(&printed_page(blur, noise), None),
                    "blur {blur} noise {noise}"
                );
            }
        }
    }

    #[test]
    fn a_photo_shaken_sideways_is_flagged() {
        let sharp = printed_page(0.0, 0);
        let shaken = GrayImage::from_fn(sharp.width(), sharp.height(), |x, y| {
            let sum: u32 = (0..13)
                .map(|d| u32::from(sharp.get_pixel((x + d).min(sharp.width() - 1), y)[0]))
                .sum();
            Luma([(sum / 13) as u8])
        });
        assert!(is_blurry(&shaken, None));
    }

    #[test]
    fn a_page_without_print_is_not_judged() {
        assert!(softness(&GrayImage::from_pixel(1500, 2000, Luma([225])), None).is_none());
    }
}
