use crate::pipeline::recipe::DocumentFilter;
use image::RgbImage;
use rayon::prelude::*;

#[inline]
fn bt709_luma(r: u8, g: u8, b: u8) -> u8 {
    (((54u32 * r as u32) + (183u32 * g as u32) + (19u32 * b as u32)) >> 8) as u8
}

/// Applies one of the 5 DocScanner v2 document enhancement filters in parallel via rayon.
///
/// The filters change the pixels in place, because a full page takes about 30 MB.
pub fn apply_document_filter(mut img: RgbImage, filter: DocumentFilter) -> RgbImage {
    match filter {
        DocumentFilter::Original => {}
        DocumentFilter::Grayscale => apply_grayscale(&mut img),
        DocumentFilter::ShadowRemoval => apply_shadow_removal(&mut img),
        DocumentFilter::BwPro => apply_sauvola_bw_pro(&mut img),
        DocumentFilter::MagicColor => apply_magic_color(&mut img),
    }
    img
}

fn apply_grayscale(img: &mut RgbImage) {
    img.as_mut().par_chunks_mut(3 * 4096).for_each(|chunk| {
        for px in chunk.as_chunks_mut::<3>().0 {
            *px = [bt709_luma(px[0], px[1], px[2]); 3];
        }
    });
}

/// Estimates smooth paper illumination background at 1/8 scale using morphological dilation + box blur,
/// then normalizes RGB channels to eliminate cast shadows while keeping ink crisp.
fn apply_shadow_removal(img: &mut RgbImage) {
    let w = img.width() as usize;
    let h = img.height() as usize;
    if w < 8 || h < 8 {
        return;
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
    let scale_x = (sw - 1) as f32 / (w - 1).max(1) as f32;
    let scale_y = (sh - 1) as f32 / (h - 1).max(1) as f32;

    img.as_mut()
        .par_chunks_mut(row_bytes)
        .enumerate()
        .for_each(|(y, row)| {
            let gy = (y as f32 * scale_y).clamp(0.0, (sh - 1) as f32);
            let gy0 = gy.floor() as usize;
            let gy1 = (gy0 + 1).min(sh - 1);
            let fy = gy - gy0 as f32;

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
                    let v = (row[off + c] as f32 * gain).round();
                    row[off + c] = v.clamp(0.0, 255.0) as u8;
                }
            }
        });
}

/// Rows that one thread of the filters below works on. Each starts by looking at the rows around it.
const BAND_ROWS: usize = 256;

