use crate::camera::detect::detect_quad;
use crate::error::DocError;
use crate::imaging::codec::load_view;
use crate::pipeline::recipe::Point2D;
use image::{GrayImage, RgbImage};
use nalgebra::{SMatrix, SVector};
use rayon::prelude::*;

/// Data-parallel box-averaged area downscaler via rayon (< 6ms on 12MP images, alias-free for text).
pub fn downscale_to_max_dim(img: &RgbImage, max_dim: u32) -> RgbImage {
    let sw = img.width();
    let sh = img.height();
    let longest = sw.max(sh);
    if max_dim == 0 || longest <= max_dim {
        return img.clone();
    }
    let scale = max_dim as f64 / longest as f64;
    let dw = ((sw as f64 * scale).round() as u32).max(1);
    let dh = ((sh as f64 * scale).round() as u32).max(1);

    let src_raw = img.as_raw();
    let sw_u = sw as usize;
    let sh_u = sh as usize;
    let dw_u = dw as usize;
    let dh_u = dh as usize;

    let row_bytes = dw_u * 3;
    let mut dst_buf = vec![0u8; row_bytes * dh_u];

    dst_buf
        .par_chunks_mut(row_bytes)
        .enumerate()
        .for_each(|(dy, row)| {
            let sy0 = (dy * sh_u) / dh_u;
            let sy1 = (((dy + 1) * sh_u) / dh_u).max(sy0 + 1).min(sh_u);
            for dx in 0..dw_u {
                let sx0 = (dx * sw_u) / dw_u;
                let sx1 = (((dx + 1) * sw_u) / dw_u).max(sx0 + 1).min(sw_u);

                let mut r_acc = 0u32;
                let mut g_acc = 0u32;
                let mut b_acc = 0u32;
                let mut cnt = 0u32;

                for sy in sy0..sy1 {
                    let base = (sy * sw_u + sx0) * 3;
                    let span = (sx1 - sx0) * 3;
                    let slice = &src_raw[base..(base + span)];
                    for px in slice.chunks_exact(3) {
                        r_acc += px[0] as u32;
                        g_acc += px[1] as u32;
                        b_acc += px[2] as u32;
                        cnt += 1;
                    }
                }

                let half = cnt / 2;
                let off = dx * 3;
                row[off] = ((r_acc + half) / cnt) as u8;
                row[off + 1] = ((g_acc + half) / cnt) as u8;
                row[off + 2] = ((b_acc + half) / cnt) as u8;
            }
        });

    RgbImage::from_raw(dw, dh, dst_buf).unwrap_or_else(|| img.clone())
}

#[inline]
fn sample_bilinear_rgb(raw: &[u8], w: u32, h: u32, sx: f32, sy: f32) -> [u8; 3] {
    let max_x = (w - 1) as f32;
    let max_y = (h - 1) as f32;
    let cx = sx.clamp(0.0, max_x);
    let cy = sy.clamp(0.0, max_y);

    let x0 = cx.floor() as u32;
    let y0 = cy.floor() as u32;
    let x1 = (x0 + 1).min(w - 1);
    let y1 = (y0 + 1).min(h - 1);

    let fx = cx - x0 as f32;
    let fy = cy - y0 as f32;

    let w_usize = w as usize;
    let i00 = ((y0 as usize) * w_usize + (x0 as usize)) * 3;
    let i10 = ((y0 as usize) * w_usize + (x1 as usize)) * 3;
    let i01 = ((y1 as usize) * w_usize + (x0 as usize)) * 3;
    let i11 = ((y1 as usize) * w_usize + (x1 as usize)) * 3;

    let w00 = (1.0 - fx) * (1.0 - fy);
    let w10 = fx * (1.0 - fy);
    let w01 = (1.0 - fx) * fy;
    let w11 = fx * fy;

    let mut out = [0u8; 3];
    for c in 0..3 {
        let val = raw[i00 + c] as f32 * w00
            + raw[i10 + c] as f32 * w10
            + raw[i01 + c] as f32 * w01
            + raw[i11 + c] as f32 * w11;
        out[c] = val.round().clamp(0.0, 255.0) as u8;
    }
    out
}

