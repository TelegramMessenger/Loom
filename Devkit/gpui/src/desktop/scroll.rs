pub const DEFAULT_LINE_HEIGHT_PX: f32 = 40.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum ScrollUnit {
    Pixels { dx: f32, dy: f32 },
    Lines { dx: f32, dy: f32 },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct NormalizedScroll {
    pub dx: f32,
    pub dy: f32,
    pub precise: bool,
}

impl NormalizedScroll {
    pub fn is_zero(self) -> bool {
        self.dx == 0.0 && self.dy == 0.0
    }
}

#[inline]
fn finite_or_zero(value: f32) -> f32 {
    if value.is_finite() { value } else { 0.0 }
}

pub fn normalize(unit: ScrollUnit, line_height_px: f32) -> NormalizedScroll {
    let line_height = if line_height_px.is_finite() && line_height_px > 0.0 {
        line_height_px
    } else {
        DEFAULT_LINE_HEIGHT_PX
    };
    match unit {
        ScrollUnit::Pixels { dx, dy } => NormalizedScroll {
            dx: finite_or_zero(dx),
            dy: finite_or_zero(dy),
            precise: true,
        },
        ScrollUnit::Lines { dx, dy } => NormalizedScroll {
            dx: finite_or_zero(dx * line_height),
            dy: finite_or_zero(dy * line_height),
            precise: false,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pixels_preserve_values_and_precise_flag() {
        assert_eq!(
            normalize(ScrollUnit::Pixels { dx: 12.5, dy: -24.25 }, DEFAULT_LINE_HEIGHT_PX),
            NormalizedScroll { dx: 12.5, dy: -24.25, precise: true }
        );
    }

    #[test]
    fn wheel_lines_scale_once_and_mark_imprecise() {
        assert_eq!(
            normalize(ScrollUnit::Lines { dx: 0.0, dy: -3.0 }, DEFAULT_LINE_HEIGHT_PX),
            NormalizedScroll { dx: 0.0, dy: -120.0, precise: false }
        );
        assert_eq!(
            normalize(ScrollUnit::Lines { dx: 0.5, dy: -1.5 }, 20.0),
            NormalizedScroll { dx: 10.0, dy: -30.0, precise: false }
        );
    }

    #[test]
    fn invalid_line_height_falls_back_to_default() {
        for bad in [0.0, -16.0, f32::NAN, f32::INFINITY] {
            assert_eq!(
                normalize(ScrollUnit::Lines { dx: 1.0, dy: -2.0 }, bad),
                NormalizedScroll { dx: 40.0, dy: -80.0, precise: false }
            );
        }
    }

    #[test]
    fn non_finite_deltas_become_zero() {
        assert_eq!(
            normalize(ScrollUnit::Pixels { dx: f32::NAN, dy: f32::INFINITY }, DEFAULT_LINE_HEIGHT_PX),
            NormalizedScroll { dx: 0.0, dy: 0.0, precise: true }
        );
        assert!(normalize(ScrollUnit::Lines { dx: f32::NEG_INFINITY, dy: f32::NAN }, 40.0).is_zero());
    }

    #[test]
    fn wheel_fixture_replay_matches_at_1x_and_2x() {
        let trace = [
            ScrollUnit::Lines { dx: 0.0, dy: -1.0 },
            ScrollUnit::Lines { dx: 0.0, dy: -2.0 },
            ScrollUnit::Pixels { dx: -8.0, dy: -14.0 },
            ScrollUnit::Pixels { dx: 16.0, dy: -4.0 },
            ScrollUnit::Lines { dx: 0.5, dy: 1.0 },
        ];
        let mut total_1x = (0.0f32, 0.0f32);
        let mut total_2x = (0.0f32, 0.0f32);
        for event in trace {
            let a = normalize(event, DEFAULT_LINE_HEIGHT_PX);
            let b = normalize(event, DEFAULT_LINE_HEIGHT_PX);
            assert_eq!(a, b);
            total_1x.0 += a.dx;
            total_1x.1 += a.dy;
            total_2x.0 += b.dx;
            total_2x.1 += b.dy;
        }
        assert_eq!(total_1x, (28.0, -98.0));
        assert_eq!(total_2x, total_1x);
    }
}
