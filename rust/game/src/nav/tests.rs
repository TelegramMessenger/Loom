use super::{NavGrid, NavShape, NavShapeKind};
use crate::Point;

fn circle(x: f32, z: f32, radius: f32) -> NavShape {
    NavShape::circle(x, z, radius).unwrap()
}

fn turned(x: f32, z: f32, width: f32, depth: f32, degrees: f32) -> NavShape {
    NavShape::rectangle(x, z, width, depth, degrees).unwrap()
}

fn rectangle(x: f32, z: f32, width: f32, depth: f32) -> NavShape {
    turned(x, z, width, depth, 0.0)
}

fn grid(origin: Point, size: Point, cell: f32, blocked: &[NavShape]) -> NavGrid {
    let mut grid = NavGrid::new(origin, size, cell, 1 << 20, None).unwrap();
    grid.update(blocked, &[]);
    grid
}

fn field() -> NavGrid {
    grid([-16.0, -8.0], [32.0, 16.0], 1.0, &[])
}

fn is_clear(grid: &mut NavGrid, a: Point, b: Point, radius: f32) -> bool {
    let around = (grid.clearance_at(a), grid.clearance_at(b));
    grid.field.is_clear(a, b, radius, around, i64::MAX)
}

fn assert_close(grid: &NavGrid, blocked: &[NavShape], accuracy: f32) {
    for (index, clearance) in grid.clearance().iter().enumerate() {
        let center = grid.field.center(index);
        let expected = blocked.iter().map(|shape| shape.distance(center)).fold(grid.field.cap, f32::min);
        assert!((clearance - expected).abs() <= accuracy, "{index}: {clearance} {expected}");
    }
}

#[test]
fn wide_boxes_that_are_almost_straight_match_plain_distances() {
    let mut grid = grid([-4.0; 2], [8.0; 2], 0.25, &[]);
    for angle in [0.00005, -0.00005, 89.99995, 90.00005, 179.99995, 0.0001, 90.0001, 0.06, 89.94] {
        let wide = [turned(0.0, 0.0, 200_000.0, 0.4, angle)];
        grid.update(&wide, &[]);
        assert_close(&grid, &wide, 1e-3);
    }
}

#[test]
fn uneven_cells_far_from_the_origin_match_plain_distances() {
    let origin = 50_000.0;
    for cell in [0.1, 0.3, 0.6, 0.7] {
        let size = cell * 16.0;
        let shapes = [
            turned(origin + size * 0.4, origin + size * 0.5, size * 0.3, cell * 1.4, 23.0),
            circle(origin + size * 0.75, origin + size * 0.35, cell * 1.8),
        ];
        let mut grid = grid([origin; 2], [size; 2], cell, &shapes);
        assert_close(&grid, &shapes, 2e-2);
        let free = grid.nearest_free([origin + size * 0.1; 2], cell * 0.25).unwrap();
        assert!(grid.clearance_at(free) >= cell * 0.25 - 1e-3);
    }
}

#[test]
fn values_that_are_not_numbers_cover_no_cells() {
    let grid = grid([0.0; 2], [16.0; 2], 1.0, &[]);
    assert!(grid.field.frame.cells((f32::NAN, f32::NAN), (0.0, 4.0)).is_empty());
}

#[test]
fn a_long_step_sees_a_post_in_a_far_bucket() {
    let mut grid = grid([0.0; 2], [64.0, 32.0], 1.0, &[rectangle(32.0, 16.0, 0.5, 0.5)]);
    assert!(!is_clear(&mut grid, [2.0, 16.0], [62.0, 16.0], 0.2));
    assert!(is_clear(&mut grid, [2.0, 8.0], [62.0, 8.0], 0.2));
}

const RADIUS: f32 = 0.02;
const ENDS: [Point; 2] = [[0.8, 0.95], [4.5, 0.5]];

fn split(extra: &[NavShape]) -> NavGrid {
    let mut shapes = vec![circle(1.0, 0.5, 0.08), circle(2.65, 0.725, 0.08)];
    shapes.extend(extra);
    grid([0.0; 2], [5.0, 1.0], 1.0, &shapes)
}

fn assert_steps(grid: &mut NavGrid, points: &[Point]) {
    assert!(points.windows(2).all(|pair| is_clear(grid, pair[0], pair[1], RADIUS)));
}

