use super::outline::{find_outline, Search};
use crate::pipeline::recipe::Point2D;

/// Page corners in TL, TR, BR, BL order, normalized to 0.0..=1.0.
pub type Quad = [Point2D; 4];

/// Smaller outlines are almost always objects lying next to the page.
const MIN_AREA: f32 = 0.08;

/// Finds the page outline in a grayscale frame. `stride` is the number of bytes per row.
pub fn detect_quad(luma: &[u8], width: u32, height: u32, stride: u32) -> Option<Quad> {
    detect_quad_near(luma, width, height, stride, None)
}

/// Like `detect_quad`, but prefers the outline that lies near `expected`, the one found in the
/// frame before. Otherwise two almost equally good outlines take turns from frame to frame.
pub fn detect_quad_near(
    luma: &[u8],
    width: u32,
    height: u32,
    stride: u32,
    expected: Option<&Quad>,
) -> Option<Quad> {
    detect_page(luma, width, height, stride, expected)
        .page
        .map(|page| page.quad)
}

pub struct DetectedPage {
    pub quad: Quad,
    /// Share of the least visible side that has an edge under it, 0.0..=1.0.
    pub weakest_side: f32,
}

#[derive(Default)]
pub struct Detection {
    pub page: Option<DetectedPage>,
    /// A table or printed border is in view, but not the edges of the page around it.
    pub only_print: bool,
}

pub fn detect_page(
    luma: &[u8],
    width: u32,
    height: u32,
    stride: u32,
    expected: Option<&Quad>,
) -> Detection {
    let (w, h, stride) = (width as usize, height as usize, stride as usize);
    if w < 64 || h < 64 || stride < w || luma.len() < stride * (h - 1) + w {
        return Detection::default();
    }
    let expected = expected.map(|q| [0, 1, 2, 3].map(|i| (q[i].x * w as f32, q[i].y * h as f32)));
    let found = match find_outline(luma, w, h, stride, expected) {
        Search::Page(found) => found,
        Search::PrintedFrame => {
            return Detection {
                page: None,
                only_print: true,
            }
        }
        Search::Nothing => return Detection::default(),
    };
    let quad = order_corners(found.corners.map(|(x, y)| Point2D {
        x: (x / w as f32).clamp(0.0, 1.0),
        y: (y / h as f32).clamp(0.0, 1.0),
    }));
    let page = (is_convex(&quad) && area(&quad) >= MIN_AREA).then_some(DetectedPage {
        quad,
        weakest_side: found.weakest_side,
    });
    Detection {
        page,
        only_print: false,
    }
}

/// Turns a point from sensor space into upright space, `degrees` clockwise.
pub fn rotate_point(p: &Point2D, degrees: i32) -> Point2D {
    let (x, y) = match degrees.rem_euclid(360) {
        90 => (1.0 - p.y, p.x),
        180 => (1.0 - p.x, 1.0 - p.y),
        270 => (p.y, 1.0 - p.x),
        _ => (p.x, p.y),
    };
    Point2D { x, y }
}

pub fn rotate_quad(quad: &Quad, degrees: i32) -> Quad {
    order_corners([0, 1, 2, 3].map(|i| rotate_point(&quad[i], degrees)))
}

/// Largest distance any corner moved between two outlines.
pub fn max_corner_shift(a: &Quad, b: &Quad) -> f32 {
    a.iter()
        .zip(b)
        .map(|(p, q)| (p.x - q.x).hypot(p.y - q.y))
        .fold(0.0, f32::max)
}

pub fn area(quad: &Quad) -> f32 {
    let mut sum = 0.0;
    for i in 0..4 {
        let (a, b) = (&quad[i], &quad[(i + 1) % 4]);
        sum += a.x * b.y - b.x * a.y;
    }
    sum.abs() * 0.5
}

/// Sorts corners clockwise on screen, starting from the one nearest the top left.
fn order_corners(mut points: Quad) -> Quad {
    let cx = points.iter().map(|p| p.x).sum::<f32>() / 4.0;
    let cy = points.iter().map(|p| p.y).sum::<f32>() / 4.0;
    let angle = |p: &Point2D| (p.y - cy).atan2(p.x - cx);
    points.sort_by(|a, b| angle(a).total_cmp(&angle(b)));
    let first = (0..4)
        .min_by(|&a, &b| (points[a].x + points[a].y).total_cmp(&(points[b].x + points[b].y)))
        .unwrap_or(0);
    points.rotate_left(first);
    points
}

