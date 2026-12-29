use crate::error::DocError;
use image::codecs::jpeg::JpegEncoder;
use image::{ColorType, DynamicImage, RgbImage};
use std::fs::{self, File};
use std::io::BufReader;
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::SystemTime;
use zune_jpeg::zune_core::bytestream::ZCursor;
use zune_jpeg::zune_core::colorspace::ColorSpace;
use zune_jpeg::zune_core::options::DecoderOptions;
use zune_jpeg::JpegDecoder;

/// Long side of the working copy that every on-screen picture is made from.
pub const VIEW_SIDE: u32 = 2048;
const VIEW_QUALITY: u8 = 88;
/// Working copies kept in memory: the open page and the ones around it.
const VIEWS_IN_MEMORY: usize = 4;

struct CachedView {
    path: String,
    file_len: u64,
    modified: Option<SystemTime>,
    image: Arc<RgbImage>,
}

/// Most recently used last.
static VIEW_CACHE: Mutex<Vec<CachedView>> = Mutex::new(Vec::new());

/// Where the working copy of a photo is stored. Dart copies it along with the photo
/// (`FileService.viewPath`), so both sides must use the same name.
pub fn view_path(source: &str) -> String {
    format!("{source}.view.jpg")
}

/// The stored working copy, unless the photo changed after it was made.
fn stored_view(source: &str, source_modified: Option<SystemTime>) -> Option<String> {
    let path = view_path(source);
    let made = fs::metadata(&path).ok()?.modified().ok();
    (made >= source_modified).then_some(path)
}

/// Whether `load_view` can avoid opening the full photo.
pub fn has_stored_view(source: &str) -> bool {
    let modified = fs::metadata(source).and_then(|m| m.modified()).ok();
    stored_view(source, modified).is_some()
}

/// Upright picture of at most `VIEW_SIDE`, for everything shown on screen. Reads a stored working
/// copy when there is one, which is several times faster than opening the full photo.
pub fn load_view(source: &str) -> Result<Arc<RgbImage>, DocError> {
    let meta = fs::metadata(source).map_err(|_| DocError::FileNotFound(source.to_string()))?;
    let (file_len, modified) = (meta.len(), meta.modified().ok());
    {
        let mut cache = VIEW_CACHE.lock().unwrap_or_else(|e| e.into_inner());
        let hit = cache
            .iter()
            .position(|v| v.path == source && v.file_len == file_len && v.modified == modified);
        if let Some(index) = hit {
            let view = cache.remove(index);
            let image = Arc::clone(&view.image);
            cache.push(view);
            return Ok(image);
        }
    }
    let stored = stored_view(source, modified).and_then(|p| decode_rgb_upright_uncached(&p).ok());
    let image = match stored {
        Some(image) => image,
        None => {
            let full = decode_rgb_upright_uncached(source)?;
            if full.width().max(full.height()) <= VIEW_SIDE {
                full
            } else {
                crate::imaging::geometry::downscale_to_max_dim(&full, VIEW_SIDE)
            }
        }
    };
    let image = Arc::new(image);
    remember_view(source, file_len, modified, Arc::clone(&image));
    Ok(image)
}

fn remember_view(source: &str, file_len: u64, modified: Option<SystemTime>, image: Arc<RgbImage>) {
    let mut cache = VIEW_CACHE.lock().unwrap_or_else(|e| e.into_inner());
    cache.retain(|v| v.path != source);
    if cache.len() >= VIEWS_IN_MEMORY {
        cache.remove(0);
    }
    cache.push(CachedView {
        path: source.to_string(),
        file_len,
        modified,
        image,
    });
}

/// Stores the working copy next to the photo.
pub fn store_view(source: &str, view: &RgbImage) -> Result<(), DocError> {
    write_jpeg_to_path(view, &view_path(source), VIEW_QUALITY)
}

/// Reads EXIF orientation tag (1..=8), defaulting to 1 when absent or unreadable.
pub fn read_exif_orientation(path: &Path) -> u32 {
    let Ok(file) = File::open(path) else {
        return 1;
    };
    let mut bufreader = BufReader::new(file);
    let Ok(exif) = exif::Reader::new().read_from_container(&mut bufreader) else {
        return 1;
    };
    exif.get_field(exif::Tag::Orientation, exif::In::PRIMARY)
        .and_then(|field| field.value.get_uint(0))
        .filter(|&v| (1..=8).contains(&v))
        .unwrap_or(1)
}

/// Fast header-only image dimensions adjusted for EXIF 90/270 orientation tags (5..=8).
pub fn get_image_dimensions_impl(path_str: &str) -> Result<(u32, u32), DocError> {
    let path = Path::new(path_str);
    if !path.exists() {
        return Err(DocError::FileNotFound(path_str.to_string()));
    }
    let (w, h) = image::image_dimensions(path)
        .map_err(|e| DocError::DecodeFailed(format!("{}: {}", path_str, e)))?;
    let orientation = read_exif_orientation(path);
    if (5..=8).contains(&orientation) {
        Ok((h, w))
    } else {
        Ok((w, h))
    }
}

/// Normalizes an RgbImage according to EXIF orientation tag 1..=8.
pub fn apply_exif_orientation(img: RgbImage, orientation: u32) -> RgbImage {
    match orientation {
        2 => image::imageops::flip_horizontal(&img),
        3 => image::imageops::rotate180(&img),
        4 => image::imageops::flip_vertical(&img),
        5 => {
            let flipped = image::imageops::flip_horizontal(&img);
            image::imageops::rotate270(&flipped)
        }
        6 => image::imageops::rotate90(&img),
        7 => {
            let flipped = image::imageops::flip_horizontal(&img);
            image::imageops::rotate90(&flipped)
        }
        8 => image::imageops::rotate270(&img),
        _ => img,
    }
}

