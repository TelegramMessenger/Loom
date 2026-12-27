use crate::{swift_max, swift_min};
use std::f64::consts::TAU;

const STEP_LIMIT: i64 = 10_000;
const STEP: f64 = 0.0005;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spring {
    pub response: f64,
    pub damping_fraction: f64,
}

impl Spring {
    pub const LIFT: Spring = Spring::new(0.2377, 1.050);
    pub const DROP: Spring = Spring::new(0.2378, 1.049);
    pub const MOVE: Spring = Spring::new(0.3397, 1.030);
    pub const FLEX_PRESS: Spring = Spring::new(0.235, 0.644);
    pub const PLATTER_PRESS: Spring = Spring::new(0.13, 0.56);
    pub const GLOW_RELEASE: Spring = Spring::new(0.50, 0.98);

    pub const fn new(response: f64, damping_fraction: f64) -> Self {
        Self {
            response,
            damping_fraction,
        }
    }

    pub fn flex(width: f64) -> Self {
        let damping = if width <= 100.0 {
            0.6458
        } else {
            swift_min(0.6155, 0.5432 + 0.00295 * (width - 135.5))
        };
        Self::new(0.2436, damping)
    }

    pub fn omega0(&self) -> f64 {
        TAU / self.response
    }

    pub fn stiffness(&self) -> f64 {
        self.omega0() * self.omega0()
    }

    pub fn damping(&self) -> f64 {
        2.0 * self.damping_fraction * self.omega0()
    }

    pub fn settle_time(&self, d0: f64, v0: f64, eps: f64) -> f64 {
        let (size, rate) = self.fade(d0, v0);
        Self::settle_from(eps, Self::last_step(eps, size, rate), |tau| {
            self.evaluate(d0, v0, tau).0.abs()
        })
    }

    fn settle_from(eps: f64, limit: i64, remaining: impl Fn(f64) -> f64) -> f64 {
        let mut last = limit;
        while last >= 0
            && remaining(last as f64 * STEP)
                .partial_cmp(&eps)
                .is_none_or(|order| order.is_lt())
        {
            last -= 1;
        }
        (last + 1) as f64 * STEP
    }

    fn last_step(eps: f64, size: f64, rate: f64) -> i64 {
        let time = (size * 1.001 / eps).ln() / rate;
        if eps > 0.0 && rate > 0.0 && time < STEP_LIMIT as f64 * STEP {
            STEP_LIMIT.min((swift_max(0.0, time) / STEP) as i64 + 2)
        } else {
            STEP_LIMIT
        }
    }

    fn fade(&self, d0: f64, v0: f64) -> (f64, f64) {
        let w0 = self.omega0();
        let z = self.damping_fraction;
        if z < 1.0 - 1e-9 {
            return (
                d0.abs() + ((v0 + z * w0 * d0) / (w0 * (1.0 - z * z).sqrt())).abs(),
                z * w0,
            );
        }
        if (z - 1.0).abs() <= 1e-9 {
            return (d0.abs() + (v0 + w0 * d0).abs() / w0, w0 / 2.0);
        }
        let s = (z * z - 1.0).sqrt();
        let (r1, r2) = (-w0 * (z - s), -w0 * (z + s));
        let c2 = (v0 - r1 * d0) / (r2 - r1);
        ((d0 - c2).abs() + c2.abs(), -r1)
    }