fn is_convex(quad: &Quad) -> bool {
    (0..4).all(|i| {
        let (a, b, c) = (&quad[i], &quad[(i + 1) % 4], &quad[(i + 2) % 4]);
        (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) > 0.0
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::camera::page_change::sample::{corners, form, view};
    use imageproc::drawing::draw_polygon_mut;
    use imageproc::point::Point;

    fn page_on(table: u8, page: u8, corners: [(i32, i32); 4]) -> image::GrayImage {
        let mut img = image::GrayImage::from_pixel(640, 480, image::Luma([table]));
        draw_polygon_mut(
            &mut img,
            &corners.map(|(x, y)| Point::new(x, y)),
            image::Luma([page]),
        );
        img
    }

    fn assert_near(quad: &Quad, corners: [(i32, i32); 4]) {
        for (p, (x, y)) in quad.iter().zip(corners) {
            let (dx, dy) = (p.x * 640.0 - x as f32, p.y * 480.0 - y as f32);
            assert!(dx.hypot(dy) < 8.0, "corner {p:?} is far from ({x}, {y})");
        }
    }

    #[test]
    fn finds_page_on_dark_and_light_tables() {
        let corners = [(120, 60), (520, 80), (540, 420), (100, 400)];
        for table in [40, 205] {
            let img = page_on(table, 245, corners);
            let quad = detect_quad(img.as_raw(), 640, 480, 640).expect("page not found");
            assert_near(&quad, corners);
        }
    }

    #[test]
    fn reads_padded_camera_rows() {
        let corners = [(120, 60), (520, 80), (540, 420), (100, 400)];
        let img = page_on(60, 240, corners);
        let mut padded = Vec::new();
        for row in img.as_raw().chunks(640) {
            padded.extend_from_slice(row);
            padded.extend_from_slice(&[0; 64]);
        }
        let quad = detect_quad(&padded, 640, 480, 704).expect("page not found");
        assert_near(&quad, corners);
    }

    #[test]
    fn a_finger_over_the_edge_does_not_hide_the_page() {
        let corners = [(120, 60), (520, 80), (540, 420), (100, 400)];
        let mut img = page_on(60, 240, corners);
        let finger = [(480, 220), (639, 200), (639, 270), (480, 280)];
        draw_polygon_mut(
            &mut img,
            &finger.map(|(x, y)| Point::new(x, y)),
            image::Luma([150]),
        );
        let quad = detect_quad(img.as_raw(), 640, 480, 640).expect("page not found");
        assert_near(&quad, corners);
    }

    #[test]
    fn the_known_outline_wins_over_a_close_rival() {
        // A framed form: its printed border is almost as good an outline as the paper itself.
        let outer = [(90, 50), (550, 50), (550, 430), (90, 430)];
        let inner = [(120, 78), (520, 78), (520, 402), (120, 402)];
        let mut img = page_on(120, 180, outer);
        draw_polygon_mut(
            &mut img,
            &inner.map(|(x, y)| Point::new(x, y)),
            image::Luma([245]),
        );
        for known in [outer, inner] {
            let expected = known.map(|(x, y)| Point2D {
                x: x as f32 / 640.0,
                y: y as f32 / 480.0,
            });
            let quad = detect_quad_near(img.as_raw(), 640, 480, 640, Some(&expected));
            assert_near(&quad.expect("page not found"), known);
        }
    }

    #[test]
    fn empty_table_has_no_page() {
        let img = image::GrayImage::from_pixel(640, 480, image::Luma([120]));
        assert!(detect_quad(img.as_raw(), 640, 480, 640).is_none());
    }

    #[test]
    fn sensor_rotation_keeps_corner_order_and_can_be_undone() {
        let quad =
            [(0.2, 0.1), (0.8, 0.15), (0.85, 0.9), (0.15, 0.85)].map(|(x, y)| Point2D { x, y });
        for degrees in [0, 90, 180, 270] {
            let upright = rotate_quad(&quad, degrees);
            assert!(upright[0].x < upright[1].x && upright[0].y < upright[3].y);
            let back = rotate_quad(&upright, 360 - degrees);
            assert!(max_corner_shift(&quad, &back) < 1e-5);
        }
        let corner = rotate_point(&Point2D { x: 0.0, y: 0.0 }, 90);
        assert_eq!((corner.x, corner.y), (1.0, 0.0));
    }

    fn form_on(table: u8, x: f32, y: f32, width: f32) -> (Detection, Quad) {
        let quad = corners(x, y, width);
        let picture = view(&form(1), table, &quad);
        (detect_page(picture.as_raw(), 480, 640, 480, None), quad)
    }

    #[test]
    fn a_table_does_not_hide_the_edges_of_its_page() {
        for table in [60, 200, 225] {
            let (found, quad) = form_on(table, 45.0, 40.0, 380.0);
            let page = found.page.unwrap_or_else(|| panic!("no page on {table}"));
            assert!(
                max_corner_shift(&page.quad, &quad) < 0.02,
                "table taken on {table}"
            );
        }
    }

    #[test]
    fn a_table_alone_is_not_a_page() {
        let (found, _) = form_on(60, -20.0, -20.0, 520.0);
        assert!(found.page.is_none() && found.only_print);
    }
}
