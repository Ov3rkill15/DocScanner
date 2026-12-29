use crate::pipeline::recipe::DocumentFilter;
use image::RgbImage;
use rayon::prelude::*;

#[inline]
fn bt709_luma(r: u8, g: u8, b: u8) -> u8 {
    (((54u32 * r as u32) + (183u32 * g as u32) + (19u32 * b as u32)) >> 8) as u8
}

/// Applies one of the 5 DocScanner v2 document enhancement filters in parallel via rayon.
pub fn apply_document_filter(img: &RgbImage, filter: DocumentFilter) -> RgbImage {
    match filter {
        DocumentFilter::Original => img.clone(),
        DocumentFilter::Grayscale => apply_grayscale(img),
        DocumentFilter::ShadowRemoval => apply_shadow_removal(img),
        DocumentFilter::BwPro => apply_sauvola_bw_pro(img),
        DocumentFilter::MagicColor => apply_magic_color(img),
    }
}

fn apply_grayscale(img: &RgbImage) -> RgbImage {
    let w = img.width();
    let h = img.height();
    let mut out = img.as_raw().clone();
    out.par_chunks_mut(3).for_each(|px| {
        let y = bt709_luma(px[0], px[1], px[2]);
        px[0] = y;
        px[1] = y;
        px[2] = y;
    });
    RgbImage::from_raw(w, h, out).unwrap_or_else(|| img.clone())
}

/// Estimates smooth paper illumination background at 1/8 scale using morphological dilation + box blur,
/// then normalizes RGB channels to eliminate cast shadows while keeping ink crisp.
fn apply_shadow_removal(img: &RgbImage) -> RgbImage {
    let w = img.width() as usize;
    let h = img.height() as usize;
    if w < 8 || h < 8 {
        return img.clone();
    }

    let sw = (w / 8).max(4);
    let sh = (h / 8).max(4);
    let src_raw = img.as_raw();

    // Downsampled max-pooled luminance (captures local paper brightness rather than thin dark ink)
    let mut small_l = vec![0u8; sw * sh];
    for sy in 0..sh {
        let y0 = (sy * h) / sh;
        let y1 = (((sy + 1) * h) / sh).max(y0 + 1).min(h);
        for sx in 0..sw {
            let x0 = (sx * w) / sw;
            let x1 = (((sx + 1) * w) / sw).max(x0 + 1).min(w);
            let mut max_y = 0u8;
            let step_y = ((y1 - y0) / 2).max(1);
            let step_x = ((x1 - x0) / 2).max(1);
            let mut yy = y0;
            while yy < y1 {
                let mut xx = x0;
                while xx < x1 {
                    let idx = (yy * w + xx) * 3;
                    let lum = bt709_luma(src_raw[idx], src_raw[idx + 1], src_raw[idx + 2]);
                    if lum > max_y {
                        max_y = lum;
                    }
                    xx += step_x;
                }
                yy += step_y;
            }
            small_l[sy * sw + sx] = max_y;
        }
    }

    // Separable morphological dilation to bridge wider bold headings/stamps
    let rad = (sw.min(sh) / 18).clamp(2, 10);
    let mut dil_h = vec![0u8; sw * sh];
    for sy in 0..sh {
        for sx in 0..sw {
            let x0 = sx.saturating_sub(rad);
            let x1 = (sx + rad).min(sw - 1);
            let mut m = 0u8;
            for xx in x0..=x1 {
                m = m.max(small_l[sy * sw + xx]);
            }
            dil_h[sy * sw + sx] = m;
        }
    }
    let mut dil_hv = vec![0u8; sw * sh];
    for sy in 0..sh {
        let y0 = sy.saturating_sub(rad);
        let y1 = (sy + rad).min(sh - 1);
        for sx in 0..sw {
            let mut m = 0u8;
            for yy in y0..=y1 {
                m = m.max(dil_h[yy * sw + sx]);
            }
            dil_hv[sy * sw + sx] = m;
        }
    }

    // Separable box blur so illumination field is smooth and halo-free
    let blur_r = (rad + 1).clamp(2, 10);
    let mut blur_h = vec![0.0f32; sw * sh];
    for sy in 0..sh {
        for sx in 0..sw {
            let x0 = sx.saturating_sub(blur_r);
            let x1 = (sx + blur_r).min(sw - 1);
            let mut sum = 0u32;
            for xx in x0..=x1 {
                sum += dil_hv[sy * sw + xx] as u32;
            }
            blur_h[sy * sw + sx] = sum as f32 / ((x1 - x0 + 1) as f32);
        }
    }
    let mut bg_small = vec![0.0f32; sw * sh];
    for sy in 0..sh {
        let y0 = sy.saturating_sub(blur_r);
        let y1 = (sy + blur_r).min(sh - 1);
        for sx in 0..sw {
            let mut sum = 0.0f32;
            for yy in y0..=y1 {
                sum += blur_h[yy * sw + sx];
            }
            bg_small[sy * sw + sx] = sum / ((y1 - y0 + 1) as f32);
        }
    }

    let row_bytes = w * 3;
    let mut out = vec![0u8; row_bytes * h];
    let scale_x = (sw - 1) as f32 / (w - 1).max(1) as f32;
    let scale_y = (sh - 1) as f32 / (h - 1).max(1) as f32;

    out.par_chunks_mut(row_bytes)
        .enumerate()
        .for_each(|(y, dst_row)| {
            let gy = (y as f32 * scale_y).clamp(0.0, (sh - 1) as f32);
            let gy0 = gy.floor() as usize;
            let gy1 = (gy0 + 1).min(sh - 1);
            let fy = gy - gy0 as f32;
            let src_row_off = y * row_bytes;

            for x in 0..w {
                let gx = (x as f32 * scale_x).clamp(0.0, (sw - 1) as f32);
                let gx0 = gx.floor() as usize;
                let gx1 = (gx0 + 1).min(sw - 1);
                let fx = gx - gx0 as f32;

                let b00 = bg_small[gy0 * sw + gx0];
                let b10 = bg_small[gy0 * sw + gx1];
                let b01 = bg_small[gy1 * sw + gx0];
                let b11 = bg_small[gy1 * sw + gx1];
                let bg =
                    (b00 * (1.0 - fx) + b10 * fx) * (1.0 - fy) + (b01 * (1.0 - fx) + b11 * fx) * fy;

                let gain = 246.0 / bg.max(24.0);
                let off = x * 3;
                for c in 0..3 {
                    let v = (src_raw[src_row_off + off + c] as f32 * gain)
                        .round()
                        .clamp(0.0, 255.0) as u8;
                    dst_row[off + c] = v;
                }
            }
        });

    RgbImage::from_raw(w as u32, h as u32, out).unwrap_or_else(|| img.clone())
}