#[test]
fn a_free_end_joins_more_than_its_nearest_region() {
    let [a, b] = ENDS;
    for (start, target) in [(a, b), (b, a)] {
        let mut grid = split(&[]);
        assert!(grid.clearance_at(start) > RADIUS && grid.clearance_at(target) > RADIUS);
        assert!(!is_clear(&mut grid, start, target, RADIUS));
        let mut other = split(&[]);
        assert!((0..2).all(|_| other.reachable(start, target, RADIUS)));
        for _ in 0..3 {
            let path = grid.path(start, target, RADIUS, 20_000, 50_000).unwrap();
            assert!(path.reached);
            assert_eq!((path.points[0], path.points[path.points.len() - 1]), (start, target));
            assert_steps(&mut grid, &path.points);
        }
    }
}

#[test]
fn another_start_works_with_cached_radii_and_a_limit() {
    let [a, b] = ENDS;
    let mut grid = split(&[]);
    assert!(grid.reachable(b, a, 0.01) && grid.reachable(a, b, RADIUS));
    let mut larger = split(&[]);
    assert!(larger.reachable(b, a, 0.03) && larger.reachable(a, b, RADIUS));
    for limit in 1..=4 {
        for candidate in [&mut grid, &mut split(&[])] {
            let path = candidate.path(a, b, RADIUS, limit, 50_000).unwrap();
            assert!(candidate.last_expanded() <= limit);
            assert_eq!(path.reached, limit == 4);
        }
    }
}

#[test]
fn a_partial_path_can_end_in_another_visible_region() {
    let [a, b] = ENDS;
    let mut grid = split(&[rectangle(3.5, 0.5, 0.1, 1.0)]);
    for _ in 0..3 {
        let path = grid.path(a, b, RADIUS, 20_000, 50_000).unwrap();
        assert!(!path.reached);
        assert_eq!(path.points[path.points.len() - 1], [2.5, 0.5]);
        assert_steps(&mut grid, &path.points);
    }
    assert!(!grid.reachable(a, b, RADIUS) && !grid.reachable(b, a, RADIUS));
    assert!(!grid.reachable(a, [3.5, 0.5], RADIUS));
}

#[test]
fn a_fence_between_centers_separates_regions_and_ends() {
    let mut grid = field();
    for angle in [0.0, 17.0, 143.0] {
        let fence = turned(0.03125, 0.0, 0.0001, 32.0, angle);
        grid.update(&[fence], &[]);
        for (radius, sign) in [(0.0, -1.0), (0.0, 1.0), (0.0005, -1.0), (0.0005, 1.0)] {
            let (a, b) = ([-12.0 * sign, 0.0], [12.0 * sign, 0.0]);
            assert!(!grid.reachable(a, b, radius));
            let path = grid.path(a, b, radius, 20_000, 50_000).unwrap();
            assert!(!path.reached);
            let side = |[x, z]: Point| (x - fence.x) * fence.cosine - z * fence.sine;
            assert!(path.points.iter().all(|point| side(*point) * sign * fence.cosine < 0.0));
        }
    }
    grid.update(&[rectangle(0.03125, 0.0, 0.001, 16.0)], &[]);
    assert!(!grid.reachable([-0.5, 0.5], [0.0625, 0.5], 0.0));
}

#[test]
fn smoothing_does_not_skip_a_tiny_post() {
    let mut grid = field();
    let post = circle(0.03125, 0.5, 0.001);
    grid.update(&[post], &[]);
    let (a, b) = ([-14.5, 0.5], [14.5, 0.5]);
    assert!(!is_clear(&mut grid, a, b, 0.0));
    for budget in [0, 1, 50_000] {
        let path = grid.path(a, b, 0.0, 20_000, budget).unwrap();
        assert!(path.reached && path.points.len() > 2);
        for pair in path.points.windows(2) {
            let [p, q] = [pair[0], pair[1]];
            let (v, w) = ([q[0] - p[0], q[1] - p[1]], [post.x - p[0], post.z - p[1]]);
            let part = ((v[0] * w[0] + v[1] * w[1]) / (v[0] * v[0] + v[1] * v[1])).clamp(0.0, 1.0);
            let gap = [w[0] - v[0] * part, w[1] - v[1] * part];
            assert!(gap[0] * gap[0] + gap[1] * gap[1] >= post.half_width * post.half_width);
        }
    }
}

#[test]
fn openings_must_cover_every_blocked_part() {
    let mut grid = field();
    let (a, b) = ([-12.0, 0.0], [12.0, 0.0]);
    let (wall, left) = ([rectangle(0.0, 0.0, 4.0, 16.0)], rectangle(-1.5, 0.0, 4.0, 1.0));
    grid.update(&wall, &[circle(1.5, 0.0, 2.0), left]);
    assert!(is_clear(&mut grid, a, b, 0.5));
    assert!(!is_clear(&mut grid, a, b, 0.5001));
    grid.update(&wall, &[left, circle(1.5001, 0.0, 2.0)]);
    assert!(!is_clear(&mut grid, a, b, 0.5));
    assert!(!is_clear(&mut grid, b, a, 0.5));
    assert!(is_clear(&mut grid, a, b, 0.49));
}