    #[inline]
    pub fn evaluate(&self, d0: f64, v0: f64, tau: f64) -> (f64, f64) {
        let t = swift_max(0.0, tau);
        let w0 = self.omega0();
        let z = self.damping_fraction;
        if z < 1.0 - 1e-9 {
            let wd = w0 * (1.0 - z * z).sqrt();
            let b = (v0 + z * w0 * d0) / wd;
            let e = (-z * w0 * t).exp();
            let (c, s) = ((wd * t).cos(), (wd * t).sin());
            let d = e * (d0 * c + b * s);
            let v = e * ((-z * w0) * (d0 * c + b * s) + (-d0 * wd * s + b * wd * c));
            return (d, v);
        }
        if (z - 1.0).abs() <= 1e-9 {
            let e = (-w0 * t).exp();
            let b = v0 + w0 * d0;
            return (e * (d0 + b * t), e * (b - w0 * (d0 + b * t)));
        }
        let s = (z * z - 1.0).sqrt();
        let (r1, r2) = (-w0 * (z - s), -w0 * (z + s));
        let c2 = (v0 - r1 * d0) / (r2 - r1);
        let c1 = d0 - c2;
        let (e1, e2) = ((r1 * t).exp(), (r2 * t).exp());
        (c1 * e1 + c2 * e2, c1 * r1 * e1 + c2 * r2 * e2)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SpringValue {
    target: f64,
    spring: Spring,
    pub start_time: f64,
    start_value: f64,
    start_velocity: f64,
    direct: bool,
    pub quantum: f64,
    pub end_age: f64,
}

impl SpringValue {
    pub fn new(value: f64, spring: Spring) -> Self {
        Self {
            target: value,
            spring,
            start_time: 0.0,
            start_value: value,
            start_velocity: 0.0,
            direct: false,
            quantum: 0.0,
            end_age: f64::INFINITY,
        }
    }

    pub fn target(&self) -> f64 {
        self.target
    }

    pub fn spring(&self) -> Spring {
        self.spring
    }

    pub fn start_value(&self) -> f64 {
        self.start_value
    }

    pub fn start_velocity(&self) -> f64 {
        self.start_velocity
    }

    pub fn is_direct(&self) -> bool {
        self.direct
    }

    fn settled(&self, t: f64) -> bool {
        self.end_age.is_finite() && self.elapsed(t) >= self.end_age
    }

    fn elapsed(&self, t: f64) -> f64 {
        let tau = t - self.start_time;
        if self.quantum > 0.0 {
            ((tau / self.quantum).floor() + 0.5) * self.quantum
        } else {
            tau
        }
    }

    fn at_age(&self, age: f64) -> f64 {
        self.target
            + self
                .spring
                .evaluate(self.start_value - self.target, self.start_velocity, age)
                .0
    }

    fn quantized(&self, t: f64, steps: Option<i64>) -> Option<f64> {
        steps
            .filter(|_| self.quantum > 0.0 && !self.direct && t > self.start_time)
            .map(|n| (n as f64 + 0.5) * self.quantum)
    }

    pub fn value(&self, t: f64) -> f64 {
        if self.direct || t <= self.start_time {
            return if self.direct {
                self.target
            } else {
                self.start_value
            };
        }
        if self.settled(t) {
            return self.target;
        }
        self.at_age(self.elapsed(t))
    }

    pub fn value_at_step(&self, t: f64, steps: Option<i64>) -> f64 {
        let Some(age) = self.quantized(t, steps) else {
            return self.value(t);
        };
        if self.end_age.is_finite() && age >= self.end_age {
            self.target
        } else {
            self.at_age(age)
        }
    }

    pub fn raw_value(&self, t: f64) -> f64 {
        if self.direct || t <= self.start_time {
            return if self.direct {
                self.target
            } else {
                self.start_value
            };
        }
        self.at_age(self.elapsed(t))
    }

    pub fn raw_value_at_step(&self, t: f64, steps: Option<i64>) -> f64 {
        self.quantized(t, steps)
            .map_or_else(|| self.raw_value(t), |age| self.at_age(age))
    }

    pub fn ended(&self, t: f64) -> bool {
        !self.direct && self.settled(t)
    }

    pub fn ended_at_step(&self, t: f64, steps: Option<i64>) -> bool {
        self.quantized(t, steps).map_or_else(
            || self.ended(t),
            |age| self.end_age.is_finite() && age >= self.end_age,
        )
    }

    pub fn velocity(&self, t: f64) -> f64 {
        if self.direct || t <= self.start_time {
            return self.start_velocity;
        }
        if self.settled(t) {
            return 0.0;
        }
        self.spring
            .evaluate(
                self.start_value - self.target,
                self.start_velocity,
                self.elapsed(t),
            )
            .1
    }

    pub fn retarget(&mut self, target: f64, spring: Spring, t: f64, quantum: f64) {
        let mut x = self.value(t);
        let mut v = self.velocity(t);
        if self.quantum > 0.0 && !self.direct && t > self.start_time && !self.settled(t) {
            let (d, speed) = self.spring.evaluate(
                self.start_value - self.target,
                self.start_velocity,
                t - self.start_time,
            );
            x = self.target + d;
            v = speed;
        }
        self.target = target;
        self.spring = spring;
        self.start_time = t;
        self.start_value = x;
        self.start_velocity = v;
        self.direct = false;
        self.quantum = quantum;
        self.end_age = f64::INFINITY;
    }

    pub(crate) fn clear_direct(&mut self) {
        self.direct = false;
    }

    pub fn end(&mut self, age: f64) {
        self.end_age = age;
    }

    pub fn settle_time(&self, eps: f64) -> f64 {
        self.spring
            .settle_time(self.start_value - self.target, self.start_velocity, eps)
    }

    pub fn displacement(&self, tau: f64) -> f64 {
        if self.direct {
            0.0
        } else {
            self.spring
                .evaluate(self.start_value - self.target, self.start_velocity, tau)
                .0
        }
    }

    pub fn set(&mut self, x: f64, velocity: f64, t: f64) {
        self.target = x;
        self.start_value = x;
        self.start_time = t;
        self.start_velocity = velocity;
        self.direct = true;
        self.end_age = f64::INFINITY;
    }

    pub fn is_settled(&self, t: f64, eps: f64) -> bool {
        self.direct
            || ((self.value(t) - self.target).abs() < eps && self.velocity(t).abs() < eps * 10.0)
    }
}
