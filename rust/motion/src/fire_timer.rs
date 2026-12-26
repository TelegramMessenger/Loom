use crate::geometry::{Point, Size};
use crate::number::{max, min};
use std::f64::consts::{FRAC_PI_2, PI};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct FireTimerGeometry {
    pub side: f64,
    pub origin: Point,
    pub radius: f64,
}

impl FireTimerGeometry {
    pub fn new(size: Size, line_width: f64) -> Self {
        let diameter = size.width - 8.0;
        let side = diameter + 7.0;
        Self {
            side,
            origin: Point { x: size.width - side, y: ((size.height - side) / 2.0).round() },
            radius: max(0.0, (diameter - line_width / 2.0) / 2.0),
        }
    }

    pub fn center(&self) -> Point {
        Point { x: self.side / 2.0, y: self.side / 2.0 }
    }

    pub fn head(&self, angle: f64) -> Point {
        let center = self.center();
        Point { x: center.x + angle.cos() * self.radius, y: center.y + angle.sin() * self.radius }
    }
}

pub fn fire_share(remaining: f64, timeout: f64) -> f64 {
    max(0.0, min(0.99, remaining / timeout))
}

pub fn fire_angle(share: f64) -> f64 {
    -FRAC_PI_2 + 2.0 * PI * (1.0 - share)
}