/// Decodes JPEG (via SIMD zune-jpeg) or PNG/WebP (via image crate) into an owned upright RgbImage.
pub fn decode_rgb_upright_uncached(path_str: &str) -> Result<RgbImage, DocError> {
    let path = Path::new(path_str);
    if !path.exists() {
        return Err(DocError::FileNotFound(path_str.to_string()));
    }

    let orientation = read_exif_orientation(path);
    let bytes = fs::read(path).map_err(|e| DocError::IoError(format!("{}: {}", path_str, e)))?;

    let is_jpeg = bytes.len() >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    if is_jpeg {
        let opts = DecoderOptions::default().jpeg_set_out_colorspace(ColorSpace::RGB);
        let mut decoder = JpegDecoder::new_with_options(ZCursor::new(&bytes), opts);
        if let Ok(pixels) = decoder.decode() {
            if let Some((w, h)) = decoder.dimensions() {
                if let Some(rgb) = RgbImage::from_raw(w as u32, h as u32, pixels) {
                    return Ok(apply_exif_orientation(rgb, orientation));
                }
            }
        }
    }

    let dyn_img: DynamicImage = image::load_from_memory(&bytes)
        .map_err(|e| DocError::DecodeFailed(format!("{}: {}", path_str, e)))?;
    Ok(apply_exif_orientation(dyn_img.to_rgb8(), orientation))
}

/// Encodes an RgbImage to an in-memory JPEG buffer at the specified quality (1..=100).
pub fn encode_jpeg_bytes(img: &RgbImage, quality: u8) -> Result<Vec<u8>, DocError> {
    let q = quality.clamp(1, 100);
    let mut out = Vec::with_capacity((img.width() as usize * img.height() as usize) / 4 + 1024);
    let mut encoder = JpegEncoder::new_with_quality(&mut out, q);
    encoder
        .encode(
            img.as_raw(),
            img.width(),
            img.height(),
            ColorType::Rgb8.into(),
        )
        .map_err(|e| DocError::IoError(format!("Gagal mengenkode JPEG: {}", e)))?;
    Ok(out)
}

/// Atomically writes an RgbImage to disk as a JPEG via a temporary file rename.
pub fn write_jpeg_to_path(img: &RgbImage, output_path: &str, quality: u8) -> Result<(), DocError> {
    let bytes = encode_jpeg_bytes(img, quality)?;
    let out_path = Path::new(output_path);
    if let Some(parent) = out_path.parent() {
        if !parent.as_os_str().is_empty() && !parent.exists() {
            fs::create_dir_all(parent)
                .map_err(|e| DocError::IoError(format!("{}: {}", parent.display(), e)))?;
        }
    }
    let tmp_path = format!("{}.tmp", output_path);
    fs::write(&tmp_path, &bytes).map_err(|e| DocError::IoError(format!("{}: {}", tmp_path, e)))?;
    fs::rename(&tmp_path, out_path).or_else(|_| {
        let res = fs::copy(&tmp_path, out_path).map(|_| ());
        let _ = fs::remove_file(&tmp_path);
        res.map_err(|e| DocError::IoError(format!("{}: {}", output_path, e)))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{ImageBuffer, Rgb};

    #[test]
    fn reads_header_dimensions_fast() {
        let dir = tempfile::tempdir().expect("tempdir");
        let img_path = dir.path().join("sample.jpg");
        let img: ImageBuffer<Rgb<u8>, Vec<u8>> =
            ImageBuffer::from_pixel(320, 240, Rgb([250, 250, 250]));
        img.save(&img_path).expect("save sample jpg");

        let dims = get_image_dimensions_impl(img_path.to_str().unwrap()).expect("read dims");
        assert_eq!(dims, (320, 240));
    }

    #[test]
    fn a_stored_view_is_used_until_the_photo_changes() {
        let dir = tempfile::tempdir().expect("tempdir");
        let path = dir.path().join("photo.jpg").to_string_lossy().into_owned();
        let photo =
            |v| encode_jpeg_bytes(&RgbImage::from_pixel(3000, 2000, Rgb([v; 3])), 90).unwrap();
        fs::write(&path, photo(200)).unwrap();
        assert!(!has_stored_view(&path));
        // A different shade shows which of the two files was read.
        store_view(&path, &RgbImage::from_pixel(2048, 1365, Rgb([50; 3]))).unwrap();
        assert!(has_stored_view(&path));
        assert!(load_view(&path).unwrap().get_pixel(5, 5)[0] < 60);

        std::thread::sleep(std::time::Duration::from_millis(20));
        fs::write(&path, photo(120)).unwrap();
        assert!(!has_stored_view(&path));
        let fresh = load_view(&path).unwrap();
        assert_eq!(fresh.width(), VIEW_SIDE);
        assert!(fresh.get_pixel(5, 5)[0].abs_diff(120) < 5);
    }

    #[test]
    fn missing_file_returns_file_not_found() {
        let err = get_image_dimensions_impl("nonexistent_file_xyz_123.jpg").unwrap_err();
        assert!(matches!(err, DocError::FileNotFound(_)));
    }
}
