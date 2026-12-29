use std::path::Path;

use image::RgbImage;

use super::detect::{detect_page, max_corner_shift, Quad};
use super::page_change::PageLook;
use super::sharpness::is_blurry;
use crate::error::DocError;
use crate::imaging::codec::{decode_rgb_upright_uncached, encode_jpeg_bytes, VIEW_SIDE};
use crate::imaging::geometry::{apply_rotations, downscale_to_max_dim, warp_perspective_quad};

const DETECT_SIDE: u32 = 640;
const THUMB_SIDE: u32 = 480;
/// Beyond this the outline in the photo is probably another object, so the live one is kept.
const MAX_DISAGREEMENT: f32 = 0.15;
/// With less of a side visible than this, the user is asked to check the crop.
const CLEAR_SIDE: f32 = 0.75;

pub struct ProcessedStill {
    pub quad: Option<Quad>,
    /// The outline is missing or unsure, so the user should look at it.
    pub doubtful: bool,
    pub blurry: bool,
    /// To compare with the next photo; None without an outline.
    pub look: Option<PageLook>,
    pub thumbnail: Vec<u8>,
    /// Working copy for the editor, not stored yet.
    pub view: RgbImage,
}

/// Writes the photo in full before giving it its final name, so a crash cannot leave half a page.
pub fn save_photo(bytes: &[u8], path: &Path) -> Result<(), DocError> {
    let partial = path.with_extension("part");
    std::fs::write(&partial, bytes)
        .and_then(|_| std::fs::rename(&partial, path))
        .map_err(|e| DocError::IoError(e.to_string()))
}

/// Finds the page again in the photo itself, because the hand moves between preview and shot.
/// `quarter_turns` only turns the thumbnail; the outline stays in the photo's own coordinates.
pub fn process_still(
    path: &str,
    live_quad: Option<Quad>,
    quarter_turns: i32,
) -> Result<ProcessedStill, DocError> {
    let view = downscale_to_max_dim(&decode_rgb_upright_uncached(path)?, VIEW_SIDE);
    let photo = downscale_to_max_dim(&view, DETECT_SIDE);
    let luma = image::imageops::grayscale(&photo);
    let (width, height) = luma.dimensions();
    let found = detect_page(luma.as_raw(), width, height, width, live_quad.as_ref()).page;

    let (quad, doubtful) = match (found, live_quad) {
        (Some(found), Some(live)) if max_corner_shift(&found.quad, &live) > MAX_DISAGREEMENT => {
            (Some(live), true)
        }
        (Some(found), _) => (Some(found.quad), found.weakest_side < CLEAR_SIDE),
        (None, live) => (live, true),
    };
    let page = match &quad {
        Some(quad) => warp_perspective_quad(&photo, quad, Some(THUMB_SIDE))?,
        None => downscale_to_max_dim(&photo, THUMB_SIDE),
    };
    let page = apply_rotations(page, quarter_turns as u8, 0.0);
    Ok(ProcessedStill {
        blurry: is_blurry(&image::imageops::grayscale(&view), quad.as_ref()),
        look: quad.as_ref().map(|quad| {
            let (w, h) = (width as usize, height as usize);
            PageLook::new(luma.as_raw(), w, h, w, quad)
        }),
        quad,
        doubtful,
        thumbnail: encode_jpeg_bytes(&page, 80)?,
        view,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pipeline::recipe::Point2D;
    use imageproc::drawing::draw_polygon_mut;
    use imageproc::point::Point;

    fn photo_with_page(dir: &Path) -> String {
        let mut img = image::RgbImage::from_pixel(1600, 1200, image::Rgb([70, 60, 50]));
        let page = [(300, 150), (1300, 180), (1320, 1050), (280, 1020)];
        draw_polygon_mut(
            &mut img,
            &page.map(|(x, y)| Point::new(x, y)),
            image::Rgb([240; 3]),
        );
        let path = dir.join("page.jpg");
        save_photo(&encode_jpeg_bytes(&img, 95).unwrap(), &path).unwrap();
        path.to_string_lossy().into_owned()
    }

    #[test]
    fn photo_outline_replaces_a_slightly_shifted_live_one() {
        let dir = tempfile::tempdir().unwrap();
        let path = photo_with_page(dir.path());
        let expected = [
            (0.1875, 0.125),
            (0.8125, 0.15),
            (0.825, 0.875),
            (0.175, 0.85),
        ]
        .map(|(x, y)| Point2D { x, y });
        let live = expected.clone().map(|p| Point2D {
            x: p.x + 0.05,
            y: p.y,
        });
        let result = process_still(&path, Some(live), 0).unwrap();
        assert!(max_corner_shift(&result.quad.unwrap(), &expected) < 0.012);
        assert!(!result.doubtful);
        assert!(!result.thumbnail.is_empty());
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
    }

    #[test]
    fn live_outline_wins_when_the_photo_shows_something_else() {
        let dir = tempfile::tempdir().unwrap();
        let path = photo_with_page(dir.path());
        let live = [(0.5, 0.5), (0.9, 0.5), (0.9, 0.9), (0.5, 0.9)].map(|(x, y)| Point2D { x, y });
        let result = process_still(&path, Some(live.clone()), 0).unwrap();
        assert!(result.doubtful);
        assert_eq!(result.quad.unwrap(), live);
    }

    #[test]
    fn a_photo_without_a_page_is_doubtful() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("empty.jpg");
        let table = image::RgbImage::from_pixel(1600, 1200, image::Rgb([120; 3]));
        save_photo(&encode_jpeg_bytes(&table, 95).unwrap(), &path).unwrap();
        let result = process_still(&path.to_string_lossy(), None, 0).unwrap();
        assert!(result.doubtful && result.quad.is_none());
    }

    #[test]
    fn a_mostly_hidden_side_is_doubtful() {
        let dir = tempfile::tempdir().unwrap();
        let mut img = image::RgbImage::from_pixel(1600, 1200, image::Rgb([70, 60, 50]));
        let page = [(300, 150), (1300, 150), (1300, 1050), (300, 1050)];
        draw_polygon_mut(
            &mut img,
            &page.map(|(x, y)| Point::new(x, y)),
            image::Rgb([240; 3]),
        );
        let hand = [(1100, 330), (1599, 330), (1599, 880), (1100, 880)];
        draw_polygon_mut(
            &mut img,
            &hand.map(|(x, y)| Point::new(x, y)),
            image::Rgb([150; 3]),
        );
        let path = dir.path().join("hand.jpg");
        save_photo(&encode_jpeg_bytes(&img, 95).unwrap(), &path).unwrap();
        assert!(
            process_still(&path.to_string_lossy(), None, 0)
                .unwrap()
                .doubtful
        );
    }
}
