use crate::timing::bezier;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Easing {
    x1: f64,
    y1: f64,
    x2: f64,
    y2: f64,
}

impl Easing {
    pub const EASE_IN: Self = Self { x1: 0.42, y1: 0.0, x2: 1.0, y2: 1.0 };
    pub const EASE_OUT: Self = Self { x1: 0.0, y1: 0.0, x2: 0.58, y2: 1.0 };
    pub const EASE_IN_OUT: Self = Self { x1: 0.42, y1: 0.0, x2: 0.58, y2: 1.0 };

    pub fn new(x1: f64, y1: f64, x2: f64, y2: f64) -> Option<Self> {
        let finite = x1.is_finite() && y1.is_finite() && x2.is_finite() && y2.is_finite();
        (finite && (0.0..=1.0).contains(&x1) && (0.0..=1.0).contains(&x2)).then_some(Self { x1, y1, x2, y2 })
    }

    #[inline]
    pub fn value(&self, progress: f64) -> f64 {
        bezier(self.x1, self.y1, self.x2, self.y2, progress)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Segment {
    Hold,
    Linear,
    Eased(Easing),
}

impl Segment {
    #[inline]
    pub fn progress(&self, time: f64, start: f64, end: f64) -> f64 {
        match self {
            Self::Hold => {
                if time < end {
                    0.0
                } else {
                    1.0
                }
            }
            Self::Linear => (time - start) / (end - start),
            Self::Eased(easing) => easing.value((time - start) / (end - start)),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct StrokeKeyframes {
    key_times: Vec<f64>,
    values: Vec<f64>,
    segments: Vec<Segment>,
}

impl StrokeKeyframes {
    pub fn new(key_times: Vec<f64>, values: Vec<f64>, segments: Vec<Segment>) -> Option<Self> {
        let shaped = key_times.len() >= 2 && values.len() == key_times.len() && segments.len() == key_times.len() - 1;
        let finite = key_times.iter().chain(&values).all(|v| v.is_finite());
        let ends = key_times.first() == Some(&0.0) && key_times.last() == Some(&1.0);
        let rising = key_times.windows(2).all(|pair| pair[1] > pair[0]);
        (shaped && finite && ends && rising).then_some(Self { key_times, values, segments })
    }

    #[inline]
    pub fn segment_index(&self, progress: f64) -> Option<usize> {
        if !progress.is_finite() {
            return None;
        }
        if progress >= 1.0 {
            return Some(self.segments.len() - 1);
        }
        if progress <= 0.0 {
            return Some(0);
        }
        let guess = (progress * self.segments.len() as f64) as usize;
        if guess < self.segments.len() && self.key_times[guess] <= progress && progress < self.key_times[guess + 1] {
            return Some(guess);
        }
        Some(self.key_times.partition_point(|&time| time <= progress) - 1)
    }

    #[inline]
    pub fn value(&self, progress: f64) -> Option<f64> {
        let index = self.segment_index(progress)?;
        if progress >= 1.0 {
            return self.values.last().copied();
        }
        if progress <= 0.0 {
            return self.values.first().copied();
        }
        let (start, end) = (self.key_times[index], self.key_times[index + 1]);
        let (from, to) = (self.values[index], self.values[index + 1]);
        let fraction = self.segments[index].progress(progress, start, end);
        let delta = to - from;
        Some(if delta.is_finite() { from + delta * fraction } else { from * (1.0 - fraction) + to * fraction })
    }
}
