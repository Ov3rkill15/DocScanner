//! Page outline search built on straight edges rather than closed contours, so a finger, a
//! shadow or a faint stretch of paper edge does not lose the page.
//!
//! 1. shrink and blur the frame, then take its gradient
//! 2. let edge pixels vote for lines (Hough transform, using each pixel's gradient direction)
//! 3. try every four lines that could frame a page and keep the best supported outline
//! 4. fit the four sides again to the exact edge position

/// Long side of the image the search runs on.
const WORK_SIDE: usize = 340;

/// Edge strength limits in gray levels per pixel. The upper limit keeps heavy text from raising
/// the bar above a pale page edge.
const MIN_EDGE: f32 = 1.4;
const MAX_EDGE: f32 = 3.0;

const ANGLES: usize = 180;
const DEGREES_PER_BIN: f32 = 360.0 / ANGLES as f32;
const MAX_LINES: usize = 28;
const SIDE_SAMPLES: usize = 40;
/// A new outline must beat the current one by this much to replace it.
const KNOWN_OUTLINE_GAIN: f32 = 0.25;

struct Gradient {
    width: usize,
    height: usize,
    dx: Vec<f32>,
    dy: Vec<f32>,
    strength: Vec<f32>,
    threshold: f32,
}

/// The line `x * cos + y * sin = offset`; (cos, sin) points from its dark to its bright side.
#[derive(Clone, Copy)]
struct Line {
    cos: f32,
    sin: f32,
    offset: f32,
}

type Corner = (f32, f32);

pub struct Outline {
    /// In input pixels, in outline order.
    pub corners: [Corner; 4],
    /// Share of the least visible side that has an edge under it, 0.0..=1.0.
    pub weakest_side: f32,
}

/// Finds the page outline.
/// `expected` is where the outline was a moment ago, also in input pixels.
pub fn find_outline(
    luma: &[u8],
    width: usize,
    height: usize,
    stride: usize,
    expected: Option<[Corner; 4]>,
) -> Option<Outline> {
    let factor = width.max(height).div_ceil(WORK_SIDE).max(1);
    let gradient = Gradient::new(&shrink(luma, width, height, stride, factor));
    let lines = find_lines(&gradient);
    let expected = expected
        .map(|corners| corners.map(|(x, y)| (x / factor as f32 - 0.5, y / factor as f32 - 0.5)));
    let sides = best_outline(&gradient, &lines, expected.as_ref())?;
    let sides = sides.map(|(line, from, to)| refit(&gradient, line, from, to));
    let corners = [
        intersect(&sides[3], &sides[0])?,
        intersect(&sides[0], &sides[1])?,
        intersect(&sides[1], &sides[2])?,
        intersect(&sides[2], &sides[3])?,
    ];
    let weakest_side = (0..4)
        .map(|i| support(&gradient, &sides[i], corners[i], corners[(i + 1) % 4], 0.04, 0.96))
        .fold(1.0, f32::min);
    Some(Outline {
        corners: corners.map(|(x, y)| ((x + 0.5) * factor as f32, (y + 0.5) * factor as f32)),
        weakest_side,
    })
}

struct Gray {
    width: usize,
    height: usize,
    data: Vec<f32>,
}

fn shrink(luma: &[u8], width: usize, height: usize, stride: usize, factor: usize) -> Gray {
    let (w, h) = (width / factor, height / factor);
    let scale = 1.0 / (factor * factor) as f32;
    let mut sums = vec![0u32; w];
    let mut data = Vec::with_capacity(w * h);
    for y in 0..h {
        sums.fill(0);
        for sy in 0..factor {
            let start = (y * factor + sy) * stride;
            let row = &luma[start..start + w * factor];
            for (sum, block) in sums.iter_mut().zip(row.chunks_exact(factor)) {
                *sum += block.iter().map(|&v| u32::from(v)).sum::<u32>();
            }
        }
        data.extend(sums.iter().map(|&s| s as f32 * scale));
    }
    Gray { width: w, height: h, data }
}

fn blur(image: &Gray) -> Vec<f32> {
    let (w, h) = (image.width, image.height);
    let mut across = image.data.clone();
    for (out, row) in across.chunks_exact_mut(w).zip(image.data.chunks_exact(w)) {
        for (o, v) in out[2..w - 2].iter_mut().zip(row.windows(5)) {
            *o = (v[0] + v[4] + 4.0 * (v[1] + v[3]) + 6.0 * v[2]) / 16.0;
        }
    }
    let mut out = across.clone();
    for y in 2..h - 2 {
        let rows = &across[(y - 2) * w..(y + 3) * w];
        for x in 0..w {
            out[y * w + x] = (rows[x]
                + rows[4 * w + x]
                + 4.0 * (rows[w + x] + rows[3 * w + x])
                + 6.0 * rows[2 * w + x])
                / 16.0;
        }
    }
    out
}

