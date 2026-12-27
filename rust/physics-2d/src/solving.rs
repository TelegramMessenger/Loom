use std::ops::Range;
use std::sync::{Mutex, MutexGuard, PoisonError};

use crate::admission::WorldDef;
use crate::body_steps::{BodyStage, Speeds};
use crate::contact_coloring::{ContactColoring, OVERFLOW};
use crate::crew::{Shift, Work};
use crate::lanes::{F4, LANES};
use crate::math::{PI, V2};
use crate::physics_buffer::PhysicsBuffer;
use crate::polygons::Polygons;
use crate::shared_state::{LocalState, SharedState};
use crate::solver::{Kernels, Part, Restitution, Solve, Stage, run_local};
use crate::step::End;
use crate::touches::Contacts;
use crate::types::{BodySim, Shape};
use crate::world::Bodies;

const PART: usize = 32;
pub(crate) const BODIES: usize = 256;
const FEWEST_BUNDLES: usize = 64;
pub(crate) const MANY_CONTACTS: usize = 2048;
pub(crate) const MANY_BODIES: usize = 2048;
const TASKS: u32 = 16;

const PREPARE: u32 = 0;
const VELOCITIES: u32 = 1;
const PLACES: u32 = 2;
const WARM_START: u32 = 3;
const PUSH: u32 = 4;
const RELAX: u32 = 5;
const RESTITUTION: u32 = 6;
const BEGIN: u32 = 7;
const END: u32 = 8;

#[derive(Debug, Default)]
pub(crate) struct Group {
    speeds: Vec<Speeds>,
    pub ends: Vec<End>,
}

#[derive(Debug, Default)]
pub(crate) struct Settings {
    pub def: WorldDef,
    pub dt: f32,
    pub h: f32,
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
    pub shapes: Vec<Shape>,
    pub polygons: Polygons,
    pub contacts: Contacts,
    pub awake: PhysicsBuffer<i32>,
    pub groups: Vec<Mutex<Group>>,
    pub coloring: ContactColoring,
    colors: [Range<usize>; OVERFLOW + 1],
    parts: Vec<Mutex<Part>>,
    used: usize,
    local: Vec<LocalState>,
}

