#![forbid(unsafe_code)]

use std::collections::VecDeque;

pub const TAB_HOLD: f64 = 0.22;
pub const CLOCK_STEP: f64 = 1.0 / 300.0;

fn min(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn max(a: f64, b: f64) -> f64 {
    if a < b { b } else { a }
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

    pub const fn new(response: f64, damping_fraction: f64) -> Self {
        Self {
            response,
            damping_fraction,
        }
    }

    pub fn evaluate(self, displacement: f64, velocity: f64, age: f64) -> [f64; 2] {
        let t = max(0.0, age);
        let w = std::f64::consts::TAU / self.response;
        let z = self.damping_fraction;
        if z < 1.0 - 1e-9 {
            let wd = w * (1.0 - z * z).sqrt();
            let b = (velocity + z * w * displacement) / wd;
            let e = (-z * w * t).exp();
            let c = (wd * t).cos();
            let s = (wd * t).sin();
            let shape = displacement * c + b * s;
            return [
                e * shape,
                e * ((-z * w) * shape + (-displacement * wd * s + b * wd * c)),
            ];
        }
        if (z - 1.0).abs() <= 1e-9 {
            let e = (-w * t).exp();
            let b = velocity + w * displacement;
            return [
                e * (displacement + b * t),
                e * (b - w * (displacement + b * t)),
            ];
        }
        let s = (z * z - 1.0).sqrt();
        let r1 = -w * (z - s);
        let r2 = -w * (z + s);
        let c2 = (velocity - r1 * displacement) / (r2 - r1);
        let c1 = displacement - c2;
        let e1 = (r1 * t).exp();
        let e2 = (r2 * t).exp();
        [c1 * e1 + c2 * e2, c1 * r1 * e1 + c2 * r2 * e2]
    }
}

pub fn spring(center_delta: f64, from: f64, to: f64) -> Spring {
    if center_delta.abs() > 1.0 {
        Spring::MOVE
    } else if to > from {
        Spring::LIFT
    } else if to < from {
        Spring::DROP
    } else {
        Spring::MOVE
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Springs {
    pub position: Spring,
    pub size: Spring,
    pub optics: Spring,
}

pub fn tab(from: f64, to: f64) -> Springs {
    let lift = Spring::new(0.25, 1.0);
    Springs {
        position: if from > 0.0 && to > 0.0 {
            Spring::new(0.29, 0.77)
        } else {
            Spring::new(0.4, 0.85)
        },
        size: lift,
        optics: if to < from {
            Spring::new(0.4, 1.0)
        } else {
            lift
        },
    }
}

#[derive(Clone, Copy, Debug)]
pub struct FrameGrid<'a> {
    pub origin: f64,
    pub period: f64,
    pub callback_window: f64,
    pub start_offset: f64,
    pub known: &'a [f64],
    pub link_times: &'a [f64],
    pub live: bool,
}

impl FrameGrid<'_> {
    pub fn new(origin: f64, period: f64) -> Self {
        Self {
            origin,
            period,
            callback_window: 0.001,
            start_offset: 0.0,
            known: &[],
            link_times: &[],
            live: false,
        }
    }

    pub fn target(self, receipt: f64, frames: i64) -> f64 {
        let index = ((receipt - self.callback_window - self.origin) / self.period).ceil() + 1.0;
        let predicted = self.origin + (index + frames as f64) * self.period;
        let mut target = predicted;
        let index = self.known.partition_point(|&frame| frame < predicted);
        for neighbor in [index.checked_sub(1), Some(index)].into_iter().flatten() {
            if let Some(&time) = self.known.get(neighbor)
                && (time - target).abs() < self.period / 2.0
            {
                target = time;
            }
        }
        if self.live
            && target == predicted
            && let Some(&time) = self.known.get(index)
        {
            target = time;
        }
        target + self.start_offset
    }

    pub fn delivered(self, target: f64) -> bool {
        self.live && self.known.last().is_some_and(|&last| target <= last + 1e-6)
    }

    fn known_index(self, time: f64) -> Option<usize> {
        let tolerance = min(5e-4, self.period / 4.0);
        let index = self
            .known
            .partition_point(|&frame| frame < time - tolerance);
        self.known
            .get(index)
            .filter(|&&frame| (frame - time).abs() < tolerance)
            .map(|_| index)
    }

    pub fn link_steps(self, from: f64, to: f64, rate: f64) -> Option<i64> {
        if self.link_times.len() != self.known.len() {
            return None;
        }
        let first = self.known_index(from)?;
        let last = self.known_index(to)?;
        let steps = ((self.link_times[last] - self.link_times[first]) * rate).floor();
        (steps.is_finite() && (i64::MIN as f64..-(i64::MIN as f64)).contains(&steps))
            .then_some(steps as i64)
    }
}

pub fn start_time(
    receipt: f64,
    replaying: bool,
    grid: Option<FrameGrid<'_>>,
    timer_time: impl FnOnce() -> Option<f64>,
) -> Option<f64> {
    if replaying {
        return Some(receipt);
    }
    let Some(grid) = grid else {
        return timer_time();
    };
    let target = grid.target(receipt, 0);
    grid.delivered(target).then_some(target)
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SpringValue {
    pub target: f64,
    pub spring: Spring,
    pub start_time: f64,
    pub quantum: f64,
    start_value: f64,
    start_velocity: f64,
}

impl SpringValue {
    pub const fn new(value: f64) -> Self {
        Self {
            target: value,
            spring: Spring::DROP,
            start_time: 0.0,
            quantum: 0.0,
            start_value: value,
            start_velocity: 0.0,
        }
    }

    fn age(self, time: f64, steps: Option<i64>) -> f64 {
        let elapsed = time - self.start_time;
        if self.quantum > 0.0 {
            let step = steps.map_or_else(|| (elapsed / self.quantum).floor(), |step| step as f64);
            return (step + 0.5) * self.quantum;
        }
        elapsed
    }

    fn evaluate(self, age: f64) -> [f64; 2] {
        self.spring
            .evaluate(self.start_value - self.target, self.start_velocity, age)
    }

    pub fn value(self, time: f64, steps: Option<i64>) -> f64 {
        if time <= self.start_time {
            return self.start_value;
        }
        self.target + self.evaluate(self.age(time, steps))[0]
    }

    pub fn velocity(self, time: f64) -> f64 {
        if time <= self.start_time {
            return self.start_velocity;
        }
        self.evaluate(self.age(time, None))[1]
    }

    pub fn retarget(&mut self, target: f64, spring: Spring, time: f64, quantum: f64) {
        let (value, velocity) = if self.quantum > 0.0 && time > self.start_time {
            let [displacement, velocity] = self.evaluate(time - self.start_time);
            (self.target + displacement, velocity)
        } else {
            (self.value(time, None), self.velocity(time))
        };
        *self = Self {
            target,
            spring,
            start_time: time,
            quantum,
            start_value: value,
            start_velocity: velocity,
        };
    }

    pub fn is_settled(self, time: f64) -> bool {
        (self.value(time, None) - self.target).abs() < 1e-3
            && self.velocity(time).abs() < 1e-3 * 10.0
    }

    fn on_grid(self, time: f64, grid: Option<FrameGrid<'_>>) -> f64 {
        let steps = if self.quantum > 0.0 {
            grid.and_then(|grid| grid.link_steps(self.start_time, time, 300.0))
        } else {
            None
        };
        self.value(time, steps)
    }
}

pub type Frame = [f64; 4];

fn frame_size([_, _, width, height]: Frame) -> [f64; 2] {
    [width.abs(), height.abs()]
}

fn frame_min([x, y, width, height]: Frame) -> [f64; 2] {
    [
        x + if width > 0.0 { 0.0 } else { width },
        y + if height > 0.0 { 0.0 } else { height },
    ]
}

pub fn frame_center(frame: Frame) -> [f64; 2] {
    let [x, y, width, height] = frame;
    let [left, top] = frame_min(frame);
    let right = x + if width <= 0.0 { 0.0 } else { width };
    let bottom = y + if height <= 0.0 { 0.0 } else { height };
    [(left + right) * 0.5, (top + bottom) * 0.5]
}

#[derive(Clone, Copy)]
struct Limits {
    width: [f64; 2],
    height: [f64; 2],
    acceleration: f64,
    spring: Spring,
}

impl Limits {
    fn new([width, height]: [f64; 2]) -> Self {
        let (width, height) = (max(1.0, width), max(1.0, height));
        let part = min(1.0, max(0.0, (min(width, height) - 37.0) / 33.0));
        let mix = |small, large| small + (large - small) * part;
        let points = mix(10.0, 100.0);
        let low = mix(0.9, 0.75);
        let high = mix(1.1, 1.15);
        let range = |side| {
            [
                max(low, (side - points) / side),
                min(high, (side + points) / side),
            ]
        };
        Self {
            width: range(width),
            height: range(height),
            acceleration: mix(2000.0, 2500.0),
            spring: Spring::new(mix(0.444, 0.5), mix(0.56, 0.9)),
        }
    }
}

#[derive(Clone, Debug, Default)]
struct Tracker {
    last: Option<(f64, f64)>,
    velocity: Option<f64>,
    acceleration: Option<f64>,
}

impl Tracker {
    const GAP: f64 = 0.05;

    fn add(&mut self, position: f64, time: f64) -> bool {
        if self.last.is_some_and(|(last, _)| time - last > Self::GAP) {
            *self = Self::default();
        }
        let Some((last_time, last_position)) = self.last else {
            self.last = Some((time, position));
            return true;
        };
        let elapsed = time - last_time;
        if elapsed.is_nan() || elapsed < 0.0001 {
            return false;
        }
        let blend =
            |value, average: Option<f64>| average.map_or(value, |old| old + (value - old) * 0.3);
        let shown = blend(position, Some(last_position));
        let speed = blend((shown - last_position) / elapsed, self.velocity);
        self.acceleration = Some(blend(
            (speed.abs() - self.velocity.unwrap_or(0.0).abs()) / elapsed,
            self.acceleration,
        ));
        self.velocity = Some(speed);
        self.last = Some((time, shown));
        true
    }
}

pub fn soft(value: f64, [lower, upper]: [f64; 2]) -> f64 {
    let room = (upper - lower) / 3.0;
    let edge = min(upper, max(lower, value));
    if room > 0.0 {
        edge + room * (0.55 * (value - edge) / room).tanh()
    } else {
        edge
    }
}

#[derive(Clone, Debug)]
pub struct LensFlex {
    tracker: Tracker,
    width: SpringValue,
    height: SpringValue,
    drift: SpringValue,
    is_active: bool,
    shown: f64,
}

impl Default for LensFlex {
    fn default() -> Self {
        Self {
            tracker: Tracker::default(),
            width: SpringValue::new(1.0),
            height: SpringValue::new(1.0),
            drift: SpringValue::new(0.0),
            is_active: false,
            shown: 0.0,
        }
    }
}

impl LensFlex {
    pub fn is_settled(&self, time: f64) -> bool {
        !self.is_active
            || self.tracker.acceleration.unwrap_or(0.0).abs() < 2.0
                && [self.width, self.height, self.drift]
                    .into_iter()
                    .all(|spring| spring.is_settled(time))
    }

    pub fn reset(&mut self) {
        *self = Self::default();
    }

    pub fn follow<T: Into<f64>>(
        &mut self,
        center: f64,
        start: f64,
        size: [T; 2],
        lifted: bool,
        time: f64,
        period: f64,
    ) {
        let size = size.map(Into::into);
        if !lifted && self.is_settled(time) {
            self.reset();
        }
        if !self.is_active {
            if !lifted {
                return;
            }
            self.is_active = true;
            self.shown = center;
            self.tracker.add(start, time - min(period, Tracker::GAP));
        }
        if !self.tracker.add(self.shown, time) {
            return;
        }
        self.shown = center;
        let limits = Limits::new(size);
        let push = self.tracker.acceleration.unwrap_or(0.0) / limits.acceleration;
        let wide = soft(1.0 + (limits.width[1] - 1.0) * push, limits.width);
        let tall = soft(1.0 + (limits.height[0] - 1.0) * push, limits.height);
        self.width.retarget(wide, limits.spring, time, 0.0);
        self.height.retarget(tall, limits.spring, time, 0.0);
        let direction = if self.tracker.velocity.unwrap_or(0.0) < 0.0 {
            -1.0
        } else {
            1.0
        };
        self.drift.retarget(
            (1.0 - wide) / 2.0 * size[0] * direction,
            limits.spring,
            time,
            0.0,
        );
    }

    pub fn apply<T: Into<f64>>(&self, frame: [T; 4], time: f64) -> Frame {
        let frame = frame.map(Into::into);
        if self.is_settled(time) {
            return frame;
        }
        let [x, y] = frame_center(frame);
        let [width, height] = frame_size(frame);
        let scale = self.width.value(time, None);
        let w = width * scale;
        let h = height * self.height.value(time, None);
        [
            x + self.drift.value(time, None) * scale - w / 2.0,
            y - h / 2.0,
            w,
            h,
        ]
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ThumbLensPose<T = f32> {
    pub start: [T; 4],
    pub frame: [T; 4],
    pub is_lifted: bool,
}

impl<T> ThumbLensPose<T> {
    pub fn progress(&self) -> f64 {
        if self.is_lifted { 1.0 } else { 0.0 }
    }

    pub fn thumb_opacity(&self, covered: bool) -> f32 {
        if self.is_lifted && covered { 0.0 } else { 1.0 }
    }
}

#[derive(Clone, Copy, Debug)]
struct Queued {
    receipt: f64,
    frame: Frame,
    progress: f64,
}

#[derive(Clone, Debug)]
pub struct LensSprings {
    position: [SpringValue; 2],
    dimensions: [SpringValue; 2],
    progress: SpringValue,
    optics: SpringValue,
    lifted: f64,
    pub follows_tabs: bool,
    queued: VecDeque<Queued>,
    flex: LensFlex,
    is_placed: bool,
}

impl LensSprings {
    pub fn new(follows_tabs: bool) -> Self {
        Self {
            position: [SpringValue::new(0.0); 2],
            dimensions: [SpringValue::new(0.0); 2],
            progress: SpringValue::new(0.0),
            optics: SpringValue::new(0.0),
            lifted: f64::NEG_INFINITY,
            follows_tabs,
            queued: VecDeque::new(),
            flex: LensFlex::default(),
            is_placed: false,
        }
    }

    pub fn is_placed(&self) -> bool {
        self.is_placed
    }

    fn anchor(&self, frame: Frame) -> [f64; 2] {
        if self.follows_tabs {
            frame_center(frame)
        } else {
            frame_min(frame)
        }
    }

    pub fn place<T: Into<f64>>(&mut self, frame: [T; 4], progress: f64) {
        let frame = frame.map(Into::into);
        self.position = self.anchor(frame).map(SpringValue::new);
        self.dimensions = frame_size(frame).map(SpringValue::new);
        self.progress = SpringValue::new(progress);
        self.optics = SpringValue::new(progress);
        self.queued.clear();
        self.flex.reset();
        self.is_placed = true;
    }

    pub fn move_to<T: Into<f64>>(&mut self, frame: [T; 4], progress: f64, receipt: f64) {
        let frame = frame.map(Into::into);
        let last = self
            .queued
            .back()
            .map_or(self.progress.target, |next| next.progress);
        if progress > last {
            self.lifted = receipt;
        }
        let receipt = if self.follows_tabs && progress < last {
            max(receipt, self.lifted + TAB_HOLD)
        } else {
            receipt
        };
        self.queued.push_back(Queued {
            receipt,
            frame,
            progress,
        });
    }

    pub fn start_queued<'a>(
        &mut self,
        replaying: bool,
        mut grid: impl FnMut() -> Option<FrameGrid<'a>>,
        mut timer_time: impl FnMut() -> Option<f64>,
    ) {
        while let Some(&next) = self.queued.front() {
            let Some(start) = start_time(next.receipt, replaying, grid(), &mut timer_time) else {
                break;
            };
            self.queued.pop_front();
            self.retarget(next.frame, next.progress, start);
        }
    }

    pub fn start(&mut self, until: f64) {
        while let Some(&next) = self.queued.front().filter(|next| next.receipt <= until) {
            self.queued.pop_front();
            self.retarget(next.frame, next.progress, next.receipt);
        }
    }

    fn retarget(&mut self, frame: Frame, goal: f64, time: f64) {
        let dimensions = frame_size(frame);
        let springs = if self.follows_tabs {
            tab(self.progress.target, goal)
        } else {
            let center =
                self.position[0].value(time, None) + self.dimensions[0].value(time, None) / 2.0;
            let one = spring(
                center - (frame_min(frame)[0] + dimensions[0] / 2.0),
                self.progress.target,
                goal,
            );
            Springs {
                position: one,
                size: one,
                optics: one,
            }
        };
        let anchor = self.anchor(frame);
        for (position, target) in self.position.iter_mut().zip(anchor) {
            position.retarget(target, springs.position, time, CLOCK_STEP);
        }
        for (dimension, target) in self.dimensions.iter_mut().zip(dimensions) {
            dimension.retarget(target, springs.size, time, CLOCK_STEP);
        }
        self.progress.retarget(goal, springs.size, time, CLOCK_STEP);
        self.optics.retarget(goal, springs.optics, time, CLOCK_STEP);
    }

    fn frame_from_anchor(&self, [x, y]: [f64; 2], [width, height]: [f64; 2]) -> Frame {
        let part = if self.follows_tabs { 0.5 } else { 0.0 };
        [x - width * part, y - height * part, width, height]
    }

    pub fn frame(&self, time: f64, grid: Option<FrameGrid<'_>>) -> Frame {
        self.frame_from_anchor(
            self.position.map(|spring| spring.on_grid(time, grid)),
            self.dimensions
                .map(|spring| max(0.0, spring.on_grid(time, grid))),
        )
    }

    pub fn goal(&self) -> Frame {
        self.frame_from_anchor(
            self.position.map(|spring| spring.target),
            self.dimensions.map(|spring| spring.target),
        )
    }

    pub fn flexed<T: Into<f64>>(
        &mut self,
        frame: [T; 4],
        time: f64,
        grid: Option<FrameGrid<'_>>,
    ) -> Frame {
        self.flexed_with_center(frame, time, grid, |frame| frame_center(frame)[0])
    }

    pub fn flexed_with_center<T: Into<f64>>(
        &mut self,
        frame: [T; 4],
        time: f64,
        grid: Option<FrameGrid<'_>>,
        mut center: impl FnMut(Frame) -> f64,
    ) -> Frame {
        let frame = frame.map(Into::into);
        if !self.follows_tabs {
            return frame;
        }
        let shown = self.flex.apply(frame, time);
        let goal = self.goal();
        let lifted = self.progress(time, grid) > 0.001;
        self.flex.follow(
            center(shown),
            center(goal),
            frame_size(goal),
            lifted,
            time,
            grid.map_or(1.0 / 60.0, |grid| grid.period),
        );
        shown
    }

    pub fn progress(&self, time: f64, grid: Option<FrameGrid<'_>>) -> f64 {
        min(1.0, max(0.0, self.progress.on_grid(time, grid)))
    }

    pub fn optics(&self, time: f64, grid: Option<FrameGrid<'_>>) -> f64 {
        min(1.0, max(0.0, self.optics.on_grid(time, grid)))
    }

    pub fn is_settled(&self, time: f64) -> bool {
        self.queued.is_empty()
            && self
                .position
                .into_iter()
                .chain(self.dimensions)
                .chain([self.progress, self.optics])
                .all(|spring| spring.is_settled(time))
            && self.flex.is_settled(time)
    }

    pub fn remove(&mut self) {
        self.queued.clear();
        self.is_placed = false;
    }
}

impl Default for LensSprings {
    fn default() -> Self {
        Self::new(false)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const REST: [f32; 4] = [10.0, 4.0, 40.0, 20.0];
    const LIFTED: [f32; 4] = [2.0, -4.0, 56.0, 36.0];

    fn near(actual: f64, expected: f64, tolerance: f64) {
        assert!(
            (actual - expected).abs() <= tolerance,
            "{actual} вместо {expected}"
        );
    }

    #[test]
    fn motion_waits_for_a_delivered_frame() {
        let receipt = 0.012;
        let grid = FrameGrid {
            known: &[0.01],
            link_times: &[0.0],
            live: true,
            ..FrameGrid::new(0.0, 0.01)
        };
        assert_eq!(start_time(receipt, false, Some(grid), || panic!()), None);
        assert_eq!(
            start_time(receipt, true, Some(grid), || panic!()),
            Some(receipt)
        );
        assert_eq!(start_time(receipt, false, None, || Some(3.0)), Some(3.0));
        assert_eq!(start_time(receipt, false, None, || None), None);

        let target = grid.target(receipt, 0);
        let delivered = FrameGrid {
            known: &[0.01, target],
            ..grid
        };
        assert_eq!(
            start_time(receipt, false, Some(delivered), || panic!()),
            Some(target)
        );
    }

    #[test]
    fn motion_beyond_one_point_overrides_the_vertical_spring() {
        assert_eq!(spring(1.0, 0.0, 1.0), Spring::LIFT);
        assert_eq!(spring(-1.0, 1.0, 0.0), Spring::DROP);
        assert_eq!(spring(1.01, 0.0, 1.0), Spring::MOVE);
        assert_eq!(spring(-1.01, 1.0, 0.0), Spring::MOVE);
        assert_eq!(spring(0.0, 0.5, 0.5), Spring::MOVE);
    }

    #[test]
    fn flex_matches_recorded_sizes_and_horizontal_shifts() {
        let centers = [248.33, 237.33, 224.85, 210.64, 196.08, 182.11, 169.29];
        let widths = [1.0, 1.0055, 1.0194, 1.0385, 1.0605, 1.0838, 1.1061];
        let heights = [1.0, 0.9926, 0.9738, 0.9479, 0.9181, 0.8867, 0.8556];
        let shifts = [0.0, -0.26, -0.93, -1.89, -3.04, -4.3, -5.55];
        let mut flex = LensFlex::default();
        for (index, center) in centers.into_iter().enumerate() {
            let time = index as f64 / 60.0;
            let frame = flex.apply([-50.0f32, -50.0, 100.0, 100.0], time);
            let [shift, vertical] = frame_center(frame);
            near(frame[2] / 100.0, widths[index], 0.0005);
            near(frame[3] / 100.0, heights[index], 0.0005);
            near(shift, shifts[index], 0.02);
            near(vertical, 0.0, 1e-9);
            flex.follow(
                center + shift,
                111.67,
                [94.6667, 70.0],
                true,
                time,
                1.0 / 60.0,
            );
        }
    }

    #[test]
    fn soft_limits_keep_one_third_of_the_range_for_overshoot() {
        let range = [0.75, 1.15];
        assert_eq!(soft(1.1, range), 1.1);
        near(soft(100.0, range), 1.15 + 0.4 / 3.0, 1e-9);
        near(soft(-100.0, range), 0.75 - 0.4 / 3.0, 1e-9);
        assert!(soft(1.2, range) < 1.18);
    }

    #[test]
    fn a_placed_lens_discards_waiting_moves() {
        let mut lens = LensSprings::default();
        assert!(!lens.is_placed());
        lens.move_to(LIFTED, 1.0, 0.0);
        lens.place(REST, 0.5);
        assert!(lens.is_placed());
        assert!(lens.is_settled(0.0));
        assert_eq!(lens.frame(3.0, None), REST.map(f64::from));
        assert_eq!(lens.progress(3.0, None), 0.5);
        lens.remove();
        assert!(!lens.is_placed());
    }

    #[test]
    fn a_tab_holds_the_lift_and_releases_its_size_before_its_optics() {
        let mut lens = LensSprings::new(true);
        let rest = [0.0, 4.0, 70.0, 40.0];
        let next = [140.0, 4.0, 70.0, 40.0];
        lens.place(rest, 0.0);
        lens.move_to([132.0, -4.0, 86.0, 56.0], 1.0, 10.0);
        lens.start_queued(true, || None, || None);
        lens.move_to(next, 0.0, 10.06);
        lens.start_queued(true, || None, || None);
        assert!(lens.progress(10.21, None) > 0.9);
        assert!(lens.optics(10.4, None) > lens.progress(10.4, None) + 0.05);
        near(
            frame_center(lens.frame(12.0, None))[0],
            frame_center(next)[0],
            0.01,
        );
        assert!(lens.is_settled(13.0));
    }

    #[test]
    fn tracker_and_springs_relax_after_the_lens_stops() {
        let mut flex = LensFlex::default();
        let size = [94.6667, 70.0];
        for i in 0..12 {
            flex.follow(
                f64::from(i * 12),
                140.0,
                size,
                true,
                f64::from(i) / 60.0,
                1.0 / 60.0,
            );
        }
        assert!(!flex.is_settled(0.2));
        for i in 12..150 {
            flex.follow(140.0, 140.0, size, i < 30, f64::from(i) / 60.0, 1.0 / 60.0);
        }
        assert!(flex.is_settled(2.5));
        let rest = [10.0, 4.0, 66.4, 40.0];
        assert_eq!(flex.apply(rest, 2.5), rest);
    }
}
