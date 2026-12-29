//! Tells whether the page in front of the camera is still the one photographed last.
//!
//! Only the paper is compared, after straightening it, so moving the phone or the page does not
//! look like a new page. What is left is the print and the handwriting.

use super::detect::Quad;

/// Cells along each side of the straightened page.
const SIDE: usize = 112;
/// Camera pixels taken for one cell, in each direction, so thin lines are not skipped.
const SAMPLES: usize = 4;
/// The rim of the page is left out: the outline is never exact, and fingers rest there.
const RIM: f32 = 0.04;
/// Dark places up to twice this many cells wide are print. Wider ones are shadows, whose edges
/// would otherwise look like new writing.
const PRINT_REACH: usize = 4;
/// Value of a cell for each percent it is darker than the paper.
const STEP: u32 = 4;

/// For [`PageLook::movement`]: how far print may lie from its old place, and how much a cell must
/// differ from everything near it.
const PLACE_REACH: usize = 2;
const CLEAR_DIFFERENCE: u8 = 28;

/// Blocks of print looked up on the other page to lay the pages on top of each other, and how
/// far that looks. A folded corner or a finger on the edge moves the outline by several percent.
const LARGE_BLOCK: usize = 22;
const SEARCH: i32 = 8;
/// Blocks compared once the pages lie on top of each other.
const SMALL_BLOCK: usize = 12;
const LEFTOVER: i32 = 1;
/// Variance below which a block is blank paper.
const BLANK: f32 = 6.0;
/// Correlation from which two blocks hold the same print.
const SAME_PRINT: f32 = 0.5;
/// Large blocks both pages must share before one can be laid on the other.
const MIN_SHARED: usize = 8;
/// Pages with fewer blocks of print than this are judged as if they had this many, so a speck on
/// an empty page is not a new page.
const MIN_PRINT: usize = 40;

/// Side of the squares, in cells, whose brightness shows a hand or a shadow coming in, and how
/// much it must change, in percent of the whole page.
const SQUARE: usize = 4;
const CLEAR_SHADE: u8 = 12;

/// Coarse picture of a page.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct PageLook {
    /// How much darker each cell is than the paper around it.
    print: Vec<u8>,
    /// Brightness of each square, in percent of the brightness of the page.
    shade: Vec<u8>,
}

impl PageLook {
    /// `quad` is in the coordinates of this picture, 0.0..=1.0.
    pub fn new(luma: &[u8], width: usize, height: usize, stride: usize, quad: &Quad) -> Self {
        let map = Straightened::new(quad);
        // Where the corners of the cells lie in the picture, in pixels.
        let at = |i: usize| RIM + (1.0 - 2.0 * RIM) * i as f32 / SIDE as f32;
        let corners: Vec<(f32, f32)> = (0..=SIDE)
            .flat_map(|y| (0..=SIDE).map(move |x| (x, y)))
            .map(|(x, y)| {
                let (x, y) = map.point(at(x), at(y));
                (x * (width - 1) as f32, y * (height - 1) as f32)
            })
            .collect();
        let part = |i: usize| (i as f32 + 0.5) / SAMPLES as f32;
        let mut cells = Vec::with_capacity(SIDE * SIDE);
        for y in 0..SIDE {
            for x in 0..SIDE {
                let start = corners[y * (SIDE + 1) + x];
                let right = corners[y * (SIDE + 1) + x + 1];
                let below = corners[(y + 1) * (SIDE + 1) + x];
                let (ax, ay) = (right.0 - start.0, right.1 - start.1);
                let (bx, by) = (below.0 - start.0, below.1 - start.1);
                let mut sum = 0u16;
                for v in (0..SAMPLES).map(part) {
                    for u in (0..SAMPLES).map(part) {
                        let px = (start.0 + ax * u + bx * v).max(0.0) as usize;
                        let py = (start.1 + ay * u + by * v).max(0.0) as usize;
                        sum += u16::from(luma[py.min(height - 1) * stride + px.min(width - 1)]);
                    }
                }
                cells.push(sum);
            }
        }
        let shade = shade(&cells);
        // Twice, so a page seen from further away does not look different.
        let cells = soften(&soften(&cells));
        let paper = spread(
            &spread(&cells, PRINT_REACH, u16::max),
            PRINT_REACH,
            u16::min,
        );
        let darkness = |(&cell, &paper): (&u16, &u16)| {
            let missing = u32::from(paper.saturating_sub(cell));
            (missing * 100 * STEP / u32::from(paper.max(1))).min(255) as u8
        };
        Self {
            print: cells.iter().zip(&paper).map(darkness).collect(),
            shade,
        }
    }

