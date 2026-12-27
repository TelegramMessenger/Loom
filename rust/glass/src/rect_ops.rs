use crate::{Rect, swift_max, swift_min};

pub const NULL: Rect = Rect::new(f64::INFINITY, f64::INFINITY, 0.0, 0.0);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Flavor {
    Linux,
    Apple,
}

pub const FLAVOR: Flavor = if cfg!(target_vendor = "apple") {
    Flavor::Apple
} else {
    Flavor::Linux
};

pub fn is_null(rect: Rect) -> bool {
    rect.x == f64::INFINITY || rect.y == f64::INFINITY
}

fn min_zero(flavor: Flavor, size: f64) -> f64 {
    let ignores_nan = flavor == Flavor::Apple && size.is_nan();
    if !ignores_nan && (size.is_nan() || size <= 0.0) {
        size
    } else {
        0.0
    }
}

fn max_zero(size: f64) -> f64 {
    if size.is_nan() || size > 0.0 {
        size
    } else {
        0.0
    }
}

pub fn min_x_in(flavor: Flavor, rect: Rect) -> f64 {
    rect.x + min_zero(flavor, rect.width)
}

pub fn min_y_in(flavor: Flavor, rect: Rect) -> f64 {
    rect.y + min_zero(flavor, rect.height)
}

pub fn max_x_in(flavor: Flavor, rect: Rect) -> f64 {
    match flavor {
        Flavor::Linux => rect.x + max_zero(rect.width),
        Flavor::Apple => min_x_in(flavor, rect) + rect.width.abs(),
    }
}

pub fn max_y_in(flavor: Flavor, rect: Rect) -> f64 {
    match flavor {
        Flavor::Linux => rect.y + max_zero(rect.height),
        Flavor::Apple => min_y_in(flavor, rect) + rect.height.abs(),
    }
}

pub fn mid_x_in(flavor: Flavor, rect: Rect) -> f64 {
    match flavor {
        Flavor::Linux => (min_x_in(flavor, rect) + max_x_in(flavor, rect)) / 2.0,
        Flavor::Apple => min_x_in(flavor, rect) + rect.width.abs() / 2.0,
    }
}

pub fn mid_y_in(flavor: Flavor, rect: Rect) -> f64 {
    match flavor {
        Flavor::Linux => (min_y_in(flavor, rect) + max_y_in(flavor, rect)) / 2.0,
        Flavor::Apple => min_y_in(flavor, rect) + rect.height.abs() / 2.0,
    }
}

pub fn standardized_in(flavor: Flavor, rect: Rect) -> Rect {
    if is_null(rect) {
        NULL
    } else {
        Rect::new(
            min_x_in(flavor, rect),
            min_y_in(flavor, rect),
            rect.width.abs(),
            rect.height.abs(),
        )
    }
}

pub fn intersection_in(flavor: Flavor, a: Rect, b: Rect) -> Option<Rect> {
    let (a, b) = (standardized_in(flavor, a), standardized_in(flavor, b));
    let apple = flavor == Flavor::Apple;
    let max = |p: f64, q: f64| {
        if apple {
            swift_max(q, p)
        } else {
            swift_max(p, q)
        }
    };
    let min = |p: f64, q: f64| {
        if apple {
            swift_min(q, p)
        } else {
            swift_min(p, q)
        }
    };
    let (x, y) = (max(a.x, b.x), max(a.y, b.y));
    let w = min(a.x + a.width, b.x + b.width) - x;
    let h = min(a.y + a.height, b.y + b.height) - y;
    if w < 0.0 || h < 0.0 {
        return None;
    }
    let normal = |v: f64| if flavor == Flavor::Linux { v + 0.0 } else { v };
    Some(Rect::new(normal(x), normal(y), w, h))
}

pub fn intersects_in(flavor: Flavor, a: Rect, b: Rect) -> bool {
    match flavor {
        Flavor::Linux => intersection_in(flavor, a, b).is_some(),
        Flavor::Apple => {
            !is_null(a)
                && !is_null(b)
                && min_x_in(flavor, a) < max_x_in(flavor, b)
                && max_x_in(flavor, a) > min_x_in(flavor, b)
                && min_y_in(flavor, a) < max_y_in(flavor, b)
                && max_y_in(flavor, a) > min_y_in(flavor, b)
        }
    }
}

