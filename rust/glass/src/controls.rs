#![forbid(unsafe_code)]

use std::collections::VecDeque;
use std::f64::consts::PI;

fn min(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn max(a: f64, b: f64) -> f64 {
    if a < b { b } else { a }
}

fn narrow<const N: usize>(values: [f64; N]) -> [f32; N] {
    values.map(|value| value as f32)
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spring {
    pub response: f64,
    pub damping_fraction: f64,
}

impl Spring {
    pub const LIFT: Self = Self::new(0.2377, 1.050);
    pub const DROP: Self = Self::new(0.2378, 1.049);
    pub const MOVE: Self = Self::new(0.3397, 1.030);
    pub const FLEX_PRESS: Self = Self::new(0.235, 0.644);
    pub const PLATTER_PRESS: Self = Self::new(0.13, 0.56);
    pub const GLOW_RELEASE: Self = Self::new(0.50, 0.98);
    const STEP_LIMIT: i32 = 10_000;
    const STEP: f64 = 0.0005;

    pub const fn new(response: f64, damping_fraction: f64) -> Self {
        Self {
            response,
            damping_fraction,
        }
    }

    pub fn flex(width: f64) -> Self {
        Self::new(
            0.2436,
            if width <= 100.0 {
                0.6458
            } else {
                min(0.6155, 0.5432 + 0.00295 * (width - 135.5))
            },
        )
    }

    pub fn omega0(self) -> f64 {
        2.0 * PI / self.response
    }
    pub fn stiffness(self) -> f64 {
        self.omega0() * self.omega0()
    }
    pub fn damping(self) -> f64 {
        2.0 * self.damping_fraction * self.omega0()
    }

    pub fn evaluate(self, d0: f64, v0: f64, tau: f64) -> [f64; 2] {
        let t = max(0.0, tau);
        let (w0, z) = (self.omega0(), self.damping_fraction);
        if z < 1.0 - 1e-9 {
            let wd = w0 * (1.0 - z * z).sqrt();
            let b = (v0 + z * w0 * d0) / wd;
            let e = (-z * w0 * t).exp();
            let (c, s) = ((wd * t).cos(), (wd * t).sin());
            let phase = d0 * c + b * s;
            return [
                e * phase,
                e * ((-z * w0) * phase + (-d0 * wd * s + b * wd * c)),
            ];
        }
        if (z - 1.0).abs() <= 1e-9 {
            let e = (-w0 * t).exp();
            let b = v0 + w0 * d0;
            return [e * (d0 + b * t), e * (b - w0 * (d0 + b * t))];
        }
        let [r1, r2] = Self::roots(w0, z);
        let c2 = (v0 - r1 * d0) / (r2 - r1);
        let c1 = d0 - c2;
        let (e1, e2) = ((r1 * t).exp(), (r2 * t).exp());
        [c1 * e1 + c2 * e2, c1 * r1 * e1 + c2 * r2 * e2]
    }

    pub fn evaluate_f32(self, [d0, v0, tau]: [f32; 3]) -> [f32; 2] {
        narrow(self.evaluate(d0.into(), v0.into(), tau.into()))
    }

    fn roots(w0: f64, z: f64) -> [f64; 2] {
        let s = (z * z - 1.0).sqrt();
        [-w0 * (z - s), -w0 * (z + s)]
    }

    fn fade(self, d0: f64, v0: f64) -> [f64; 2] {
        let (w0, z) = (self.omega0(), self.damping_fraction);
        if z < 1.0 - 1e-9 {
            return [
                d0.abs() + ((v0 + z * w0 * d0) / (w0 * (1.0 - z * z).sqrt())).abs(),
                z * w0,
            ];
        }
        if (z - 1.0).abs() <= 1e-9 {
            return [d0.abs() + (v0 + w0 * d0).abs() / w0, w0 / 2.0];
        }
        let [r1, r2] = Self::roots(w0, z);
        let c2 = (v0 - r1 * d0) / (r2 - r1);
        [(d0 - c2).abs() + c2.abs(), -r1]
    }

    pub fn settle_time(self, d0: f64, v0: f64, eps: f64) -> f64 {
        let [size, rate] = self.fade(d0, v0);
        let time = (size * 1.001 / eps).ln() / rate;
        let limit = if eps > 0.0 && rate > 0.0 && time < f64::from(Self::STEP_LIMIT) * Self::STEP {
            Self::STEP_LIMIT.min((max(0.0, time) / Self::STEP) as i32 + 2)
        } else {
            Self::STEP_LIMIT
        };
        Self::settle_from(limit, eps, |t| self.evaluate(d0, v0, t)[0].abs())
    }

    pub fn settle_remaining(eps: f64, remaining: impl FnMut(f64) -> f64) -> f64 {
        Self::settle_from(Self::STEP_LIMIT, eps, remaining)
    }

    fn settle_from(limit: i32, eps: f64, mut remaining: impl FnMut(f64) -> f64) -> f64 {
        for last in (0..=limit).rev() {
            if remaining(f64::from(last) * Self::STEP) >= eps {
                return f64::from(last + 1) * Self::STEP;
            }
        }
        0.0
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SpringValue {
    pub target: f64,
    pub spring: Spring,
    pub start_time: f64,
    pub quantum: f64,
    pub end_age: f64,
    start_value: f64,
    start_velocity: f64,
    direct: bool,
}

impl SpringValue {
    pub fn new(value: f64, spring: Spring) -> Self {
        Self {
            target: value,
            spring,
            start_time: 0.0,
            quantum: 0.0,
            end_age: f64::INFINITY,
            start_value: value,
            start_velocity: 0.0,
            direct: false,
        }
    }

    fn resting(value: f64) -> Self {
        Self::new(value, Spring::DROP)
    }

    fn elapsed(&self, t: f64) -> f64 {
        let age = t - self.start_time;
        if self.quantum > 0.0 {
            ((age / self.quantum).floor() + 0.5) * self.quantum
        } else {
            age
        }
    }

    fn stepped_age(&self, t: f64, steps: Option<i64>) -> Option<f64> {
        steps
            .filter(|_| self.quantum > 0.0 && !self.direct && t > self.start_time)
            .map(|n| (n as f64 + 0.5) * self.quantum)
    }

    fn settled(&self, age: f64) -> bool {
        self.end_age.is_finite() && age >= self.end_age
    }

    pub fn value(&self, t: f64, steps: Option<i64>) -> f64 {
        self.sample(t, steps, true)
    }
    pub fn raw_value(&self, t: f64, steps: Option<i64>) -> f64 {
        self.sample(t, steps, false)
    }

    fn sample(&self, t: f64, steps: Option<i64>, bounded: bool) -> f64 {
        if self.direct {
            return self.target;
        }
        if t <= self.start_time {
            return self.start_value;
        }
        let age = self
            .stepped_age(t, steps)
            .unwrap_or_else(|| self.elapsed(t));
        if bounded && self.settled(age) {
            return self.target;
        }
        self.target + self.displacement(age)
    }

    pub fn ended(&self, t: f64, steps: Option<i64>) -> bool {
        !self.direct
            && self.settled(
                self.stepped_age(t, steps)
                    .unwrap_or_else(|| self.elapsed(t)),
            )
    }

    pub fn velocity(&self, t: f64) -> f64 {
        if self.direct || t <= self.start_time {
            return self.start_velocity;
        }
        let age = self.elapsed(t);
        if self.settled(age) {
            return 0.0;
        }
        self.spring
            .evaluate(self.start_value - self.target, self.start_velocity, age)[1]
    }

    pub fn retarget(&mut self, target: f64, spring: Spring, t: f64, quantum: f64) {
        let [x, v] =
            if self.quantum > 0.0 && !self.direct && t > self.start_time && !self.ended(t, None) {
                let [d, v] = self.spring.evaluate(
                    self.start_value - self.target,
                    self.start_velocity,
                    t - self.start_time,
                );
                [self.target + d, v]
            } else {
                [self.value(t, None), self.velocity(t)]
            };
        *self = Self {
            target,
            spring,
            start_time: t,
            quantum,
            end_age: f64::INFINITY,
            start_value: x,
            start_velocity: v,
            direct: false,
        };
    }

    pub fn end(&mut self, age: f64) {
        self.end_age = age;
    }

    pub fn settle_time(&self, eps: f64) -> f64 {
        self.spring
            .settle_time(self.start_value - self.target, self.start_velocity, eps)
    }

    pub fn displacement(&self, age: f64) -> f64 {
        if self.direct {
            0.0
        } else {
            self.spring
                .evaluate(self.start_value - self.target, self.start_velocity, age)[0]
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
            || ((self.value(t, None) - self.target).abs() < eps
                && self.velocity(t).abs() < eps * 10.0)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub origin: [f64; 2],
    pub size: [f64; 2],
}

impl Rect {
    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self {
            origin: [x, y],
            size: [width, height],
        }
    }

    pub fn from_f32([x, y, w, h]: [f32; 4]) -> Self {
        Self::new(x.into(), y.into(), w.into(), h.into())
    }

    pub fn as_f32(self) -> [f32; 4] {
        narrow([self.origin[0], self.origin[1], self.size[0], self.size[1]])
    }

    fn low(self, axis: usize) -> f64 {
        if self.size[axis] < 0.0 {
            self.origin[axis] + self.size[axis]
        } else {
            self.origin[axis]
        }
    }

    fn high(self, axis: usize) -> f64 {
        if self.size[axis] < 0.0 {
            self.origin[axis]
        } else {
            self.origin[axis] + self.size[axis]
        }
    }

    pub fn width(self) -> f64 {
        self.size[0].abs()
    }
    pub fn height(self) -> f64 {
        self.size[1].abs()
    }
    pub fn min_x(self) -> f64 {
        self.low(0)
    }
    pub fn max_x(self) -> f64 {
        self.high(0)
    }
    pub fn mid_x(self) -> f64 {
        self.low(0) + self.width() / 2.0
    }
    pub fn mid_y(self) -> f64 {
        self.low(1) + self.height() / 2.0
    }

    pub fn inset(self, dx: f64, dy: f64) -> Self {
        Self::new(
            self.low(0) + dx,
            self.low(1) + dy,
            self.width() - 2.0 * dx,
            self.height() - 2.0 * dy,
        )
    }

    fn offset_x(self, dx: f64) -> Self {
        Self::new(self.low(0) + dx, self.low(1), self.width(), self.height())
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct FrameGrid {
    pub origin: f64,
    pub period: f64,
    pub callback_window: f64,
    pub start_offset: f64,
    pub known: Vec<f64>,
    pub link_times: Vec<f64>,
    pub live: bool,
}

impl FrameGrid {
    pub fn new(origin: f64, period: f64) -> Self {
        Self {
            origin,
            period,
            callback_window: 0.001,
            start_offset: 0.0,
            known: Vec::new(),
            link_times: Vec::new(),
            live: false,
        }
    }

    pub fn from_targets(targets: &[f64]) -> Option<Self> {
        if targets.len() < 2 {
            return None;
        }
        let mut ts = targets.to_vec();
        ts.sort_by(f64::total_cmp);
        let mut ds: Vec<_> = ts
            .windows(2)
            .map(|w| w[1] - w[0])
            .filter(|&d| d > 1e-4)
            .collect();
        ds.sort_by(f64::total_cmp);
        let med = *ds.get(ds.len() / 2)?;
        ds.retain(|d| (*d - med).abs() < 0.25 * med);
        let mut p = ds.iter().copied().sum::<f64>() / ds.len().max(1) as f64;
        let k = ts.iter().map(|t| ((*t - ts[0]) / p).round());
        let n = ts.len() as f64;
        let sk = k.clone().sum::<f64>();
        let st = ts.iter().copied().sum::<f64>();
        let skk = k.clone().map(|x| x * x).sum::<f64>();
        let skt = k.zip(&ts).map(|(k, t)| k * t).sum::<f64>();
        let den = n * skk - sk * sk;
        if den > 0.0 {
            p = (n * skt - sk * st) / den;
        }
        let mut grid = Self::new((st - p * sk) / n, p);
        grid.known = ts;
        Some(grid)
    }

    fn known_index(&self, x: f64) -> Option<usize> {
        let tolerance = min(5e-4, self.period / 4.0);
        let index = self.known.partition_point(|&v| v < x - tolerance);
        self.known
            .get(index)
            .filter(|&&v| (v - x).abs() < tolerance)
            .map(|_| index)
    }

    pub fn link_steps(&self, from: f64, to: f64, rate: f64) -> Option<i64> {
        if self.link_times.len() != self.known.len() {
            return None;
        }
        let n = ((self.link_times[self.known_index(to)?]
            - self.link_times[self.known_index(from)?])
            * rate)
            .floor();
        n.is_finite().then_some(n as i64)
    }

    pub fn frame_after(&self, t: f64) -> f64 {
        let lo = self.known.partition_point(|&v| v <= t + 1e-6);
        if let Some(&next) = self
            .known
            .get(lo)
            .filter(|&&v| lo > 0 || v - t < 1.5 * self.period)
        {
            return next;
        }
        if self.live {
            return f64::INFINITY;
        }
        if self
            .known
            .last()
            .is_some_and(|last| lo == self.known.len() && (*last - t).abs() < 1e-6)
        {
            return t + self.period;
        }
        self.origin + (((t + 1e-6 - self.origin) / self.period).floor() + 1.0) * self.period
    }

    pub fn frame_before(&self, t: f64) -> f64 {
        let lo = self.known.partition_point(|&v| v <= t);
        if lo > 0 && (lo < self.known.len() || t - self.known[lo - 1] < self.period) {
            return self.known[lo - 1];
        }
        self.origin + ((t - self.origin) / self.period).floor() * self.period
    }

    pub fn note_frame(&mut self, target: f64, timestamp: f64, period: Option<f64>, limit: usize) {
        if self.link_times.len() != self.known.len() {
            self.known.clear();
            self.link_times.clear();
        }
        self.live = true;
        if let Some(period) = period.filter(|p| *p > 0.0) {
            self.origin = target;
            self.period = period;
        }
        let len = self.known.partition_point(|&last| target > last + 1e-6);
        self.known.truncate(len);
        self.link_times.truncate(len);
        self.known.push(target);
        self.link_times.push(timestamp);
        let extra = self.known.len().saturating_sub(limit);
        self.known.drain(..extra);
        self.link_times.drain(..extra);
    }

    fn prediction(&self, t: f64) -> f64 {
        ((t - self.callback_window - self.origin) / self.period).ceil() + 1.0
    }

    pub fn target(&self, t: f64, frames: i64) -> f64 {
        let mut target = self.origin + (self.prediction(t) + frames as f64) * self.period;
        let predicted = target;
        let lo = self.known.partition_point(|&v| v < target);
        for i in [lo.checked_sub(1), Some(lo)].into_iter().flatten() {
            if let Some(&known) = self
                .known
                .get(i)
                .filter(|&&v| (v - target).abs() < self.period / 2.0)
            {
                target = known;
            }
        }
        if self.live
            && target == predicted
            && let Some(&known) = self.known.get(lo)
        {
            target = known;
        }
        target + self.start_offset
    }

    pub fn delivered_target(&self, t: f64, frames: i64) -> f64 {
        let u0 = self.origin + self.prediction(t) * self.period;
        let lo = self.known.partition_point(|&v| v < u0 - self.period / 4.0);
        let Some(&first) = self.known.get(lo) else {
            return self.target(t, frames);
        };
        if first - u0 >= self.period / 2.0 {
            return self.target(t, frames);
        }
        let at = (lo as i64).saturating_add(frames);
        if at < 0 {
            return self.target(t, frames);
        }
        if let Some(&known) = self.known.get(at as usize) {
            return known + self.start_offset;
        }
        self.known[self.known.len() - 1]
            + (at - self.known.len() as i64 + 1) as f64 * self.period
            + self.start_offset
    }

    pub fn delivered(&self, target: f64) -> bool {
        self.live && self.known.last().is_some_and(|last| target <= *last + 1e-6)
    }

    pub fn last_target(&self, t: f64) -> Option<f64> {
        let lo = self.known.partition_point(|&v| v <= t);
        self.known.get(lo.checked_sub(1)?).copied()
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PressState {
    pub scale: f64,
    pub glow_center: [f64; 2],
    pub glow_size: f64,
    pub glow_base_size: f64,
    pub glow_limit: f64,
    pub glow_is_white: bool,
    pub glow_opacity: f64,
    pub big_glow_opacity: f64,
    pub active: bool,
}

impl PressState {
    pub const REST: Self = Self {
        scale: 1.0,
        glow_center: [0.0; 2],
        glow_size: 90.0,
        glow_base_size: 90.0,
        glow_limit: 0.0,
        glow_is_white: false,
        glow_opacity: 0.0,
        big_glow_opacity: 0.0,
        active: false,
    };

    pub fn values_f32(self) -> [f32; 8] {
        narrow([
            self.scale,
            self.glow_center[0],
            self.glow_center[1],
            self.glow_size,
            self.glow_base_size,
            self.glow_limit,
            self.glow_opacity,
            self.big_glow_opacity,
        ])
    }
}

#[derive(Clone)]
pub struct Press {
    pub pressed_scale: f64,
    pub glow_level: f64,
    pub big_glow_level: f64,
    pub glow_base_size: f64,
    pub glow_limit: f64,
    pub glow_is_white: bool,
    pub press_spring: Spring,
    pub release_spring: Spring,
    pub press_lead: f64,
    pub frame_grid: Option<FrameGrid>,
    pub settle_epsilon: [f64; 2],
    pub presentation_leaks: bool,
    pub drag_glow_distance: f64,
    pub release_cutoff: Option<f64>,
    pub next_press_unanimated: bool,
    pub scale: SpringValue,
    pub pressed: bool,
    pub pointer: [f64; 2],
    pub dropped_on_release: bool,
    press_time: f64,
    release_time: f64,
    shown_from: f64,
    clock_origin: f64,
    press_leak: f64,
    release_leak: f64,
    press_point: [f64; 2],
    glow_scale: SpringValue,
    glow_op: SpringValue,
    glow_rise_value: SpringValue,
    big_op: SpringValue,
    glow_x: SpringValue,
    glow_y: SpringValue,
    drag_glow: bool,
    pressed_scale_spring: Option<SpringValue>,
    provisional: Option<Provisional>,
}

#[derive(Clone)]
struct Provisional {
    base: Box<Press>,
    events: Vec<PressEvent>,
}

#[derive(Clone, Copy)]
enum PressEvent {
    Begin([f64; 2], f64),
    Drag([f64; 2], f64),
    End([f64; 2], f64),
}

impl Press {
    pub const CLOCK_STEP: f64 = 1.0 / 300.0;
    pub const GLOW_RISE: Spring = Spring::new(0.088, 1.13);
    pub const GLOW_RELEASE: Spring = Spring::new(0.4894, 1.0214);
    pub const GLOW_RELEASE_GROWTH: f64 = 3.0;
    pub const GLOW_FOLLOW: Spring = Spring::new(0.16, 1.0);
    pub const PRESENTATION_LEAK_AGE: f64 = 0.1925;
    pub const GLOW_CLAMP: f64 = 0.0;
    const BOUNDARY_SLACK: f64 = 1.5e-7;
    const DRAG_GLOW_SPRING: Spring = Spring::new(0.48, 1.0);
    pub const LITTLE_GLOW_MATRIX: [f64; 20] = [
        2.3229, -0.5962, -0.0600, 0.0, 0.0, -0.1772, 1.9040, -0.0602, 0.0, 0.0, -0.1773, -0.5958,
        2.4399, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0,
    ];
    pub const LITTLE_GLOW_MATRIX_DARK: [f64; 20] = [
        5.5748, -1.4308, -0.1440, 0.0, 0.0, -0.4252, 4.5696, -0.1444, 0.0, 0.0, -0.4256, -1.4300,
        5.8556, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0,
    ];
    pub const WHITE_GLOW_MATRIX: [f64; 20] = [
        0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0,
        1.0, 0.0,
    ];
    pub const BIG_GLOW_MATRIX: [f64; 20] = [
        1.1575, -0.1431, -0.0144, 0.0, 0.05, -0.0425, 1.057, -0.0145, 0.0, 0.05, -0.0426, -0.143,
        1.1856, 0.0, 0.05, 0.0, 0.0, 0.0, 1.0, 0.0,
    ];

    pub fn new(
        pressed_scale: f64,
        glow_level: f64,
        big_glow_level: f64,
        press_spring: Spring,
        release_spring: Spring,
    ) -> Self {
        let one = SpringValue::resting(1.0);
        let zero = SpringValue::resting(0.0);
        Self {
            pressed_scale,
            glow_level,
            big_glow_level,
            glow_base_size: 90.0,
            glow_limit: Self::GLOW_CLAMP,
            glow_is_white: false,
            press_spring,
            release_spring,
            press_lead: 1.0 / 30.0,
            frame_grid: None,
            settle_epsilon: [0.0095, 0.08],
            presentation_leaks: true,
            drag_glow_distance: 26.0,
            release_cutoff: None,
            next_press_unanimated: false,
            scale: one,
            pressed: false,
            pointer: [0.0; 2],
            dropped_on_release: false,
            press_time: f64::NEG_INFINITY,
            release_time: f64::NEG_INFINITY,
            shown_from: f64::NEG_INFINITY,
            clock_origin: 0.0,
            press_leak: f64::NEG_INFINITY,
            release_leak: f64::NEG_INFINITY,
            press_point: [0.0; 2],
            glow_scale: one,
            glow_op: one,
            glow_rise_value: zero,
            big_op: one,
            glow_x: zero,
            glow_y: zero,
            drag_glow: false,
            pressed_scale_spring: None,
            provisional: None,
        }
    }

    pub fn from_size(size: [impl Into<f64>; 2]) -> Self {
        let [width, height] = size.map(Into::into);
        let [little, big] = Self::glow_levels(width);
        let spring = Spring::flex(width);
        let mut press = Self::new(
            Self::pressed_scale(width, height),
            little,
            big,
            spring,
            spring,
        );
        press.glow_base_size = Self::glow_side(width, height);
        press
    }

    pub fn release_cutoff(width: f64) -> Option<f64> {
        (width > 225.0).then_some(0.41)
    }
    pub fn glow_side(width: f64, height: f64) -> f64 {
        min(1.5 * min(width, height), 160.0)
    }

    pub fn pressed_scale(width: f64, height: f64) -> f64 {
        1.0 + if width <= 100.0 {
            2.5 / width
        } else if height > 100.0 {
            2.04 / width
        } else {
            2.25 / width
        }
    }

    pub fn glow_levels(width: f64) -> [f64; 2] {
        [
            min(0.2625, max(0.0375, 0.1132 + 0.00891 * (151.5 - width))),
            min(0.75, max(0.0, 0.0797 + 0.009375 * (151.5 - width))),
        ]
    }

    pub fn little_glow_matrix(dark: bool) -> [f64; 20] {
        if dark {
            Self::LITTLE_GLOW_MATRIX_DARK
        } else {
            Self::LITTLE_GLOW_MATRIX
        }
    }

    pub fn lens_source_size(lens: Rect, scale: f64) -> [f64; 2] {
        let up64 = |v: f64| max(64.0, (v / 64.0).ceil() * 64.0);
        [
            up64(lens.width() * scale + 17.0),
            up64(lens.height() * scale + 25.0),
        ]
    }

    pub fn tab_lens_source_size(
        lens: Rect,
        stretch: Option<[f64; 4]>,
        canvas: [f64; 2],
        scale: f64,
    ) -> [f64; 2] {
        let up64 = |v: f64| max(64.0, (v / 64.0 - 1e-6).ceil() * 64.0);
        let [_, _, x, y] = stretch.unwrap_or([0.0, 0.0, 1.0, 1.0]);
        let area = lens.inset(-100.0 * x, -100.0 * y);
        let canvas = Rect {
            origin: [0.0; 2],
            size: canvas,
        };
        let extent =
            |axis| min(area.high(axis), canvas.high(axis)) - max(area.low(axis), canvas.low(axis));
        let [w, h] = [extent(0), extent(1)];
        if w <= 0.0 || h <= 0.0 {
            return Self::lens_source_size(lens, scale);
        }
        [up64(w * scale), up64(h * scale)]
    }

    pub fn little_glow_shadow(side: f64) -> [f64; 2] {
        [0.9404 * side / 2.0, 0.7823]
    }

    pub fn follow(&mut self, grid: FrameGrid) {
        if !grid.live || self.provisional.is_none() {
            self.frame_grid = Some(grid);
            return;
        }
        if let Some(pending) = self.provisional.take() {
            *self = *pending.base;
            self.frame_grid = Some(grid);
            for e in pending.events {
                match e {
                    PressEvent::Begin(p, t) => self.press(p, t),
                    PressEvent::Drag(p, t) => self.drag(p, t),
                    PressEvent::End(p, t) => self.end_press(p, t),
                }
            }
        }
    }

    fn note(&mut self, event: PressEvent, start: f64, before: Option<Box<Self>>) {
        if self
            .frame_grid
            .as_ref()
            .is_some_and(|grid| grid.delivered(start))
        {
            self.provisional = None;
            return;
        }
        if let Some(base) = before {
            self.provisional = Some(Provisional {
                base,
                events: Vec::new(),
            });
        }
        if let Some(pending) = &mut self.provisional {
            pending.events.push(event);
        }
    }

    fn leak_frame(&self, start: f64, reference: f64) -> f64 {
        let period = self.frame_grid.as_ref().map_or(0.00625, |grid| grid.period);
        reference
            + max(
                0.0,
                ((start + Self::PRESENTATION_LEAK_AGE - reference) / period - 1e-6).ceil(),
            ) * period
    }

    fn frame_target(&self, t: f64, frames: i64) -> f64 {
        self.frame_grid
            .as_ref()
            .map_or(t + 0.00568 + frames as f64 * 0.00625, |grid| {
                grid.target(t, frames)
            })
    }

    fn end_age(&self, spring: Spring, d0: f64, v0: f64) -> f64 {
        let amplitude = max((self.pressed_scale - 1.0).abs(), 1e-9);
        for k in 0..=1200 {
            let age = f64::from(k) * Self::CLOCK_STEP;
            let [d, v] = spring.evaluate(d0, v0, age);
            if d.abs() / amplitude < self.settle_epsilon[0]
                && v.abs() / amplitude < self.settle_epsilon[1]
            {
                return age;
            }
        }
        f64::INFINITY
    }

    pub fn press(&mut self, point: [impl Into<f64>; 2], t: f64) {
        let point = point.map(Into::into);
        let before = self.provisional.is_none().then(|| Box::new(self.clone()));
        self.pressed = true;
        self.press_time = t;
        self.pointer = point;
        self.press_point = point;
        self.drag_glow = false;
        self.glow_x = SpringValue::resting(point[0]);
        self.glow_y = SpringValue::resting(point[1]);
        let u1 = self.frame_target(t, 1);
        let start = max(
            u1 - self.press_lead,
            if self.release_time.is_finite() {
                self.release_time
            } else {
                f64::NEG_INFINITY
            },
        );
        self.shown_from = u1;
        self.clock_origin = start;
        self.press_leak = self.leak_frame(start, u1);
        self.release_leak = f64::NEG_INFINITY;
        self.scale.retarget(
            self.pressed_scale,
            self.press_spring,
            start,
            Self::CLOCK_STEP,
        );
        self.scale.end(self.end_age(
            self.press_spring,
            self.scale.start_value - self.pressed_scale,
            self.scale.start_velocity,
        ));
        self.pressed_scale_spring = None;
        self.glow_scale = SpringValue::resting(1.0);
        self.glow_op = SpringValue::resting(1.0);
        self.big_op = SpringValue::resting(1.0);
        self.glow_rise_value = SpringValue::resting(0.0);
        self.glow_rise_value
            .retarget(1.0, Self::GLOW_RISE, start, Self::CLOCK_STEP);
        self.release_time = f64::NEG_INFINITY;
        if self.next_press_unanimated {
            self.next_press_unanimated = false;
            self.scale = SpringValue::resting(self.pressed_scale);
            self.glow_rise_value = SpringValue::resting(1.0);
            self.press_leak = f64::NEG_INFINITY;
        }
        self.note(PressEvent::Begin(point, t), self.shown_from, before);
    }

    fn clock_at(&self, t: f64) -> f64 {
        self.clock_origin
            + ((t - self.clock_origin) / Self::CLOCK_STEP - 1e-6).ceil() * Self::CLOCK_STEP
    }

    pub fn drag(&mut self, point: [impl Into<f64>; 2], t: f64) {
        let point = point.map(Into::into);
        if let Some(pending) = &mut self.provisional {
            pending.events.push(PressEvent::Drag(point, t));
        }
        self.pointer = point;
        if self.pressed {
            let tq = self.clock_at(t);
            self.glow_x.retarget(
                point[0],
                Self::GLOW_FOLLOW,
                max(tq, self.glow_x.start_time),
                Self::CLOCK_STEP,
            );
            self.glow_y.retarget(
                point[1],
                Self::GLOW_FOLLOW,
                max(tq, self.glow_y.start_time),
                Self::CLOCK_STEP,
            );
        }
        if self.pressed
            && !self.drag_glow
            && (point[0] - self.press_point[0]).hypot(point[1] - self.press_point[1])
                >= self.drag_glow_distance
        {
            self.drag_glow = true;
            self.glow_scale
                .retarget(2.0, Self::DRAG_GLOW_SPRING, t, 0.0);
            self.glow_op.retarget(0.5, Self::DRAG_GLOW_SPRING, t, 0.0);
        }
    }

    pub fn end_press(&mut self, point: [impl Into<f64>; 2], t: f64) {
        let point = point.map(Into::into);
        if !self.pressed {
            return;
        }
        let before = self.provisional.is_none().then(|| Box::new(self.clone()));
        self.pressed = false;
        self.pointer = point;
        self.dropped_on_release = false;
        if self
            .release_cutoff
            .is_some_and(|cutoff| t - self.press_time >= cutoff)
        {
            if let Some(pending) = &mut self.provisional {
                pending.events.push(PressEvent::End(point, t));
            }
            self.dropped_on_release = true;
            self.next_press_unanimated = true;
            self.scale = SpringValue::resting(1.0);
            self.glow_op = SpringValue::resting(0.0);
            self.big_op = SpringValue::resting(0.0);
            self.release_time = f64::NEG_INFINITY;
            self.pressed_scale_spring = None;
            return;
        }
        let u0 = self.frame_target(t, 0);
        let tr = self.clock_at(u0);
        self.release_time = tr;
        self.release_leak = self.leak_frame(tr, u0);
        self.pressed_scale_spring = Some(self.scale);
        self.scale
            .retarget(1.0, self.release_spring, tr, Self::CLOCK_STEP);
        self.scale.end(self.end_age(
            self.release_spring,
            self.scale.start_value - 1.0,
            self.scale.start_velocity,
        ));
        self.glow_scale.retarget(
            1.0 + Self::GLOW_RELEASE_GROWTH,
            Self::GLOW_RELEASE,
            tr,
            Self::CLOCK_STEP,
        );
        self.glow_op
            .retarget(0.0, Self::GLOW_RELEASE, tr, Self::CLOCK_STEP);
        self.big_op
            .retarget(0.0, Self::GLOW_RELEASE, tr, Self::CLOCK_STEP);
        self.note(PressEvent::End(point, t), u0, before);
    }

    pub fn state(&self, t: f64) -> PressState {
        let c = if self.frame_grid.as_ref().is_some_and(|grid| grid.live) {
            t + Self::BOUNDARY_SLACK
        } else {
            t
        };
        let mut op = 0.0;
        let mut size = self.glow_base_size;
        let mut big = 0.0;
        let shown = t >= self.shown_from - 1e-4;
        let has_glow = self.pressed || self.release_time.is_finite();
        if has_glow {
            let rise = min(1.0, max(0.0, self.glow_rise_value.value(c, None)));
            let factor = max(0.0, self.glow_op.value(c, None)) * rise;
            if shown {
                op = self.glow_level * factor;
                big = self.big_glow_level * rise * min(1.0, max(0.0, self.big_op.value(c, None)));
            }
            size = self.glow_base_size * self.glow_scale.value(c, None);
        }
        let mut scale = if self.pressed && !shown {
            1.0
        } else {
            self.scale.value(c, None)
        };
        if !self.pressed
            && t < self.release_time
            && let Some(press) = self.pressed_scale_spring
        {
            scale = press.value(c, None);
        }
        if self.presentation_leaks {
            let half = self.frame_grid.as_ref().map_or(0.00625, |grid| grid.period) / 2.0;
            if (t - self.press_leak).abs() < half && (self.pressed || t < self.release_time) {
                scale = self.pressed_scale;
            }
            if (t - self.release_leak).abs() < half && !self.pressed {
                scale = 1.0;
            }
        }
        PressState {
            scale,
            glow_center: if has_glow {
                [self.glow_x.value(c, None), self.glow_y.value(c, None)]
            } else {
                self.pointer
            },
            glow_size: size,
            glow_base_size: self.glow_base_size,
            glow_limit: self.glow_limit,
            glow_is_white: self.glow_is_white,
            glow_opacity: op,
            big_glow_opacity: big,
            active: self.pressed
                || (scale - 1.0).abs() > 1e-5
                || op > 1e-4
                || (self.release_time.is_finite() && t < self.release_time),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SegmentSize {
    ExtraLarge,
    Large,
    Regular,
}

impl SegmentSize {
    pub fn from_name(name: &str) -> Option<Self> {
        match name.to_ascii_lowercase().as_str() {
            "xl" | "extralarge" | "x-large" | "unified" => Some(Self::ExtraLarge),
            "l" | "large" | "expanded" => Some(Self::Large),
            "r" | "regular" | "compact" | "unifiedcompact" => Some(Self::Regular),
            _ => None,
        }
    }
    pub fn height(self) -> f64 {
        match self {
            Self::ExtraLarge => 36.0,
            Self::Large => 28.0,
            Self::Regular => 24.0,
        }
    }
    pub fn pill_inset(self) -> f64 {
        match self {
            Self::ExtraLarge => 4.0,
            _ => 2.0,
        }
    }
    pub fn label_padding(self) -> f64 {
        match self {
            Self::ExtraLarge => 7.0,
            Self::Large => 6.0,
            Self::Regular => 5.0,
        }
    }
    pub fn pill_gap(self) -> f64 {
        5.0
    }
    pub fn pill_height(self) -> f64 {
        self.height() - 2.0 * self.pill_inset()
    }
    pub fn lift_outset_x(self) -> f64 {
        match self {
            Self::ExtraLarge => 10.0,
            Self::Large => 8.0,
            Self::Regular => 7.0,
        }
    }
    pub fn lift_outset_y(self) -> f64 {
        (self.pill_height() * 1.5 + 2.0 - self.pill_height()) / 2.0
    }
    pub fn displacement_height(self) -> f64 {
        0.75 * self.height()
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Layout {
    pub size: SegmentSize,
    pub advances: Vec<f64>,
    pub text_widths: Vec<f64>,
    pub pill_frames: Vec<Rect>,
    pub control_size: [f64; 2],
}

impl Layout {
    pub const FONT_SIZE: f64 = 13.0;

    pub fn new(advances: &[impl Into<f64> + Copy], size: SegmentSize) -> Self {
        let advances: Vec<_> = advances.iter().copied().map(Into::into).collect();
        let widths: Vec<_> = advances
            .iter()
            .map(|advance| (advance * 2.0).ceil() / 2.0 + 2.0)
            .collect();
        let mut x = size.pill_inset();
        let frames = widths
            .iter()
            .map(|width| {
                let pw = max(size.pill_height(), width + 2.0 * size.label_padding());
                let rect = Rect::new(x, size.pill_inset(), pw, size.pill_height());
                x += pw + size.pill_gap();
                rect
            })
            .collect();
        let width = if widths.is_empty() {
            2.0 * size.pill_inset()
        } else {
            x - size.pill_gap() + size.pill_inset()
        };
        Self {
            size,
            advances,
            text_widths: widths,
            pill_frames: frames,
            control_size: [width, size.height()],
        }
    }

    pub fn count(&self) -> usize {
        self.pill_frames.len()
    }

    pub fn pressed_frame(&self, index: usize, selected: usize) -> Option<Rect> {
        let r = *self.pill_frames.get(index)?;
        if index == selected {
            return Some(r);
        }
        let mut left = r.min_x();
        let mut right = r.max_x();
        if self.size != SegmentSize::ExtraLarge {
            if index == 0 {
                left += 1.0;
            } else if selected == 0 {
                left -= 1.0;
            }
        } else {
            if index == 0 {
                left -= 1.0;
            } else if selected == 0 {
                left += 1.0;
            }
            if index == self.count() - 1 {
                right += 2.0;
            } else if selected == self.count() - 1 {
                right -= 2.0;
            }
        }
        Some(Rect::new(left, r.low(1), right - left, r.height()))
    }

    pub fn lifted(&self, r: Rect) -> Rect {
        r.inset(-self.size.lift_outset_x(), -self.size.lift_outset_y())
    }

    pub fn segment_at(&self, x: f64) -> usize {
        let mut best = 0;
        let mut distance = f64::INFINITY;
        for (index, frame) in self.pill_frames.iter().enumerate() {
            let d = if x < frame.min_x() {
                frame.min_x() - x
            } else if x > frame.max_x() {
                x - frame.max_x()
            } else {
                0.0
            };
            if d < distance {
                best = index;
                distance = d;
            }
        }
        best
    }

    pub fn slot_frame(&self, index: usize) -> Option<Rect> {
        let frame = self.pill_frames.get(index)?;
        let left = if index == 0 {
            0.0
        } else {
            self.pill_frames[index - 1].max_x() + 2.0
        };
        let right = if index == self.count() - 1 {
            self.control_size[0]
        } else {
            frame.max_x() + 2.0
        };
        let height = if self.size == SegmentSize::Regular {
            25.0
        } else {
            self.size.height()
        };
        Some(Rect::new(left, 0.0, right - left, height))
    }

    pub fn clone_anchor(&self, index: usize) -> Option<[f64; 2]> {
        Some([self.slot_frame(index)?.mid_x(), self.size.height() / 2.0])
    }

    pub fn label_text_box(&self, index: usize) -> Option<Rect> {
        let frame = self.pill_frames.get(index)?;
        let width = self.text_widths[index];
        let x = frame.min_x() + ((frame.width() - width) / 2.0 * 2.0).round() / 2.0;
        Some(Rect::new(
            x,
            ((self.size.height() - Self::FONT_SIZE) / 2.0).ceil(),
            width,
            Self::FONT_SIZE,
        ))
    }
}

#[derive(Clone)]
struct Stretch {
    active: bool,
    slot: Rect,
    frame: f64,
    previous: [f64; 2],
    velocity: [f64; 2],
    acceleration: f64,
    target: f64,
    fraction: f64,
    clock_start: Option<f64>,
    done: i64,
    d: [f64; 2],
    v: [f64; 2],
    released: Option<[SpringValue; 2]>,
}

impl Default for Stretch {
    fn default() -> Self {
        Self {
            active: false,
            slot: Rect::new(0.0, 0.0, 1.0, 1.0),
            frame: 0.0,
            previous: [0.0; 2],
            velocity: [0.0; 2],
            acceleration: 0.0,
            target: 0.0,
            fraction: 1.0,
            clock_start: None,
            done: 0,
            d: [0.0; 2],
            v: [0.0; 2],
            released: None,
        }
    }
}

impl Stretch {
    const REFERENCE: f64 = 1.0 / 160.0;
    const QUANTUM: f64 = 1.0 / 300.0;

    fn start(&mut self, t: f64, position: f64, slot: Rect, grid: Option<&FrameGrid>) {
        *self = Self {
            active: true,
            slot,
            frame: grid.map_or(t, |g| g.frame_before(t)),
            previous: [position; 2],
            fraction: slot.max_x() / max(slot.width(), 1.0),
            ..Self::default()
        };
    }

    fn stop(&mut self) {
        self.active = false;
        self.released = None;
    }

    fn steps(&self, t: f64, grid: Option<&FrameGrid>) -> i64 {
        let Some(start) = self.clock_start.filter(|&start| t > start) else {
            return 0;
        };
        grid.and_then(|g| g.link_steps(start, t, (1.0 / Self::QUANTUM).round()))
            .unwrap_or_else(|| ((t - start) / Self::QUANTUM).floor() as i64)
    }

    fn integrate(&mut self, n: i64) {
        if n <= 0 {
            return;
        }
        let k = 200.0_f64;
        let c = 2.0 * 0.56 * k.sqrt();
        let targets = [self.target, self.target * self.fraction];
        for _ in 0..n {
            for (i, target) in targets.into_iter().enumerate() {
                self.v[i] += Self::QUANTUM * (k * (target - self.d[i]) - c * self.v[i]);
                self.d[i] += Self::QUANTUM * self.v[i];
            }
        }
        self.done += n;
    }

    fn step(&mut self, t: f64, grid: Option<&FrameGrid>, position: SpringValue) {
        if !self.active || self.released.is_some() {
            return;
        }
        loop {
            let f = grid.map_or(self.frame + Self::REFERENCE, |g| g.frame_after(self.frame));
            if !(f <= t + 1e-9 && f > self.frame && f.is_finite()) {
                break;
            }
            self.integrate(self.steps(f, grid) - self.done);
            let dt = f - self.frame;
            self.velocity[0] += ((self.previous[0] - self.previous[1]) / dt - self.velocity[0])
                * (1.0 - (1.0_f64 - 0.4372402).powf(dt / Self::REFERENCE));
            let before = self.velocity[1].abs();
            self.velocity[1] += (self.velocity[0] - self.velocity[1]) * 0.2328377;
            self.acceleration +=
                ((self.velocity[1].abs() - before) / dt - self.acceleration) * 0.3302751;
            self.target = 4.232306 * (self.acceleration / 3130.0).tanh();
            if self.velocity[1].abs() > 1e-9 {
                let edge = if self.velocity[1] > 0.0 {
                    self.slot.max_x()
                } else {
                    self.slot.min_x()
                };
                self.fraction = edge / max(self.slot.width(), 1.0);
            }
            if self.clock_start.is_none() && self.target != 0.0 {
                self.clock_start = Some(f);
            }
            self.previous[1] = self.previous[0];
            if position.direct {
                self.previous[0] = position.value(f, None);
            }
            self.frame = f;
        }
    }

    fn release(&mut self, t: f64, quantum: f64, grid: Option<&FrameGrid>) {
        if !self.active || self.released.is_some() {
            return;
        }
        self.integrate(self.steps(t, grid) - self.done);
        self.released = Some(std::array::from_fn(|i| {
            let mut value = SpringValue::resting(self.d[i]);
            value.set(self.d[i], self.v[i], t);
            value.retarget(0.0, Spring::MOVE, t, quantum);
            value
        }));
    }

    fn values(
        &self,
        t: f64,
        grid: Option<&FrameGrid>,
        n: impl Fn(SpringValue) -> Option<i64>,
    ) -> [f64; 2] {
        if !self.active {
            return [0.0; 2];
        }
        if let Some(values) = self.released {
            return values.map(|value| value.value(t, n(value)));
        }
        let mut copy = self.clone();
        copy.integrate(self.steps(t, grid) - self.done);
        copy.d
    }
}

#[derive(Clone, Copy)]
pub struct Latency {
    pub press: f64,
    pub release_in_flight: f64,
    pub release_settled: f64,
    pub release_settled_other: f64,
    pub release_after_drag: f64,
    pub drag: f64,
    pub animated_selection: f64,
    pub animated_selection_frames: i64,
    pub selection_jump: f64,
    pub press_frames: i64,
    pub release_in_flight_frames: i64,
    pub release_idle_frames: i64,
    pub release_running_frames: i64,
    pub release_after_drag_frames: i64,
    pub release_stall_frames: i64,
    pub press_settle_epsilon: f64,
    pub press_animation_end_lift: f64,
    pub press_animation_end_move: f64,
    pub press_animation_end_wide_move: f64,
    pub wide_width_change: f64,
}

impl Default for Latency {
    fn default() -> Self {
        Self {
            press: 0.01819,
            release_in_flight: 0.00568,
            release_settled: 0.01818,
            release_settled_other: 0.02443,
            release_after_drag: 0.024,
            drag: 0.0011,
            animated_selection: 0.0143,
            animated_selection_frames: 1,
            selection_jump: 0.0095,
            press_frames: 2,
            release_in_flight_frames: 0,
            release_idle_frames: 1,
            release_running_frames: 2,
            release_after_drag_frames: 2,
            release_stall_frames: 1,
            press_settle_epsilon: 6.1e-4,
            press_animation_end_lift: 0.6037,
            press_animation_end_move: 785.3 / 1000.0,
            press_animation_end_wide_move: 1.1,
            wide_width_change: 40.0,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LensState {
    pub rect: Rect,
    pub p: f64,
    pub lifted: bool,
    pub selected: usize,
    pub platter: PressState,
    pub animating: bool,
    pub pill_layers: usize,
    pub clones_grouped: bool,
    pub lens_scale: [f64; 2],
}

impl LensState {
    pub fn label_scale(self) -> f64 {
        1.0 + 0.1 * self.p
    }
    pub fn lens_scale_f32(self) -> [f32; 2] {
        narrow(self.lens_scale)
    }
}

#[derive(Clone, Copy)]
struct FrameStart {
    receipt: f64,
    count: i64,
    stall: i64,
    offset: f64,
}

impl FrameStart {
    fn new(receipt: f64, count: i64) -> Self {
        Self {
            receipt,
            count,
            stall: 0,
            offset: 0.0,
        }
    }
}

#[derive(Clone, Copy)]
enum Action {
    Double,
    Press(Rect, Spring),
    Group,
    Morph(Rect),
    Track {
        center: f64,
        width: f64,
        velocity: f64,
        morphed: bool,
    },
    Release {
        rect: Rect,
        spring: Spring,
        selected: usize,
        flex_dropped: bool,
    },
    Cancel(Rect),
    Animate(Rect),
    Jump(Rect),
}

struct Pending {
    t: f64,
    seq: usize,
    frame: Option<FrameStart>,
    action: Action,
}

struct Hover {
    t: f64,
    receipt: f64,
    segment: Option<usize>,
}

pub struct Lens {
    layout: Layout,
    selected: usize,
    pub latency: Latency,
    pub clock_quantum: f64,
    pub counts_delivered_frames: bool,
    pub hover_frames: i64,
    pub pill_stays_after_flex_drop: bool,
    pub stretch_enabled: bool,
    pub settle_epsilon: f64,
    pub size_settle_epsilon: Option<f64>,
    pub lift_settle_epsilon: f64,
    pressing: bool,
    released_selection: Option<usize>,
    selection_changes: Vec<usize>,
    frame_grid: Option<FrameGrid>,
    x: SpringValue,
    w: SpringValue,
    h: SpringValue,
    p: SpringValue,
    cy: f64,
    platter: Press,
    pending: VecDeque<Pending>,
    seq: usize,
    release_seq: usize,
    press_seg: usize,
    press_x: f64,
    press_tx_time: f64,
    press_spring: Spring,
    dragging: bool,
    drag_offset: f64,
    morphed: bool,
    track_width: f64,
    last_drag: Option<[f64; 2]>,
    press_doubled: bool,
    pill_stuck: bool,
    hover_seg: Option<usize>,
    hover_target: Option<usize>,
    hover_changes: VecDeque<Hover>,
    clones_grouped: bool,
    stretch: Stretch,
    stall_targets: Vec<f64>,
    press_slot: Rect,
}

impl Lens {
    pub fn new(layout: Layout, selected: usize) -> Self {
        let selected = selected.min(layout.count().saturating_sub(1));
        let r = layout
            .pill_frames
            .get(selected)
            .copied()
            .unwrap_or_default();
        let platter = Self::make_platter(&layout);
        Self {
            layout,
            selected,
            latency: Latency::default(),
            clock_quantum: 1.0 / 300.0,
            counts_delivered_frames: true,
            hover_frames: 1,
            pill_stays_after_flex_drop: true,
            stretch_enabled: true,
            settle_epsilon: 0.265,
            size_settle_epsilon: None,
            lift_settle_epsilon: 0.28,
            pressing: false,
            released_selection: None,
            selection_changes: Vec::new(),
            frame_grid: None,
            x: SpringValue::resting(r.min_x()),
            w: SpringValue::resting(r.width()),
            h: SpringValue::resting(r.height()),
            p: SpringValue::resting(0.0),
            cy: r.mid_y(),
            platter,
            pending: VecDeque::new(),
            seq: 0,
            release_seq: 0,
            press_seg: 0,
            press_x: 0.0,
            press_tx_time: f64::NEG_INFINITY,
            press_spring: Spring::LIFT,
            dragging: false,
            drag_offset: 0.0,
            morphed: false,
            track_width: 0.0,
            last_drag: None,
            press_doubled: false,
            pill_stuck: false,
            hover_seg: None,
            hover_target: None,
            hover_changes: VecDeque::new(),
            clones_grouped: false,
            stretch: Stretch::default(),
            stall_targets: Vec::new(),
            press_slot: Rect::new(0.0, 0.0, 1.0, 1.0),
        }
    }

    pub fn layout(&self) -> &Layout {
        &self.layout
    }
    pub fn selected(&self) -> usize {
        self.selected
    }
    pub fn pressing(&self) -> bool {
        self.pressing
    }
    pub fn released_selection(&self) -> Option<usize> {
        self.released_selection
    }
    pub fn take_selection_changes(&mut self) -> Vec<usize> {
        std::mem::take(&mut self.selection_changes)
    }
    pub fn frame_grid(&self) -> Option<&FrameGrid> {
        self.frame_grid.as_ref()
    }

    pub fn set_frame_grid(&mut self, grid: Option<FrameGrid>) {
        self.frame_grid = grid;
        let Some(g) = self.frame_grid.as_ref().filter(|g| g.live) else {
            return;
        };
        self.platter.follow(g.clone());
        for hover in &mut self.hover_changes {
            hover.t = Self::hover_time(Some(g), self.hover_frames, hover.receipt);
        }
        if self.pending.iter().any(|event| event.frame.is_some()) {
            for event in &mut self.pending {
                if let Some(frame) = event.frame {
                    event.t = Self::start_target(
                        g,
                        self.counts_delivered_frames,
                        frame.receipt,
                        frame.count,
                        frame.stall,
                    ) + frame.offset;
                }
            }
            self.sort_pending();
        }
    }

    pub fn platter_presentation_lead(&self) -> f64 {
        self.frame_grid
            .as_ref()
            .map_or(1.0 / 160.0, |grid| grid.period)
    }

    fn make_platter(layout: &Layout) -> Press {
        let width = layout.control_size[0];
        let height = layout.size.height();
        let mut press = Press::from_size([width, height]);
        press.glow_base_size = min(90.0, 1.5 * height);
        press.release_cutoff = Press::release_cutoff(width);
        press
    }

    fn step_stretch(&mut self, t: f64) {
        self.stretch.step(t, self.frame_grid.as_ref(), self.x);
    }

    fn start_stretch(&mut self, t: f64) {
        if self.stretch_enabled && !self.stretch.active {
            self.stretch.start(
                t,
                self.x.value(t, None),
                self.press_slot,
                self.frame_grid.as_ref(),
            );
        }
    }

    fn drag_start(&self, t: f64) -> f64 {
        self.frame_grid
            .as_ref()
            .filter(|g| g.live)
            .and_then(|g| g.last_target(t))
            .unwrap_or(t)
    }

    fn start_target(g: &FrameGrid, counts_delivered: bool, t: f64, n: i64, stall: i64) -> f64 {
        let shown = g.target(t, n.saturating_add(stall));
        if counts_delivered {
            max(shown, g.delivered_target(t, n))
        } else {
            shown
        }
    }

    fn transaction_time(&self, t: f64, frames: i64, stall: i64, fallback: f64) -> f64 {
        self.frame_grid.as_ref().map_or(t + fallback, |g| {
            Self::start_target(g, self.counts_delivered_frames, t, frames, stall)
        })
    }

    fn sort_pending(&mut self) {
        self.pending.make_contiguous().sort_by(|a, b| {
            if a.t == b.t {
                a.seq.cmp(&b.seq)
            } else {
                a.t.total_cmp(&b.t)
            }
        });
    }

    fn schedule(&mut self, t: f64, frame: Option<FrameStart>, action: Action) {
        self.seq += 1;
        self.pending.push_back(Pending {
            t,
            seq: self.seq,
            frame,
            action,
        });
        self.sort_pending();
    }

    fn hover_time(grid: Option<&FrameGrid>, frames: i64, t: f64) -> f64 {
        max(
            t,
            grid.map_or(t + frames as f64 / 160.0, |g| {
                g.target(t, frames) - g.period - 1e-4
            }),
        )
    }

    fn set_hover(&mut self, segment: Option<usize>, t: f64) -> bool {
        if segment == self.hover_target {
            return false;
        }
        self.hover_target = segment;
        self.hover_changes.push_back(Hover {
            t: Self::hover_time(self.frame_grid.as_ref(), self.hover_frames, t),
            receipt: t,
            segment,
        });
        true
    }

    pub fn pointer_moved(&mut self, x: f64, t: f64) -> bool {
        self.advance(t);
        let inside = self.layout.count() > 0 && x >= 0.0 && x <= self.layout.control_size[0];
        self.set_hover(inside.then(|| self.layout.segment_at(x)), t)
    }

    pub fn pointer_exited(&mut self, t: f64) -> bool {
        self.advance(t);
        self.set_hover(None, t)
    }

    fn advance(&mut self, t: f64) {
        while self.hover_changes.front().is_some_and(|event| event.t <= t)
            && let Some(hover) = self.hover_changes.pop_front()
        {
            self.hover_seg = hover.segment;
        }
        while self.pending.front().is_some_and(|event| event.t <= t)
            && let Some(event) = self.pending.pop_front()
        {
            self.step_stretch(event.t);
            self.apply(event.action, event.t);
        }
    }

    fn apply(&mut self, action: Action, t: f64) {
        match action {
            Action::Double => self.press_doubled = true,
            Action::Press(rect, spring) => {
                self.retarget_rect(rect, spring, t);
                self.p.retarget(1.0, spring, t, self.clock_quantum);
                self.press_tx_time = t;
            }
            Action::Group => self.clones_grouped = true,
            Action::Morph(rect) => {
                self.start_stretch(t);
                self.retarget_rect(rect, Spring::MOVE, self.drag_start(t));
            }
            Action::Track {
                center,
                width,
                velocity,
                morphed,
            } => {
                if morphed {
                    self.w
                        .retarget(width, Spring::MOVE, self.drag_start(t), self.clock_quantum);
                }
                let width = self.w.value(t, None);
                self.start_stretch(t);
                self.x.set(center - width / 2.0, velocity, t);
            }
            Action::Release {
                rect,
                spring,
                selected,
                flex_dropped,
            } => {
                self.pending.clear();
                if self.x.direct {
                    let x = self.x.value(t, None);
                    self.x = SpringValue::resting(x);
                    self.x.set(x, 0.0, t);
                    self.x.direct = false;
                }
                self.press_doubled = false;
                self.pill_stuck = flex_dropped;
                self.stretch
                    .release(t, self.clock_quantum, self.frame_grid.as_ref());
                self.retarget_rect(rect, spring, t);
                self.p.retarget(0.0, spring, t, self.clock_quantum);
                if self.selected != selected {
                    self.selected = selected;
                    self.selection_changes.push(selected);
                }
            }
            Action::Cancel(rect) => {
                self.pending.clear();
                self.press_doubled = false;
                self.x.direct = false;
                self.retarget_rect(rect, Spring::DROP, t);
                self.p.retarget(0.0, Spring::DROP, t, self.clock_quantum);
            }
            Action::Animate(rect) => self.retarget_rect(rect, Spring::MOVE, t),
            Action::Jump(rect) => {
                self.x = SpringValue::resting(rect.min_x());
                self.w = SpringValue::resting(rect.width());
                self.h = SpringValue::resting(rect.height());
            }
        }
    }

    fn finish_release(&mut self) {
        if let Some(event) = self
            .pending
            .iter()
            .find(|event| event.seq == self.release_seq)
        {
            self.advance(event.t);
        }
    }

    fn retarget_rect(&mut self, rect: Rect, spring: Spring, t: f64) {
        self.x.retarget(rect.min_x(), spring, t, self.clock_quantum);
        self.w.retarget(rect.width(), spring, t, self.clock_quantum);
        self.h
            .retarget(rect.height(), spring, t, self.clock_quantum);
        if self.settle_epsilon > 0.0 {
            let eps = if spring == Spring::MOVE {
                self.settle_epsilon
            } else {
                self.lift_settle_epsilon
            };
            let size_eps = self.size_settle_epsilon.unwrap_or(2.0 * eps);
            self.x.end(self.x.settle_time(eps));
            let size = max(self.w.settle_time(size_eps), self.h.settle_time(size_eps));
            self.w.end(size);
            self.h.end(size);
        }
    }

    fn pressed_frame(&self, index: usize, selected: usize) -> Rect {
        self.layout.lifted(
            self.layout
                .pressed_frame(index, selected)
                .unwrap_or_default(),
        )
    }

    pub fn mouse_down(&mut self, point: [impl Into<f64>; 2], t: f64) {
        let point = point.map(Into::into);
        self.advance(t);
        if self.layout.count() == 0 {
            return;
        }
        self.finish_release();
        let seg = self.layout.segment_at(point[0]);
        self.pressing = true;
        self.press_seg = seg;
        self.press_x = point[0];
        self.dragging = false;
        self.morphed = false;
        self.last_drag = None;
        self.clones_grouped = false;
        self.stretch.stop();
        self.platter.frame_grid.clone_from(&self.frame_grid);
        self.platter.press(point, t);
        let selected = self.selected;
        let target = self.pressed_frame(seg, selected);
        let spring = if seg == selected {
            Spring::LIFT
        } else {
            Spring::MOVE
        };
        self.track_width = target.width();
        self.press_slot = self
            .layout
            .slot_frame(seg)
            .unwrap_or_default()
            .offset_x(-target.min_x());
        if seg == selected {
            let tr = self
                .frame_grid
                .as_ref()
                .map_or(t - 0.0006, |g| g.target(t, 0) - g.period);
            let offset = -self.frame_grid.as_ref().map_or(0.0, |g| g.period) - 1e-4;
            self.schedule(
                tr - 1e-4,
                Some(FrameStart {
                    offset,
                    ..FrameStart::new(t, 0)
                }),
                Action::Double,
            );
        }
        self.press_spring = spring;
        let frames = self.latency.press_frames;
        let tx = self.transaction_time(t, frames, 0, self.latency.press);
        self.schedule(
            tx,
            Some(FrameStart::new(t, frames)),
            Action::Press(target, spring),
        );
    }

    pub fn mouse_dragged(&mut self, point: [impl Into<f64>; 2], t: f64) {
        let point = point.map(Into::into);
        self.advance(t);
        if !self.pressing {
            return;
        }
        let px = point[0];
        if self.hover_target.is_some() {
            self.pointer_moved(px, t);
        }
        self.platter.drag(point, t);
        let cw = self.layout.control_size[0];
        if !self.dragging {
            self.dragging = true;
            let lens = self.pressed_frame(self.press_seg, self.selected);
            self.drag_offset = lens.mid_x() - self.press_x;
        }
        let ts = t + self.latency.drag;
        let tw = self.track_width;
        self.schedule(ts, None, Action::Group);
        let end = self.layout.count() - 1;
        if px > cw + 10.0 || px < -10.0 {
            if !self.morphed {
                self.morphed = true;
                let target = self.pressed_frame(if px > cw { end } else { 0 }, self.selected);
                self.schedule(ts, None, Action::Morph(target));
            }
            return;
        }
        let morphed = self.morphed;
        self.morphed = false;
        let center = (px * 2.0).round() / 2.0 + self.drag_offset;
        let lo = self.pressed_frame(0, self.selected).min_x() + tw / 2.0;
        let hi = max(
            lo,
            self.pressed_frame(end, self.selected).max_x() - tw / 2.0,
        );
        let center = min(max(center, lo), hi);
        let velocity = self
            .last_drag
            .filter(|last| t > last[0])
            .map_or(0.0, |last| (center - last[1]) / (t - last[0]));
        self.last_drag = Some([t, center]);
        self.schedule(
            ts,
            None,
            Action::Track {
                center,
                width: tw,
                velocity,
                morphed,
            },
        );
    }

    pub fn mouse_up(&mut self, point: [impl Into<f64>; 2], t: f64) {
        let point = point.map(Into::into);
        self.advance(t);
        if !self.pressing {
            return;
        }
        let px = point[0];
        if self.hover_target.is_some() {
            self.pointer_moved(px, t);
        }
        self.pressing = false;
        self.platter.frame_grid.clone_from(&self.frame_grid);
        self.platter.end_press(point, t);
        let flex_dropped = self.platter.dropped_on_release
            && self.pill_stays_after_flex_drop
            && self.hover_target.is_some();
        let lat = self.latency;
        let mut in_flight = false;
        let (selected, spring, frames, stall, fallback) = if self.dragging {
            let center = self.last_drag.map_or(px, |last| last[1]);
            let selected = if self.morphed {
                if px > self.layout.control_size[0] {
                    self.layout.count() - 1
                } else {
                    0
                }
            } else {
                self.layout.segment_at(center)
            };
            (
                selected,
                Spring::MOVE,
                lat.release_after_drag_frames,
                lat.release_stall_frames,
                lat.release_after_drag,
            )
        } else {
            let age = t - if self.pending.is_empty() {
                self.press_tx_time
            } else {
                self.transaction_time(t, lat.press_frames, 0, lat.press)
            };
            let end = self
                .press_spring
                .settle_time(-1.0, 0.0, lat.press_settle_epsilon);
            let wide = (self.layout.pill_frames[self.press_seg].width()
                - self.layout.pill_frames[self.selected].width())
            .abs()
                > lat.wide_width_change;
            let anim_end = if self.press_spring == Spring::LIFT {
                lat.press_animation_end_lift
            } else if wide {
                lat.press_animation_end_wide_move
            } else {
                lat.press_animation_end_move
            };
            let (frames, stall, fallback) = if age < end {
                in_flight = true;
                (lat.release_in_flight_frames, 0, lat.release_in_flight)
            } else if age < anim_end {
                (
                    lat.release_running_frames,
                    lat.release_stall_frames,
                    lat.release_settled_other,
                )
            } else {
                (
                    lat.release_idle_frames,
                    lat.release_stall_frames,
                    lat.release_settled,
                )
            };
            (self.press_seg, Spring::DROP, frames, stall, fallback)
        };
        let time = self.transaction_time(t, frames, stall, fallback);
        let rect = self.layout.pill_frames[selected];
        self.released_selection = Some(selected);
        self.schedule(
            time,
            Some(FrameStart {
                stall,
                ..FrameStart::new(t, frames)
            }),
            Action::Release {
                rect,
                spring,
                selected,
                flex_dropped,
            },
        );
        self.release_seq = self.seq;
        if let Some(grid) = &self.frame_grid {
            self.stall_targets.retain(|&time| time >= t - 1.0);
            if !(in_flight || self.dragging) {
                self.stall_targets.push(grid.target(t, 1));
            }
            self.stall_targets.push(grid.target(t, 2));
        }
        self.dragging = false;
        self.morphed = false;
    }

    pub fn cancel(&mut self, t: f64) {
        self.advance(t);
        if !self.pressing {
            return;
        }
        self.pressing = false;
        self.dragging = false;
        self.morphed = false;
        self.platter.frame_grid.clone_from(&self.frame_grid);
        self.platter.end_press(self.platter.pointer, t);
        let frames = self.latency.release_in_flight_frames;
        let time = self.transaction_time(t, frames, 0, self.latency.release_in_flight);
        self.schedule(
            time,
            Some(FrameStart::new(t, frames)),
            Action::Cancel(self.layout.pill_frames[self.selected]),
        );
        self.release_seq = self.seq;
    }

    pub fn set_selected(&mut self, selected: usize, animated: bool, t: f64, frames: Option<i64>) {
        self.advance(t);
        let Some(&rect) = self.layout.pill_frames.get(selected) else {
            return;
        };
        self.finish_release();
        self.selected = selected;
        if animated {
            let fallback = self.latency.animated_selection;
            let time = frames.map_or(t + fallback, |frames| {
                self.transaction_time(t, frames, 0, fallback)
            });
            self.schedule(
                time,
                frames.map(|n| FrameStart::new(t, n)),
                Action::Animate(rect),
            );
        } else {
            self.schedule(t + self.latency.selection_jump, None, Action::Jump(rect));
        }
    }

    pub fn set_layout(&mut self, layout: Layout, selected: Option<usize>) {
        self.layout = layout;
        self.selected = selected
            .unwrap_or(self.selected)
            .min(self.layout.count().saturating_sub(1));
        let r = self
            .layout
            .pill_frames
            .get(self.selected)
            .copied()
            .unwrap_or_default();
        self.x = SpringValue::resting(r.min_x());
        self.w = SpringValue::resting(r.width());
        self.h = SpringValue::resting(r.height());
        self.p = SpringValue::resting(0.0);
        self.cy = r.mid_y();
        self.pending.clear();
        self.pressing = false;
        self.dragging = false;
        self.morphed = false;
        self.press_doubled = false;
        self.pill_stuck = false;
        self.hover_seg = None;
        self.hover_target = None;
        self.hover_changes.clear();
        self.stretch.stop();
        let lead = self.platter.press_lead;
        self.platter = Self::make_platter(&self.layout);
        self.platter.press_lead = lead;
    }

    pub fn state(&mut self, t: f64) -> LensState {
        let mut state = self.live_state(t);
        if let Some(grid) = &self.frame_grid
            && self
                .stall_targets
                .iter()
                .any(|target| (target - grid.period - t).abs() < grid.period / 2.0)
        {
            state.platter = self
                .platter
                .state(t + self.platter_presentation_lead() - grid.period);
        }
        state
    }

    fn live_state(&mut self, t: f64) -> LensState {
        self.advance(t);
        self.step_stretch(t);
        let rate = if self.clock_quantum > 0.0 {
            (1.0 / self.clock_quantum).round()
        } else {
            0.0
        };
        let grid = self.frame_grid.as_ref();
        let n = |s: SpringValue| {
            grid.filter(|_| rate > 0.0)
                .and_then(|g| g.link_steps(s.start_time, t, rate))
        };
        let [mut x, mut w, mut h] = [self.x, self.w, self.h].map(|s| s.value(t, n(s)));
        let raw_p = self.p.value(t, n(self.p));
        let p = min(1.0, max(0.0, raw_p));
        let dropping = self.p.target == 0.0;
        if self.settle_epsilon == 0.0 && dropping && raw_p < 0.052 && !self.pressing {
            let [dx, dw, dh] = [
                (x - self.x.target).abs(),
                (w - self.w.target).abs(),
                (h - self.h.target).abs(),
            ];
            if max(max(dx, dw), dh) < 0.62 {
                [x, w, h] = [self.x.target, self.w.target, self.h.target];
            }
        }
        let lifted = self.pressing || !self.pending.is_empty() || !dropping || raw_p >= 6e-4;
        let yh = if self.settle_epsilon > 0.0 && !self.h.direct {
            if self.x.ended(t, n(self.x)) {
                self.h.target
            } else {
                self.h.raw_value(t, n(self.h))
            }
        } else {
            h
        };
        let mut rect = Rect::new(x, self.cy - yh / 2.0, w, h);
        let mut lens_scale = [1.0; 2];
        let [delta, offset] = if lifted && self.stretch.active {
            self.stretch
                .values(t, grid, |s| grid.filter(|g| g.live).and_then(|_| n(s)))
        } else {
            [0.0; 2]
        };
        if !lifted {
            self.stretch.stop();
        }
        let stretched = delta != 0.0 || offset != 0.0;
        if stretched && w > 1.0 {
            let sx = 1.0 + delta / self.stretch.slot.width();
            let sy = 1.0 - delta / self.stretch.slot.height();
            rect = Rect::new(x - offset, self.cy - h * sy / 2.0, w * sx, h * sy);
            lens_scale = [sx, sy];
        }
        let platter = self.platter.state(t + self.platter_presentation_lead());
        let moving = !self.pending.is_empty()
            || !self.hover_changes.is_empty()
            || self.pressing
            || stretched
            || ![self.x, self.w, self.h]
                .iter()
                .all(|s| s.is_settled(t, 1e-3))
            || raw_p >= 6e-4
            || platter.active;
        let doubled =
            self.press_doubled || self.pill_stuck || self.hover_seg == Some(self.selected);
        if !lifted {
            self.clones_grouped = false;
        }
        LensState {
            rect,
            p: if lifted { p } else { 0.0 },
            lifted,
            selected: self.selected,
            platter,
            animating: moving,
            pill_layers: if doubled { 2 } else { 1 },
            clones_grouped: lifted && self.clones_grouped,
            lens_scale,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Tint {
    pub matrix: [f64; 20],
    pub clamp: f64,
    pub distances: [f64; 3],
    pub alphas: [f64; 3],
    pub fill_offset: f64,
}

impl Tint {
    pub const LUMA_WEIGHTS: [f64; 3] = [0.2126, 0.7152, 0.0722];
    pub const NON_KEY_MATRIX: [f64; 9] = [
        0.763779998,
        0.214508116,
        0.021711912,
        0.063790202,
        0.914557517,
        0.021652289,
        0.06374377,
        0.214596272,
        0.721660018,
    ];
    pub const ACHROMATIC_CHROMA: f64 = 3.5e-4;

    pub fn matrix(color: &[f64], dark: bool, clear: bool, key_window: bool) -> [f64; 20] {
        let mut matrix = [0.0; 20];
        matrix[18] = color.get(3).copied().unwrap_or(1.0);
        let [r, g, b, ..] = *color else {
            return matrix;
        };
        let c = [r, g, b];
        if !key_window && !clear {
            for (i, row) in matrix.as_chunks_mut::<5>().0[..3].iter_mut().enumerate() {
                row[..3].copy_from_slice(&Self::NON_KEY_MATRIX[i * 3..i * 3 + 3]);
                row[4] = if dark { 0.1 } else { -0.1 };
            }
            return matrix;
        }
        let mx = max(max(r, g), b);
        let mn = min(min(r, g), b);
        let l = (mx + mn) / 2.0;
        if mx - mn < Self::ACHROMATIC_CHROMA {
            let s = 0.3125 / (1.0 + 0.05 * l * (1.0 - l));
            for (i, row) in matrix.as_chunks_mut::<5>().0[..3].iter_mut().enumerate() {
                row[i] = s;
                row[4] = s * (3.8 * l - 0.8);
            }
            return matrix;
        }
        let d = min(l, 1.0 - l);
        let sat = if d > 0.0 { (mx - mn) / (2.0 * d) } else { 0.0 };
        let u = c.map(|v| (v - l) * 2.0 / (mx - mn));
        let hsl = |lv, sv| u.map(|v| min(1.0, max(0.0, lv + sv * min(lv, 1.0 - lv) * v)));
        let (ya, a, yb, b) = if dark && !clear {
            (0.15, c, 0.75, hsl(1.1 * l, 0.95 * sat))
        } else {
            (0.15, hsl(0.6 * l, 1.2 * sat), 1.0, c)
        };
        for (i, row) in matrix.as_chunks_mut::<5>().0[..3].iter_mut().enumerate() {
            let k = (b[i] - a[i]) / (yb - ya);
            for (value, weight) in row.iter_mut().zip(Self::LUMA_WEIGHTS) {
                *value = k * weight;
            }
            row[4] = a[i] - ya * k;
        }
        matrix
    }

    pub fn new(color: &[f64], dark: bool, clear: bool, key_window: bool) -> Self {
        Self {
            matrix: Self::matrix(color, dark, clear, key_window),
            clamp: 1.2,
            distances: [-1.0, 0.0, 10.0],
            alphas: [1.0, 1.0, 0.0],
            fill_offset: if dark { 0.0 } else { -0.5 },
        }
    }

    pub fn matrix_f32(color: [f32; 4], dark: bool, clear: bool, key_window: bool) -> [f32; 20] {
        narrow(Self::matrix(&color.map(f64::from), dark, clear, key_window))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_layout(size: SegmentSize) -> Layout {
        Layout::new(&[24.0, 25.0, 36.0], size)
    }

    #[test]
    fn spring_preserves_velocity_and_uses_clock_step_centers() {
        let mut continuous = SpringValue::new(0.0, Spring::MOVE);
        let mut stepped = continuous;
        continuous.retarget(10.0, Spring::MOVE, 1.0, 0.0);
        stepped.retarget(10.0, Spring::MOVE, 1.0, 1.0 / 300.0);
        for (t, n) in [(1.001, 0.5), (1.003, 0.5), (1.004, 1.5)] {
            assert!(
                (stepped.value(t, None) - continuous.value(1.0 + n / 300.0, None)).abs() < 1e-12
            );
        }
        let t = 1.05;
        stepped.retarget(0.0, Spring::DROP, t, 1.0 / 300.0);
        assert!((stepped.value(t, None) - continuous.value(t, None)).abs() < 1e-12);
        assert!((stepped.velocity(t) - continuous.velocity(t)).abs() < 1e-9);
        let mut u = SpringValue::new(1.0, Spring::FLEX_PRESS);
        u.retarget(0.0, Spring::FLEX_PRESS, 0.0, 0.0);
        assert!((0..200).any(|i| u.value(f64::from(i) / 400.0, None) < 0.0));
    }

    #[test]
    fn layout_rounds_labels_and_moves_outer_segments() {
        let xl = Layout::new(&[8.6, 49.4, 117.2], SegmentSize::ExtraLarge);
        assert_eq!(xl.text_widths[1], 51.5);
        assert_eq!(xl.pill_frames[1].min_x(), 37.0);
        assert_eq!(xl.lifted(xl.pill_frames[1]).height(), 44.0);
        for (size, sign) in [
            (SegmentSize::ExtraLarge, 1.0),
            (SegmentSize::Large, -1.0),
            (SegmentSize::Regular, -1.0),
        ] {
            let l = sample_layout(size);
            let first = l.pressed_frame(0, 1).unwrap();
            let last = l.pressed_frame(2, 0).unwrap();
            assert_eq!(first.min_x() - l.pill_frames[0].min_x(), -sign);
            assert_eq!(last.min_x() - l.pill_frames[2].min_x(), sign);
            assert_eq!(
                last.max_x() - l.pill_frames[2].max_x(),
                if size == SegmentSize::ExtraLarge {
                    2.0
                } else {
                    0.0
                }
            );
        }
    }

    #[test]
    fn delivered_frames_skip_missing_targets() {
        let all: Vec<_> = (0..20).map(|i| 1.0 + f64::from(i) * 0.00625).collect();
        for (lost, expected) in [
            (vec![], 7),
            (vec![6], 8),
            (vec![6, 7], 9),
            (vec![9], 7),
            (vec![5], 7),
        ] {
            let available: Vec<_> = all
                .iter()
                .enumerate()
                .filter_map(|(i, &t)| (!lost.contains(&i)).then_some(t))
                .collect();
            let grid = FrameGrid::from_targets(&available).unwrap();
            assert_eq!(grid.delivered_target(all[4] + 0.0006, 2), all[expected]);
        }
    }

    #[test]
    fn clicks_release_and_a_new_press_needs_no_pause() {
        let l = sample_layout(SegmentSize::ExtraLarge);
        let centers: Vec<_> = l.pill_frames.iter().map(|r| r.mid_x()).collect();
        for grid in [None, Some(FrameGrid::new(0.0, 1.0 / 60.0))] {
            for held in [0.1, 0.7, 1.0] {
                for pause in [0.0, 0.003, 0.015] {
                    for (next, &center) in centers.iter().enumerate() {
                        let mut lens = Lens::new(l.clone(), 0);
                        lens.set_frame_grid(grid.clone());
                        lens.mouse_down([centers[2], 0.0], 0.0);
                        lens.mouse_up([centers[2], 0.0], held);
                        lens.mouse_down([center, 0.0], held + pause);
                        let pressed = lens.state(held + 1.0);
                        assert!(pressed.p > 0.99);
                        assert_eq!(pressed.rect, l.lifted(l.pressed_frame(next, 2).unwrap()));
                        lens.mouse_up([center, 0.0], held + 1.0);
                        assert_eq!(lens.state(held + 3.0).rect, l.pill_frames[next]);
                        assert_eq!(
                            lens.take_selection_changes(),
                            if next == 2 { vec![2] } else { vec![2, next] }
                        );
                    }
                }
            }
        }
    }

    #[test]
    fn drag_stretches_and_release_selects_the_reached_segment() {
        let l = sample_layout(SegmentSize::ExtraLarge);
        let mut lens = Lens::new(l, 0);
        lens.mouse_down([30.0, 0.0], 0.0);
        assert!(!lens.state(0.3).clones_grouped);
        let mut widest = 1.0_f64;
        let mut t = 0.3;
        while t < 0.5 {
            lens.mouse_dragged([30.0 + (t - 0.3) * 600.0, 0.0], t);
            let state = lens.state(t + 0.004);
            widest = widest.max(state.lens_scale[0]);
            assert!(state.clones_grouped);
            t += 1.0 / 120.0;
        }
        assert!(widest > 1.05);
        assert!(lens.state(0.5).lens_scale[1] < 1.0);
        lens.mouse_up([150.0, 0.0], 0.5);
        let rest = lens.state(2.0);
        assert_eq!(rest.lens_scale, [1.0; 2]);
        assert!(!rest.lifted && !rest.clones_grouped);
        assert_eq!(rest.selected, 2);
    }

    #[test]
    fn glow_and_tint_follow_the_control_rules() {
        assert_eq!(Press::pressed_scale(44.0, 44.0), 1.0 + 2.5 / 44.0);
        assert_eq!(Press::glow_levels(151.5)[0], 0.1132);
        let mut press = Press::from_size([200.0, 60.0]);
        press.press([100.0, 30.0], 1.0);
        assert_eq!(press.state(1.001).scale, 1.0);
        assert!(press.state(1.2).scale > 1.005);
        assert!(press.state(1.2).glow_opacity > 0.0);
        press.end_press([100.0, 30.0], 1.3);
        assert!(!press.state(4.0).active);
        let gray = Tint::matrix(&[0.5, 0.5, 0.5, 1.0], false, false, true);
        assert_eq!(gray[1], 0.0);
        assert_eq!(gray[0], gray[6]);
        let non_key = Tint::matrix(&[0.2, 0.78, 0.35, 1.0], true, false, false);
        assert_eq!(non_key[4], 0.1);
    }
}