    /// Share of cells that changed place or brightness since a moment ago, 0.0..=1.0. Quick, but
    /// it cannot tell a moved outline from other print.
    pub fn movement(&self, other: &Self) -> f32 {
        let count = |a: &[u8], b: &[u8]| {
            let low = spread(b, PLACE_REACH, u8::min);
            let high = spread(b, PLACE_REACH, u8::max);
            a.iter()
                .zip(low.iter().zip(&high))
                .filter(|&(&v, (&low, &high))| {
                    low.saturating_sub(v).max(v.saturating_sub(high)) > CLEAR_DIFFERENCE
                })
                .count()
        };
        let print = count(&self.print, &other.print) + count(&other.print, &self.print);
        let shade = self.shade.iter().zip(&other.shade);
        let shaded = shade.filter(|(a, b)| a.abs_diff(**b) > CLEAR_SHADE).count();
        (print as f32 / self.print.len() as f32).max(shaded as f32 / self.shade.len() as f32)
    }

    /// Share of the print that is not found on the other page, 0.0..=1.0. Light, shadows and an
    /// outline that is a little off do not count.
    pub fn difference(&self, other: &Self) -> f32 {
        let other = match Shift::between(self, other) {
            Some(shift) => &other.moved_print(&shift),
            // Hardly any print in common.
            None => &other.print,
        };
        let (mut print, mut missing) = (0, 0);
        for (a, b) in [(&self.print, other), (other, &self.print)] {
            for (left, top) in blocks(SMALL_BLOCK) {
                let Some((likeness, _)) = find_block::<SMALL_BLOCK>(a, b, left, top, LEFTOVER)
                else {
                    continue;
                };
                print += 1;
                missing += usize::from(likeness < SAME_PRINT);
            }
        }
        missing as f32 / print.max(MIN_PRINT) as f32
    }

    /// The print with every cell taken from where `shift` says it lies.
    fn moved_print(&self, shift: &Shift) -> Vec<u8> {
        let place = |v: f32| v.round().clamp(0.0, (SIDE - 1) as f32) as usize;
        let mut cells = Vec::with_capacity(self.print.len());
        for y in 0..SIDE {
            for x in 0..SIDE {
                let (dx, dy) = shift.apply(&terms(x as f32, y as f32));
                cells.push(self.print[place(y as f32 + dy) * SIDE + place(x as f32 + dx)]);
            }
        }
        cells
    }
}

fn row<const N: usize>(print: &[u8], x: usize, y: usize) -> &[u8; N] {
    print[y * SIDE + x..][..N].try_into().unwrap()
}

/// Brightness of every square compared with the whole page, so a change of exposure is none.
fn shade(cells: &[u16]) -> Vec<u8> {
    let total: u64 = cells.iter().map(|&v| u64::from(v)).sum();
    let squares = SIDE / SQUARE;
    let square = |i: usize| -> u64 {
        let (left, top) = (i % squares * SQUARE, i / squares * SQUARE);
        let rows = (top..top + SQUARE).map(|y| &cells[y * SIDE + left..][..SQUARE]);
        rows.flatten().map(|&v| u64::from(v)).sum()
    };
    (0..squares * squares)
        .map(|i| (square(i) * (squares * squares) as u64 * 100 / total.max(1)).min(255) as u8)
        .collect()
}

/// Top left corners of half overlapping blocks that cover the page.
fn blocks(size: usize) -> impl Iterator<Item = (usize, usize)> {
    let starts = move || (0..=SIDE - size).step_by(size / 2);
    starts().flat_map(move |top| starts().map(move |left| (left, top)))
}

