pub const DEFAULT_FRICTION: f64 = 4.2;
pub const MIN_VELOCITY: f32 = 20.0;
pub const MAX_FLING_SECONDS: f64 = 3.0;
const FRAME_INTERVAL_S: f64 = 1.0 / 60.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct FlingStep {
    pub delta_y: f32,
    pub next_wake_s: Option<f64>,
}

#[derive(Clone, Copy, Debug)]
struct ActiveFling {
    origin_x: f32,
    origin_y: f32,
    velocity_0: f64,
    start_s: f64,
    last_s: f64,
    generation: u64,
}

#[derive(Clone, Debug)]
pub struct FlingState {
    friction: f64,
    generation: u64,
    offset_y: f64,
    bounds: Option<(f64, f64)>,
    active: Option<ActiveFling>,
}

impl Default for FlingState {
    fn default() -> Self {
        Self::new(DEFAULT_FRICTION)
    }
}

impl FlingState {
    pub fn new(friction: f64) -> Self {
        let friction = if friction.is_finite() && friction > 0.0 {
            friction
        } else {
            DEFAULT_FRICTION
        };
        Self {
            friction,
            generation: 0,
            offset_y: 0.0,
            bounds: None,
            active: None,
        }
    }

    pub fn generation(&self) -> u64 {
        self.generation
    }

    #[cfg(test)]
    pub fn offset_y(&self) -> f32 {
        self.offset_y as f32
    }

    #[cfg(test)]
    pub fn is_active(&self) -> bool {
        self.active.is_some()
    }

    #[cfg(test)]
    pub fn set_bounds(&mut self, min_y: f32, max_y: f32) {
        if min_y.is_finite() && max_y.is_finite() && min_y <= max_y {
            let min = min_y as f64;
            let max = max_y as f64;
            self.bounds = Some((min, max));
            self.offset_y = self.offset_y.clamp(min, max);
        }
    }

    pub fn origin(&self) -> Option<(f32, f32)> {
        self.active.map(|f| (f.origin_x, f.origin_y))
    }

    pub fn record_scroll(&mut self, dy: f32) {
        if !dy.is_finite() {
            return;
        }
        let next = self.offset_y + dy as f64;
        self.offset_y = match self.bounds {
            Some((min, max)) => next.clamp(min, max),
            None => next,
        };
    }

    pub fn start(&mut self, origin_x: f32, origin_y: f32, velocity_y: f32, now_s: f64) -> bool {
        if !origin_x.is_finite()
            || !origin_y.is_finite()
            || !velocity_y.is_finite()
            || !now_s.is_finite()
            || velocity_y.abs() < MIN_VELOCITY
        {
            self.active = None;
            return false;
        }
        self.active = Some(ActiveFling {
            origin_x,
            origin_y,
            velocity_0: velocity_y as f64,
            start_s: now_s,
            last_s: now_s,
            generation: self.generation,
        });
        true
    }

    pub fn stop(&mut self) -> bool {
        self.active.take().is_some()
    }

    pub fn on_surface_changed(&mut self) -> bool {
        self.generation = self.generation.wrapping_add(1);
        self.active.take().is_some()
    }

