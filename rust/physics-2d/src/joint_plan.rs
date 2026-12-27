use std::mem::{replace, size_of};

use crate::joint_rows::{LIMIT, MOTOR, RevoluteRow, Timing, Turns};
use crate::joints::{Joint, JointType, Ready};
use crate::lanes::LANES;
use crate::math::V2;
use crate::physics_world::body_flags::DYNAMIC;
use crate::shared_state::SharedState;
use crate::types::BodySim;

pub(crate) const STEP_OF_TWO: i32 = 1;
const MOVES_A: u32 = 1;
const MOVES_B: u32 = 2;
const KIND: u32 = 4;
const KINDS: usize = 4;
const ALONE: usize = KINDS;
const ID: u32 = 32;
const NO_TURNS: u32 = u32::MAX;

#[derive(Debug)]
pub(crate) struct Single {
    pub joint: i32,
    pub ready: Ready,
}

#[derive(Debug, Default)]
pub struct JointPlan {
    pub(crate) timing: Timing,
    keys: Vec<u32>,
    is_old: bool,
    pub(crate) steps: Vec<i32>,
    pub(crate) rows: Vec<RevoluteRow>,
    pub(crate) turns: Vec<Turns>,
    pub(crate) singles: Vec<Single>,
    fixed: Vec<i32>,
    impulses: Vec<Impulses>,
    motions: Vec<[u64; 2]>,
}

#[derive(Clone, Copy, Debug)]
struct Impulses {
    linear: V2,
    angular: f32,
    spring: f32,
    motor: f32,
    lower: f32,
    upper: f32,
}

fn moves(sim: &BodySim, state: &SharedState) -> bool {
    let changes = |x: f32| !x.is_finite() || (x + 0.0).to_bits() != x.to_bits();
    let pushed = sim.inv_mass != 0.0 || sim.inv_i != 0.0 || state.flags() & DYNAMIC != 0;
    let (v, w) = (state.v(), state.w());
    pushed || changes(v.x) || changes(v.y) || changes(w)
}

fn key(id: i32, j: &Joint, sims: &[BodySim], states: &[SharedState]) -> u32 {
    let (a, b) = (j.body_a as usize, j.body_b as usize);
    let turns = sims[a].inv_i + sims[b].inv_i != 0.0;
    let motor = if j.enable_motor && turns { MOTOR } else { 0 };
    let limit = if j.enable_limit && turns { LIMIT } else { 0 };
    let kind = if j.kind == JointType::Revolute { motor | limit } else { ALONE };
    let (moves_a, moves_b) = (moves(&sims[a], &states[a]), moves(&sims[b], &states[b]));
    let moves = if moves_a { MOVES_A } else { 0 } | if moves_b { MOVES_B } else { 0 };
    id as u32 * ID | kind as u32 * KIND | moves
}

fn joint_of(key: u32) -> i32 {
    (key / ID) as i32
}

impl JointPlan {
    pub(crate) fn bytes(&self) -> usize {
        (self.keys.capacity() + self.steps.capacity() + self.fixed.capacity()) * 4
            + self.rows.capacity() * size_of::<RevoluteRow>()
            + self.turns.capacity() * size_of::<Turns>()
            + self.singles.capacity() * size_of::<Single>()
            + self.impulses.capacity() * size_of::<Impulses>()
            + self.motions.capacity() * size_of::<[u64; 2]>()
    }

    pub(crate) fn forget(&mut self) {
        self.is_old = true;
    }

    pub(crate) fn plan(
        &mut self,
        active: &[i32],
        joints: &[Joint],
        (sims, states): (&[BodySim], &[SharedState]),
        timing: Timing,
    ) {
        self.timing = timing;
        let mut is_old = replace(&mut self.is_old, false) || self.keys.len() != active.len();
        self.keys.resize(active.len(), 0);
        for (known, &id) in self.keys.iter_mut().zip(active) {
            let key = key(id, &joints[id as usize], sims, states);
            is_old |= replace(known, key) != key;
        }
        if is_old {
            self.arrange(joints, states.len());
        }
        for row in &mut self.rows {
            row.fill(joints, sims, &mut self.turns, timing.h);
        }
        for Single { joint, ready } in &mut self.singles {
            *ready = Ready::new(&joints[*joint as usize], sims, timing);
        }
    }

    fn arrange(&mut self, joints: &[Joint], bodies: usize) {
        self.steps.clear();
        self.rows.clear();
        self.turns.clear();
        self.singles.clear();
        self.fixed.clear();
        let (sorted, ends) = self.sort(joints, bodies);
        let mut start = 0;
        let mut chosen = Vec::new();
        for end in ends {
            let level = &sorted[start..end];
            for kind in 0..=ALONE {
                chosen.clear();
                chosen.extend(level.iter().filter(|&&key| (key % ID / KIND) as usize == kind));
                let most = match kind {
                    0 => 2 * LANES,
                    ALONE => 1,
                    _ => LANES,
                };
                chosen.chunks(most).for_each(|keys| self.add_step(keys, kind, joints));
            }
            start = end;
        }
        self.steps.shrink_to_fit();
        self.rows.shrink_to_fit();
        self.turns.shrink_to_fit();
        self.singles.shrink_to_fit();
    }

