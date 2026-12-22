use std::time::{Duration, Instant};

pub const DEFAULT_TOUCH_SLOP: f32 = 6.0;
const VELOCITY_WINDOW_S: f64 = 0.10;
const VELOCITY_STALE_GAP_S: f64 = 0.05;
const MAX_VELOCITY: f32 = 8000.0;
const MAX_SAMPLES: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum TouchAction {
    Down,
    Move,
    Up,
    Cancel,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TouchSample {
    pub action: TouchAction,
    pub pointer_id: i32,
    pub pointer_count: usize,
    pub x: f32,
    pub y: f32,
    pub time_s: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum TouchOutcome {
    Ignored,
    Down { x: f32, y: f32 },
    Scroll { origin_x: f32, origin_y: f32, dx: f32, dy: f32, velocity_y: f32 },
    Tap { x: f32, y: f32 },
    Release { origin_x: f32, origin_y: f32, final_dx: f32, final_dy: f32, velocity_y: f32, dragged: bool },
    Cancelled,
}

#[derive(Clone, Copy, Debug, Default)]
struct HistoryEntry {
    time_s: f64,
    y: f32,
}

#[derive(Clone, Debug)]
struct ActiveTouch {
    pointer_id: i32,
    start_x: f32,
    start_y: f32,
    last_x: f32,
    last_y: f32,
    horizontal: Option<bool>,
    tap: bool,
    hold_at: Option<Instant>,
    held: bool,
    samples: [HistoryEntry; MAX_SAMPLES],
    head: usize,
    len: usize,
}

impl ActiveTouch {
    fn new(pointer_id: i32, x: f32, y: f32, time_s: f64) -> Self {
        let mut samples = [HistoryEntry::default(); MAX_SAMPLES];
        samples[0] = HistoryEntry { time_s, y };
        Self {
            pointer_id,
            start_x: x,
            start_y: y,
            last_x: x,
            last_y: y,
            horizontal: None,
            tap: true,
            hold_at: None,
            held: false,
            samples,
            head: 1 % MAX_SAMPLES,
            len: 1,
        }
    }

    fn push(&mut self, y: f32, time_s: f64) {
        if !y.is_finite() || !time_s.is_finite() {
            return;
        }
        if self.len > 0 {
            let prev_idx = (self.head + MAX_SAMPLES - 1) % MAX_SAMPLES;
            if time_s < self.samples[prev_idx].time_s {
                return;
            }
            if time_s == self.samples[prev_idx].time_s {
                self.samples[prev_idx].y = y;
                return;
            }
        }
        self.samples[self.head] = HistoryEntry { time_s, y };
        self.head = (self.head + 1) % MAX_SAMPLES;
        if self.len < MAX_SAMPLES {
            self.len += 1;
        }
    }

    fn drag_to(&mut self, x: f32, y: f32, slop: f32) -> Option<(f32, f32)> {
        let (total_x, total_y) = (x - self.start_x, y - self.start_y);
        if self.horizontal.is_none() && total_x.hypot(total_y) > slop {
            self.horizontal = Some(total_x.abs() > total_y.abs());
        }
        let delta = if self.horizontal? { (x - self.last_x, 0.0) } else { (0.0, y - self.last_y) };
        self.last_x = x;
        self.last_y = y;
        Some(delta)
    }

    fn fling_velocity_y(&self, now_s: f64) -> f32 {
        if self.horizontal == Some(true) { 0.0 } else { self.velocity_y(now_s) }
    }

    fn velocity_y(&self, now_s: f64) -> f32 {
        if self.len < 2 || !now_s.is_finite() {
            return 0.0;
        }
        let newest_idx = (self.head + MAX_SAMPLES - 1) % MAX_SAMPLES;
        let newest = self.samples[newest_idx];
        if now_s - newest.time_s > VELOCITY_STALE_GAP_S {
            return 0.0;
        }

        let start = (self.head + MAX_SAMPLES - self.len) % MAX_SAMPLES;
        let mut count = 0usize;
        let mut sum_t = 0.0f64;
        let mut sum_y = 0.0f64;
        let mut sum_tt = 0.0f64;
        let mut sum_ty = 0.0f64;
        let t0 = newest.time_s;

        for i in 0..self.len {
            let entry = self.samples[(start + i) % MAX_SAMPLES];
            let age = t0 - entry.time_s;
            if age < 0.0 || age > VELOCITY_WINDOW_S {
                continue;
            }
            let dt = entry.time_s - t0;
            let y = entry.y as f64;
            count += 1;
            sum_t += dt;
            sum_y += y;
            sum_tt += dt * dt;
            sum_ty += dt * y;
        }

        if count < 2 {
            return 0.0;
        }
        let n = count as f64;
        let denom = n * sum_tt - sum_t * sum_t;
        if denom.abs() < 1e-9 {
            return 0.0;
        }
        let slope = (n * sum_ty - sum_t * sum_y) / denom;
        if !slope.is_finite() {
            return 0.0;
        }
        (slope as f32).clamp(-MAX_VELOCITY, MAX_VELOCITY)
    }
}

#[derive(Clone, Debug)]
pub struct TouchTracker {
    slop: f32,
    active: Option<ActiveTouch>,
}

impl Default for TouchTracker {
    fn default() -> Self {
        Self::new(DEFAULT_TOUCH_SLOP)
    }
}

impl TouchTracker {
    pub fn new(slop: f32) -> Self {
        let slop = if slop.is_finite() && slop > 0.0 { slop } else { DEFAULT_TOUCH_SLOP };
        Self { slop, active: None }
    }

    #[cfg(test)]
    pub fn is_active(&self) -> bool {
        self.active.is_some()
    }

    pub fn reset(&mut self) -> bool {
        self.active.take().is_some()
    }

    pub fn suppress_tap(&mut self) {
        if let Some(touch) = self.active.as_mut() {
            touch.tap = false;
        }
    }

    pub fn arm_hold(&mut self, delay_s: f64, now: Instant) {
        if let Some(touch) = self.active.as_mut() {
            touch.hold_at = Duration::try_from_secs_f64(delay_s).ok().and_then(|delay| now.checked_add(delay));
        }
    }

    pub fn hold_deadline(&self) -> Option<Instant> {
        self.active.as_ref()?.hold_at
    }

    pub fn hold(&mut self, now: Instant) -> Option<(f32, f32)> {
        let touch = self.active.as_mut()?;
        touch.hold_at.filter(|at| *at <= now)?;
        touch.hold_at = None;
        touch.held = true;
        Some((touch.start_x, touch.start_y))
    }

    pub fn process(&mut self, sample: TouchSample) -> TouchOutcome {
        if !sample.x.is_finite() || !sample.y.is_finite() || !sample.time_s.is_finite() {
            return TouchOutcome::Ignored;
        }
        if sample.pointer_count != 1 {
            return if self.active.take().is_some() {
                TouchOutcome::Cancelled
            } else {
                TouchOutcome::Ignored
            };
        }

        match sample.action {
            TouchAction::Down => {
                self.active = Some(ActiveTouch::new(sample.pointer_id, sample.x, sample.y, sample.time_s));
                TouchOutcome::Down { x: sample.x, y: sample.y }
            }
            TouchAction::Move => {
                let Some(touch) = self.active.as_mut() else {
                    return TouchOutcome::Ignored;
                };
                if touch.pointer_id != sample.pointer_id || touch.held {
                    return TouchOutcome::Ignored;
                }
                touch.push(sample.y, sample.time_s);
                let delta = touch.drag_to(sample.x, sample.y, self.slop);
                if touch.horizontal.is_some() {
                    touch.hold_at = None;
                }
                match delta {
                    Some((dx, dy)) if dx != 0.0 || dy != 0.0 => TouchOutcome::Scroll {
                        origin_x: touch.start_x,
                        origin_y: touch.start_y,
                        dx,
                        dy,
                        velocity_y: touch.fling_velocity_y(sample.time_s),
                    },
                    _ => TouchOutcome::Ignored,
                }
            }
            TouchAction::Up => {
                let Some(mut touch) = self.active.take() else {
                    return TouchOutcome::Ignored;
                };
                if touch.pointer_id != sample.pointer_id {
                    self.active = Some(touch);
                    return TouchOutcome::Ignored;
                }
                if touch.held {
                    return TouchOutcome::Cancelled;
                }
                touch.push(sample.y, sample.time_s);
                if let Some((final_dx, final_dy)) = touch.drag_to(sample.x, sample.y, self.slop) {
                    TouchOutcome::Release {
                        origin_x: touch.start_x,
                        origin_y: touch.start_y,
                        final_dx,
                        final_dy,
                        velocity_y: touch.fling_velocity_y(sample.time_s),
                        dragged: true,
                    }
                } else if touch.tap {
                    TouchOutcome::Tap { x: sample.x, y: sample.y }
                } else {
                    TouchOutcome::Cancelled
                }
            }
            TouchAction::Cancel => {
                if self.active.take().is_some() {
                    TouchOutcome::Cancelled
                } else {
                    TouchOutcome::Ignored
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn replay(hz: u32, duration_s: f64, speed_px_per_s: f32) -> (f32, f32, bool) {
        let mut tracker = TouchTracker::default();
        let steps = (duration_s * hz as f64).round() as usize;
        let mut scrolled = 0.0f32;
        let mut release_v = 0.0f32;
        let mut saw_tap = false;

        tracker.process(TouchSample {
            action: TouchAction::Down,
            pointer_id: 1,
            pointer_count: 1,
            x: 100.0,
            y: 500.0,
            time_s: 0.0,
        });

        for i in 1..=steps {
            let t = i as f64 / hz as f64;
            let y = 500.0 - speed_px_per_s * (t as f32);
            let action = if i == steps { TouchAction::Up } else { TouchAction::Move };
            match tracker.process(TouchSample {
                action,
                pointer_id: 1,
                pointer_count: 1,
                x: 100.0,
                y,
                time_s: t,
            }) {
                TouchOutcome::Scroll { dy, .. } => scrolled += dy,
                TouchOutcome::Release { final_dy, velocity_y, .. } => {
                    scrolled += final_dy;
                    release_v = velocity_y;
                }
                TouchOutcome::Tap { .. } => saw_tap = true,
                _ => {}
            }
        }
        (scrolled, release_v, saw_tap)
    }

    #[test]
    fn tap_within_slop_emits_tap_only() {
        let mut tracker = TouchTracker::default();
        assert_eq!(
            tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 7, pointer_count: 1, x: 20.0, y: 30.0, time_s: 0.0 }),
            TouchOutcome::Down { x: 20.0, y: 30.0 }
        );
        assert_eq!(
            tracker.process(TouchSample { action: TouchAction::Move, pointer_id: 7, pointer_count: 1, x: 22.0, y: 33.0, time_s: 0.016 }),
            TouchOutcome::Ignored
        );
        assert_eq!(
            tracker.process(TouchSample { action: TouchAction::Up, pointer_id: 7, pointer_count: 1, x: 22.0, y: 33.0, time_s: 0.032 }),
            TouchOutcome::Tap { x: 22.0, y: 33.0 }
        );
        assert!(!tracker.is_active());
    }

    #[test]
    fn suppressed_tap_applies_to_that_touch_only() {
        let mut tracker = TouchTracker::default();
        let down = TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: 20.0, y: 30.0, time_s: 0.0 };
        let up = TouchSample { action: TouchAction::Up, time_s: 0.032, ..down };
        tracker.process(down);
        tracker.suppress_tap();
        assert_eq!(tracker.process(up), TouchOutcome::Cancelled);
        tracker.process(down);
        assert_eq!(tracker.process(up), TouchOutcome::Tap { x: 20.0, y: 30.0 });
    }

    #[test]
    fn held_touch_reports_one_hold_and_no_tap_while_drag_disarms_it() {
        let mut tracker = TouchTracker::default();
        let now = Instant::now();
        let sample = |action, y| TouchSample { action, pointer_id: 1, pointer_count: 1, x: 20.0, y, time_s: 0.0 };
        tracker.process(sample(TouchAction::Down, 30.0));
        tracker.arm_hold(0.5, now);
        assert_eq!(tracker.hold(now + Duration::from_millis(400)), None);
        assert_eq!(tracker.hold(now + Duration::from_millis(500)), Some((20.0, 30.0)));
        assert_eq!(tracker.hold(now + Duration::from_secs(1)), None);
        assert_eq!(tracker.process(sample(TouchAction::Move, 90.0)), TouchOutcome::Ignored);
        assert_eq!(tracker.process(sample(TouchAction::Up, 90.0)), TouchOutcome::Cancelled);

        tracker.process(sample(TouchAction::Down, 30.0));
        tracker.arm_hold(0.5, now);
        tracker.process(sample(TouchAction::Move, 90.0));
        assert_eq!(tracker.hold(now + Duration::from_secs(1)), None);
    }

    #[test]
    fn drag_returning_to_origin_never_emits_tap() {
        let mut tracker = TouchTracker::default();
        tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: 10.0, y: 100.0, time_s: 0.0 });
        assert!(matches!(
            tracker.process(TouchSample { action: TouchAction::Move, pointer_id: 1, pointer_count: 1, x: 10.0, y: 140.0, time_s: 0.016 }),
            TouchOutcome::Scroll { dy, .. } if (dy - 40.0).abs() < 1e-4
        ));
        let end = tracker.process(TouchSample { action: TouchAction::Up, pointer_id: 1, pointer_count: 1, x: 10.0, y: 100.0, time_s: 0.050 });
        assert!(matches!(end, TouchOutcome::Release { origin_x, origin_y, dragged: true, .. } if origin_x == 10.0 && origin_y == 100.0));
    }

    #[test]
    fn release_preserves_gesture_origin_when_lifted_elsewhere() {
        let mut tracker = TouchTracker::default();
        tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 3, pointer_count: 1, x: 40.0, y: 200.0, time_s: 0.0 });
        let _ = tracker.process(TouchSample { action: TouchAction::Move, pointer_id: 3, pointer_count: 1, x: 60.0, y: 160.0, time_s: 0.016 });
        let out = tracker.process(TouchSample { action: TouchAction::Up, pointer_id: 3, pointer_count: 1, x: 180.0, y: 120.0, time_s: 0.032 });
        assert!(matches!(
            out,
            TouchOutcome::Release { origin_x, origin_y, final_dy, dragged: true, .. }
                if origin_x == 40.0 && origin_y == 200.0 && (final_dy - (-40.0)).abs() < 1e-4
        ));
    }

    #[test]
    fn horizontal_drag_scrolls_only_x_and_does_not_fling() {
        let mut tracker = TouchTracker::default();
        tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: 200.0, y: 100.0, time_s: 0.0 });
        assert!(matches!(
            tracker.process(TouchSample { action: TouchAction::Move, pointer_id: 1, pointer_count: 1, x: 150.0, y: 110.0, time_s: 0.016 }),
            TouchOutcome::Scroll { dx, dy, .. } if dx == -50.0 && dy == 0.0
        ));
        assert!(matches!(
            tracker.process(TouchSample { action: TouchAction::Up, pointer_id: 1, pointer_count: 1, x: 130.0, y: 180.0, time_s: 0.032 }),
            TouchOutcome::Release { final_dx, final_dy, velocity_y, .. } if final_dx == -20.0 && final_dy == 0.0 && velocity_y == 0.0
        ));
    }

    #[test]
    fn second_pointer_cancels_without_tap() {
        let mut tracker = TouchTracker::default();
        tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: 50.0, y: 50.0, time_s: 0.0 });
        assert_eq!(
            tracker.process(TouchSample { action: TouchAction::Move, pointer_id: 1, pointer_count: 2, x: 50.0, y: 60.0, time_s: 0.016 }),
            TouchOutcome::Cancelled
        );
        assert_eq!(
            tracker.process(TouchSample { action: TouchAction::Up, pointer_id: 1, pointer_count: 1, x: 50.0, y: 60.0, time_s: 0.032 }),
            TouchOutcome::Ignored
        );
    }

    #[test]
    fn wrong_pointer_id_cannot_hijack_active_touch() {
        let mut tracker = TouchTracker::default();
        tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: 50.0, y: 50.0, time_s: 0.0 });
        assert_eq!(
            tracker.process(TouchSample { action: TouchAction::Move, pointer_id: 2, pointer_count: 1, x: 50.0, y: 100.0, time_s: 0.016 }),
            TouchOutcome::Ignored
        );
        assert_eq!(
            tracker.process(TouchSample { action: TouchAction::Up, pointer_id: 2, pointer_count: 1, x: 50.0, y: 100.0, time_s: 0.032 }),
            TouchOutcome::Ignored
        );
        assert!(tracker.is_active());
    }

    #[test]
    fn cancel_and_reset_clear_state_without_tap() {
        let mut tracker = TouchTracker::default();
        tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: 50.0, y: 50.0, time_s: 0.0 });
        assert_eq!(
            tracker.process(TouchSample { action: TouchAction::Cancel, pointer_id: 1, pointer_count: 1, x: 50.0, y: 50.0, time_s: 0.016 }),
            TouchOutcome::Cancelled
        );
        assert!(!tracker.is_active());
        tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: 50.0, y: 50.0, time_s: 0.1 });
        assert!(tracker.reset());
        assert!(!tracker.reset());
    }

    #[test]
    fn stale_hold_before_release_zeroes_velocity() {
        let mut tracker = TouchTracker::default();
        tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: 0.0, y: 200.0, time_s: 0.0 });
        tracker.process(TouchSample { action: TouchAction::Move, pointer_id: 1, pointer_count: 1, x: 0.0, y: 100.0, time_s: 0.02 });
        let out = tracker.process(TouchSample { action: TouchAction::Up, pointer_id: 1, pointer_count: 1, x: 0.0, y: 100.0, time_s: 0.25 });
        assert_eq!(
            out,
            TouchOutcome::Release {
                origin_x: 0.0,
                origin_y: 200.0,
                final_dx: 0.0,
                final_dy: 0.0,
                velocity_y: 0.0,
                dragged: true,
            }
        );
    }

    #[test]
    fn replay_60hz_and_120hz_agree_on_velocity_and_distance() {
        let (dist60, vel60, tap60) = replay(60, 0.25, 1200.0);
        let (dist120, vel120, tap120) = replay(120, 0.25, 1200.0);
        assert!(!tap60 && !tap120);
        assert!((dist60 - dist120).abs() <= 2.0, "dist60={dist60}, dist120={dist120}");
        assert!((vel60 - vel120).abs() <= 1.0, "vel60={vel60}, vel120={vel120}");
        assert!((vel60 - (-1200.0)).abs() <= 5.0, "vel60={vel60}");
    }

    #[test]
    fn velocity_is_clamped_and_rejects_non_finite_samples() {
        let mut tracker = TouchTracker::default();
        assert_eq!(
            tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: f32::NAN, y: 0.0, time_s: 0.0 }),
            TouchOutcome::Ignored
        );
        tracker.process(TouchSample { action: TouchAction::Down, pointer_id: 1, pointer_count: 1, x: 0.0, y: 0.0, time_s: 0.0 });
        let _ = tracker.process(TouchSample { action: TouchAction::Move, pointer_id: 1, pointer_count: 1, x: 0.0, y: 5000.0, time_s: 0.001 });
        let out = tracker.process(TouchSample { action: TouchAction::Up, pointer_id: 1, pointer_count: 1, x: 0.0, y: 5000.0, time_s: 0.002 });
        assert_eq!(
            out,
            TouchOutcome::Release {
                origin_x: 0.0,
                origin_y: 0.0,
                final_dx: 0.0,
                final_dy: 0.0,
                velocity_y: MAX_VELOCITY,
                dragged: true,
            }
        );
    }
}