pub fn inset_in(flavor: Flavor, rect: Rect, dx: f64, dy: f64) -> Rect {
    if is_null(rect) {
        return rect;
    }
    let s = standardized_in(flavor, rect);
    let (w, h) = (s.width - 2.0 * dx, s.height - 2.0 * dy);
    if w < 0.0 || h < 0.0 {
        NULL
    } else {
        Rect::new(s.x + dx, s.y + dy, w, h)
    }
}

pub fn offset_by_in(flavor: Flavor, rect: Rect, dx: f64, dy: f64) -> Rect {
    if is_null(rect) {
        return rect;
    }
    standardized_in(flavor, rect).offset(dx, dy)
}

pub fn min_x(rect: Rect) -> f64 {
    min_x_in(FLAVOR, rect)
}

pub fn min_y(rect: Rect) -> f64 {
    min_y_in(FLAVOR, rect)
}

pub fn max_x(rect: Rect) -> f64 {
    max_x_in(FLAVOR, rect)
}

pub fn max_y(rect: Rect) -> f64 {
    max_y_in(FLAVOR, rect)
}

pub fn mid_x(rect: Rect) -> f64 {
    mid_x_in(FLAVOR, rect)
}

pub fn mid_y(rect: Rect) -> f64 {
    mid_y_in(FLAVOR, rect)
}

pub fn width(rect: Rect) -> f64 {
    rect.width.abs()
}

pub fn height(rect: Rect) -> f64 {
    rect.height.abs()
}

pub fn intersection(a: Rect, b: Rect) -> Option<Rect> {
    intersection_in(FLAVOR, a, b)
}

pub fn intersects(a: Rect, b: Rect) -> bool {
    intersects_in(FLAVOR, a, b)
}

pub fn inset(rect: Rect, dx: f64, dy: f64) -> Rect {
    inset_in(FLAVOR, rect, dx, dy)
}

pub fn offset_by(rect: Rect, dx: f64, dy: f64) -> Rect {
    offset_by_in(FLAVOR, rect, dx, dy)
}

pub fn union_in(flavor: Flavor, a: Rect, b: Rect) -> Rect {
    if is_null(a) {
        return b;
    }
    if is_null(b) {
        return a;
    }
    let (a, b) = (standardized_in(flavor, a), standardized_in(flavor, b));
    let (x0, y0) = (swift_min(a.x, b.x), swift_min(a.y, b.y));
    let x1 = swift_max(a.x + a.width, b.x + b.width);
    let y1 = swift_max(a.y + a.height, b.y + b.height);
    Rect::new(x0, y0, x1 - x0, y1 - y0)
}

pub fn union(a: Rect, b: Rect) -> Rect {
    union_in(FLAVOR, a, b)
}

pub fn glass_box(rect: Rect) -> [f64; 4] {
    [min_x(rect), min_y(rect), width(rect), height(rect)]
}

#[cfg(test)]
mod tests {
    use super::*;

    const NAN: f64 = f64::NAN;
    const INF: f64 = f64::INFINITY;

    fn bits(v: f64) -> u64 {
        v.to_bits()
    }

    #[test]
    fn apple_ignores_a_nan_size_for_the_minimum_and_adds_the_widths_for_the_maximum() {
        let r = Rect::new(0.0, 0.0, NAN, 2.0);
        assert_eq!(min_x_in(Flavor::Apple, r), 0.0);
        assert!(min_x_in(Flavor::Linux, r).is_nan());
        let r = Rect::new(0.0, 0.0, -INF, 2.0);
        assert!(max_x_in(Flavor::Apple, r).is_nan());
        assert_eq!(max_x_in(Flavor::Linux, r), 0.0);
        let r = Rect::new(-0.0, 0.0, 0.0, 0.0);
        assert_eq!(bits(min_x_in(Flavor::Apple, r)), bits(0.0));
    }

    #[test]
    fn the_midpoint_follows_the_system() {
        let r = Rect::new(0.1, 0.2, 0.7, 0.3);
        assert_eq!(mid_x_in(Flavor::Apple, r), 0.1 + 0.7 / 2.0);
        assert_eq!(mid_x_in(Flavor::Linux, r), (0.1 + (0.1 + 0.7)) / 2.0);
    }

    #[test]
    fn a_touching_rectangle_does_not_intersect_on_apple() {
        let (a, b) = (
            Rect::new(0.0, -3.0, 2.0, 2.0),
            Rect::new(1.0, -1.0, 3.0, 5.0),
        );
        assert!(!intersects_in(Flavor::Apple, a, b));
        assert!(intersects_in(Flavor::Linux, a, b));
    }
}
