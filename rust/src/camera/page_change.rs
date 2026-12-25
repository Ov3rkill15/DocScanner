//! Tells whether the page in front of the camera is still the one photographed last.
//!
//! Only the paper is compared, after straightening it, so moving the phone or the page does not
//! look like a new page. What is left is the print and the handwriting.

use super::detect::Quad;

const SIDE: usize = 112;
/// The rim of the page is left out: the outline is never exact, and fingers rest there.
const RIM: f32 = 0.04;
/// Paper brightness is taken from the brightest place this many cells around.
const PAPER_REACH: usize = 8;
/// How far the same print may lie from its old place, in cells. The outline is never exact.
const PLACE_REACH: usize = 2;
/// How much darker than anything near it on the other picture a cell must be, in percent of
/// the paper's brightness.
const CLEAR_DIFFERENCE: i16 = 7;

/// Coarse picture of a page: how dark each cell is compared with the paper around it.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct PageLook(Vec<u8>);

impl PageLook {
    /// `quad` is in the coordinates of this picture, 0.0..=1.0.
    pub fn new(luma: &[u8], width: usize, height: usize, stride: usize, quad: &Quad) -> Self {
        let map = Straightened::new(quad);
        // Two samples per cell in each direction, so thin lines are not skipped.
        let at = |i: usize| RIM + (1.0 - 2.0 * RIM) * (i as f32 + 0.5) / (2 * SIDE) as f32;
        let mut sums = vec![0u16; SIDE * SIDE];
        for sy in 0..2 * SIDE {
            let row = &mut sums[sy / 2 * SIDE..][..SIDE];
            for sx in 0..2 * SIDE {
                let (x, y) = map.point(at(sx), at(sy));
                let px = ((x * width as f32) as usize).min(width - 1);
                let py = ((y * height as f32) as usize).min(height - 1);
                row[sx / 2] += u16::from(luma[py * stride + px]);
            }
        }
        let cells: Vec<u8> = sums.iter().map(|&sum| (sum / 4) as u8).collect();
        // Twice, so a page seen from further away does not look different.
        let cells = soften(&soften(&cells));
        let paper = spread(&cells, PAPER_REACH, u8::max);
        Self(
            cells
                .iter()
                .zip(paper)
                .map(|(&v, p)| (u32::from(v) * 100 / u32::from(p.max(1))) as u8)
                .collect(),
        )
    }

    /// Share of the page that looks different, 0.0..=1.0. A cell counts only when nothing next
    /// to it on the other picture looks the same, so a slightly different outline is no change.
    pub fn change(&self, other: &Self) -> f32 {
        let count = |a: &Self, b: &Self| {
            let low = spread(&b.0, PLACE_REACH, u8::min);
            let high = spread(&b.0, PLACE_REACH, u8::max);
            a.0.iter()
                .zip(low.iter().zip(&high))
                .filter(|&(&v, (&low, &high))| {
                    i16::from(low) - i16::from(v) > CLEAR_DIFFERENCE
                        || i16::from(v) - i16::from(high) > CLEAR_DIFFERENCE
                })
                .count()
        };
        (count(self, other) + count(other, self)) as f32 / self.0.len() as f32
    }
}

/// Averages 3 x 3 cells, which hides camera noise and where exactly a line meets the grid.
fn soften(cells: &[u8]) -> Vec<u8> {
    let near = |i: usize| [i.saturating_sub(1), i, (i + 1).min(SIDE - 1)];
    let mut across = vec![0u16; cells.len()];
    for (out, row) in across.chunks_exact_mut(SIDE).zip(cells.chunks_exact(SIDE)) {
        for (x, o) in out.iter_mut().enumerate() {
            *o = near(x).iter().map(|&i| u16::from(row[i])).sum();
        }
    }
    let mut out = Vec::with_capacity(cells.len());
    for y in 0..SIDE {
        let [a, b, c] = near(y).map(|i| &across[i * SIDE..][..SIDE]);
        out.extend(a.iter().zip(b).zip(c).map(|((a, b), c)| ((a + b + c) / 9) as u8));
    }
    out
}

/// The lowest or highest value within `reach` cells of every cell.
fn spread(cells: &[u8], reach: usize, pick: impl Fn(u8, u8) -> u8) -> Vec<u8> {
    let mut across = cells.to_vec();
    for (out, row) in across.chunks_exact_mut(SIDE).zip(cells.chunks_exact(SIDE)) {
        for d in 1..=reach {
            for (o, &v) in out[d..].iter_mut().zip(row) {
                *o = pick(*o, v);
            }
            for (o, &v) in out.iter_mut().zip(&row[d..]) {
                *o = pick(*o, v);
            }
        }
    }
    let mut out = across.clone();
    for d in 1..=reach {
        for (o, &v) in out[d * SIDE..].iter_mut().zip(&across) {
            *o = pick(*o, v);
        }
        for (o, &v) in out.iter_mut().zip(&across[d * SIDE..]) {
            *o = pick(*o, v);
        }
    }
    out
}

/// Maps the unit square onto the page outline.
struct Straightened([f32; 8]);

impl Straightened {
    fn new(quad: &Quad) -> Self {
        let [a, b, c, d] = quad;
        let (sx, sy) = (a.x - b.x + c.x - d.x, a.y - b.y + c.y - d.y);
        let (dx1, dy1, dx2, dy2) = (b.x - c.x, b.y - c.y, d.x - c.x, d.y - c.y);
        let det = dx1 * dy2 - dx2 * dy1;
        let (g, h) = if det.abs() < 1e-9 {
            (0.0, 0.0)
        } else {
            ((sx * dy2 - dx2 * sy) / det, (dx1 * sy - sx * dy1) / det)
        };
        Self([
            b.x - a.x + g * b.x,
            d.x - a.x + h * d.x,
            a.x,
            b.y - a.y + g * b.y,
            d.y - a.y + h * d.y,
            a.y,
            g,
            h,
        ])
    }