#[test]
fn separate_obstacles_allow_gaps_only_in_free_space() {
    let mut grid = field();
    let (left, right) = (circle(-9.0, 0.0, 1.0), rectangle(9.0, 0.0, 2.0, 2.0));
    let (a, b) = ([-15.0, 0.0], [15.0, 0.0]);
    let bridge = rectangle(-9.0, 0.0, 3.0, 1.0);
    grid.update(&[right, left], &[circle(9.0, 0.0, 1.5), bridge]);
    assert!(is_clear(&mut grid, a, b, 0.25));
    assert!(!is_clear(&mut grid, a, b, 0.2501));
    grid.update(&[left, right], &[bridge]);
    assert!(!is_clear(&mut grid, a, b, 0.25));
}

#[test]
fn a_free_start_inside_a_tiny_ring_cannot_leave_through_its_wall() {
    let mut grid = field();
    let (ring, target) = ([rectangle(0.0, 0.0, 0.6, 0.6)], [3.0, 0.0]);
    grid.update(&ring, &[circle(0.0, 0.0, 0.2)]);
    assert_eq!(grid.path([0.0; 2], target, 0.1, 20_000, 50_000), None);
    assert!(!grid.reachable([0.0; 2], target, 0.1));
    grid.update(&ring, &[]);
    assert!(grid.path([0.0; 2], target, 0.1, 20_000, 50_000).unwrap().reached);
    assert!(grid.reachable([0.0; 2], target, 0.1));
}

#[test]
fn touching_sides_and_rounded_corners() {
    let mut grid = field();
    grid.update(&[rectangle(0.0, 0.0, 2.0, 2.0)], &[]);
    assert!(is_clear(&mut grid, [-4.0, 1.0], [4.0, 1.0], 0.0));
    assert!(is_clear(&mut grid, [-4.0, 1.5], [4.0, 1.5], 0.5));
    assert!(is_clear(&mut grid, [1.0, 1.75], [1.75, 1.0], 0.5));
    assert!(!is_clear(&mut grid, [1.0, 1.70], [1.70, 1.0], 0.5));
    grid.update(&[circle(0.03125, 0.0, 0.25)], &[]);
    assert!(is_clear(&mut grid, [-4.0, 0.5], [4.0, 0.5], 0.25));
    assert!(!is_clear(&mut grid, [-4.0, 0.5], [4.0, 0.5], 0.25f32.next_up()));
}

fn exact_distance(shape: &NavShape, a: Point, b: Point, part: f64) -> f64 {
    let along = |axis: usize| f64::from(a[axis]) + (f64::from(b[axis]) - f64::from(a[axis])) * part;
    let (x, z) = (along(0) - f64::from(shape.x), along(1) - f64::from(shape.z));
    if shape.kind == NavShapeKind::Circle {
        return x.hypot(z) - f64::from(shape.half_width);
    }
    let (sine, cosine) = f64::from(shape.degrees).to_radians().sin_cos();
    let dx = (x * cosine - z * sine).abs() - f64::from(shape.half_width);
    let dz = (x * sine + z * cosine).abs() - f64::from(shape.half_depth);
    dx.max(0.0).hypot(dz.max(0.0))
}

#[test]
fn grazing_steps_agree_with_the_smallest_distance() {
    let mut grid = field();
    for shape in [circle(0.043, -0.07, 0.32), turned(0.13, 0.06, 1.25, 0.35, 33.0)] {
        grid.update(&[shape], &[]);
        for i in 0..72 {
            let (sine, cosine) = (f64::from(i) * std::f64::consts::PI / 72.0).sin_cos();
            let (x, z) = (cosine as f32, sine as f32);
            let a = [-z * 1.25 - x * 6.7, x * 1.25 - z * 6.7];
            let b = [-z * 1.25 + x * 5.3, x * 1.25 + z * 5.3];
            let (mut low, mut high) = (0.0, 1.0);
            for _ in 0..80 {
                let (u, v) = ((2.0 * low + high) / 3.0, (low + 2.0 * high) / 3.0);
                if exact_distance(&shape, a, b, u) < exact_distance(&shape, a, b, v) {
                    high = v;
                } else {
                    low = u;
                }
            }
            let smallest = exact_distance(&shape, a, b, low) as f32;
            for (p, q) in [(a, b), (b, a)] {
                assert!(is_clear(&mut grid, p, q, smallest - 0.00001));
                assert!(!is_clear(&mut grid, p, q, smallest + 0.00001));
            }
        }
    }
}