/// The place within `reach` cells where the other page is most like this block, and how alike
/// they are (-1.0..=1.0). None for blank paper.
fn find_block<const N: usize>(
    page: &[u8],
    other: &[u8],
    left: usize,
    top: usize,
    reach: i32,
) -> Option<(f32, [f32; 2])> {
    let block: [[u8; N]; N] = std::array::from_fn(|i| *row(page, left, top + i));
    let count = (N * N) as f32;
    let (sum, squares) = block
        .iter()
        .flatten()
        .fold((0u32, 0u32), |(sum, squares), &v| {
            (sum + u32::from(v), squares + u32::from(v) * u32::from(v))
        });
    let mean = sum as f32 / count;
    let variance = squares as f32 / count - mean * mean;
    if variance < BLANK {
        return None;
    }
    let places = |start: usize| {
        let last = (SIDE - N) as i32;
        (start as i32 - reach).max(0)..=(start as i32 + reach).min(last)
    };
    let mut best = (f32::MIN, [0.0; 2]);
    for y in places(top) {
        for x in places(left) {
            let (mut sum, mut squares, mut both) = (0u32, 0u32, 0u32);
            for (i, line) in block.iter().enumerate() {
                for (&a, &b) in line.iter().zip(row::<N>(other, x as usize, y as usize + i)) {
                    let (a, b) = (u16::from(a), u16::from(b));
                    sum += u32::from(b);
                    squares += u32::from(b * b);
                    both += u32::from(a * b);
                }
            }
            let other_mean = sum as f32 / count;
            let other_variance = squares as f32 / count - other_mean * other_mean;
            let shared = both as f32 / count - mean * other_mean;
            // Almost blank paper is like nothing, however its noise happens to lie.
            let likeness = shared / (variance * other_variance.max(BLANK / 4.0)).sqrt();
            if likeness > best.0 {
                best = (
                    likeness,
                    [(x - left as i32) as f32, (y - top as i32) as f32],
                );
            }
        }
    }
    Some(best)
}

/// How far the print of one page lies from the same print on another, at every place. It varies
/// evenly between the corners, as it does when one corner of the outline is off.
struct Shift([[f32; 2]; 4]);

impl Shift {
    /// None when the pages have too little in common to tell.
    fn between(page: &PageLook, other: &PageLook) -> Option<Self> {
        let mut found: Vec<([f32; 4], [f32; 2])> = blocks(LARGE_BLOCK)
            .filter_map(|(left, top)| {
                let (likeness, moved) =
                    find_block::<LARGE_BLOCK>(&page.print, &other.print, left, top, SEARCH)?;
                let middle = |start: usize| start as f32 + LARGE_BLOCK as f32 / 2.0;
                (likeness > SAME_PRINT).then(|| (terms(middle(left), middle(top)), moved))
            })
            .collect();
        // Blocks with other writing match just anywhere, so the odd ones out are dropped.
        for allowed in [4.0, 2.0] {
            let shift = Self::fit(&found)?;
            found.retain(|(terms, moved)| {
                let (dx, dy) = shift.apply(terms);
                (dx - moved[0]).abs().max((dy - moved[1]).abs()) <= allowed
            });
        }
        Self::fit(&found)
    }

    /// Least squares over all blocks.
    fn fit(found: &[([f32; 4], [f32; 2])]) -> Option<Self> {
        if found.len() < MIN_SHARED {
            return None;
        }
        let mut m = [[0f32; 6]; 4];
        for (terms, moved) in found {
            for (row, a) in m.iter_mut().zip(terms) {
                for (cell, b) in row.iter_mut().zip(terms.iter().chain(moved)) {
                    *cell += a * b;
                }
            }
        }
        for i in 0..4 {
            // Keeps the answer calm when all print lies on one part of the page.
            m[i][i] += 0.1;
            let pivot = m[i];
            for (j, row) in m.iter_mut().enumerate() {
                if j != i {
                    let share = row[i] / pivot[i];
                    row.iter_mut()
                        .zip(pivot)
                        .for_each(|(cell, p)| *cell -= share * p);
                }
            }
        }
        Some(Self(std::array::from_fn(|i| {
            [m[i][4] / m[i][i], m[i][5] / m[i][i]]
        })))
    }

    fn apply(&self, terms: &[f32; 4]) -> (f32, f32) {
        let sum = |axis: usize| terms.iter().zip(&self.0).map(|(t, c)| t * c[axis]).sum();
        (sum(0), sum(1))
    }
}

fn terms(x: f32, y: f32) -> [f32; 4] {
    let (x, y) = (2.0 * x / SIDE as f32 - 1.0, 2.0 * y / SIDE as f32 - 1.0);
    [1.0, x, y, x * y]
}