/// Sauvola integral-image adaptive thresholding (BwPro) with soft anti-aliased stroke edges.
fn apply_sauvola_bw_pro(img: &RgbImage) -> RgbImage {
    let w = img.width() as usize;
    let h = img.height() as usize;
    if w == 0 || h == 0 {
        return img.clone();
    }

    let raw = img.as_raw();
    let mut luma = vec![0u8; w * h];
    luma.par_iter_mut().enumerate().for_each(|(i, out_y)| {
        let off = i * 3;
        *out_y = bt709_luma(raw[off], raw[off + 1], raw[off + 2]);
    });

    let stride = w + 1;
    let mut integral = vec![0u64; stride * (h + 1)];
    let mut integral_sq = vec![0u64; stride * (h + 1)];

    for y in 0..h {
        let mut row_sum = 0u64;
        let mut row_sq = 0u64;
        let prev_off = y * stride;
        let cur_off = (y + 1) * stride;
        let luma_off = y * w;
        for x in 0..w {
            let v = luma[luma_off + x] as u64;
            row_sum += v;
            row_sq += v * v;
            integral[cur_off + x + 1] = integral[prev_off + x + 1] + row_sum;
            integral_sq[cur_off + x + 1] = integral_sq[prev_off + x + 1] + row_sq;
        }
    }

    let radius = (w.min(h) / 40).clamp(12, 32);
    let k = 0.20f32;
    let aa_band = 5.0f32;
    let row_bytes = w * 3;
    let mut out = vec![255u8; row_bytes * h];

    out.par_chunks_mut(row_bytes)
        .enumerate()
        .for_each(|(y, dst_row)| {
            let y0 = y.saturating_sub(radius);
            let y1 = (y + radius + 1).min(h);
            let r0 = y0 * stride;
            let r1 = y1 * stride;
            let luma_row = &luma[(y * w)..((y + 1) * w)];

            for x in 0..w {
                let x0 = x.saturating_sub(radius);
                let x1 = (x + radius + 1).min(w);
                let count = ((x1 - x0) * (y1 - y0)) as f32;

                let sum = (integral[r1 + x1] + integral[r0 + x0]
                    - integral[r0 + x1]
                    - integral[r1 + x0]) as f32;
                let sum_sq = (integral_sq[r1 + x1] + integral_sq[r0 + x0]
                    - integral_sq[r0 + x1]
                    - integral_sq[r1 + x0]) as f32;

                let mu = sum / count;
                let var = (sum_sq / count - mu * mu).max(0.0);
                let sigma = var.sqrt();
                let thresh = mu * (1.0 + k * (sigma / 128.0 - 1.0));

                let px = luma_row[x] as f32;
                let val = if px <= thresh - aa_band {
                    0u8
                } else if px >= thresh + aa_band {
                    255u8
                } else {
                    (((px - (thresh - aa_band)) / (2.0 * aa_band)) * 255.0)
                        .round()
                        .clamp(0.0, 255.0) as u8
                };

                let off = x * 3;
                dst_row[off] = val;
                dst_row[off + 1] = val;
                dst_row[off + 2] = val;
            }
        });

    RgbImage::from_raw(w as u32, h as u32, out).unwrap_or_else(|| img.clone())
}