impl Gradient {
    fn new(image: &Gray) -> Self {
        let (w, h) = (image.width, image.height);
        let smooth = blur(image);
        let mut dx = vec![0.0; w * h];
        let mut dy = vec![0.0; w * h];
        let mut strength = vec![0.0; w * h];
        let mut histogram = [0u32; 256];
        for y in 2..h - 2 {
            let above = &smooth[(y - 1) * w..y * w];
            let here = &smooth[y * w..(y + 1) * w];
            let below = &smooth[(y + 1) * w..(y + 2) * w];
            for x in 2..w - 2 {
                let gx = (above[x + 1] - above[x - 1] + below[x + 1] - below[x - 1]
                    + 2.0 * (here[x + 1] - here[x - 1]))
                    / 8.0;
                let gy = (below[x - 1] - above[x - 1] + below[x + 1] - above[x + 1]
                    + 2.0 * (below[x] - above[x]))
                    / 8.0;
                let s = (gx * gx + gy * gy).sqrt();
                let i = y * w + x;
                (dx[i], dy[i], strength[i]) = (gx, gy, s);
                histogram[((s * 8.0) as usize).min(255)] += 1;
            }
        }
        // Edges are the strongest fifth of the image, within fixed limits.
        let target = (w * h) as u32 * 4 / 5;
        let mut seen = 0;
        let level = histogram
            .iter()
            .position(|&n| {
                seen += n;
                seen >= target
            })
            .unwrap_or(255);
        let threshold = (level as f32 / 8.0).clamp(MIN_EDGE, MAX_EDGE);
        Self { width: w, height: h, dx, dy, strength, threshold }
    }

    /// Edge strength at a point if the edge there runs along `line` with the same bright side.
    fn along(&self, line: &Line, x: f32, y: f32) -> Option<f32> {
        if x < 0.0 || y < 0.0 {
            return None;
        }
        let (x, y) = ((x + 0.5) as usize, (y + 0.5) as usize);
        if x >= self.width || y >= self.height {
            return None;
        }
        let i = y * self.width + x;
        let s = self.strength[i];
        let toward = self.dx[i] * line.cos + self.dy[i] * line.sin;
        (s >= self.threshold * 0.7 && toward >= s * 0.88).then_some(s)
    }
}

fn find_lines(g: &Gradient) -> Vec<Line> {
    let (cx, cy) = (g.width as f32 / 2.0, g.height as f32 / 2.0);
    let reach = cx.hypot(cy).ceil();
    // One offset bin covers two pixels.
    let offsets = reach as usize + 2;
    let directions: Vec<(f32, f32)> = (0..ANGLES)
        .map(|a| {
            let (sin, cos) = (a as f32 * DEGREES_PER_BIN).to_radians().sin_cos();
            (cos, sin)
        })
        .collect();

    let mut votes = vec![0.0f32; ANGLES * offsets];
    for y in 2..g.height - 2 {
        for x in 2..g.width - 2 {
            let i = y * g.width + x;
            let s = g.strength[i];
            if s < g.threshold {
                continue;
            }
            let angle = g.dy[i].atan2(g.dx[i]).to_degrees().rem_euclid(360.0);
            let nearest = (angle / DEGREES_PER_BIN + 0.5) as usize;
            // Faint edges count almost as much as strong ones: a page edge is long, not bold.
            let weight = 0.5 + 0.5 * (s / MAX_EDGE).min(1.0);
            for a in [nearest + ANGLES - 1, nearest, nearest + 1] {
                let a = a % ANGLES;
                let (cos, sin) = directions[a];
                let offset = (x as f32 - cx) * cos + (y as f32 - cy) * sin;
                votes[a * offsets + ((offset + reach) / 2.0) as usize] += weight;
            }
        }
    }

    let min_votes = g.width.min(g.height) as f32 * 0.12;
    let mut peaks: Vec<(f32, usize, usize)> = Vec::new();
    for a in 0..ANGLES {
        for o in 0..offsets {
            let v = votes[a * offsets + o];
            if v >= min_votes {
                peaks.push((v, a, o));
            }
        }
    }
    peaks.sort_by(|a, b| b.0.total_cmp(&a.0));

    let mut kept: Vec<(usize, usize)> = Vec::new();
    for (_, a, o) in peaks {
        let is_repeat = kept.iter().any(|&(ka, ko)| {
            let turn = a.abs_diff(ka);
            turn.min(ANGLES - turn) <= 4 && o.abs_diff(ko) <= 3
        });
        if !is_repeat {
            kept.push((a, o));
            if kept.len() == MAX_LINES {
                break;
            }
        }
    }
    kept.into_iter()
        .map(|(a, o)| {
            let (cos, sin) = directions[a];
            let from_center = o as f32 * 2.0 + 1.0 - reach;
            Line { cos, sin, offset: from_center + cx * cos + cy * sin }
        })
        .collect()
}

