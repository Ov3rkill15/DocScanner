/// Gravity along one screen axis that shows the phone is really held that way, in m/s².
const CLEAR: f32 = 4.9;

/// Quarter turns clockwise that make a photo upright, from gravity along the screen's width and
/// height. The screen stays in portrait, so only the photo is turned.
///
/// Above a table the phone lies almost flat and gravity says little about its direction, so the
/// last clear answer is kept. Upside down is left alone: leaning over a page looks the same.
pub fn quarter_turns(last: i32, x: f32, y: f32) -> i32 {
    if x.abs() > CLEAR && x.abs() > 1.5 * y.abs() {
        if x > 0.0 {
            3
        } else {
            1
        }
    } else if y > CLEAR && y > 1.5 * x.abs() {
        0
    } else {
        last
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn turns_follow_a_clearly_tilted_phone_only() {
        assert_eq!(quarter_turns(0, 0.2, 9.7), 0);
        // Left side down: the right edge points up, so the photo turns counterclockwise.
        assert_eq!(quarter_turns(0, 9.7, 0.3), 3);
        assert_eq!(quarter_turns(0, -9.7, 0.3), 1);
        assert_eq!(quarter_turns(3, 1.5, 1.0), 3, "flat above the table");
        assert_eq!(quarter_turns(1, 6.0, 6.0), 1, "halfway");
        assert_eq!(quarter_turns(0, 0.1, -8.0), 0, "leaning over the page");
        assert_eq!(quarter_turns(3, 0.5, 6.0), 0);
    }
}
