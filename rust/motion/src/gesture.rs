use crate::rubber_band::{BandGeometry, RubberBand};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Phase(pub u64);

impl Phase {
    pub const NONE: Self = Self(0);
    pub const BEGAN: Self = Self(0x1);
    pub const STATIONARY: Self = Self(0x2);
    pub const CHANGED: Self = Self(0x4);
    pub const ENDED: Self = Self(0x8);
    pub const CANCELLED: Self = Self(0x10);
    pub const MAY_BEGIN: Self = Self(0x20);
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AxisMode {
    Passthrough,
    HorizontalOnly,
    VerticalOnly,
    Automatic,
    PerEvent,
}

impl AxisMode {
    pub fn from_number(number: i64) -> Option<Self> {
        Some(match number {
            0 => Self::Passthrough,
            1 => Self::HorizontalOnly,
            2 => Self::VerticalOnly,
            3 => Self::Automatic,
            4 => Self::PerEvent,
            _ => return None,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ScrollEvent {
    pub accelerated: [f64; 2],
    pub unaccelerated: [f64; 2],
    pub timestamp: f64,
    pub phase: Phase,
    pub momentum_phase: Phase,
    pub scroll_count: i64,
}

impl ScrollEvent {
    pub const fn new(delta: [f64; 2], timestamp: f64, phase: Phase) -> Self {
        Self {
            accelerated: delta,
            unaccelerated: delta,
            timestamp,
            phase,
            momentum_phase: Phase::NONE,
            scroll_count: 0,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Consumed {
    pub delta: [f64; 2],
    pub velocity: [f64; 2],
}

#[derive(Clone, Copy, Debug)]
pub struct VelocityFilter {
    last_timestamp: f64,
    raw_velocity: f64,
}

impl Default for VelocityFilter {
    fn default() -> Self {
        Self { last_timestamp: f64::MAX, raw_velocity: f64::NAN }
    }
}

impl VelocityFilter {
    const WEIGHT: f64 = 0.8;
    const STALE: f64 = 0.2;
    const SHORTEST: f64 = 0.002;

    pub fn velocity(&self) -> f64 {
        if self.raw_velocity.is_nan() { 0.0 } else { self.raw_velocity }
    }

    pub fn reset(&mut self) {
        *self = Self::default();
    }

    pub fn is_out_of_date(&self, timestamp: f64) -> bool {
        timestamp - self.last_timestamp > Self::STALE
    }

    pub fn reset_if_out_of_date(&mut self, timestamp: f64) -> bool {
        let is_old = self.is_out_of_date(timestamp);
        if is_old {
            self.reset();
        }
        is_old
    }

    #[inline]
    pub fn add(&mut self, delta: f64, timestamp: f64) {
        let interval = timestamp - self.last_timestamp;
        if interval > Self::STALE {
            self.reset();
        }
        if interval.is_nan() || interval <= 0.0 || interval > Self::STALE {
            self.last_timestamp = timestamp;
            return;
        }
        if delta != 0.0 && delta.is_sign_negative() != self.raw_velocity.is_sign_negative() {
            self.reset();
        }
        if interval < Self::SHORTEST {
            return;
        }
        let current = delta / interval;
        self.raw_velocity = if self.raw_velocity.is_nan() {
            current
        } else {
            Self::WEIGHT.mul_add(current, self.raw_velocity * (1.0 - Self::WEIGHT))
        };
        self.last_timestamp = timestamp;
    }
}

#[derive(Clone, Copy, Debug)]
pub struct AxisFilter {
    pub mode: AxisMode,
    axes: [VelocityFilter; 2],
}

impl AxisFilter {
    pub fn new(mode: AxisMode) -> Self {
        Self { mode, axes: Default::default() }
    }

    pub fn velocity(&self) -> [f64; 2] {
        self.axes.map(|axis| axis.velocity())
    }

    pub fn reset(&mut self) {
        self.axes = Default::default();
    }

    pub fn reset_if_out_of_date(&mut self, timestamp: f64) -> bool {
        let [horizontal, vertical] = &mut self.axes;
        horizontal.reset_if_out_of_date(timestamp) | vertical.reset_if_out_of_date(timestamp)
    }

    #[inline]
    pub fn filter(&mut self, [x, y]: [f64; 2], timestamp: f64) -> [f64; 2] {
        let kept = match self.mode {
            AxisMode::Passthrough => [x, y],
            AxisMode::HorizontalOnly => [x, 0.0],
            AxisMode::VerticalOnly => [0.0, y],
            AxisMode::Automatic | AxisMode::PerEvent if y.abs() < x.abs() => [x, 0.0],
            AxisMode::Automatic | AxisMode::PerEvent => [0.0, y],
        };
        self.axes[0].add(kept[0], timestamp);
        self.axes[1].add(kept[1], timestamp);
        kept
    }
}

#[derive(Clone, Copy, Debug)]
pub struct GestureVelocity {
    axis_filter: AxisFilter,
    pending: [f64; 2],
    velocity: [f64; 2],
    delta_is_accelerated: bool,
    pub uses_unaccelerated_delta: bool,
    pub coalesces_deltas: bool,
}

impl GestureVelocity {
    const UNACCELERATED_COUNT: i64 = 2;
    const ACCELERATED_END_SPEED: f64 = 70.0;

    pub fn new(delta: [f64; 2], timestamp: f64, mode: AxisMode) -> Self {
        let mut axis_filter = AxisFilter::new(mode);
        let pending = axis_filter.filter(delta, timestamp);
        Self {
            axis_filter,
            pending,
            velocity: axis_filter.velocity(),
            delta_is_accelerated: false,
            uses_unaccelerated_delta: false,
            coalesces_deltas: true,
        }
    }

    pub fn pending(&self) -> [f64; 2] {
        self.pending
    }

    pub fn velocity(&self) -> [f64; 2] {
        self.velocity
    }

    pub fn delta_is_accelerated(&self) -> bool {
        self.delta_is_accelerated
    }

    #[inline]
    pub fn monitor(&mut self, event: &ScrollEvent) {
        let (phase, momentum) = (event.phase, event.momentum_phase);
        if phase == Phase::NONE && momentum == Phase::NONE {
            return;
        }
        let mut delta = if self.uses_unaccelerated_delta { event.unaccelerated } else { event.accelerated };
        if !self.uses_unaccelerated_delta && momentum == Phase::NONE {
            self.delta_is_accelerated = event.scroll_count > Self::UNACCELERATED_COUNT;
        }
        if phase == Phase::MAY_BEGIN {
            self.forget_velocity();
        } else if phase == Phase::ENDED || momentum == Phase::ENDED {
            if self.axis_filter.reset_if_out_of_date(event.timestamp) {
                self.velocity = [0.0; 2];
            }
        } else {
            if phase == Phase::BEGAN {
                self.forget_velocity();
            }
            delta = self.axis_filter.filter(delta, event.timestamp);
            self.velocity = self.axis_filter.velocity();
        }
        if self.coalesces_deltas {
            self.pending[0] += delta[0];
            self.pending[1] += delta[1];
        } else {
            self.pending = delta;
        }
    }

    fn forget_velocity(&mut self) {
        self.axis_filter.reset();
        self.velocity = [0.0; 2];
    }

    pub fn momentum_end_freezes_glide(&self, is_stretched: bool) -> bool {
        let slowest = if self.delta_is_accelerated { Self::ACCELERATED_END_SPEED } else { 0.0 };
        !is_stretched && self.velocity.iter().any(|speed| speed.abs() >= slowest)
    }

    pub fn discard_pending(&mut self) {
        self.pending = [0.0; 2];
    }

    #[inline]
    pub fn consume(&mut self) -> Consumed {
        let consumed = Consumed { delta: self.pending, velocity: self.velocity };
        self.discard_pending();
        consumed
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TrackpadTick {
    pub consumed: Consumed,
    pub filtered_delta: f64,
    pub filtered_velocity: f64,
    pub origin: f64,
    pub release_velocity: f64,
    pub is_stretched: bool,
    pub applied: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct TrackpadGesture {
    monitor: GestureVelocity,
    band: RubberBand,
    pub geometry: BandGeometry,
    origin: f64,
    release_velocity: f64,
    is_stretched: bool,
}

impl TrackpadGesture {
    pub fn new(monitor: GestureVelocity, band: RubberBand) -> Self {
        Self {
            monitor,
            band,
            geometry: band.geometry,
            origin: band.position(),
            release_velocity: 0.0,
            is_stretched: false,
        }
    }

    pub fn monitor(&self) -> &GestureVelocity {
        &self.monitor
    }

    pub fn origin(&self) -> f64 {
        self.origin
    }

    pub fn release_velocity(&self) -> f64 {
        self.release_velocity
    }

    pub fn is_stretched(&self) -> bool {
        self.is_stretched
    }

    #[inline]
    pub fn receive(&mut self, event: &ScrollEvent) {
        self.monitor.monitor(event);
    }

    pub fn observe_momentum(&mut self, event: &ScrollEvent) {
        self.monitor.monitor(event);
        self.monitor.discard_pending();
    }

    pub fn momentum_end_freezes_glide(&self, shown_origin: f64) -> bool {
        let stretch = self.geometry.stretch(shown_origin);
        self.monitor.momentum_end_freezes_glide(stretch.abs() >= self.band.points_per_pixel)
    }

    pub fn move_origin(&mut self, origin: f64) {
        self.origin = origin;
    }

    #[inline]
    pub fn synchronize(&mut self) -> TrackpadTick {
        let consumed = self.monitor.consume();
        let applied = self.band.synchronize(self.origin, self.geometry, consumed.delta, consumed.velocity[1]);
        if applied {
            self.is_stretched = self.band.is_stretched();
            self.origin = self.band.position();
            self.release_velocity = self.band.filtered_velocity();
        } else if consumed.velocity[1] == 0.0 {
            self.release_velocity = consumed.velocity[1];
        }
        self.monitor.uses_unaccelerated_delta = self.is_stretched;
        TrackpadTick {
            consumed,
            filtered_delta: self.band.filtered_delta(),
            filtered_velocity: self.band.filtered_velocity(),
            origin: self.origin,
            release_velocity: self.release_velocity,
            is_stretched: self.is_stretched,
            applied,
        }
    }

    pub fn lift(&mut self) -> (f64, f64) {
        self.synchronize();
        (self.origin, self.release_velocity)
    }
}
