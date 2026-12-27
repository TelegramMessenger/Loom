use crate::blocks::{Colors, HALVES, LANES};
use crate::grid::{Color, mix};
use crate::number::{least, most, sort_by_place};
use crate::shape::Place;

pub(crate) struct Ramp {
    colors: Vec<Color>,
    stops: Option<Vec<f32>>,
    start: [f64; 2],
    axis: [f64; 2],
    place: Place,
}

impl Ramp {
    pub fn new(
        colors: &[Color],
        locations: Option<&[f64]>,
        start: [f64; 2],
        end: [f64; 2],
        place: Place,
    ) -> Option<Self> {
        let (dx, dy) = (end[0] - start[0], end[1] - start[1]);
        let length = dx * dx + dy * dy;
        if colors.is_empty() || length <= 0.0 || !length.is_finite() {
            return None;
        }
        let axis = [dx / length, dy / length];
        let Some(places) = locations else {
            return Some(Self { colors: colors.to_vec(), stops: None, start, axis, place });
        };
        let mut pairs: Vec<(Color, f64)> = colors.iter().copied().zip(places.iter().copied()).collect();
        if pairs.is_empty() || places.len() > colors.len() {
            return None;
        }
        sort_by_place(&mut pairs, |pair| pair.1);
        let (colors, stops) = pairs.into_iter().map(|(color, place)| (color, place as f32)).unzip();
        Some(Self { colors, stops: Some(stops), start, axis, place })
    }

    pub fn is_opaque(&self) -> bool {
        self.colors.iter().all(|color| color[3] == 1.0)
    }

    pub fn is_level(&self) -> bool {
        self.axis[0] == 0.0 && self.place.b == 0.0
    }

    pub fn colors(&self, first: usize, y: usize) -> Colors {
        let (left, row) = (first as f64, y as f64 + 0.5);
        let (across, down) = (self.place.c * row, self.place.d * row);
        let mut parts = [0.0; LANES];
        for (part, half) in parts.iter_mut().zip(HALVES) {
            let at = left + half;
            let x = self.place.a * at + across + self.place.tx;
            *part = self.part(x, self.place.b * at + down + self.place.ty);
        }
        let positions = self.positions(&parts);
        let last = self.colors.len() - 1;
        let indices = positions.map(|position| (position as usize).min(last));
        let index = indices[0];
        let mut colors = [0.0; LANES * 4];
        if indices.iter().all(|&other| other == index) {
            let (from, to) = (self.colors[index], self.colors[(index + 1).min(last)]);
            for (color, position) in colors.as_chunks_mut().0.iter_mut().zip(positions) {
                *color = premultiplied(mix(from, to, position - index as f32));
            }
        } else {
            for ((color, position), index) in colors.as_chunks_mut().0.iter_mut().zip(positions).zip(indices) {
                *color = self.between(index, position - index as f32);
            }
        }
        colors
    }

    fn part(&self, x: f64, y: f64) -> f32 {
        let part = (x - self.start[0]) * self.axis[0] + (y - self.start[1]) * self.axis[1];
        most(0.0, least(1.0, part)) as f32
    }

    pub fn color(&self, x: usize, y: usize) -> Color {
        let point = self.place.point(x as f64 + 0.5, y as f64 + 0.5);
        let [position, ..] = self.positions(&[self.part(point[0], point[1]); LANES]);
        let index = (position as usize).min(self.colors.len() - 1);
        self.between(index, position - index as f32)
    }

    fn between(&self, index: usize, part: f32) -> Color {
        premultiplied(mix(self.colors[index], self.colors[(index + 1).min(self.colors.len() - 1)], part))
    }

    fn positions(&self, parts: &[f32; LANES]) -> [f32; LANES] {
        let last = (self.colors.len() - 1) as f32;
        let Some(stops) = &self.stops else { return parts.map(|part| part * last) };
        parts.map(|part| match stops.iter().position(|&stop| stop > part) {
            None => last,
            Some(0) => 0.0,
            Some(next) => (next - 1) as f32 + (part - stops[next - 1]) / (stops[next] - stops[next - 1]),
        })
    }
}

pub(crate) fn premultiplied(color: Color) -> Color {
    let alpha = color[3];
    [color[0] * alpha, color[1] * alpha, color[2] * alpha, alpha]
}
