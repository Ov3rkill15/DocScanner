use super::detect::{max_corner_shift, Quad};
use super::page_change::PageLook;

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

/// Share of the print that may be missing while it is still the same page (`PageLook`). On a photo
/// of one exam sheet taken twice, with a hand's shadow on it, this was 0.07; other handwriting on
/// that sheet gave 0.19 and more.
pub const SAME_PAGE: f32 = 0.09;
/// The same when no page was seen leaving, so another one is less likely.
const SAME_UNTOUCHED: f32 = 0.15;
/// This many frames in a row must show another page.
const OTHER_FRAMES: u32 = 3;
/// A page found to be the same is looked at again after this time.
const RECHECK_MS: u64 = 1000;
/// A view that differs by less than this has not moved.
pub const SAME_VIEW: f32 = 0.01;
const SETTLE_MS: u64 = 300;
/// An outline that appears within this time after a photo belongs to the photographed page.
const OUTLINE_LATE_MS: u64 = 1500;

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
                *self = Self {
                    missed: self.missed,
                    ..Self::default()
                };
            }
            return self.in_doubt();
        };
        self.missed = 0;

        let agrees = self
            .last_found
            .as_ref()
            .is_some_and(|l| max_corner_shift(l, &found) <= JUMP);
        self.agreeing = if agrees { self.agreeing + 1 } else { 1 };
        self.last_found = Some(found.clone());

        let needed = if self.at_rest {
            CONFIRM_AT_REST
        } else {
            CONFIRM_MOVING
        };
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
        Tracked {
            quad: self.shown.clone(),
            steadiness: self.steadiness,
        }
    }

    fn in_doubt(&self) -> Tracked {
        Tracked {
            quad: self.shown.clone(),
            steadiness: self.steadiness.min(IN_DOUBT),
        }
    }

    fn show(&mut self, smoothed: &Quad, now_ms: u64) {
        if self.at_rest {
            let away = self
                .shown
                .as_ref()
                .map_or(1.0, |s| max_corner_shift(s, smoothed));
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
        Self {
            last_found: quad.clone(),
            quad,
            speed: [(0.0, 0.0); 4],
            at_ms: now_ms,
        }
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

/// What the last photo showed.
enum LastShot {
    Page(PageLook),
    /// Taken by hand while no outline was visible.
    Unseen {
        at_ms: u64,
    },
}

/// Decides when to take the next page without a tap, and never takes the same page twice.
#[derive(Default)]
pub struct AutoShutter {
    last_shot: Option<LastShot>,
    /// No page was in view for a while since the last photo.
    removed: bool,
    missing: u32,
    settled: Option<Settled>,
}

/// A view that has not changed since the given time: no hand and no page is moving.
struct Settled {
    view: PageLook,
    since: u64,
    /// Frames in a row that showed another page than the last photo.
    other_frames: u32,
    /// The page was found to be the same, so it is left alone until then.
    same_until: u64,
}

impl AutoShutter {
    /// `look` is None while no page is visible.
    pub fn should_fire(&mut self, look: Option<&PageLook>, steadiness: f32, now_ms: u64) -> bool {
        let Some(look) = look else {
            self.missing += 1;
            self.removed |= self.missing >= REMOVED_AFTER;
            self.settled = None;
            return false;
        };
        self.missing = 0;

        if !matches!(&self.settled, Some(s) if s.view.movement(look) <= SAME_VIEW) {
            let (view, since) = (look.clone(), now_ms);
            self.settled = Some(Settled {
                view,
                since,
                other_frames: 0,
                same_until: 0,
            });
        }
        let Some(settled) = &mut self.settled else {
            return false;
        };
        let quiet = steadiness >= 1.0 && now_ms.saturating_sub(settled.since) >= SETTLE_MS;

        match &self.last_shot {
            None => quiet,
            Some(LastShot::Page(last)) => {
                if !quiet || now_ms < settled.same_until {
                    return false;
                }
                if settled.other_frames < OTHER_FRAMES {
                    let allowed = if self.removed {
                        SAME_PAGE
                    } else {
                        SAME_UNTOUCHED
                    };
                    if last.difference(look) > allowed {
                        settled.other_frames += 1;
                    } else {
                        settled.other_frames = 0;
                        settled.same_until = now_ms + RECHECK_MS;
                    }
                }
                settled.other_frames >= OTHER_FRAMES
            }
            Some(LastShot::Unseen { at_ms }) => {
                if now_ms.saturating_sub(*at_ms) < OUTLINE_LATE_MS {
                    // The outline came just after the photo, so this is the page on it.
                    self.last_shot = Some(LastShot::Page(look.clone()));
                    self.removed = false;
                    return false;
                }
                quiet
            }
        }
    }

    pub fn shot_taken(&mut self, look: Option<PageLook>, now_ms: u64) {
        self.last_shot = Some(match look {
            Some(look) => LastShot::Page(look),
            None => LastShot::Unseen { at_ms: now_ms },
        });
        self.removed = false;
        self.missing = 0;
        self.settled = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::camera::page_change::sample::{corners, form, look};
    use crate::pipeline::recipe::Point2D;

    fn quad(offset: f32) -> Quad {
        [(0.2, 0.2), (0.7, 0.2), (0.7, 0.8), (0.2, 0.8)].map(|(x, y)| Point2D { x: x + offset, y })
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
            assert_eq!(
                max_corner_shift(&resting, &shown.quad.unwrap()),
                0.0,
                "frame {i}"
            );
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

    /// Shows a page for a second, 30 frames a second; true if a photo would be taken.
    fn hold(shutter: &mut AutoShutter, look: &PageLook, now_ms: &mut u64) -> bool {
        (0..30).any(|_| {
            *now_ms += 33;
            shutter.should_fire(Some(look), 1.0, *now_ms)
        })
    }

    fn remove(shutter: &mut AutoShutter, now_ms: &mut u64) {
        for _ in 0..REMOVED_AFTER {
            *now_ms += 33;
            assert!(!shutter.should_fire(None, 0.0, *now_ms));
        }
    }

    #[test]
    fn a_page_is_taken_once_wherever_it_moves() {
        let (mut shutter, mut now) = (AutoShutter::default(), 0);
        let sheet = form(1);
        let first = look(&sheet, &corners(45.0, 40.0, 380.0));
        assert!(!shutter.should_fire(Some(&first), 0.5, 0));
        assert!(hold(&mut shutter, &first, &mut now));
        shutter.shot_taken(Some(first), now);
        for (x, y) in [(45.0, 40.0), (52.0, 44.0), (75.0, 70.0)] {
            assert!(!hold(
                &mut shutter,
                &look(&sheet, &corners(x, y, 380.0)),
                &mut now
            ));
        }
        remove(&mut shutter, &mut now);
        assert!(!hold(
            &mut shutter,
            &look(&sheet, &corners(60.0, 50.0, 370.0)),
            &mut now
        ));
    }

    #[test]
    fn the_next_form_is_taken_once_it_lies_still() {
        let (mut shutter, mut now) = (AutoShutter::default(), 0);
        let quad = corners(45.0, 40.0, 380.0);
        shutter.shot_taken(Some(look(&form(1), &quad)), now);
        remove(&mut shutter, &mut now);
        let next = look(&form(2), &corners(50.0, 45.0, 375.0));
        assert!(
            !shutter.should_fire(Some(&next), 1.0, now + 33),
            "still settling"
        );
        assert!(hold(&mut shutter, &next, &mut now));
    }

    #[test]
    fn a_tap_before_the_outline_shows_counts_for_that_page() {
        let (mut shutter, mut now) = (AutoShutter::default(), 0);
        let quad = corners(45.0, 40.0, 380.0);
        shutter.shot_taken(None, now);
        remove(&mut shutter, &mut now);
        assert!(!hold(&mut shutter, &look(&form(1), &quad), &mut now));
        remove(&mut shutter, &mut now);
        assert!(hold(&mut shutter, &look(&form(2), &quad), &mut now));
    }
}