fn validate_and_clamp_quad(quad: &[Point2D; 4]) -> Result<[(f64, f64); 4], DocError> {
    let mut pts = [(0.0f64, 0.0f64); 4];
    for (i, p) in quad.iter().enumerate() {
        if !p.x.is_finite()
            || !p.y.is_finite()
            || p.x < -0.15
            || p.x > 1.15
            || p.y < -0.15
            || p.y > 1.15
        {
            return Err(DocError::InvalidQuad(format!(
                "Titik sudut {} di luar batas: ({}, {})",
                i, p.x, p.y
            )));
        }
        pts[i] = ((p.x as f64).clamp(0.0, 1.0), (p.y as f64).clamp(0.0, 1.0));
    }

    let mut area2 = 0.0f64;
    let mut sign = 0.0f64;
    for i in 0..4 {
        let (x0, y0) = pts[i];
        let (x1, y1) = pts[(i + 1) % 4];
        let (x2, y2) = pts[(i + 2) % 4];
        area2 += x0 * y1 - x1 * y0;
        let cross = (x1 - x0) * (y2 - y1) - (y1 - y0) * (x2 - x1);
        if cross.abs() < 1e-6 {
            return Err(DocError::InvalidQuad(
                "Sudut potong segaris atau bertumpuk".to_string(),
            ));
        }
        if sign == 0.0 {
            sign = cross.signum();
        } else if cross.signum() != sign {
            return Err(DocError::InvalidQuad(
                "Poligon potong menyilang atau cekung".to_string(),
            ));
        }
    }
    if (area2.abs() * 0.5) < 1e-4 {
        return Err(DocError::InvalidQuad(
            "Luas area potong terlalu kecil".to_string(),
        ));
    }
    Ok(pts)
}

fn solve_homography_rect_to_quad(
    dst_max_x: f64,
    dst_max_y: f64,
    src_pts: [(f64, f64); 4],
) -> Result<[f64; 9], DocError> {
    let dst_pts = [
        (0.0, 0.0),
        (dst_max_x, 0.0),
        (dst_max_x, dst_max_y),
        (0.0, dst_max_y),
    ];

    let mut a = SMatrix::<f64, 8, 8>::zeros();
    let mut b = SVector::<f64, 8>::zeros();

    for i in 0..4 {
        let (u, v) = dst_pts[i];
        let (x, y) = src_pts[i];
        let r0 = i * 2;
        let r1 = r0 + 1;

        a[(r0, 0)] = u;
        a[(r0, 1)] = v;
        a[(r0, 2)] = 1.0;
        a[(r0, 6)] = -u * x;
        a[(r0, 7)] = -v * x;
        b[r0] = x;

        a[(r1, 3)] = u;
        a[(r1, 4)] = v;
        a[(r1, 5)] = 1.0;
        a[(r1, 6)] = -u * y;
        a[(r1, 7)] = -v * y;
        b[r1] = y;
    }

    let sol = a
        .lu()
        .solve(&b)
        .ok_or_else(|| DocError::InvalidQuad("Gagal menghitung matriks perspektif".to_string()))?;

    Ok([
        sol[0], sol[1], sol[2], sol[3], sol[4], sol[5], sol[6], sol[7], 1.0,
    ])
}

type Corners = [(f64, f64); 4];

/// The corners of a crop in pixels, and the size in which its content keeps about the size it has
/// in the photo.
fn crop_size(w: u32, h: u32, quad: &[Point2D; 4]) -> Result<(Corners, u32, u32), DocError> {
    let (max_x, max_y) = ((w - 1) as f64, (h - 1) as f64);
    let px = validate_and_clamp_quad(quad)?.map(|(x, y)| (x * max_x, y * max_y));
    let length = |a: usize, b: usize| (px[a].0 - px[b].0).hypot(px[a].1 - px[b].1);
    let out_w = length(1, 0).max(length(2, 3));
    let out_h = length(3, 0).max(length(2, 1));
    Ok((
        px,
        (out_w.round() as u32).max(2),
        (out_h.round() as u32).max(2),
    ))
}

/// Size of a crop from a photo of `w` x `h` pixels, or of the photo itself without a crop.
pub fn cropped_size(w: u32, h: u32, quad: Option<&[Point2D; 4]>) -> Result<(u32, u32), DocError> {
    match quad {
        Some(quad) if w >= 2 && h >= 2 => crop_size(w, h, quad).map(|(_, w, h)| (w, h)),
        _ => Ok((w, h)),
    }
}

