use crate::swift;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Curve {
    Linear,
    EaseOut,
    EaseInOut,
}

impl Curve {
    fn progress(self, x: f64) -> f64 {
        if self == Self::Linear || !(x > 0.0 && x < 1.0) {
            return x;
        }
        let x1 = if self == Self::EaseOut { 0.0 } else { 0.42 };
        let (mut low, mut high) = (0.0, 1.0);
        for _ in 0..24 {
            let t = (low + high) * 0.5;
            let u = 1.0 - t;
            let position = 3.0 * u * t * (u * x1 + t * 0.58) + t * t * t;
            if position < x {
                low = t;
            } else {
                high = t;
            }
        }
        let t = (low + high) * 0.5;
        t * t * (3.0 - 2.0 * t)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Key {
    pub at: f64,
    pub value: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Values {
    Tween(f64, f64),
    Keyframes(Vec<Key>),
}

#[derive(Clone, Debug, PartialEq)]
pub struct ScalarTrack {
    values: Values,
    duration: f64,
    curve: Curve,
    repeats: bool,
    valid: bool,
}

impl ScalarTrack {
    pub fn new(values: Values, duration: f64, curve: Curve, repeats: bool) -> Self {
        let mut track = Self { values, duration, curve, repeats, valid: false };
        track.valid = track.checked();
        track
    }

    pub fn is_valid(&self) -> bool {
        self.valid
    }

    fn checked(&self) -> bool {
        let ok = self.duration.is_finite() && self.duration > 0.0;
        if !ok {
            return false;
        }
        match &self.values {
            Values::Tween(from, to) => from.is_finite() && to.is_finite(),
            Values::Keyframes(keys) => {
                let ends = keys.first().is_some_and(|key| key.at == 0.0) && keys.last().is_some_and(|key| key.at == 1.0);
                ends && keys.iter().all(|key| key.value.is_finite())
                    && keys.iter().fold((true, -1.0), |(ok, previous), key| (ok && key.at > previous, key.at)).0
            }
        }
    }

    pub fn sample(&self, elapsed: f64) -> Option<f64> {
        let ok = elapsed.is_finite() && self.is_valid();
        if !ok {
            return None;
        }
        let time = swift::max(0.0, elapsed);
        let phase = if self.repeats {
            let nearest = (time / self.duration).round();
            let at_boundary = nearest < 9007199254740992.0 && nearest * self.duration == time;
            if at_boundary { 0.0 } else { time % self.duration / self.duration }
        } else {
            swift::min(1.0, time / self.duration)
        };
        let t = self.curve.progress(phase);
        Some(match &self.values {
            Values::Tween(from, to) => (1.0 - t) * from + t * to,
            Values::Keyframes(keys) => {
                if t.is_nan() {
                    return keys.last().map(|key| key.value);
                }
                let at = keys[1..].partition_point(|key| key.at < t) + 1;
                let Some(b) = keys.get(at) else { return keys.last().map(|key| key.value) };
                let a = keys[at - 1];
                let u = (t - a.at) / (b.at - a.at);
                (1.0 - u) * a.value + u * b.value
            }
        })
    }
}