/// Sauvola adaptive thresholding (BwPro) with soft anti-aliased stroke edges.
///
/// The sums over the window around a pixel are kept per column and moved along with the rows. They
/// are the same numbers that integral images give, which would take 16 bytes for every pixel.
fn apply_sauvola_bw_pro(img: &mut RgbImage) {
    let w = img.width() as usize;
    let h = img.height() as usize;
    if w == 0 || h == 0 {
        return;
    }

    let mut luma = vec![0u8; w * h];
    luma.par_chunks_mut(w)
        .zip(img.as_raw().par_chunks(w * 3))
        .for_each(|(luma_row, row)| {
            for (y, px) in luma_row.iter_mut().zip(row.as_chunks::<3>().0) {
                *y = bt709_luma(px[0], px[1], px[2]);
            }
        });

    let radius = (w.min(h) / 40).clamp(12, 32);
    let k = 0.20f32;
    let aa_band = 5.0f32;
    let luma_row = |y: usize| &luma[y * w..(y + 1) * w];

    img.as_mut()
        .par_chunks_mut(w * 3 * BAND_ROWS)
        .enumerate()
        .for_each(|(band, rows)| {
            // Sum of the brightness and of its square, for the rows y0..y1 of each column. A window
            // of 65 x 65 pixels stays far below the limit of u32.
            let mut columns = vec![(0u32, 0u32); w];
            let mut y0 = (band * BAND_ROWS).saturating_sub(radius);
            let mut y1 = y0;

            for (i, row) in rows.chunks_mut(w * 3).enumerate() {
                let y = band * BAND_ROWS + i;
                while y1 < (y + radius + 1).min(h) {
                    for (sums, &v) in columns.iter_mut().zip(luma_row(y1)) {
                        sums.0 += u32::from(v);
                        sums.1 += u32::from(v) * u32::from(v);
                    }
                    y1 += 1;
                }
                while y0 < y.saturating_sub(radius) {
                    for (sums, &v) in columns.iter_mut().zip(luma_row(y0)) {
                        sums.0 -= u32::from(v);
                        sums.1 -= u32::from(v) * u32::from(v);
                    }
                    y0 += 1;
                }

                let (mut sum, mut sum_sq) = (0u32, 0u32);
                let (mut x0, mut x1) = (0, 0);
                for (x, (&px, out)) in luma_row(y)
                    .iter()
                    .zip(row.as_chunks_mut::<3>().0)
                    .enumerate()
                {
                    while x1 < (x + radius + 1).min(w) {
                        sum += columns[x1].0;
                        sum_sq += columns[x1].1;
                        x1 += 1;
                    }
                    if x > radius {
                        sum -= columns[x0].0;
                        sum_sq -= columns[x0].1;
                        x0 += 1;
                    }
                    let count = ((x1 - x0) * (y1 - y0)) as f32;

                    let mu = sum as f32 / count;
                    let var = (sum_sq as f32 / count - mu * mu).max(0.0);
                    let sigma = var.sqrt();
                    let thresh = mu * (1.0 + k * (sigma / 128.0 - 1.0));

                    let px = f32::from(px);
                    let val = if px <= thresh - aa_band {
                        0u8
                    } else if px >= thresh + aa_band {
                        255u8
                    } else {
                        (((px - (thresh - aa_band)) / (2.0 * aa_band)) * 255.0)
                            .round()
                            .clamp(0.0, 255.0) as u8
                    };
                    *out = [val; 3];
                }
            }
        });
}

