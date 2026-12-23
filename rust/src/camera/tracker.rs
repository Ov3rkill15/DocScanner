use super::detect::{max_corner_shift, Quad};

/// A corner this far from the outline is a new page or a false hit, so later frames must agree.
const JUMP: f32 = 0.04;
/// Frames that must agree before a jump is believed, for an outline at rest and one in motion.
const CONFIRM_AT_REST: u32 = 4;
const CONFIRM_MOVING: u32 = 2;
/// Hand shake below this still counts as holding steady.
const STEADY_SHIFT: f32 = 0.02;
const STEADY_MS: u64 = 700;
/// Frames without a page before the outline disappears.
const MAX_MISSED: u32 = 8;
/// Frames without a page that count as "the page was taken away".
const REMOVED_AFTER: u32 = 8;
/// Steadiness shown while a frame is missing or in doubt: no flicker, but no photo either.
const IN_DOUBT: f32 = 0.95;

/// Smoothing of the outline: slow when still, faster the quicker the page moves.
const STILL_HZ: f32 = 1.2;
const HZ_PER_SPEED: f32 = 30.0;
const SPEED_HZ: f32 = 2.0;
/// The outline rests once it moved less than this for `REST_MS`...
const REST_SHIFT: f32 = 0.004;
const REST_MS: u64 = 250;
/// ...and stays exactly where it is until the page is this far away.
const WAKE_SHIFT: f32 = 0.007;

const SIGNATURE_SIDE: usize = 16;
const DIFFERENT_PAGE: f32 = 6.0;
const SLIGHTLY_DIFFERENT: f32 = 2.0;
const DISTURBED: f32 = 18.0;

pub struct Tracked {
    pub quad: Option<Quad>,
    /// 0.0 while moving, 1.0 once held still long enough for an automatic shot.
    pub steadiness: f32,
}

/// Smooths the outline between frames, holds it still while the page is still, and measures how
/// long that has been.
#[derive(Default)]
pub struct QuadTracker {
    smooth: Option<Smooth>,
    shown: Option<Quad>,
    at_rest: bool,
    rest_from: Option<(Quad, u64)>,
    last_found: Option<Quad>,
    agreeing: u32,
    anchor: Option<(Quad, u64)>,
    steadiness: f32,
    missed: u32,
}

impl QuadTracker {
    pub fn update(&mut self, detected: Option<Quad>, now_ms: u64) -> Tracked {
        let Some(found) = detected else {
            self.missed += 1;
            self.last_found = None;
            if self.missed > MAX_MISSED {
                *self = Self { missed: self.missed, ..Self::default() };
            }
            return self.in_doubt();
        };
        self.missed = 0;

        let agrees = self.last_found.as_ref().is_some_and(|l| max_corner_shift(l, &found) <= JUMP);
        self.agreeing = if agrees { self.agreeing + 1 } else { 1 };
        self.last_found = Some(found.clone());

        let needed = if self.at_rest { CONFIRM_AT_REST } else { CONFIRM_MOVING };
        let smoothed = match &mut self.smooth {
            Some(smooth) if max_corner_shift(&smooth.quad, &found) <= JUMP => {
                smooth.follow(&found, now_ms);
                smooth.quad.clone()
            }
            Some(_) if self.agreeing < needed => return self.in_doubt(),
            _ => {
                self.smooth = Some(Smooth::new(found.clone(), now_ms));
                found
            }
        };
        self.show(&smoothed, now_ms);

        let since = match &self.anchor {
            Some((anchor, since)) if max_corner_shift(anchor, &smoothed) <= STEADY_SHIFT => *since,
            _ => {
                self.anchor = Some((smoothed, now_ms));
                now_ms
            }
        };
        self.steadiness = (now_ms.saturating_sub(since) as f32 / STEADY_MS as f32).min(1.0);
        Tracked { quad: self.shown.clone(), steadiness: self.steadiness }
    }

    fn in_doubt(&self) -> Tracked {
        Tracked { quad: self.shown.clone(), steadiness: self.steadiness.min(IN_DOUBT) }
    }

    fn show(&mut self, smoothed: &Quad, now_ms: u64) {
        if self.at_rest {
            let away = self.shown.as_ref().map_or(1.0, |s| max_corner_shift(s, smoothed));
            if away <= WAKE_SHIFT {
                return;
            }
            self.at_rest = false;
            self.rest_from = None;
        }
        self.shown = Some(smoothed.clone());
        match &self.rest_from {
            Some((from, since)) if max_corner_shift(from, smoothed) <= REST_SHIFT => {
                self.at_rest = now_ms.saturating_sub(*since) >= REST_MS;
            }
            _ => self.rest_from = Some((smoothed.clone(), now_ms)),
        }
    }
}

