use crate::model::{Frame, Value};
use crate::values::Values;
use loom_motion::Segments;

#[derive(Clone, Debug, PartialEq)]
pub(super) struct RectMask {
    frames: Vec<[f64; 4]>,
    segments: Segments,
}

impl RectMask {
    pub fn new(values: Values<'_>, items: &[Value], segments: Segments) -> Self {
        let frames = items
            .iter()
            .map(|value| {
                let Value::List(range) = *value else {
                    return [0.; 4];
                };
                let Ok([x, y, w, h]) = values.list(range) else {
                    return [0.; 4];
                };
                let [x, y, w, h] = [x, y, w, h].map(|v| values.double(*v).unwrap_or(0.));
                [x + w.min(0.), y + h.min(0.), w.abs(), h.abs()]
            })
            .collect();
        Self { frames, segments }
    }

    pub fn sample(&self, progress: Option<f64>) -> Option<Frame> {
        let [x, y, width, height] = if let Some(progress) = progress {
            let segment = self.segments.sample(progress)?;
            let a = self.frames.get(segment.from)?;
            let b = self.frames.get(segment.to)?;
            std::array::from_fn(|i| a[i] + (b[i] - a[i]) * segment.fraction)
        } else {
            *self.frames.last()?
        };
        Some(Frame {
            x,
            y,
            width,
            height,
        })
    }
}