/// Magic Color: shadow illumination normalization + percentile black/white stretch + 1.18x chroma + 3x3 unsharp.
fn apply_magic_color(img: &mut RgbImage) {
    apply_shadow_removal(img);
    let w = img.width() as usize;
    let h = img.height() as usize;
    if w < 3 || h < 3 {
        return;
    }

    let total_px = (w * h) as u32;
    let mut hist = [0u32; 256];
    for px in img.as_raw().as_chunks::<3>().0 {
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
    let stretch = |v: u8| ((v as f32 - black_pt as f32) * 255.0 / span).clamp(0.0, 255.0);
    img.as_mut().par_chunks_mut(3 * 4096).for_each(|chunk| {
        for px in chunk.as_chunks_mut::<3>().0 {
            let [r, g, b] = px.map(stretch);

            // Boost chroma saturation 1.18x around BT.709 luminance
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            let sat = 1.18f32;
            *px = [r, g, b].map(|v| (y + (v - y) * sat).round().clamp(0.0, 255.0) as u8);
        }
    });

    sharpen(img);
}

/// Lightweight 3x3 unsharp mask (amount = 0.40). The outermost pixels stay as they are.
fn sharpen(img: &mut RgbImage) {
    let row_bytes = img.width() as usize * 3;
    let band_bytes = row_bytes * BAND_ROWS;
    // A band also needs the row above and the one below it, as they were before.
    let raw = img.as_raw();
    let around: Vec<_> = (0..raw.len())
        .step_by(band_bytes)
        .map(|start| {
            let end = (start + band_bytes).min(raw.len());
            (
                (start > 0).then(|| raw[start - row_bytes..start].to_vec()),
                (end < raw.len()).then(|| raw[end..end + row_bytes].to_vec()),
            )
        })
        .collect();

    img.as_mut()
        .par_chunks_mut(band_bytes)
        .zip(around)
        .for_each(|(band, (above, below))| {
            let rows = band.len() / row_bytes;
            let mut has_above = above.is_some();
            let mut r_above = above.unwrap_or_else(|| vec![0; row_bytes]);
            let mut r_curr = vec![0u8; row_bytes];
            for y in 0..rows {
                let (done, rest) = band.split_at_mut((y + 1) * row_bytes);
                let dst_row = &mut done[y * row_bytes..];
                r_curr.copy_from_slice(dst_row);
                let r_below = match &below {
                    _ if y + 1 < rows => &rest[..row_bytes],
                    Some(row) => row,
                    None => return,
                };
                if has_above {
                    for off in 3..(row_bytes - 3) {
                        let center = r_curr[off] as f32;
                        let blur = (r_above[off - 3] as f32
                            + 2.0 * r_above[off] as f32
                            + r_above[off + 3] as f32
                            + 2.0 * r_curr[off - 3] as f32
                            + 4.0 * center
                            + 2.0 * r_curr[off + 3] as f32
                            + r_below[off - 3] as f32
                            + 2.0 * r_below[off] as f32
                            + r_below[off + 3] as f32)
                            * (1.0 / 16.0);
                        let val = center + 0.40 * (center - blur);
                        dst_row[off] = val.round().clamp(0.0, 255.0) as u8;
                    }
                }
                has_above = true;
                std::mem::swap(&mut r_above, &mut r_curr);
            }
        });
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

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgb;

    /// Uneven light, dark strokes, a red stamp, and noise, so that every step has work to do.
    fn page(width: u32, height: u32) -> RgbImage {
        RgbImage::from_fn(width, height, |x, y| {
            let hash = (x.wrapping_mul(374_761_393) ^ y.wrapping_mul(668_265_263))
                .wrapping_mul(1_274_126_177);
            let noise = (hash >> 28) as i32 - 8;
            let light = 250 - (x * 90 / width + y * 60 / height) as i32;
            let ink = (x / 3 + y / 5) % 7 == 0 && y % 16 < 10;
            let stamp = x > width / 2 && y > height / 2 && (x + y) % 40 < 6;
            let v = |c: i32| (c + noise).clamp(0, 255) as u8;
            match (ink, stamp) {
                (true, _) => Rgb([v(light / 5), v(light / 5), v(light / 5 + 6)]),
                (_, true) => Rgb([v(light), v(light / 4), v(light / 3)]),
                _ => Rgb([v(light), v(light - 4), v(light - 14)]),
            }
        })
    }

    /// The checksums come from the first version of the filters, which kept several copies of the
    /// page and two integral images in memory.
    #[test]
    fn filters_give_the_same_pixels_as_their_first_version() {
        let filters = [
            DocumentFilter::Original,
            DocumentFilter::Grayscale,
            DocumentFilter::ShadowRemoval,
            DocumentFilter::MagicColor,
            DocumentFilter::BwPro,
        ];
        let mut sums = Vec::new();
        for (width, height) in [(401, 613), (700, 90), (97, 131), (8, 9), (7, 30), (2, 1)] {
            sums.push(filters.map(|filter| {
                let out = apply_document_filter(page(width, height), filter);
                assert_eq!(out.dimensions(), (width, height));
                out.as_raw().iter().fold(0x811c_9dc5_u32, |sum, &byte| {
                    (sum ^ u32::from(byte)).wrapping_mul(0x0100_0193)
                })
            }));
        }
        assert_eq!(
            sums,
            [
                [4033566532, 1136508726, 1631869556, 468814394, 1344579308],
                [254689288, 757995878, 638713496, 1496518848, 3465778262],
                [491610335, 3542182436, 357476904, 685349191, 2796005771],
                [4106480061, 2681818137, 1460135581, 135260424, 3102096067],
                [1204517602, 2187282334, 1204517602, 2263571079, 1169002258],
                [2614962365, 3190291861, 2614962365, 2614962365, 3304228975],
            ]
        );
    }
}