type Side = (Line, Corner, Corner);

fn best_outline(
    g: &Gradient,
    lines: &[Line],
    expected: Option<&[Corner; 4]>,
) -> Option<[Side; 4]> {
    let (w, h) = (g.width as f32, g.height as f32);
    let distance = |l: &Line| l.offset - w / 2.0 * l.cos - h / 2.0 * l.sin;
    // Opposite sides: nearly parallel and clearly apart.
    let mut pairs: Vec<(Line, Line)> = Vec::new();
    for (i, a) in lines.iter().enumerate() {
        for b in &lines[i + 1..] {
            let dot = a.cos * b.cos + a.sin * b.sin;
            let gap = (distance(a) - dot.signum() * distance(b)).abs();
            if dot.abs() > 0.86 && gap > w.min(h) * 0.2 {
                pairs.push((*a, *b));
            }
        }
    }

    let mut best: Option<(f32, [Side; 4])> = None;
    for (i, (a, c)) in pairs.iter().enumerate() {
        for (b, d) in &pairs[i + 1..] {
            if (a.cos * b.cos + a.sin * b.sin).abs() > 0.57 {
                continue;
            }
            let Some(sides) = frame([a, b, c, d], w, h) else { continue };
            let score = score(g, &sides) * expected.map_or(1.0, |e| familiarity(&sides, e, w.max(h)));
            if score > best.as_ref().map_or(0.0, |(s, _)| *s) {
                best = Some((score, sides));
            }
        }
    }
    best.map(|(_, sides)| sides)
}

/// How much an outline gains for lying where the last one was: full within 3% of the frame,
/// nothing beyond 8%, so a page that really moved is still followed.
fn familiarity(sides: &[Side; 4], expected: &[Corner; 4], frame_side: f32) -> f32 {
    let shift = sides
        .iter()
        .map(|side| expected.iter().map(|&e| length(side.1, e)).fold(f32::MAX, f32::min))
        .fold(0.0, f32::max)
        / frame_side;
    1.0 + KNOWN_OUTLINE_GAIN * ((0.08 - shift) / 0.05).clamp(0.0, 1.0)
}

/// Joins four lines into an outline, if their corners lie in the frame.
fn frame(lines: [&Line; 4], w: f32, h: f32) -> Option<[Side; 4]> {
    let [a, b, c, d] = lines;
    let corners = [intersect(d, a)?, intersect(a, b)?, intersect(b, c)?, intersect(c, d)?];
    let margin = w.max(h) * 0.02;
    let inside = |&(x, y): &Corner| {
        x > -margin && y > -margin && x < w + margin && y < h + margin
    };
    if !corners.iter().all(inside) {
        return None;
    }
    let shortest = (0..4)
        .map(|i| length(corners[i], corners[(i + 1) % 4]))
        .fold(f32::MAX, f32::min);
    (shortest > w.min(h) * 0.18).then(|| {
        [
            (*a, corners[0], corners[1]),
            (*b, corners[1], corners[2]),
            (*c, corners[2], corners[3]),
            (*d, corners[3], corners[0]),
        ]
    })
}

