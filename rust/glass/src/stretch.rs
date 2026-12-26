use crate::frame_grid::FrameGrid;
use crate::rect_ops;
use crate::spring::{Spring, SpringValue};
use crate::{Rect, Size};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct StretchLaw {
    pub max_stretch: f64,
    pub acceleration_scale: f64,
    pub velocity_smoothing1: f64,
    pub velocity_smoothing2: f64,
    pub acceleration_smoothing: f64,
    pub reference_frame: f64,
    pub stiffness: f64,
    pub damping_fraction: f64,
    pub quantum: f64,
}

impl Default for StretchLaw {
    fn default() -> Self {
        Self {
            max_stretch: 4.232306,
            acceleration_scale: 3130.0,
            velocity_smoothing1: 0.4372402,
            velocity_smoothing2: 0.2328377,
            acceleration_smoothing: 0.3302751,
            reference_frame: 1.0 / 160.0,
            stiffness: 200.0,
            damping_fraction: 0.56,
            quantum: 1.0 / 300.0,
        }
    }
}

#[derive(Clone, Debug)]
pub struct Stretch {
    pub law: StretchLaw,
    active: bool,
    slot: Size,
    left: f64,
    right: f64,
    frame: f64,
    u1: f64,
    u2: f64,
    v1: f64,
    v2: f64,
    a: f64,
    target: f64,
    fraction: f64,
    clock_start: Option<f64>,
    done: i64,
    d: f64,
    dv: f64,
    o: f64,
    ov: f64,
    released: Option<(SpringValue, SpringValue)>,
}

impl Default for Stretch {
    fn default() -> Self {
        Self {
            law: StretchLaw::default(),
            active: false,
            slot: Size::ONE,
            left: 0.0,
            right: 1.0,
            frame: 0.0,
            u1: 0.0,
            u2: 0.0,
            v1: 0.0,
            v2: 0.0,
            a: 0.0,
            target: 0.0,
            fraction: 1.0,
            clock_start: None,
            done: 0,
            d: 0.0,
            dv: 0.0,
            o: 0.0,
            ov: 0.0,
            released: None,
        }
    }
}

type Pair = (f64, f64);
pub type StepsFn<'a> = &'a dyn Fn(&SpringValue) -> Option<i64>;

impl Stretch {
    pub fn is_active(&self) -> bool {
        self.active
    }

    pub fn slot(&self) -> Size {
        self.slot
    }

    pub fn start(&mut self, t0: f64, position: f64, slot: Rect, grid: Option<&FrameGrid>) {
        *self = Self {
            law: self.law,
            active: true,
            slot: Size::new(slot.width, slot.height),
            left: rect_ops::min_x(slot),
            right: rect_ops::max_x(slot),
            frame: grid.map_or(t0, |g| g.frame_before(t0)),
            u1: position,
            u2: position,
            fraction: rect_ops::max_x(slot) / crate::swift_max(rect_ops::width(slot), 1.0),
            ..Self::default()
        };
    }

    pub fn stop(&mut self) {
        self.active = false;
        self.released = None;
    }

    fn steps(&self, t: f64, grid: Option<&FrameGrid>) -> i64 {
        let Some(start) = self.clock_start.filter(|&s| t > s) else {
            return 0;
        };
        grid.and_then(|g| g.link_steps(start, t, (1.0 / self.law.quantum).round()))
            .unwrap_or_else(|| ((t - start) / self.law.quantum).floor() as i64)
    }

    fn integrated(&self, n: i64) -> (Pair, Pair) {
        let (mut d, mut dv, mut o, mut ov) = (self.d, self.dv, self.o, self.ov);
        if n > 0 {
            let h = self.law.quantum;
            let k = self.law.stiffness;
            let c = 2.0 * self.law.damping_fraction * self.law.stiffness.sqrt();
            let g = self.target * self.fraction;
            for _ in 0..n {
                dv += h * (k * (self.target - d) - c * dv);
                d += h * dv;
                ov += h * (k * (g - o) - c * ov);
                o += h * ov;
            }
        }
        ((d, dv), (o, ov))
    }

    fn integrate(&mut self, n: i64) {
        if n > 0 {
            ((self.d, self.dv), (self.o, self.ov)) = self.integrated(n);
            self.done += n;
        }
    }

    pub fn step(
        &mut self,
        t: f64,
        grid: Option<&FrameGrid>,
        position: impl Fn(f64) -> Option<f64>,
    ) {
        if !self.active || self.released.is_some() {
            return;
        }
        loop {
            let f = grid.map_or(self.frame + self.law.reference_frame, |g| {
                g.frame_after(self.frame)
            });
            if !(f <= t + 1e-9 && f > self.frame) {
                return;
            }
            self.integrate(self.steps(f, grid) - self.done);
            let dt = f - self.frame;
            let law = self.law;
            self.v1 += ((self.u1 - self.u2) / dt - self.v1)
                * (1.0 - (1.0 - law.velocity_smoothing1).powf(dt / law.reference_frame));
            let before = self.v2.abs();
            self.v2 += (self.v1 - self.v2) * law.velocity_smoothing2;
            self.a += ((self.v2.abs() - before) / dt - self.a) * law.acceleration_smoothing;
            self.target = law.max_stretch * (self.a / law.acceleration_scale).tanh();
            if self.v2.abs() > 1e-9 {
                self.fraction = (if self.v2 > 0.0 { self.right } else { self.left })
                    / crate::swift_max(self.slot.width, 1.0);
            }
            if self.clock_start.is_none() && self.target != 0.0 {
                self.clock_start = Some(f);
            }
            self.u2 = self.u1;
            self.u1 = position(f).unwrap_or(self.u1);
            self.frame = f;
        }
    }

    pub fn release(&mut self, t: f64, spring: Spring, quantum: f64, grid: Option<&FrameGrid>) {
        if !self.active || self.released.is_some() {
            return;
        }
        self.integrate(self.steps(t, grid) - self.done);
        let mut x = SpringValue::new(self.d, Spring::DROP);
        let mut y = SpringValue::new(self.o, Spring::DROP);
        x.set(self.d, self.dv, t);
        x.retarget(0.0, spring, t, quantum);
        y.set(self.o, self.ov, t);
        y.retarget(0.0, spring, t, quantum);
        self.released = Some((x, y));
    }

    pub fn values(&self, t: f64, grid: Option<&FrameGrid>, steps: Option<StepsFn>) -> (f64, f64) {
        if !self.active {
            return (0.0, 0.0);
        }
        if let Some((x, y)) = &self.released {
            return (
                x.value_at_step(t, steps.and_then(|n| n(x))),
                y.value_at_step(t, steps.and_then(|n| n(y))),
            );
        }
        let ((d, _), (o, _)) = self.integrated(self.steps(t, grid) - self.done);
        (d, o)
    }
}
