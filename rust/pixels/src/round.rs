use crate::canvas::Area;
use crate::number::{least, most};
use crate::runs::Runs;
use crate::shape::Place;

#[derive(Clone, Copy, Debug)]
pub struct Round {
    pub middle: [f64; 2],
    pub size: [f64; 2],
    pub radius: f64,
    pub corners: [bool; 4],
    pub unit: f64,
}

impl Round {
    fn radius(&self) -> f64 {
        most(0.0, least(self.radius, least(self.size[0], self.size[1]) / 2.0))
    }

    pub(crate) fn coverage(&self, point: [f64; 2]) -> f32 {
        if !(self.size[0] > 0.0 && self.size[1] > 0.0) {
            return 0.0;
        }
        let corner = if point[1] < self.middle[1] { 0 } else { 2 } + if point[0] < self.middle[0] { 0 } else { 1 };
        let radius = if self.corners[corner] { self.radius() } else { 0.0 };
        let past = |axis: usize| (point[axis] - self.middle[axis]).abs() - (self.size[axis] / 2.0 - radius);
        let (across, down) = (past(0), past(1));
        let farther = most(across, down);
        let outside = if least(across, down) > 0.0 { across.hypot(down) } else { most(farther, 0.0) };
        let distance = outside + least(farther, 0.0) - radius;
        most(0.0, least(1.0, 0.5 - distance * self.unit)) as f32
    }

    fn side(&self, at: f64, axis: usize) -> usize {
        let (middle, half) = (self.middle[axis], self.size[axis] / 2.0);
        let is_inside = |radius: f64| {
            let past = (at - middle).abs() - (half - radius);
            past <= 0.0 && 0.5 - (past - radius) * self.unit >= 1.0
        };
        if is_inside(0.0) && is_inside(self.radius()) { if at < middle { 1 } else { 2 } } else { 0 }
    }
}

pub fn round_coverage(area: &Area, inverse: &Place, outer: &Round, inner: Option<&Round>) -> Runs {
    let shapes: Vec<&Round> = std::iter::once(outer).chain(inner).collect();
    shaped(area, inverse, &shapes, |point| {
        outer.coverage(point) * inner.map_or(1.0, |inner| 1.0 - inner.coverage(point))
    })
}

pub(crate) fn shaped(area: &Area, inverse: &Place, shapes: &[&Round], value: impl Fn([f64; 2]) -> f32) -> Runs {
    let part = |at: f64, axis: usize| {
        let sides = shapes.iter().try_fold(1, |sum, shape| match shape.side(at, axis) {
            0 => None,
            side => Some(sum * 2 + side),
        });
        sides.filter(|_| inverse.is_upright()).unwrap_or(0)
    };
    let (mut result, mut starts, mut last) = (Runs::new(area.rows.start), Vec::new(), 0);
    for column in area.columns.clone() {
        let part = part(inverse.center(column, 0)[0], 0);
        if part == 0 || part != last {
            starts.push(column);
        }
        last = part;
    }
    starts.push(area.columns.end);
    last = 0;
    for row in area.rows.clone() {
        let part = part(inverse.center(0, row)[1], 1);
        if part != 0 && part == last {
            result.repeat_row();
            continue;
        }
        last = part;
        for pair in starts.windows(2) {
            result.add(pair[0], pair[1], value(inverse.center(pair[0], row)));
        }
        result.end_row();
    }
    result
}