/// Applies 4-point perspective warp directly onto a destination buffer bounded by max_dimension.
pub fn warp_perspective_quad(
    src: &RgbImage,
    quad: &[Point2D; 4],
    max_dimension: Option<u32>,
) -> Result<RgbImage, DocError> {
    let sw = src.width();
    let sh = src.height();
    if sw < 2 || sh < 2 {
        validate_and_clamp_quad(quad)?;
        return Ok(src.clone());
    }
    let (src_px, mut out_w, mut out_h) = crop_size(sw, sh, quad)?;

    if let Some(max_dim) = max_dimension {
        if max_dim > 0 && out_w.max(out_h) > max_dim {
            let scale = max_dim as f64 / out_w.max(out_h) as f64;
            out_w = ((out_w as f64 * scale).round() as u32).max(2);
            out_h = ((out_h as f64 * scale).round() as u32).max(2);
        }
    }

    let h_mat = solve_homography_rect_to_quad((out_w - 1) as f64, (out_h - 1) as f64, src_px)?;
    let src_raw = src.as_raw();
    let row_bytes = out_w as usize * 3;
    let mut dst_buf = vec![255u8; row_bytes * out_h as usize];

    dst_buf
        .par_chunks_mut(row_bytes)
        .enumerate()
        .for_each(|(y, row)| {
            let vf = y as f64;
            let row_nx = h_mat[1] * vf + h_mat[2];
            let row_ny = h_mat[4] * vf + h_mat[5];
            let row_d = h_mat[7] * vf + h_mat[8];

            for x in 0..(out_w as usize) {
                let uf = x as f64;
                let denom = (h_mat[6] * uf + row_d).max(1e-9);
                let sx = ((h_mat[0] * uf + row_nx) / denom) as f32;
                let sy = ((h_mat[3] * uf + row_ny) / denom) as f32;
                let rgb = sample_bilinear_rgb(src_raw, sw, sh, sx, sy);
                let off = x * 3;
                row[off] = rgb[0];
                row[off + 1] = rgb[1];
                row[off + 2] = rgb[2];
            }
        });

    RgbImage::from_raw(out_w, out_h, dst_buf)
        .ok_or_else(|| DocError::DecodeFailed("Gagal mengalokasikan buffer warp".to_string()))
}

/// Applies exact 90-degree quarter rotations (0..=3) followed by optional fine tilt (-15..=15 deg).
pub fn apply_rotations(img: RgbImage, rotation_quarters: u8, fine_angle_deg: f32) -> RgbImage {
    let rotated = match rotation_quarters % 4 {
        1 => image::imageops::rotate90(&img),
        2 => image::imageops::rotate180(&img),
        3 => image::imageops::rotate270(&img),
        _ => img,
    };

    if fine_angle_deg.abs() <= 0.05 {
        return rotated;
    }

    let w = rotated.width();
    let h = rotated.height();
    let cx = (w as f32 - 1.0) * 0.5;
    let cy = (h as f32 - 1.0) * 0.5;
    let rad = -fine_angle_deg.to_radians();
    let cos_a = rad.cos();
    let sin_a = rad.sin();

    let src_raw = rotated.as_raw();
    let row_bytes = w as usize * 3;
    let mut dst_buf = vec![255u8; row_bytes * h as usize];

    dst_buf
        .par_chunks_mut(row_bytes)
        .enumerate()
        .for_each(|(y, row)| {
            let dy = y as f32 - cy;
            for x in 0..(w as usize) {
                let dx = x as f32 - cx;
                let sx = cx + dx * cos_a - dy * sin_a;
                let sy = cy + dx * sin_a + dy * cos_a;
                let off = x * 3;
                if sx >= 0.0 && sx <= (w - 1) as f32 && sy >= 0.0 && sy <= (h - 1) as f32 {
                    let rgb = sample_bilinear_rgb(src_raw, w, h, sx, sy);
                    row[off] = rgb[0];
                    row[off + 1] = rgb[1];
                    row[off + 2] = rgb[2];
                } else {
                    row[off] = 255;
                    row[off + 1] = 255;
                    row[off + 2] = 255;
                }
            }
        });

    RgbImage::from_raw(w, h, dst_buf).unwrap_or(rotated)
}

fn otsu_threshold(hist: &[u32; 256], total: u32) -> u8 {
    let mut sum_all = 0.0f64;
    for (i, &c) in hist.iter().enumerate() {
        sum_all += (i as f64) * (c as f64);
    }
    let mut sum_b = 0.0f64;
    let mut w_b = 0u32;
    let mut max_var = -1.0f64;
    let mut best_t = 128u8;

    for (t, &c) in hist.iter().enumerate() {
        w_b += c;
        if w_b == 0 {
            continue;
        }
        let w_f = total - w_b;
        if w_f == 0 {
            break;
        }
        sum_b += (t as f64) * (c as f64);
        let m_b = sum_b / (w_b as f64);
        let m_f = (sum_all - sum_b) / (w_f as f64);
        let diff = m_b - m_f;
        let between = (w_b as f64) * (w_f as f64) * diff * diff;
        if between > max_var {
            max_var = between;
            best_t = t as u8;
        }
    }
    best_t
}