/// One Euro filter over the four corners. Its speed estimate is smoothed too, so noise that
/// jumps back and forth does not pass for movement.
struct Smooth {
    quad: Quad,
    last_found: Quad,
    speed: [(f32, f32); 4],
    at_ms: u64,
}

impl Smooth {
    fn new(quad: Quad, now_ms: u64) -> Self {
        Self { last_found: quad.clone(), quad, speed: [(0.0, 0.0); 4], at_ms: now_ms }
    }

    fn follow(&mut self, found: &Quad, now_ms: u64) {
        let seconds = (now_ms.saturating_sub(self.at_ms) as f32 / 1000.0).clamp(0.005, 0.2);
        self.at_ms = now_ms;
        let share = |hz: f32| 1.0 - (-std::f32::consts::TAU * hz * seconds).exp();
        for i in 0..4 {
            let (p, before) = (&found[i], &self.last_found[i]);
            let speed = &mut self.speed[i];
            speed.0 += ((p.x - before.x) / seconds - speed.0) * share(SPEED_HZ);
            speed.1 += ((p.y - before.y) / seconds - speed.1) * share(SPEED_HZ);
            let follow = share(STILL_HZ + HZ_PER_SPEED * speed.0.hypot(speed.1));
            let corner = &mut self.quad[i];
            corner.x += (p.x - corner.x) * follow;
            corner.y += (p.y - corner.y) * follow;
        }
        self.last_found = found.clone();
    }
}

/// Decides when to take the next page without a tap, and never takes the same page twice.
#[derive(Default)]
pub struct AutoShutter {
    last_shot: Option<Vec<u8>>,
    disturbed: bool,
    missing: u32,
}

impl AutoShutter {
    pub fn should_fire(&mut self, page_visible: bool, steadiness: f32, signature: &[u8]) -> bool {
        self.missing = if page_visible { 0 } else { self.missing + 1 };
        let Some(last) = &self.last_shot else {
            return page_visible && steadiness >= 1.0;
        };
        let change = signature_difference(last, signature);
        if self.missing >= REMOVED_AFTER || change > DISTURBED {
            self.disturbed = true;
        }
        let needed = if self.disturbed { SLIGHTLY_DIFFERENT } else { DIFFERENT_PAGE };
        page_visible && steadiness >= 1.0 && change > needed
    }

    pub fn shot_taken(&mut self, signature: Vec<u8>) {
        self.last_shot = Some(signature);
        self.disturbed = false;
        self.missing = 0;
    }
}

/// Coarse picture of a frame, enough to tell whether the page changed.
pub fn frame_signature(luma: &[u8], width: usize, height: usize, stride: usize) -> Vec<u8> {
    let (cell_w, cell_h) = (width / SIGNATURE_SIDE, height / SIGNATURE_SIDE);
    let mut out = Vec::with_capacity(SIGNATURE_SIDE * SIGNATURE_SIDE);
    for cy in 0..SIGNATURE_SIDE {
        for cx in 0..SIGNATURE_SIDE {
            let (mut sum, mut count) = (0u32, 0u32);
            for y in (cy * cell_h..(cy + 1) * cell_h).step_by(3) {
                let row = y * stride + cx * cell_w;
                for value in luma[row..row + cell_w].iter().step_by(3) {
                    sum += *value as u32;
                    count += 1;
                }
            }
            out.push((sum / count.max(1)) as u8);
        }
    }
    out
}