    fn point(&self, u: f32, v: f32) -> (f32, f32) {
        let m = &self.0;
        let w = (m[6] * u + m[7] * v + 1.0).max(1e-6);
        (
            ((m[0] * u + m[1] * v + m[2]) / w).clamp(0.0, 1.0),
            ((m[3] * u + m[4] * v + m[5]) / w).clamp(0.0, 1.0),
        )
    }
}

/// A form as the camera sees it, for the tests of this module and of the automatic shutter.
#[cfg(test)]
pub(crate) mod sample {
    use super::*;
    use crate::pipeline::recipe::Point2D;
    use image::{GrayImage, Luma};
    use imageproc::drawing::draw_filled_rect_mut;
    use imageproc::filter::gaussian_blur_f32;
    use imageproc::geometric_transformations::{warp_into, Border, Interpolation, Projection};
    use imageproc::rect::Rect;

    fn draw(sheet: &mut GrayImage, x: i32, y: i32, w: u32, h: u32, shade: u8) {
        draw_filled_rect_mut(sheet, Rect::at(x, y).of_size(w, h), Luma([shade]));
    }

    /// A4 paper with a title and a table; `entries` makes the handwriting in it differ.
    pub fn form(entries: u32) -> GrayImage {
        let mut sheet = GrayImage::from_pixel(600, 848, Luma([238]));
        draw(&mut sheet, 150, 60, 300, 10, 70);
        for row in 0..=9 {
            draw(&mut sheet, 50, 160 + row * 70, 500, 3, 40);
        }
        for x in [50, 110, 330, 440, 547] {
            draw(&mut sheet, x, 160, 3, 630, 40);
        }
        let mut seed = entries;
        let mut next = |below: u32| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 16) % below
        };
        for row in 0..9 {
            for _ in 0..14 {
                let (x, y) = (120 + next(190) as i32, 180 + row * 70 + next(22) as i32);
                draw(&mut sheet, x, y, 3 + next(10), 2 + next(8), 70);
            }
        }
        gaussian_blur_f32(&sheet, 0.9)
    }

    pub fn corners(x: f32, y: f32, width: f32) -> Quad {
        let height = width * 1.41;
        [(x + 4.0, y), (x + width - 4.0, y + 2.0), (x + width, y + height), (x, y + height - 2.0)]
            .map(|(x, y)| Point2D { x: x / 480.0, y: y / 640.0 })
    }

    /// The sheet lying on a table, 480 x 640.
    pub fn view(sheet: &GrayImage, table: u8, quad: &Quad) -> GrayImage {
        let from = [(0.0, 0.0), (600.0, 0.0), (600.0, 848.0), (0.0, 848.0)];
        let to = quad.clone().map(|p| (p.x * 480.0, p.y * 640.0));
        let place = Projection::from_control_points(from, to).unwrap();
        let mut out = GrayImage::new(480, 640);
        let border = Border::Constant(Luma([table]));
        warp_into(sheet, place, Interpolation::Bilinear, border, &mut out);
        out
    }

    pub fn look(sheet: &GrayImage, quad: &Quad) -> PageLook {
        PageLook::new(view(sheet, 60, quad).as_raw(), 480, 640, 480, quad)
    }
}

#[cfg(test)]
mod tests {
    use super::sample::*;
    use crate::camera::tracker::SAME_PAGE;
    use crate::pipeline::recipe::Point2D;

    #[test]
    fn a_moved_page_looks_the_same() {
        let sheet = form(1);
        let first = look(&sheet, &corners(45.0, 40.0, 380.0));
        for (x, y, width) in [(50.0, 43.0, 380.0), (20.0, 60.0, 360.0), (90.0, 90.0, 330.0)] {
            let change = first.change(&look(&sheet, &corners(x, y, width)));
            assert!(change <= SAME_PAGE, "{change} at {x}, {y}");
        }
    }

    #[test]
    fn an_outline_that_is_slightly_off_is_no_change() {
        let sheet = form(1);
        let quad = corners(45.0, 40.0, 380.0);
        let picture = view(&sheet, 60, &quad);
        let off = quad.clone().map(|p| Point2D { x: p.x + 0.004, y: p.y - 0.004 });
        let seen = |quad| super::PageLook::new(picture.as_raw(), 480, 640, 480, quad);
        assert!(seen(&quad).change(&seen(&off)) <= SAME_PAGE);
    }

    #[test]
    fn dimmer_light_is_no_change() {
        let quad = corners(45.0, 40.0, 380.0);
        let mut picture = view(&form(1), 60, &quad);
        let bright = super::PageLook::new(picture.as_raw(), 480, 640, 480, &quad);
        for (x, _, p) in picture.enumerate_pixels_mut() {
            p.0[0] = (f32::from(p.0[0]) * (0.6 + 0.3 * x as f32 / 480.0)) as u8;
        }
        let dim = super::PageLook::new(picture.as_raw(), 480, 640, 480, &quad);
        assert!(bright.change(&dim) <= SAME_PAGE);
    }

    #[test]
    fn the_same_form_filled_in_by_someone_else_is_another_page() {
        let quad = corners(45.0, 40.0, 380.0);
        let change = look(&form(1), &quad).change(&look(&form(2), &quad));
        assert!(change > SAME_PAGE, "{change}");
    }
}