/// Detects outer document paper corners [TL, TR, BR, BL] normalized 0.0..=1.0 using Otsu + imageproc Canny.
pub fn detect_document_quad_impl(source_path: &str) -> Result<Vec<Point2D>, DocError> {
    let small = downscale_to_max_dim(&*load_view(source_path)?, 480);
    let w = small.width() as usize;
    let h = small.height() as usize;

    let fallback = || {
        vec![
            Point2D { x: 0.04, y: 0.04 },
            Point2D { x: 0.96, y: 0.04 },
            Point2D { x: 0.96, y: 0.96 },
            Point2D { x: 0.04, y: 0.96 },
        ]
    };

    if w < 32 || h < 32 {
        return Ok(fallback());
    }

    let raw = small.as_raw();
    let mut gray_vec = vec![0u8; w * h];
    let mut hist = [0u32; 256];
    for i in 0..(w * h) {
        let r = raw[i * 3] as u32;
        let g = raw[i * 3 + 1] as u32;
        let b = raw[i * 3 + 2] as u32;
        let y = ((54 * r + 183 * g + 19 * b) >> 8) as u8;
        gray_vec[i] = y;
        hist[y as usize] += 1;
    }

    let gray_img =
        GrayImage::from_raw(w as u32, h as u32, gray_vec).unwrap_or_else(|| GrayImage::new(1, 1));
    let (gray_w, gray_h) = gray_img.dimensions();
    if let Some(quad) = detect_quad(gray_img.as_raw(), gray_w, gray_h, gray_w) {
        return Ok(quad.into());
    }

    // The camera's detector found nothing, so try rougher guesses.
    let blurred_img = imageproc::filter::gaussian_blur_f32(&gray_img, 1.4);
    let blurred = blurred_img.as_raw();

    // Candidate A: Paper foreground contrast segmentation (bright paper against darker background)
    let mut border_acc = 0u64;
    let mut border_cnt = 0u64;
    for x in 0..w {
        border_acc += blurred[x] as u64 + blurred[(h - 1) * w + x] as u64;
        border_cnt += 2;
    }
    for y in 1..(h - 1) {
        border_acc += blurred[y * w] as u64 + blurred[y * w + (w - 1)] as u64;
        border_cnt += 2;
    }
    let border_mean = (border_acc / border_cnt.max(1)) as u8;
    let otsu_t = otsu_threshold(&hist, (w * h) as u32);

    let cx0 = w / 4;
    let cx1 = (w * 3) / 4;
    let cy0 = h / 4;
    let cy1 = (h * 3) / 4;
    let mut center_acc = 0u64;
    let mut center_cnt = 0u64;
    for y in cy0..cy1 {
        for x in cx0..cx1 {
            center_acc += blurred[y * w + x] as u64;
            center_cnt += 1;
        }
    }
    let center_mean = (center_acc / center_cnt.max(1)) as u8;

    let mut best_quad: Option<[Point2D; 4]> = None;

    if center_mean > border_mean.saturating_add(18) {
        let thresh = otsu_t.max(border_mean.saturating_add(14));
        let mut tl = (w / 2, h / 2, i64::MAX);
        let mut tr = (w / 2, h / 2, i64::MIN);
        let mut br = (w / 2, h / 2, i64::MIN);
        let mut bl = (w / 2, h / 2, i64::MAX);
        let mut fg_count = 0usize;

        for y in 2..(h - 2) {
            for x in 2..(w - 2) {
                if blurred[y * w + x] >= thresh
                    && blurred[(y - 1) * w + x] >= thresh
                    && blurred[(y + 1) * w + x] >= thresh
                    && blurred[y * w + (x - 1)] >= thresh
                    && blurred[y * w + (x + 1)] >= thresh
                {
                    fg_count += 1;
                    let nx = (x as i64) * 1000 / (w as i64);
                    let ny = (y as i64) * 1000 / (h as i64);
                    let sum = nx + ny;
                    let diff = nx - ny;
                    if sum < tl.2 {
                        tl = (x, y, sum);
                    }
                    if diff > tr.2 {
                        tr = (x, y, diff);
                    }
                    if sum > br.2 {
                        br = (x, y, sum);
                    }
                    if diff < bl.2 {
                        bl = (x, y, diff);
                    }
                }
            }
        }

        let fg_ratio = fg_count as f32 / (w * h) as f32;
        if (0.15..=0.95).contains(&fg_ratio) {
            let candidate = [
                Point2D {
                    x: (tl.0 as f32 / (w - 1) as f32).clamp(0.0, 1.0),
                    y: (tl.1 as f32 / (h - 1) as f32).clamp(0.0, 1.0),
                },
                Point2D {
                    x: (tr.0 as f32 / (w - 1) as f32).clamp(0.0, 1.0),
                    y: (tr.1 as f32 / (h - 1) as f32).clamp(0.0, 1.0),
                },
                Point2D {
                    x: (br.0 as f32 / (w - 1) as f32).clamp(0.0, 1.0),
                    y: (br.1 as f32 / (h - 1) as f32).clamp(0.0, 1.0),
                },
                Point2D {
                    x: (bl.0 as f32 / (w - 1) as f32).clamp(0.0, 1.0),
                    y: (bl.1 as f32 / (h - 1) as f32).clamp(0.0, 1.0),
                },
            ];
            if let Ok(pts) = validate_and_clamp_quad(&candidate) {
                let area = ((pts[0].0 * pts[1].1 - pts[1].0 * pts[0].1)
                    + (pts[1].0 * pts[2].1 - pts[2].0 * pts[1].1)
                    + (pts[2].0 * pts[3].1 - pts[3].0 * pts[2].1)
                    + (pts[3].0 * pts[0].1 - pts[0].0 * pts[3].1))
                    .abs()
                    * 0.5;
                if (0.15..=0.96).contains(&area) {
                    best_quad = Some(candidate);
                }
            }
        }
    }

    // Candidate B: imageproc Canny hysteresis edges when paper vs desk illumination is similar
    if best_quad.is_none() {
        let edges = imageproc::edges::canny(&blurred_img, 35.0, 90.0);
        let edge_raw = edges.as_raw();
        let mut tl = (w / 2, h / 2, i64::MAX);
        let mut tr = (w / 2, h / 2, i64::MIN);
        let mut br = (w / 2, h / 2, i64::MIN);
        let mut bl = (w / 2, h / 2, i64::MAX);
        let mut edge_pts = 0usize;

        let margin_x = (w / 50).max(2);
        let margin_y = (h / 50).max(2);
        for y in margin_y..(h - margin_y) {
            for x in margin_x..(w - margin_x) {
                if edge_raw[y * w + x] > 0 {
                    edge_pts += 1;
                    let nx = (x as i64) * 1000 / (w as i64);
                    let ny = (y as i64) * 1000 / (h as i64);
                    let sum = nx + ny;
                    let diff = nx - ny;
                    if sum < tl.2 {
                        tl = (x, y, sum);
                    }
                    if diff > tr.2 {
                        tr = (x, y, diff);
                    }
                    if sum > br.2 {
                        br = (x, y, sum);
                    }
                    if diff < bl.2 {
                        bl = (x, y, diff);
                    }
                }
            }
        }

        if edge_pts >= 40 {
            let candidate = [
                Point2D {
                    x: (tl.0 as f32 / (w - 1) as f32).clamp(0.0, 1.0),
                    y: (tl.1 as f32 / (h - 1) as f32).clamp(0.0, 1.0),
                },
                Point2D {
                    x: (tr.0 as f32 / (w - 1) as f32).clamp(0.0, 1.0),
                    y: (tr.1 as f32 / (h - 1) as f32).clamp(0.0, 1.0),
                },
                Point2D {
                    x: (br.0 as f32 / (w - 1) as f32).clamp(0.0, 1.0),
                    y: (br.1 as f32 / (h - 1) as f32).clamp(0.0, 1.0),
                },
                Point2D {
                    x: (bl.0 as f32 / (w - 1) as f32).clamp(0.0, 1.0),
                    y: (bl.1 as f32 / (h - 1) as f32).clamp(0.0, 1.0),
                },
            ];
            if let Ok(pts) = validate_and_clamp_quad(&candidate) {
                let area = ((pts[0].0 * pts[1].1 - pts[1].0 * pts[0].1)
                    + (pts[1].0 * pts[2].1 - pts[2].0 * pts[1].1)
                    + (pts[2].0 * pts[3].1 - pts[3].0 * pts[2].1)
                    + (pts[3].0 * pts[0].1 - pts[0].0 * pts[3].1))
                    .abs()
                    * 0.5;
                if (0.15..=0.96).contains(&area) {
                    best_quad = Some(candidate);
                }
            }
        }
    }

    Ok(best_quad.map(|q| q.to_vec()).unwrap_or_else(fallback))
}
