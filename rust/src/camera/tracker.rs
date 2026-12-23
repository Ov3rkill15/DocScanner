use super::detect::{max_corner_shift, Quad};
use crate::pipeline::recipe::Point2D;

/// A jump this large is a new page or a false hit, so it needs a second frame to confirm it.
const JUMP: f32 = 0.12;
/// Hand shake below this still counts as holding steady.
const STEADY_SHIFT: f32 = 0.02;
const STEADY_MS: u64 = 700;
/// Frames without a page before the outline disappears.
const MAX_MISSED: u32 = 4;
/// Frames without a page that count as "the page was taken away".
const REMOVED_AFTER: u32 = 8;

const SIGNATURE_SIDE: usize = 16;
const DIFFERENT_PAGE: f32 = 6.0;
const SLIGHTLY_DIFFERENT: f32 = 2.0;
const DISTURBED: f32 = 18.0;

pub struct Tracked {
    pub quad: Option<Quad>,
    /// 0.0 while moving, 1.0 once held still long enough for an automatic shot.
    pub steadiness: f32,
}

/// Smooths the outline between frames and measures how long the page has been held still.
#[derive(Default)]
pub struct QuadTracker {
    shown: Option<Quad>,
    candidate: Option<Quad>,
    anchor: Option<(Quad, u64)>,
    missed: u32,
}

impl QuadTracker {
    pub fn update(&mut self, detected: Option<Quad>, now_ms: u64) -> Tracked {
        let Some(found) = detected else {
            self.missed += 1;
            self.candidate = None;
            if self.missed > MAX_MISSED {
                self.shown = None;
                self.anchor = None;
            }
            return Tracked { quad: self.shown.clone(), steadiness: 0.0 };
        };
        self.missed = 0;

        let shown = match &self.shown {
            None => found.clone(),
            Some(old) => {
                let shift = max_corner_shift(old, &found);
                if shift <= JUMP {
                    self.candidate = None;
                    blend(old, &found, (shift * 12.0).clamp(0.25, 0.9))
                } else if self
                    .candidate
                    .as_ref()
                    .is_some_and(|c| max_corner_shift(c, &found) <= JUMP)
                {
                    self.candidate = None;
                    found.clone()
                } else {
                    self.candidate = Some(found);
                    return Tracked { quad: Some(old.clone()), steadiness: 0.0 };
                }
            }
        };

        let since = match &self.anchor {
            Some((anchor, since)) if max_corner_shift(anchor, &found) <= STEADY_SHIFT => *since,
            _ => {
                self.anchor = Some((found, now_ms));
                now_ms
            }
        };
        self.shown = Some(shown.clone());
        Tracked {
            quad: Some(shown),
            steadiness: (now_ms.saturating_sub(since) as f32 / STEADY_MS as f32).min(1.0),
        }
    }
}

fn blend(from: &Quad, to: &Quad, t: f32) -> Quad {
    [0, 1, 2, 3].map(|i| Point2D {
        x: from[i].x + (to[i].x - from[i].x) * t,
        y: from[i].y + (to[i].y - from[i].y) * t,
    })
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

    fn quad(offset: f32) -> Quad {
        [(0.2, 0.2), (0.7, 0.2), (0.7, 0.8), (0.2, 0.8)]
            .map(|(x, y)| Point2D { x: x + offset, y })
    }

    #[test]
    fn steadiness_grows_when_still_and_resets_on_movement() {
        let mut tracker = QuadTracker::default();
        assert_eq!(tracker.update(Some(quad(0.0)), 0).steadiness, 0.0);
        assert!(tracker.update(Some(quad(0.005)), 350).steadiness > 0.4);
        assert_eq!(tracker.update(Some(quad(0.0)), 700).steadiness, 1.0);
        assert_eq!(tracker.update(Some(quad(0.05)), 733).steadiness, 0.0);
    }

    #[test]
    fn one_false_hit_does_not_move_the_outline() {
        let mut tracker = QuadTracker::default();
        tracker.update(Some(quad(0.0)), 0);
        let after = tracker.update(Some(quad(0.25)), 33).quad.unwrap();
        assert!(max_corner_shift(&after, &quad(0.0)) < 1e-6);
        let confirmed = tracker.update(Some(quad(0.25)), 66).quad.unwrap();
        assert!(max_corner_shift(&confirmed, &quad(0.25)) < 1e-6);
    }

    #[test]
    fn short_dropouts_keep_the_outline() {
        let mut tracker = QuadTracker::default();
        tracker.update(Some(quad(0.0)), 0);
        for i in 0..MAX_MISSED {
            assert!(tracker.update(None, 33 * u64::from(i)).quad.is_some());
        }
        assert!(tracker.update(None, 200).quad.is_none());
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
