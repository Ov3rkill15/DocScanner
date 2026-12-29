use crate::error::DocError;
use crate::pipeline::recipe::SignaturePlacement;
use image::{RgbImage, RgbaImage};
use std::collections::HashMap;
use std::fs;
use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::SystemTime;

struct CachedSignature {
    modified: Option<SystemTime>,
    rgba: Arc<RgbaImage>,
}

static SIGNATURE_CACHE: OnceLock<Mutex<HashMap<String, CachedSignature>>> = OnceLock::new();

fn load_signature_cached(path_str: &str) -> Result<Arc<RgbaImage>, DocError> {
    let path = Path::new(path_str);
    if !path.exists() {
        return Err(DocError::FileNotFound(path_str.to_string()));
    }
    let modified = fs::metadata(path).ok().and_then(|m| m.modified().ok());
    let cache = SIGNATURE_CACHE.get_or_init(|| Mutex::new(HashMap::new()));

    if let Ok(guard) = cache.lock() {
        if let Some(entry) = guard.get(path_str) {
            if entry.modified == modified {
                return Ok(Arc::clone(&entry.rgba));
            }
        }
    }

    let decoded = image::open(path)
        .map_err(|e| {
            DocError::DecodeFailed(format!("Gagal membaca tanda tangan {}: {}", path_str, e))
        })?
        .to_rgba8();
    let arc = Arc::new(decoded);

    if let Ok(mut guard) = cache.lock() {
        if guard.len() > 32 {
            guard.clear();
        }
        guard.insert(
            path_str.to_string(),
            CachedSignature {
                modified,
                rgba: Arc::clone(&arc),
            },
        );
    }

    Ok(arc)
}

#[inline]
fn sample_bilinear_rgba(sig: &RgbaImage, sx: f32, sy: f32) -> [f32; 4] {
    let w = sig.width();
    let h = sig.height();
    let x0 = sx.floor() as i32;
    let y0 = sy.floor() as i32;
    if x0 < 0 || y0 < 0 || x0 >= w as i32 || y0 >= h as i32 {
        return [0.0; 4];
    }
    let x0u = x0 as u32;
    let y0u = y0 as u32;
    let x1u = (x0u + 1).min(w - 1);
    let y1u = (y0u + 1).min(h - 1);
    let fx = sx - x0 as f32;
    let fy = sy - y0 as f32;

    let raw = sig.as_raw();
    let wu = w as usize;
    let i00 = (y0u as usize * wu + x0u as usize) * 4;
    let i10 = (y0u as usize * wu + x1u as usize) * 4;
    let i01 = (y1u as usize * wu + x0u as usize) * 4;
    let i11 = (y1u as usize * wu + x1u as usize) * 4;

    let w00 = (1.0 - fx) * (1.0 - fy);
    let w10 = fx * (1.0 - fy);
    let w01 = (1.0 - fx) * fy;
    let w11 = fx * fy;

    let mut out = [0.0f32; 4];
    for c in 0..4 {
        out[c] = raw[i00 + c] as f32 * w00
            + raw[i10 + c] as f32 * w10
            + raw[i01 + c] as f32 * w01
            + raw[i11 + c] as f32 * w11;
    }
    out
}

/// Alpha-composites transparent PNG signatures onto the processed page buffer non-destructively.
pub fn composite_signatures(
    page: &mut RgbImage,
    signatures: &[SignaturePlacement],
) -> Result<(), DocError> {
    if signatures.is_empty() {
        return Ok(());
    }

    let pw = page.width() as i32;
    let ph = page.height() as i32;
    if pw <= 1 || ph <= 1 {
        return Ok(());
    }

    for sig_place in signatures {
        let sig_img = load_signature_cached(&sig_place.signature_png_path)?;
        let sw = sig_img.width();
        let sh = sig_img.height();
        if sw == 0 || sh == 0 {
            continue;
        }

        let width_ratio = sig_place.width_ratio.clamp(0.05, 0.95);
        let dst_w = (width_ratio * pw as f32).max(4.0);
        let dst_h = (dst_w * (sh as f32 / sw as f32)).max(4.0);

        let cx = sig_place.center_x.clamp(0.0, 1.0) * pw as f32;
        let cy = sig_place.center_y.clamp(0.0, 1.0) * ph as f32;

        let rad = sig_place.rotation_deg.to_radians();
        let cos_a = rad.cos();
        let sin_a = rad.sin();

        let half_w = dst_w * 0.5;
        let half_h = dst_h * 0.5;
        let bound_rx = (half_w * cos_a.abs() + half_h * sin_a.abs()).ceil() as i32 + 2;
        let bound_ry = (half_w * sin_a.abs() + half_h * cos_a.abs()).ceil() as i32 + 2;

        let x_min = (cx.floor() as i32 - bound_rx).max(0);
        let x_max = (cx.ceil() as i32 + bound_rx).min(pw - 1);
        let y_min = (cy.floor() as i32 - bound_ry).max(0);
        let y_max = (cy.ceil() as i32 + bound_ry).min(ph - 1);

        let opacity = sig_place.opacity.clamp(0.0, 1.0);
        let tint_rgb = sig_place.tint_argb.map(|argb| {
            [
                ((argb >> 16) & 0xFF) as f32,
                ((argb >> 8) & 0xFF) as f32,
                (argb & 0xFF) as f32,
            ]
        });

        let scale_to_src_x = (sw as f32 - 1.0).max(1.0) / dst_w;
        let scale_to_src_y = (sh as f32 - 1.0).max(1.0) / dst_h;
        let page_raw = page.as_mut();
        let pw_usize = pw as usize;

        for py in y_min..=y_max {
            let dy = py as f32 - cy;
            for px in x_min..=x_max {
                let dx = px as f32 - cx;
                // Inverse rotate into signature local box [-half_w..half_w, -half_h..half_h]
                let lx = dx * cos_a + dy * sin_a + half_w;
                let ly = -dx * sin_a + dy * cos_a + half_h;
                if lx < 0.0 || ly < 0.0 || lx > dst_w || ly > dst_h {
                    continue;
                }

                let sx = lx * scale_to_src_x;
                let sy = ly * scale_to_src_y;
                let rgba = sample_bilinear_rgba(&sig_img, sx, sy);
                let alpha = (rgba[3] / 255.0) * opacity;
                if alpha <= 0.004 {
                    continue;
                }

                let (sr, sg, sb) = if let Some([tr, tg, tb]) = tint_rgb {
                    (tr, tg, tb)
                } else {
                    (rgba[0], rgba[1], rgba[2])
                };

                let off = (py as usize * pw_usize + px as usize) * 3;
                let inv_a = 1.0 - alpha;
                page_raw[off] = (sr * alpha + page_raw[off] as f32 * inv_a)
                    .round()
                    .clamp(0.0, 255.0) as u8;
                page_raw[off + 1] = (sg * alpha + page_raw[off + 1] as f32 * inv_a)
                    .round()
                    .clamp(0.0, 255.0) as u8;
                page_raw[off + 2] = (sb * alpha + page_raw[off + 2] as f32 * inv_a)
                    .round()
                    .clamp(0.0, 255.0) as u8;
            }
        }
    }

    Ok(())
}
