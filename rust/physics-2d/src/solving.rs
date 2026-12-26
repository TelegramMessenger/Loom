use std::ops::Range;
use std::sync::{Mutex, PoisonError};

use crate::blocks::Blocks;
use crate::contact_coloring::{ContactColoring, OVERFLOW};
use crate::crew::{Shift, Work};
use crate::math::{V2, integrate_rotation, length_squared};
use crate::physics_buffer::PhysicsBuffer;
use crate::physics_world::body_flags::DYNAMIC;
use crate::shared_state::SharedState;
use crate::solver::{Kernels, Part, Restitution, Solve, Stage};
use crate::types::{BodySim, BodyState, Contact};

const PART: usize = 32;
const BODIES: usize = 256;
const FEWEST_BUNDLES: usize = 64;
pub(crate) const MANY_CONTACTS: usize = 2048;

const PREPARE: u32 = 0;
const VELOCITIES: u32 = 1;
const PLACES: u32 = 2;
const WARM_START: u32 = 3;
const PUSH: u32 = 4;
const RELAX: u32 = 5;
const RESTITUTION: u32 = 6;

#[derive(Clone, Copy, Debug)]
pub(crate) struct VelocityStep {
    pub linear: V2,
    pub angular: f32,
    pub linear_damping: f32,
    pub angular_damping: f32,
}

#[derive(Debug, Default)]
pub(crate) struct Settings {
    pub h: f32,
    pub max_linear: f32,
    pub max_angular: f32,
    pub push: Solve,
    pub relax: Solve,
    pub restitution: Restitution,
    pub kernels: Kernels,
}

#[derive(Debug, Default)]
pub(crate) struct Solving {
    pub settings: Settings,
    pub states: Vec<SharedState>,
    pub sims: Vec<BodySim>,
    pub contacts: Blocks<Contact>,
    pub awake: PhysicsBuffer<i32>,
    pub velocity_steps: Vec<VelocityStep>,
    pub coloring: ContactColoring,
    colors: [Range<usize>; OVERFLOW + 1],
    parts: Vec<Mutex<Part>>,
    used: usize,
}

impl Solving {
    pub fn color(
        &mut self,
        contacts: &mut Blocks<Contact>,
        states: &[BodyState],
        solved: &mut PhysicsBuffer<i32>,
        mask: u8,
    ) {
        self.coloring.color(contacts, states, solved, mask, |c, color| {
            if color == OVERFLOW || c.manifold.count > 1 { 2 } else { 1 }
        });
        self.lay_out();
    }

    fn lay_out(&mut self) {
        self.used = 0;
        for (color, parts) in self.colors.iter_mut().enumerate() {
            let (first_part, mut first) = (self.used, self.coloring.bundles(color).start);
            for run in self.coloring.runs(color..color + 1) {
                let end = first + run.bundles;
                while first < end {
                    let count = PART.min(end - first);
                    if self.used == self.parts.len() {
                        self.parts.push(Mutex::default());
                    }
                    self.parts[self.used].get_mut().unwrap_or_else(PoisonError::into_inner).set(first, count, run);
                    self.used += 1;
                    first += count;
                }
            }
            *parts = first_part..self.used;
        }
    }

    pub fn most_parts(&self) -> usize {
        self.used.max(self.awake.len().div_ceil(BODIES))
    }

    pub fn row_bytes(&self) -> usize {
        let rows: usize =
            self.parts.iter().map(|part| part.lock().unwrap_or_else(PoisonError::into_inner).bytes()).sum();
        rows + self.parts.capacity() * size_of::<Mutex<Part>>()
    }

    pub fn store(&mut self, contacts: &mut Blocks<Contact>) {
        for part in &mut self.parts[..self.used] {
            part.get_mut().unwrap_or_else(PoisonError::into_inner).store(contacts, self.coloring.slots());
        }
    }

    fn awake(&self, part: usize) -> impl Iterator<Item = (&SharedState, &VelocityStep)> {
        let first = part * BODIES;
        let awake = self.awake.as_slice().iter().zip(&self.velocity_steps).skip(first).take(BODIES);
        awake.map(|(&i, step)| (&self.states[i as usize], step))
    }

    fn velocities(&self, part: usize) {
        let Settings { max_angular, max_linear, .. } = self.settings;
        for (shared, step) in self.awake(part) {
            let state = shared.load();
            if state.flags & DYNAMIC == 0 {
                continue;
            }
            let mut v = state.v * step.linear_damping + step.linear;
            let mut w = state.w * step.angular_damping + step.angular;
            if w * w > max_angular * max_angular {
                w = if w > 0.0 { max_angular } else { -max_angular };
            }
            let speed_squared = length_squared(v);
            if speed_squared > max_linear * max_linear {
                v *= max_linear / speed_squared.sqrt();
            }
            shared.set_velocity(v, w);
        }
    }

    fn places(&self, part: usize) {
        let h = self.settings.h;
        for (shared, _) in self.awake(part) {
            let state = shared.load();
            shared.set_place(state.dp + h * state.v, integrate_rotation(state.dq, h * state.w));
        }
    }
}

impl Work for Solving {
    fn parts(&self, task: u32) -> (Range<usize>, bool) {
        match task % 8 {
            VELOCITIES | PLACES => (0..self.awake.len().div_ceil(BODIES), true),
            _ => {
                let color = (task / 8) as usize;
                let many = color != OVERFLOW && self.coloring.bundles(color).len() >= FEWEST_BUNDLES;
                (self.colors[color].clone(), many)
            }
        }
    }

    fn run(&self, task: u32, i: usize) {
        let Settings { push, relax, restitution, kernels, .. } = &self.settings;
        let stage = match task % 8 {
            VELOCITIES => return self.velocities(i),
            PLACES => return self.places(i),
            WARM_START => Some(Stage::WarmStart),
            PUSH => Some(Stage::Solve(push)),
            RELAX => Some(Stage::Solve(relax)),
            RESTITUTION => Some(Stage::Restitution(restitution)),
            _ => None,
        };
        let mut part = self.parts[i].lock().unwrap_or_else(PoisonError::into_inner);
        match stage {
            Some(stage) => kernels.run(stage, &mut part, &self.states),
            None => part.prepare(&self.states, &self.sims, &self.contacts, self.coloring.slots()),
        }
    }
}

impl Shift<Solving> {
    pub fn prepare(&self) {
        self.colors(PREPARE);
    }

    pub fn integrate_velocities(&self) {
        self.stage(VELOCITIES);
    }

    pub fn integrate_places(&self) {
        self.stage(PLACES);
    }

    pub fn warm_start(&self) {
        self.colors(WARM_START);
    }

    pub fn push(&self) {
        self.colors(PUSH);
    }

    pub fn relax(&self) {
        self.colors(RELAX);
    }

    pub fn restitution(&self) {
        self.colors(RESTITUTION);
    }

    fn colors(&self, task: u32) {
        self.stage(task + 8 * OVERFLOW as u32);
        for color in (0..OVERFLOW).filter(|&color| !self.work.colors[color].is_empty()) {
            self.stage(task + 8 * color as u32);
        }
    }
}