/// Averages 3 x 3 cells, which hides camera noise and where exactly a line meets the grid.
fn soften(cells: &[u16]) -> Vec<u16> {
    let near = |i: usize| [i.saturating_sub(1), i, (i + 1).min(SIDE - 1)];
    let mut across = vec![0u32; cells.len()];
    for (out, row) in across.chunks_exact_mut(SIDE).zip(cells.chunks_exact(SIDE)) {
        for (x, o) in out.iter_mut().enumerate() {
            *o = near(x).iter().map(|&i| u32::from(row[i])).sum();
        }
    }
    let mut out = Vec::with_capacity(cells.len());
    for y in 0..SIDE {
        let [a, b, c] = near(y).map(|i| &across[i * SIDE..][..SIDE]);
        out.extend(
            a.iter()
                .zip(b)
                .zip(c)
                .map(|((a, b), c)| ((a + b + c) / 9) as u16),
        );
    }
    out
}

/// The lowest or highest value within `reach` cells of every cell.
fn spread<T: Copy>(cells: &[T], reach: usize, pick: impl Fn(T, T) -> T) -> Vec<T> {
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
        [
            (x + 4.0, y),
            (x + width - 4.0, y + 2.0),
            (x + width, y + height),
            (x, y + height - 2.0),
        ]
        .map(|(x, y)| Point2D {
            x: x / 480.0,
            y: y / 640.0,
        })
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
    use crate::camera::tracker::{SAME_PAGE, SAME_VIEW};
    use crate::pipeline::recipe::Point2D;

    #[test]
    fn a_moved_page_looks_the_same() {
        let sheet = form(1);
        let first = look(&sheet, &corners(45.0, 40.0, 380.0));
        for (x, y, width) in [
            (50.0, 43.0, 380.0),
            (20.0, 60.0, 360.0),
            (90.0, 90.0, 330.0),
        ] {
            let change = first.difference(&look(&sheet, &corners(x, y, width)));
            assert!(change <= SAME_PAGE, "{change} at {x}, {y}");
        }
    }

    #[test]
    fn an_outline_that_is_slightly_off_is_no_change() {
        let sheet = form(1);
        let quad = corners(45.0, 40.0, 380.0);
        let picture = view(&sheet, 60, &quad);
        let off = quad.clone().map(|p| Point2D {
            x: p.x + 0.004,
            y: p.y - 0.004,
        });
        let seen = |quad| super::PageLook::new(picture.as_raw(), 480, 640, 480, quad);
        assert!(seen(&quad).difference(&seen(&off)) <= SAME_PAGE);
    }

    #[test]
    fn an_outline_pulled_off_by_a_folded_corner_is_no_change() {
        let quad = corners(45.0, 40.0, 380.0);
        let picture = view(&form(1), 60, &quad);
        let seen = |quad: &super::Quad| super::PageLook::new(picture.as_raw(), 480, 640, 480, quad);
        for corner in 0..4 {
            let mut off = quad.clone();
            off[corner].x += if corner == 0 || corner == 3 {
                0.04
            } else {
                -0.04
            };
            off[corner].y += if corner < 2 { 0.04 } else { -0.04 };
            let difference = seen(&quad).difference(&seen(&off));
            assert!(difference <= SAME_PAGE, "{difference} at corner {corner}");
        }
    }

    #[test]
    fn a_shadow_moves_but_is_no_other_page() {
        let quad = corners(45.0, 40.0, 380.0);
        let mut picture = view(&form(1), 60, &quad);
        let bare = super::PageLook::new(picture.as_raw(), 480, 640, 480, &quad);
        for (x, y, p) in picture.enumerate_pixels_mut() {
            if x < 200 && y < 330 {
                p.0[0] = (f32::from(p.0[0]) * 0.7) as u8;
            }
        }
        let shaded = super::PageLook::new(picture.as_raw(), 480, 640, 480, &quad);
        assert!(bare.movement(&shaded) > SAME_VIEW);
        assert!(bare.difference(&shaded) <= SAME_PAGE);
    }

    #[test]
    fn an_empty_page_differs_from_a_written_one_only() {
        let quad = corners(45.0, 40.0, 380.0);
        let blank = image::GrayImage::from_pixel(600, 848, image::Luma([238]));
        let empty = look(&blank, &quad);
        assert_eq!(
            empty.difference(&look(&blank, &corners(60.0, 50.0, 360.0))),
            0.0
        );
        assert!(empty.difference(&look(&form(1), &quad)) > 0.9);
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
        assert!(bright.difference(&dim) <= SAME_PAGE);
    }

    #[test]
    fn the_same_form_filled_in_by_someone_else_is_another_page() {
        let quad = corners(45.0, 40.0, 380.0);
        let change = look(&form(1), &quad).difference(&look(&form(2), &quad));
        assert!(change > SAME_PAGE, "{change}");
    }
}
