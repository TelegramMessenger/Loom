use crate::grid::{Color, mix, times};
use crate::number::{least, most, sort_by_place};
use crate::shape::Place;
use std::ops::Range;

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

    pub fn fill(&self, colors: &mut [Color], columns: &Range<usize>, y: usize, opacity: f32) {
        if self.axis[0] == 0.0 && self.place.b == 0.0 {
            colors.fill(times(self.color(columns.start, y), opacity));
            return;
        }
        for (out, x) in colors.iter_mut().zip(columns.clone()) {
            *out = times(self.color(x, y), opacity);
        }
    }

    fn color(&self, x: usize, y: usize) -> Color {
        let point = self.place.point(x as f64 + 0.5, y as f64 + 0.5);
        let part = (point[0] - self.start[0]) * self.axis[0] + (point[1] - self.start[1]) * self.axis[1];
        let position = self.position(most(0.0, least(1.0, part)) as f32);
        let last = self.colors.len() - 1;
        let index = (position as usize).min(last);
        let fraction = position - index as f32;
        premultiplied(mix(self.colors[index], self.colors[(index + 1).min(last)], fraction))
    }

    fn position(&self, part: f32) -> f32 {
        let last = (self.colors.len() - 1) as f32;
        let Some(stops) = &self.stops else { return part * last };
        match stops.iter().position(|&stop| stop > part) {
            None => last,
            Some(0) => 0.0,
            Some(next) => (next - 1) as f32 + (part - stops[next - 1]) / (stops[next] - stops[next - 1]),
        }
    }
}

pub(crate) fn premultiplied(color: Color) -> Color {
    let alpha = color[3];
    [color[0] * alpha, color[1] * alpha, color[2] * alpha, alpha]
}