/// Mean difference after removing overall brightness, so exposure drift is not a new page.
fn signature_difference(a: &[u8], b: &[u8]) -> f32 {
    if a.len() != b.len() || a.is_empty() {
        return f32::MAX;
    }
    let mean = |s: &[u8]| s.iter().map(|&v| v as f32).sum::<f32>() / s.len() as f32;
    let (mean_a, mean_b) = (mean(a), mean(b));
    a.iter()
        .zip(b)
        .map(|(&x, &y)| ((x as f32 - mean_a) - (y as f32 - mean_b)).abs())
        .sum::<f32>()
        / a.len() as f32
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pipeline::recipe::Point2D;

    fn quad(offset: f32) -> Quad {
        [(0.2, 0.2), (0.7, 0.2), (0.7, 0.8), (0.2, 0.8)]
            .map(|(x, y)| Point2D { x: x + offset, y })
    }

    /// Repeatable noise between -1.0 and 1.0.
    fn noise(seed: &mut u32) -> f32 {
        *seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (*seed >> 16) as f32 / 32_767.5 - 1.0
    }

    fn shaky(offset: f32, amount: f32, seed: &mut u32) -> Quad {
        quad(offset).map(|p| Point2D {
            x: p.x + noise(seed) * amount,
            y: p.y + noise(seed) * amount,
        })
    }

    #[test]
    fn steadiness_grows_when_still_and_resets_on_movement() {
        let mut tracker = QuadTracker::default();
        assert_eq!(tracker.update(Some(quad(0.0)), 0).steadiness, 0.0);
        assert!(tracker.update(Some(quad(0.005)), 350).steadiness > 0.4);
        assert_eq!(tracker.update(Some(quad(0.0)), 700).steadiness, 1.0);
        let moved: Vec<f32> = (1..=6)
            .map(|i| tracker.update(Some(quad(0.05)), 700 + 33 * i).steadiness)
            .collect();
        assert!(moved.iter().all(|&s| s < 1.0));
        assert!(moved[5] < 0.3, "{moved:?}");
    }

    #[test]
    fn detection_noise_does_not_move_a_resting_outline() {
        let (mut tracker, mut seed) = (QuadTracker::default(), 7);
        for i in 0..45 {
            tracker.update(Some(shaky(0.0, 0.004, &mut seed)), 33 * i);
        }
        let resting = tracker.shown.clone().unwrap();
        for i in 45..345 {
            let shown = tracker.update(Some(shaky(0.0, 0.004, &mut seed)), 33 * i);
            assert_eq!(max_corner_shift(&resting, &shown.quad.unwrap()), 0.0, "frame {i}");
            assert_eq!(shown.steadiness, 1.0);
        }
    }

    #[test]
    fn a_moving_page_is_followed_closely() {
        let (mut tracker, mut seed) = (QuadTracker::default(), 7);
        for i in 0..30 {
            tracker.update(Some(shaky(0.0, 0.002, &mut seed)), 33 * i);
        }
        // Crosses a fifth of the screen in two thirds of a second.
        for i in 1..=20 {
            let offset = 0.01 * i as f32;
            let shown = tracker.update(Some(shaky(offset, 0.002, &mut seed)), 33 * (30 + i));
            let behind = max_corner_shift(&shown.quad.unwrap(), &quad(offset));
            assert!(behind < 0.035, "{behind} behind at step {i}");
        }
    }

    #[test]
    fn short_false_hits_do_not_move_the_outline() {
        let mut tracker = QuadTracker::default();
        for i in 0..15 {
            tracker.update(Some(quad(0.0)), 33 * i);
        }
        for wrong in [0.06, 0.25] {
            for i in 1..CONFIRM_AT_REST {
                let after = tracker.update(Some(quad(wrong)), 500 + 33 * u64::from(i));
                assert_eq!(max_corner_shift(&after.quad.unwrap(), &quad(0.0)), 0.0);
                assert!(after.steadiness < 1.0);
            }
            tracker.update(Some(quad(0.0)), 640);
        }
        for i in 0..CONFIRM_AT_REST {
            tracker.update(Some(quad(0.25)), 700 + 33 * u64::from(i));
        }
        let confirmed = tracker.shown.unwrap();
        assert!(max_corner_shift(&confirmed, &quad(0.25)) < 1e-6);
    }

    #[test]
    fn short_dropouts_keep_the_outline() {
        let mut tracker = QuadTracker::default();
        tracker.update(Some(quad(0.0)), 0);
        for i in 0..MAX_MISSED {
            assert!(tracker.update(None, 33 * u64::from(i)).quad.is_some());
        }
        assert!(tracker.update(None, 400).quad.is_none());
    }

    #[test]
    fn auto_shutter_takes_each_page_once() {
        let page_a = vec![100u8; 256];
        let brighter_a = vec![130u8; 256];
        let page_b: Vec<u8> = (0..256).map(|i| if i % 2 == 0 { 90 } else { 110 }).collect();
        let mut shutter = AutoShutter::default();
        assert!(!shutter.should_fire(true, 0.5, &page_a));
        assert!(shutter.should_fire(true, 1.0, &page_a));
        shutter.shot_taken(page_a.clone());
        assert!(!shutter.should_fire(true, 1.0, &page_a));
        assert!(!shutter.should_fire(true, 1.0, &brighter_a));
        assert!(shutter.should_fire(true, 1.0, &page_b));
    }

    #[test]
    fn putting_the_same_page_back_does_not_fire_again() {
        let page = vec![100u8; 256];
        let mut shutter = AutoShutter::default();
        shutter.shot_taken(page.clone());
        for _ in 0..REMOVED_AFTER {
            assert!(!shutter.should_fire(false, 0.0, &page));
        }
        assert!(!shutter.should_fire(true, 1.0, &page));
    }
}