fn score(g: &Gradient, sides: &[Side; 4]) -> f32 {
    let center = sides.iter().fold((0.0, 0.0), |c, s| (c.0 + s.1 .0 / 4.0, c.1 + s.1 .1 / 4.0));
    let (mut total, mut weakest, mut beyond, mut bright_inside) = (0.0, 1.0f32, 0.0, 0);
    for (line, from, to) in sides {
        let support = support(g, line, *from, *to, 0.04, 0.96);
        if support < 0.4 {
            return 0.0;
        }
        total += support / 4.0;
        weakest = weakest.min(support);
        // A page edge stops at the corner; a table edge or a ruled line runs on.
        beyond += (self::support(g, line, *from, *to, -0.2, -0.05)
            + self::support(g, line, *from, *to, 1.05, 1.2))
            / 8.0;
        if center.0 * line.cos + center.1 * line.sin > line.offset {
            bright_inside += 1;
        }
    }
    if total < 0.6 {
        return 0.0;
    }
    let area = (0..4)
        .map(|i| sides[i].1 .0 * sides[i].2 .1 - sides[i].2 .0 * sides[i].1 .1)
        .sum::<f32>()
        .abs()
        / (2.0 * (g.width * g.height) as f32);
    // Paper is either lighter or darker than the table on every side.
    let same_side = match bright_inside {
        4 => 1.0,
        0 | 3 => 0.85,
        _ => 0.7,
    };
    (0.6 * total + 0.4 * weakest - 0.2 * beyond) * (0.5 + 0.5 * area.min(1.0).sqrt()) * same_side
}

/// Share of the stretch between two positions on a side that has a matching edge under it.
fn support(g: &Gradient, line: &Line, from: Corner, to: Corner, start: f32, end: f32) -> f32 {
    let samples = ((end - start) * SIDE_SAMPLES as f32).ceil() as usize;
    let hits = (0..samples)
        .filter(|&i| {
            let t = start + (end - start) * (i as f32 + 0.5) / samples as f32;
            let (x, y) = (from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t);
            [0.0, 1.5, -1.5, 3.0, -3.0]
                .iter()
                .any(|d| g.along(line, x + line.cos * d, y + line.sin * d).is_some())
        })
        .count();
    hits as f32 / samples as f32
}

/// Moves a side onto the exact edge: finds the strongest point across the edge at many places
/// and fits a line through them, ignoring places that disagree.
fn refit(g: &Gradient, line: Line, from: Corner, to: Corner) -> Line {
    let mut current = line;
    let mut points: Vec<Corner> = Vec::with_capacity(SIDE_SAMPLES);
    for i in 0..SIDE_SAMPLES {
        let t = 0.04 + 0.92 * i as f32 / (SIDE_SAMPLES - 1) as f32;
        let (x, y) = (from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t);
        let at = |d: f32| g.along(&line, x + line.cos * d, y + line.sin * d).unwrap_or(0.0);
        let (mut peak, mut peak_strength) = (0.0, 0.0);
        for step in -8..=8 {
            let d = step as f32 * 0.5;
            if at(d) > peak_strength {
                (peak, peak_strength) = (d, at(d));
            }
        }
        if peak_strength == 0.0 {
            continue;
        }
        let (mut weight, mut moment) = (0.0, 0.0);
        for step in -4..=4 {
            let d = peak + step as f32 * 0.5;
            let s = at(d);
            weight += s;
            moment += s * d;
        }
        // `along` reads the nearest pixel, so measure from that grid on average.
        let d = moment / weight;
        points.push((x + line.cos * d, y + line.sin * d));
    }
    for tolerance in [3.0, 1.2] {
        points.retain(|p| (p.0 * current.cos + p.1 * current.sin - current.offset).abs() < tolerance);
        if points.len() < SIDE_SAMPLES / 4 {
            break;
        }
        current = fit(&points, &current);
    }
    current
}

/// Least squares line through points, keeping the bright side of `like`.
fn fit(points: &[Corner], like: &Line) -> Line {
    let n = points.len() as f32;
    let mx = points.iter().map(|p| p.0).sum::<f32>() / n;
    let my = points.iter().map(|p| p.1).sum::<f32>() / n;
    let (mut xx, mut xy, mut yy) = (0.0, 0.0, 0.0);
    for p in points {
        let (x, y) = (p.0 - mx, p.1 - my);
        xx += x * x;
        xy += x * y;
        yy += y * y;
    }
    let along = 0.5 * (2.0 * xy).atan2(xx - yy);
    let (mut cos, mut sin) = (-along.sin(), along.cos());
    if cos * like.cos + sin * like.sin < 0.0 {
        (cos, sin) = (-cos, -sin);
    }
    Line { cos, sin, offset: mx * cos + my * sin }
}

fn intersect(a: &Line, b: &Line) -> Option<Corner> {
    let det = a.cos * b.sin - a.sin * b.cos;
    (det.abs() > 0.2).then(|| {
        (
            (a.offset * b.sin - b.offset * a.sin) / det,
            (a.cos * b.offset - b.cos * a.offset) / det,
        )
    })
}

fn length(a: Corner, b: Corner) -> f32 {
    (a.0 - b.0).hypot(a.1 - b.1)
}