    pub fn advance(&mut self, now_s: f64, wake_generation: u64) -> FlingStep {
        let Some(mut fling) = self.active else {
            return FlingStep { delta_y: 0.0, next_wake_s: None };
        };
        if wake_generation != self.generation || fling.generation != self.generation {
            self.active = None;
            return FlingStep { delta_y: 0.0, next_wake_s: None };
        }
        if !now_s.is_finite() || now_s < fling.last_s {
            self.active = None;
            return FlingStep { delta_y: 0.0, next_wake_s: None };
        }

        let elapsed = (now_s - fling.start_s).min(MAX_FLING_SECONDS);
        let prev_elapsed = (fling.last_s - fling.start_s).min(MAX_FLING_SECONDS);
        let decay_prev = (-self.friction * prev_elapsed).exp();
        let decay_now = (-self.friction * elapsed).exp();

        // Exact analytic integral of v0 * exp(-friction * t) over [prev_elapsed, elapsed].
        let raw_delta = fling.velocity_0 * (decay_prev - decay_now) / self.friction;
        let velocity_now = fling.velocity_0 * decay_now;
        fling.last_s = fling.start_s + elapsed;

        let target = self.offset_y + raw_delta;
        let (clamped, hit_bound) = match self.bounds {
            Some((min, max)) => {
                let c = target.clamp(min, max);
                (c, (c - target).abs() > 1e-6)
            }
            None => (target, false),
        };
        let delta_y = (clamped - self.offset_y) as f32;
        self.offset_y = clamped;

        let done = hit_bound || elapsed >= MAX_FLING_SECONDS || velocity_now.abs() < MIN_VELOCITY as f64;
        if done {
            self.active = None;
            FlingStep { delta_y, next_wake_s: None }
        } else {
            self.active = Some(fling);
            FlingStep { delta_y, next_wake_s: Some(FRAME_INTERVAL_S) }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn replay_fling(hz: u32, initial_velocity: f32) -> (f32, usize) {
        let mut fling = FlingState::default();
        assert!(fling.start(100.0, 200.0, initial_velocity, 0.0));
        let generation = fling.generation();
        let mut frames = 0usize;
        let mut t = 0.0;
        let dt = 1.0 / hz as f64;
        while fling.is_active() && frames < 1000 {
            t += dt;
            let _ = fling.advance(t, generation);
            frames += 1;
        }
        (fling.offset_y(), frames)
    }

    #[test]
    fn fling_60hz_and_120hz_agree_within_two_pixels() {
        let (end60, frames60) = replay_fling(60, -1800.0);
        let (end120, frames120) = replay_fling(120, -1800.0);
        assert!(frames60 > 1 && frames120 > frames60);
        assert!(
            (end60 - end120).abs() <= 2.0,
            "end60={end60}, end120={end120}, diff={}",
            (end60 - end120).abs()
        );
        assert!(end60 < 0.0);
    }

    #[test]
    fn interruption_stops_by_next_frame() {
        let mut fling = FlingState::default();
        assert!(fling.start(50.0, 100.0, -1200.0, 0.0));
        let generation = fling.generation();
        let first = fling.advance(1.0 / 60.0, generation);
        assert!(first.delta_y < 0.0 && first.next_wake_s.is_some());
        assert!(fling.stop());
        let after_stop = fling.advance(2.0 / 60.0, generation);
        assert_eq!(after_stop, FlingStep { delta_y: 0.0, next_wake_s: None });
        assert!(!fling.is_active());
    }

    #[test]
    fn bounds_clamp_and_stop_fling() {
        let mut fling = FlingState::default();
        fling.set_bounds(-100.0, 0.0);
        assert!(fling.start(0.0, 0.0, -2400.0, 0.0));
        let generation = fling.generation();
        let step = fling.advance(1.0, generation);
        assert!((fling.offset_y() - (-100.0)).abs() < 1e-4);
        assert_eq!(step.next_wake_s, None);
        assert!(!fling.is_active());
    }

    #[test]
    fn stale_generation_wake_is_discarded_and_preserves_offset() {
        let mut fling = FlingState::default();
        fling.record_scroll(-42.5);
        assert!(fling.start(10.0, 20.0, -1000.0, 0.0));
        let stale_gen = fling.generation();
        assert!(fling.on_surface_changed());
        assert_eq!(fling.offset_y(), -42.5);
        assert_ne!(fling.generation(), stale_gen);
        let step = fling.advance(0.016, stale_gen);
        assert_eq!(step, FlingStep { delta_y: 0.0, next_wake_s: None });
        assert_eq!(fling.offset_y(), -42.5);
    }

    #[test]
    fn rejects_subthreshold_and_non_finite_velocity() {
        let mut fling = FlingState::default();
        assert!(!fling.start(0.0, 0.0, 5.0, 0.0));
        assert!(!fling.start(0.0, 0.0, f32::NAN, 0.0));
        assert!(!fling.start(0.0, 0.0, f32::INFINITY, 0.0));
        assert!(!fling.start(0.0, 0.0, -500.0, f64::NAN));
        assert!(!fling.is_active());
    }
}