pub fn fire_longitude(angle: f64) -> f64 {
    angle - FRAC_PI_2 + PI / 6.0
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Countdown {
    pause_start: Option<f64>,
    paused_total: f64,
}

impl Countdown {
    pub fn retime(&mut self, paused: bool, now: f64) {
        self.paused_total = 0.0;
        self.pause_start = paused.then_some(now);
    }

    pub fn set_paused(&mut self, paused: bool, now: f64) {
        if paused {
            self.pause_start = Some(now);
        } else if let Some(start) = self.pause_start.take() {
            self.paused_total += now - start;
        }
    }

    pub fn remaining(&self, deadline: f64, timeout: f64, now: f64) -> f64 {
        if !deadline.is_finite() {
            return timeout;
        }
        let held = self.paused_total + self.pause_start.map_or(0.0, |start| now - start);
        min(timeout, max(0.0, deadline - now + held))
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PaceInput {
    pub remaining: f64,
    pub timeout: f64,
    pub radius: f64,
    pub scale: f64,
    pub wall: f64,
    pub color_count: usize,
    pub per_second_step: f64,
}

pub fn fire_delay(input: &PaceInput) -> Option<f64> {
    let PaceInput { remaining, timeout, wall, .. } = *input;
    if remaining.is_nan() || remaining <= 0.0 {
        return None;
    }
    let pixels_per_second = 2.0 * PI * input.radius * input.scale / timeout;
    let hold = remaining - 0.99 * timeout;
    let mut delay = if hold > 0.0 {
        hold
    } else if pixels_per_second > 0.0 {
        0.5 / pixels_per_second
    } else {
        remaining
    };
    let steps = input.per_second_step * 255.0;
    if input.color_count > 1 && steps > 0.0 {
        let per_step = timeout / steps;
        delay = min(delay, if per_step <= 1.0 { wall.floor() + 1.001 - wall } else { per_step });
    }
    Some(max(1.0 / 120.0, min(delay, remaining)))
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct FireTimerEvents {
    pub half: bool,
    pub timeout: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct FireTimerWake {
    pub now: f64,
    pub deadline: f64,
    pub timeout: f64,
    pub remaining: f64,
    pub has_events: bool,
    pub sent: FireTimerEvents,
    pub paused: bool,
}

impl FireTimerWake {
    pub fn due(&self) -> Option<f64> {
        if !self.has_events {
            return None;
        }
        let mut due = f64::INFINITY;
        if !self.sent.half {
            due = min(due, self.deadline - self.timeout / 2.0);
        }
        if !self.sent.timeout && !self.paused {
            due = min(due, self.now + self.remaining);
        }
        due.is_finite().then_some(due)
    }

    pub fn events(&self) -> FireTimerEvents {
        FireTimerEvents {
            half: self.has_events && !self.sent.half && self.now >= self.deadline - self.timeout / 2.0 - 0.001,
            timeout: self.has_events && !self.sent.timeout && !self.paused && self.remaining <= 0.001,
        }
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct FireTimer {
    deadline: f64,
    timeout: f64,
    paused: bool,
    countdown: Countdown,
    sent: FireTimerEvents,
    has_started: bool,
}

impl FireTimer {
    pub fn set(&mut self, deadline: f64, timeout: f64, paused: bool, restart: bool, now: f64) -> bool {
        let is_new = restart || !self.has_started || deadline != self.deadline || timeout != self.timeout;
        if is_new {
            self.countdown.retime(paused, now);
            self.sent = FireTimerEvents::default();
        } else if paused != self.paused {
            self.countdown.set_paused(paused, now);
        } else {
            return false;
        }
        (self.has_started, self.deadline, self.timeout, self.paused) = (true, deadline, timeout, paused);
        true
    }

    pub fn is_timed(&self) -> bool {
        self.timeout > 0.0 && self.deadline > 0.0 && self.timeout.is_finite()
    }

    pub fn is_counting(&self) -> bool {
        self.is_timed() && self.deadline.is_finite()
    }

    pub fn remaining(&self, now: f64) -> f64 {
        if self.is_timed() { self.countdown.remaining(self.deadline, self.timeout, now) } else { 0.0 }
    }

    fn wake(&self, now: f64, has_events: bool) -> Option<FireTimerWake> {
        self.is_counting().then(|| FireTimerWake {
            now,
            deadline: self.deadline,
            timeout: self.timeout,
            remaining: self.remaining(now),
            has_events,
            sent: self.sent,
            paused: self.paused,
        })
    }

    pub fn due(&self, now: f64, has_events: bool) -> Option<f64> {
        self.wake(now, has_events)?.due()
    }

    pub fn events(&mut self, now: f64, has_events: bool) -> FireTimerEvents {
        let events = self.wake(now, has_events).map_or(FireTimerEvents::default(), |wake| wake.events());
        self.sent.half |= events.half;
        self.sent.timeout |= events.timeout;
        events
    }
}

#[derive(Clone, Debug)]
pub struct FireTimerBlend {
    components: Vec<Option<[f64; 4]>>,
    per_second_step: f64,
    redraw_step: f64,
}

impl FireTimerBlend {
    pub fn new(components: Vec<Option<[f64; 4]>>) -> Self {
        let (mut delta, mut opacity_delta) = (0.0, 0.0);
        for pair in components.windows(2) {
            let (Some(from), Some(to)) = (pair[0], pair[1]) else { continue };
            opacity_delta = max(opacity_delta, (from[3] - to[3]).abs());
            delta = (0..3).fold(delta, |most, index| max(most, (from[index] - to[index]).abs()));
        }
        let intervals = components.len().saturating_sub(1).max(1) as f64;
        Self { components, per_second_step: delta * intervals, redraw_step: max(delta, opacity_delta) * intervals }
    }

    pub fn count(&self) -> usize {
        self.components.len()
    }

    pub fn per_second_step(&self) -> f64 {
        self.per_second_step
    }

    pub fn redraw_step(&self) -> f64 {
        self.redraw_step
    }

    pub fn progress(deadline: f64, timeout: f64, wall: f64) -> Option<f64> {
        let is_counting = deadline.is_finite() && deadline > 0.0 && timeout > 0.0;
        is_counting.then(|| 1.0 - (deadline.floor() - wall.floor()) / timeout)
    }

    pub fn at(&self, progress: f64) -> (usize, Option<[f64; 4]>) {
        let count = self.components.len();
        if count < 2 {
            return (0, self.components.first().copied().flatten());
        }
        let place = max(0.0, min(1.0, progress)) * (count - 1) as f64;
        let index = (place as usize).min(count - 2);
        let (Some(from), Some(to)) = (self.components[index], self.components[index + 1]) else {
            return (index, None);
        };
        let t = place - index as f64;
        (index, Some([0, 1, 2, 3].map(|part| (1.0 - t) * from[part] + t * to[part])))
    }
}

const RATE: f64 = 60.0;
const LIFETIME: f64 = 0.895;
const LIFETIME_RANGE: f64 = 0.495;
const SPEED: f64 = 6.6;
const SPEED_RANGE: f64 = 0.6;
const SPREAD: f64 = 140.0 * PI / 180.0;
const FADE: f64 = 1.12;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spark {
    pub position: Point,
    pub opacity: f64,
}

pub fn spark_diameter(line_width: f64) -> f64 {
    line_width / 2.0 + 0.15
}

pub fn sparks(geometry: &FireTimerGeometry, timeout: f64, remaining: f64, sparks: &mut Vec<Spark>) {
    sparks.clear();
    if !(timeout > 0.0 && remaining > 0.0 && remaining <= 0.99 * timeout) {
        return;
    }
    let elapsed = timeout - remaining;
    let oldest = max(0.01 * timeout, elapsed - LIFETIME - LIFETIME_RANGE);
    let (Some(first), Some(last)) = (whole((oldest * RATE).ceil()), whole((elapsed * RATE).floor())) else {
        return;
    };
    for index in first..=last {
        let birth = index as f64 / RATE;
        let age = elapsed - birth;
        let opacity = 1.0 - FADE * age;
        let mut seed = Seed(index);
        let is_alive = age <= LIFETIME + LIFETIME_RANGE * seed.signed() && opacity > 0.0;
        if !is_alive {
            continue;
        }
        let angle = fire_angle(fire_share(timeout - birth, timeout));
        let head = geometry.head(angle);
        let direction = fire_longitude(angle) + SPREAD / 2.0 * seed.signed();
        let distance = (SPEED + SPEED_RANGE * seed.signed()) * age;
        let position = Point { x: head.x + direction.cos() * distance, y: head.y + direction.sin() * distance };
        sparks.push(Spark { position, opacity });
    }
}

fn whole(value: f64) -> Option<u64> {
    (value < 9_223_372_036_854_775_808.0).then_some(value as u64)
}

struct Seed(u64);

impl Seed {
    fn signed(&mut self) -> f64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        ((z ^ (z >> 31)) >> 11) as f64 / (1_u64 << 52) as f64 - 1.0
    }
}
