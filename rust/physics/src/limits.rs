#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Limits {
    pub max_bodies: usize,
    pub max_joints: usize,
    pub max_triangles: usize,
    pub max_hull_points: usize,
    pub max_extent: f32,
    pub max_restitution: f32,
    pub max_events_per_step: usize,
    pub step_budget_ms: f64,
    pub watchdog_steps: usize,
}

impl Limits {
    pub const UNTRUSTED: Self = Self {
        max_bodies: 200,
        max_joints: 100,
        max_triangles: 2000,
        max_hull_points: 32,
        max_extent: 100.0,
        max_restitution: 1.0,
        max_events_per_step: 16,
        step_budget_ms: 2.0,
        watchdog_steps: 60,
    };

    pub const USER: Self = Self {
        max_bodies: 1000,
        max_joints: 1000,
        max_triangles: 20000,
        max_hull_points: 64,
        max_extent: 1000.0,
        max_restitution: 1.5,
        max_events_per_step: 64,
        step_budget_ms: 4.0,
        watchdog_steps: 60,
    };

    pub const APP: Self = Self {
        max_bodies: 16000,
        max_joints: 8000,
        max_triangles: 200_000,
        max_hull_points: 64,
        max_extent: 10000.0,
        max_restitution: 1.5,
        max_events_per_step: 256,
        step_budget_ms: 8.0,
        watchdog_steps: 60,
    };

    pub fn validated(self) -> Self {
        let cap = Self::APP;
        Self {
            max_bodies: self.max_bodies.min(cap.max_bodies),
            max_joints: self.max_joints.min(cap.max_joints),
            max_triangles: self.max_triangles.min(cap.max_triangles),
            max_hull_points: self.max_hull_points.min(cap.max_hull_points),
            max_extent: if self.max_extent > 0.0 && self.max_extent <= cap.max_extent {
                self.max_extent
            } else {
                cap.max_extent
            },
            max_restitution: if self.max_restitution >= 0.0
                && self.max_restitution <= cap.max_restitution
            {
                self.max_restitution
            } else {
                1.0
            },
            max_events_per_step: self.max_events_per_step.min(cap.max_events_per_step),
            step_budget_ms: if self.step_budget_ms.is_finite() && self.step_budget_ms > 0.0 {
                self.step_budget_ms.min(1000.0)
            } else {
                cap.step_budget_ms
            },
            watchdog_steps: self.watchdog_steps.clamp(1, 1 << 20),
        }
    }
}

impl Default for Limits {
    fn default() -> Self {
        Self::APP
    }
}

#[derive(Clone, Debug)]
pub struct Watchdog {
    pub enabled: bool,
    pub over_budget: usize,
    pub paused: bool,
}

impl Default for Watchdog {
    fn default() -> Self {
        Self {
            enabled: true,
            over_budget: 0,
            paused: false,
        }
    }
}

impl Watchdog {
    pub fn record(&mut self, measured_ms: f64, budget: f64, steps: usize) {
        if measured_ms > budget {
            self.over_budget += 1;
        } else {
            self.over_budget = 0;
        }
        if self.over_budget >= steps {
            self.paused = true;
        }
    }

    pub fn resume(&mut self) {
        self.paused = false;
        self.over_budget = 0;
    }
}
