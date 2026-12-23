/// Above this, saving and decoding a page costs more than the extra detail is worth.
const MAX_PHOTO_PIXELS: i64 = 16_500_000;
/// Enough for the paper edge; larger frames only slow detection down.
const ANALYSIS_WIDTH: i32 = 640;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Size {
    pub width: i32,
    pub height: i32,
}

impl Size {
    fn pixels(self) -> i64 {
        i64::from(self.width) * i64::from(self.height)
    }

    fn same_shape(self, other: Size) -> bool {
        let ratio = |s: Size| s.width as f32 / s.height as f32;
        (ratio(self) - ratio(other)).abs() < 0.02
    }
}

/// Picks preview, analysis and photo sizes that share one shape, so an outline found in one fits
/// the others. Phones differ in what they offer, so a shape is used only if all three exist.
/// 4:3 comes first because it covers the whole sensor.
pub fn choose_sizes(preview: &[Size], yuv: &[Size], jpeg: &[Size]) -> Option<(Size, Size, Size)> {
    const FULL_SENSOR: Size = Size { width: 4, height: 3 };
    let mut photos: Vec<Size> =
        jpeg.iter().copied().filter(|s| s.pixels() <= MAX_PHOTO_PIXELS).collect();
    photos.sort_by_key(|s| (!s.same_shape(FULL_SENSOR), -s.pixels()));

    photos.into_iter().find_map(|photo| {
        let shown = preview
            .iter()
            .filter(|s| s.same_shape(photo) && s.width <= 1920 && s.height <= 1080)
            .max_by_key(|s| s.pixels())?;
        let analysis = yuv
            .iter()
            .filter(|s| s.same_shape(photo) && s.width >= 320 && s.width <= 1920)
            .min_by_key(|s| (s.width - ANALYSIS_WIDTH).abs())?;
        Some((*shown, *analysis, photo))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sizes(list: &[(i32, i32)]) -> Vec<Size> {
        list.iter().map(|&(width, height)| Size { width, height }).collect()
    }

    fn picked(preview: &[(i32, i32)], yuv: &[(i32, i32)], jpeg: &[(i32, i32)]) -> Option<[(i32, i32); 3]> {
        choose_sizes(&sizes(preview), &sizes(yuv), &sizes(jpeg))
            .map(|(a, b, c)| [a, b, c].map(|s| (s.width, s.height)))
    }

    #[test]
    fn modern_phone_uses_the_whole_sensor_without_the_50mp_mode() {
        let small = [(1920, 1080), (1440, 1080), (1280, 720), (640, 480), (320, 240)];
        let jpeg = [(8160, 6120), (4080, 3060), (4080, 2296), (1920, 1080)];
        assert_eq!(picked(&small, &small, &jpeg), Some([(1440, 1080), (640, 480), (4080, 3060)]));
    }

    #[test]
    fn phone_without_four_by_three_preview_falls_back_to_a_shape_it_has() {
        let small = [(1920, 1080), (1280, 720), (640, 360)];
        let jpeg = [(3264, 2448), (3264, 1836)];
        assert_eq!(picked(&small, &small, &jpeg), Some([(1920, 1080), (640, 360), (3264, 1836)]));
    }

    #[test]
    fn old_phone_with_few_sizes_still_works() {
        let small = [(960, 720), (640, 480), (352, 288)];
        assert_eq!(picked(&small, &small, &[(2592, 1944)]), Some([(960, 720), (640, 480), (2592, 1944)]));
    }

    #[test]
    fn no_shared_shape_means_no_camera() {
        assert_eq!(picked(&[(1920, 1080)], &[(352, 288)], &[(4000, 3000)]), None);
    }
}