/// Magic Color: shadow illumination normalization + percentile black/white stretch + 1.18x chroma + 3x3 unsharp.
fn apply_magic_color(img: &RgbImage) -> RgbImage {
    let norm = apply_shadow_removal(img);
    let w = norm.width() as usize;
    let h = norm.height() as usize;
    if w < 3 || h < 3 {
        return norm;
    }

    let raw = norm.as_raw();
    let total_px = (w * h) as u32;
    let mut hist = [0u32; 256];
    for px in raw.chunks_exact(3) {
        hist[bt709_luma(px[0], px[1], px[2]) as usize] += 1;
    }

    let p02_target = (total_px as f32 * 0.02) as u32;
    let p96_target = (total_px as f32 * 0.96) as u32;
    let mut acc = 0u32;
    let mut black_pt = 0u8;
    let mut white_pt = 250u8;
    let mut found_black = false;
    for (i, &c) in hist.iter().enumerate() {
        acc += c;
        if !found_black && acc >= p02_target {
            black_pt = (i as u8).min(90);
            found_black = true;
        }
        if acc >= p96_target {
            white_pt = (i as u8).max(black_pt.saturating_add(40));
            break;
        }
    }

    let span = (white_pt as f32 - black_pt as f32).max(24.0);
    let mut stretched = raw.clone();
    stretched.par_chunks_mut(3).for_each(|px| {
        let r = ((px[0] as f32 - black_pt as f32) * 255.0 / span).clamp(0.0, 255.0);
        let g = ((px[1] as f32 - black_pt as f32) * 255.0 / span).clamp(0.0, 255.0);
        let b = ((px[2] as f32 - black_pt as f32) * 255.0 / span).clamp(0.0, 255.0);

        // Boost chroma saturation 1.18x around BT.709 luminance
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        let sat = 1.18f32;
        px[0] = (y + (r - y) * sat).round().clamp(0.0, 255.0) as u8;
        px[1] = (y + (g - y) * sat).round().clamp(0.0, 255.0) as u8;
        px[2] = (y + (b - y) * sat).round().clamp(0.0, 255.0) as u8;
    });

    // Lightweight 3x3 unsharp mask (amount = 0.40)
    let row_bytes = w * 3;
    let mut sharp = stretched.clone();
    sharp
        .par_chunks_mut(row_bytes)
        .enumerate()
        .for_each(|(y, dst_row)| {
            if y == 0 || y + 1 >= h {
                return;
            }
            let r_above = &stretched[((y - 1) * row_bytes)..(y * row_bytes)];
            let r_curr = &stretched[(y * row_bytes)..((y + 1) * row_bytes)];
            let r_below = &stretched[((y + 1) * row_bytes)..((y + 2) * row_bytes)];

            for x in 1..(w - 1) {
                let off = x * 3;
                for c in 0..3 {
                    let center = r_curr[off + c] as f32;
                    let blur = (r_above[off - 3 + c] as f32
                        + 2.0 * r_above[off + c] as f32
                        + r_above[off + 3 + c] as f32
                        + 2.0 * r_curr[off - 3 + c] as f32
                        + 4.0 * center
                        + 2.0 * r_curr[off + 3 + c] as f32
                        + r_below[off - 3 + c] as f32
                        + 2.0 * r_below[off + c] as f32
                        + r_below[off + 3 + c] as f32)
                        * (1.0 / 16.0);
                    let val = center + 0.40 * (center - blur);
                    dst_row[off + c] = val.round().clamp(0.0, 255.0) as u8;
                }
            }
        });

    RgbImage::from_raw(w as u32, h as u32, sharp).unwrap_or(norm)
}

/// Applies brightness (-1.0..=1.0) and contrast (0.5..=2.0) in O(1) per byte via a 256-entry LUT.
pub fn apply_brightness_contrast(img: &mut RgbImage, brightness: f32, contrast: f32) {
    let b = brightness.clamp(-1.0, 1.0);
    let c = contrast.clamp(0.5, 2.0);
    if b.abs() < 1e-4 && (c - 1.0).abs() < 1e-4 {
        return;
    }

    let mut lut = [0u8; 256];
    for (i, slot) in lut.iter_mut().enumerate() {
        let norm = i as f32 / 255.0;
        let adjusted = (norm - 0.5) * c + 0.5 + b * 0.5;
        *slot = (adjusted * 255.0).round().clamp(0.0, 255.0) as u8;
    }

    img.as_mut().par_chunks_mut(4096).for_each(|chunk| {
        for byte in chunk.iter_mut() {
            *byte = lut[*byte as usize];
        }
    });
}