impl Solving {
    pub fn color(
        &mut self,
        contacts: &mut Contacts,
        states: &[SharedState],
        solved: &mut PhysicsBuffer<i32>,
        mask: u8,
    ) {
        self.coloring.color(contacts.list_mut(), states, solved, mask, |c, color| {
            if color == OVERFLOW || c.points > 1 { 2 } else { 1 }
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

    pub fn most_parts(&mut self) -> usize {
        let groups = self.awake.len().div_ceil(BODIES);
        if self.groups.len() < groups {
            self.groups.resize_with(groups, Mutex::default);
        }
        self.used.max(groups)
    }

    pub fn group_bytes(&self) -> usize {
        let groups = self.groups.iter().map(|group| {
            let group = group.lock().unwrap_or_else(PoisonError::into_inner);
            group.speeds.capacity() * size_of::<Speeds>() + group.ends.capacity() * size_of::<End>()
        });
        groups.sum::<usize>()
            + self.groups.capacity() * size_of::<Mutex<Group>>()
            + self.local.capacity() * size_of::<LocalState>()
    }

    pub fn row_bytes(&self) -> usize {
        let rows: usize =
            self.parts.iter().map(|part| part.lock().unwrap_or_else(PoisonError::into_inner).bytes()).sum();
        rows + self.parts.capacity() * size_of::<Mutex<Part>>()
    }

    pub fn store(&mut self, contacts: &mut Contacts) {
        for part in &mut self.parts[..self.used] {
            part.get_mut().unwrap_or_else(PoisonError::into_inner).store(contacts, self.coloring.slots());
        }
    }

    pub fn solve_alone(&mut self, substeps: i32) {
        let count = self.states.len();
        if self.local.len() < count {
            self.local.resize(count, LocalState::default());
        }
        let local = &mut self.local[..count];
        for (dst, src) in local.iter_mut().zip(&self.states) {
            let [vx, vy, w] = src.velocity_row();
            dst.motion = F4([vx, vy, w, 0.0]);
            dst.place = src.place();
        }
        let groups = self.awake.len().div_ceil(BODIES);
        let Settings { def, h, ref push, ref relax, ref restitution, .. } = self.settings;
        for g in 0..groups {
            let awake = &self.awake.as_slice()[g * BODIES..];
            let awake = &awake[..awake.len().min(BODIES)];
            let speeds = &mut self.groups[g].get_mut().unwrap_or_else(PoisonError::into_inner).speeds;
            speeds.clear();
            speeds.resize(awake.len().div_ceil(LANES), Speeds::default());
            for (bodies, speeds) in awake.chunks(LANES).zip(speeds) {
                for (lane, &i) in bodies.iter().enumerate() {
                    local[i as usize].place = F4([0.0, 0.0, 1.0, 0.0]);
                    speeds.set(lane, &self.sims[i as usize], def.gravity, h);
                }
            }
        }
        let slots = self.coloring.slots();
        let mut active_colors = [0usize; OVERFLOW + 1];
        let mut color_count = 0;
        for c in [OVERFLOW].into_iter().chain(0..OVERFLOW) {
            if !self.colors[c].is_empty() {
                active_colors[color_count] = c;
                color_count += 1;
            }
        }
        let active_colors = &active_colors[..color_count];
        for &color in active_colors {
            for part in &mut self.parts[self.colors[color].clone()] {
                part.get_mut()
                    .unwrap_or_else(PoisonError::into_inner)
                    .prepare(&self.states, &self.sims, &self.contacts, slots);
            }
        }
        let (most_linear, most_angular) = (def.max_linear_speed, 0.25 * PI * (1.0 / h));
        for _ in 0..substeps {
            for g in 0..groups {
                let awake = &self.awake.as_slice()[g * BODIES..];
                let awake = &awake[..awake.len().min(BODIES)];
                let speeds = &self.groups[g].get_mut().unwrap_or_else(PoisonError::into_inner).speeds;
                crate::body_steps::run_local(
                    BodyStage::Velocities { most_linear, most_angular },
                    awake,
                    speeds,
                    &self.states,
                    local,
                );
            }
            for &color in active_colors {
                for part in &mut self.parts[self.colors[color].clone()] {
                    run_local(Stage::WarmStart, part.get_mut().unwrap_or_else(PoisonError::into_inner), local);
                }
            }
            for &color in active_colors {
                for part in &mut self.parts[self.colors[color].clone()] {
                    run_local(Stage::Solve(push), part.get_mut().unwrap_or_else(PoisonError::into_inner), local);
                }
            }
            for g in 0..groups {
                let awake = &self.awake.as_slice()[g * BODIES..];
                let awake = &awake[..awake.len().min(BODIES)];
                let speeds = &self.groups[g].get_mut().unwrap_or_else(PoisonError::into_inner).speeds;
                crate::body_steps::run_local(BodyStage::Places { h }, awake, speeds, &self.states, local);
            }
            for &color in active_colors {
                for part in &mut self.parts[self.colors[color].clone()] {
                    run_local(Stage::Relax(relax), part.get_mut().unwrap_or_else(PoisonError::into_inner), local);
                }
            }
        }
        for &color in active_colors {
            for part in &mut self.parts[self.colors[color].clone()] {
                run_local(Stage::Restitution(restitution), part.get_mut().unwrap_or_else(PoisonError::into_inner), local);
            }
        }
        for (s, dst) in local.iter().zip(&self.states) {
            dst.set_velocity_row(s.motion.0[0], s.motion.0[1], s.motion.0[2]);
        }
        for &i in self.awake.as_slice() {
            self.states[i as usize].set_place_row(local[i as usize].place);
        }
        for g in 0..groups {
            let awake = &self.awake.as_slice()[g * BODIES..];
            let awake = &awake[..awake.len().min(BODIES)];
            let bodies = Bodies {
                states: &self.states,
                sims: &self.sims,
                shapes: &self.shapes,
                polygons: &self.polygons,
            };
            let ends = &mut self.groups[g].get_mut().unwrap_or_else(PoisonError::into_inner).ends;
            ends.clear();
            ends.extend(awake.iter().map(|&i| bodies.end(i as usize, &self.settings)));
        }
    }

    fn group(&self, group: usize) -> MutexGuard<'_, Group> {
        self.groups[group].lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn awake(&self, group: usize) -> &[i32] {
        let awake = &self.awake.as_slice()[group * BODIES..];
        &awake[..awake.len().min(BODIES)]
    }

    fn begin(&self, speeds: &mut Vec<Speeds>, group: usize) {
        let Settings { def, h, .. } = self.settings;
        let awake = self.awake(group);
        speeds.clear();
        speeds.resize(awake.len().div_ceil(LANES), Speeds::default());
        for (bodies, speeds) in awake.chunks(LANES).zip(speeds) {
            for (lane, &i) in bodies.iter().enumerate() {
                self.states[i as usize].set_place(V2::ZERO, V2::new(1.0, 0.0));
                speeds.set(lane, &self.sims[i as usize], def.gravity, h);
            }
        }
    }

    fn move_bodies(&self, stage: BodyStage, group: usize) {
        (self.settings.kernels.bodies)(stage, self.awake(group), &self.group(group).speeds, &self.states);
    }

    fn end(&self, ends: &mut Vec<End>, group: usize) {
        let Self { states, sims, shapes, polygons, .. } = self;
        let bodies = Bodies { states, sims, shapes, polygons };
        ends.clear();
        ends.extend(self.awake(group).iter().map(|&i| bodies.end(i as usize, &self.settings)));
    }
}

impl Work for Solving {
    fn parts(&self, task: u32) -> (Range<usize>, bool) {
        match task % TASKS {
            VELOCITIES | PLACES | BEGIN | END => (0..self.awake.len().div_ceil(BODIES), true),
            _ => {
                let color = (task / TASKS) as usize;
                let many = color != OVERFLOW && self.coloring.bundles(color).len() >= FEWEST_BUNDLES;
                (self.colors[color].clone(), many)
            }
        }
    }

    fn run(&self, task: u32, i: usize) {
        let Settings { h, ref push, ref relax, ref restitution, kernels, .. } = self.settings;
        let stage = match task % TASKS {
            VELOCITIES => {
                let (most_linear, most_angular) = (self.settings.def.max_linear_speed, 0.25 * PI * (1.0 / h));
                return self.move_bodies(BodyStage::Velocities { most_linear, most_angular }, i);
            }
            PLACES => return self.move_bodies(BodyStage::Places { h }, i),
            BEGIN => return self.begin(&mut self.group(i).speeds, i),
            END => return self.end(&mut self.group(i).ends, i),
            WARM_START => Some(Stage::WarmStart),
            PUSH => Some(Stage::Solve(push)),
            RELAX => Some(Stage::Relax(relax)),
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
    pub fn begin(&self) {
        self.stage(BEGIN);
    }

    pub fn end(&self) {
        self.stage(END);
    }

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
        self.stage(task + TASKS * OVERFLOW as u32);
        for color in (0..OVERFLOW).filter(|&color| !self.work.colors[color].is_empty()) {
            self.stage(task + TASKS * color as u32);
        }
    }
}