    fn add_step(&mut self, keys: &[u32], kind: usize, joints: &[Joint]) {
        if let [key] = *keys {
            self.add_single(joint_of(key));
            return;
        }
        let two = if keys.len() > LANES { STEP_OF_TWO } else { 0 };
        self.steps.push(self.rows.len() as i32 * 2 + two);
        for keys in keys.chunks(LANES) {
            let mut row = RevoluteRow { kind: kind as u8, count: keys.len() as u8, ..RevoluteRow::default() };
            row.turns = if kind == 0 { NO_TURNS } else { self.turns.len() as u32 };
            for lane in 0..LANES {
                let key = *keys.get(lane).unwrap_or(&keys[0]);
                let id = joint_of(key);
                let j = &joints[id as usize];
                (row.joints.0[lane], row.a.0[lane], row.b.0[lane]) = (id, j.body_a, j.body_b);
                let at = |yes: bool| u8::from(yes && lane < keys.len()) << lane;
                let (moves_a, moves_b) = (key & MOVES_A != 0, key & MOVES_B != 0);
                row.moves_a |= at(moves_a);
                row.moves_b |= at(moves_b);
                row.fixed_a |= at(!moves_a);
                row.fixed_b |= at(!moves_b);
            }
            if kind != 0 {
                self.turns.push(Turns::default());
            }
            self.rows.push(row);
        }
    }

    fn add_single(&mut self, joint: i32) {
        self.steps.push(!(self.singles.len() as i32));
        self.singles.push(Single { joint, ready: Ready::default() });
    }

    fn sort(&mut self, joints: &[Joint], bodies: usize) -> (Vec<u32>, Vec<usize>) {
        let mut last = vec![0; bodies];
        let mut ends = Vec::new();
        let mut levels = Vec::with_capacity(self.keys.len());
        for &key in &self.keys {
            let j = &joints[joint_of(key) as usize];
            let sides = [(j.body_a, key & MOVES_A != 0), (j.body_b, key & MOVES_B != 0)];
            let after = sides.map(|(body, moves)| if moves { last[body as usize] } else { 0 });
            let level = after[0].max(after[1]);
            for (body, moves) in sides {
                if replace(&mut last[body as usize], level + 1) == 0 && !moves {
                    self.fixed.push(body);
                }
            }
            if level == ends.len() {
                ends.push(0);
            }
            ends[level] += 1;
            levels.push(level);
        }
        let mut start = 0;
        for end in &mut ends {
            start += replace(end, start);
        }
        let mut sorted = vec![0; self.keys.len()];
        for (&key, &level) in self.keys.iter().zip(&levels) {
            sorted[ends[level]] = key;
            ends[level] += 1;
        }
        (sorted, ends)
    }

    pub(crate) fn save(&mut self, joints: &[Joint], states: &[SharedState]) {
        self.impulses.clear();
        self.motions.clear();
        if self.fixed.is_empty() {
            return;
        }
        self.motions.extend(states.iter().map(SharedState::motion_words));
        self.impulses.extend(self.singles.iter().map(|single| {
            let j = &joints[single.joint as usize];
            Impulses {
                linear: j.linear_impulse,
                angular: j.angular_impulse,
                spring: j.spring_impulse,
                motor: j.motor_impulse,
                lower: j.lower_impulse,
                upper: j.upper_impulse,
            }
        }));
    }

    pub(crate) fn needs_the_first_order(&self, states: &[SharedState]) -> bool {
        self.fixed.iter().any(|&i| {
            let state = states[i as usize].load();
            !(state.v.x.is_finite() && state.v.y.is_finite() && state.w.is_finite())
        })
    }

    pub(crate) fn go_back(
        &mut self,
        active: &[i32],
        joints: &mut [Joint],
        (sims, states): (&[BodySim], &[SharedState]),
    ) {
        states.iter().zip(&self.motions).for_each(|(state, &motion)| state.set_words(motion));
        for (single, saved) in self.singles.iter().zip(&self.impulses) {
            let j = &mut joints[single.joint as usize];
            j.linear_impulse = saved.linear;
            j.angular_impulse = saved.angular;
            j.spring_impulse = saved.spring;
            j.motor_impulse = saved.motor;
            j.lower_impulse = saved.lower;
            j.upper_impulse = saved.upper;
        }
        self.forget();
        self.steps.clear();
        self.rows.clear();
        self.turns.clear();
        self.singles.clear();
        self.fixed.clear();
        for &joint in active {
            self.add_single(joint);
        }
        for Single { joint, ready } in &mut self.singles {
            *ready = Ready::new(&joints[*joint as usize], sims, self.timing);
        }
    }

    pub(crate) fn store(&self, joints: &mut [Joint]) {
        self.rows.iter().for_each(|row| row.store(joints, &self.turns));
    }
}
