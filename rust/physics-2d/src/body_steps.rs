use std::array::from_fn;

use crate::lanes::{F4, LANES, M4, transpose};
use crate::math::V2;
use crate::physics_world::body_flags::DYNAMIC;
use crate::shared_state::SharedState;
use crate::types::BodySim;

#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct Speeds {
    pub x: F4,
    pub y: F4,
    pub turn: F4,
    pub damping: F4,
    pub turn_damping: F4,
}

impl Speeds {
    pub fn set(&mut self, lane: usize, sim: &BodySim, gravity: V2, h: f32) {
        let push = h * sim.inv_mass * (sim.mass * sim.gravity_scale * gravity + sim.force);
        self.x.0[lane] = push.x;
        self.y.0[lane] = push.y;
        self.turn.0[lane] = h * sim.inv_i * sim.torque;
        self.damping.0[lane] = 1.0 / (1.0 + h * sim.linear_damping);
        self.turn_damping.0[lane] = 1.0 / (1.0 + h * sim.angular_damping);
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) enum BodyStage {
    Velocities { most_linear: f32, most_angular: f32 },
    Places { h: f32 },
}

pub(crate) type BodyRun = fn(BodyStage, &[i32], &[Speeds], &[SharedState]);

pub(crate) fn run(stage: BodyStage, bodies: &[i32], speeds: &[Speeds], states: &[SharedState]) {
    match stage {
        BodyStage::Velocities { most_linear, most_angular } => {
            velocities(most_linear, most_angular, bodies, speeds, states);
        }
        BodyStage::Places { h } => places(h, bodies, states),
    }
}

#[inline(always)]
fn each_four(
    bodies: &[i32],
    states: &[SharedState],
    mut next: impl FnMut([F4; LANES], [F4; LANES]) -> [F4; LANES],
    set: impl Fn(&SharedState, F4),
) {
    for bodies in bodies.chunks(LANES) {
        let held: [Option<&SharedState>; LANES] = from_fn(|lane| bodies.get(lane).map(|&i| &states[i as usize]));
        let motion = transpose(held.map(|state| state.map_or(F4::ZERO, SharedState::motion)));
        let place = transpose(held.map(|state| state.map_or(F4::ZERO, SharedState::place)));
        for (state, row) in held.into_iter().flatten().zip(transpose(next(motion, place))) {
            set(state, row);
        }
    }
}

fn velocities(most_linear: f32, most_angular: f32, bodies: &[i32], speeds: &[Speeds], states: &[SharedState]) {
    let (most, most_turn) = (F4::splat(most_linear), F4::splat(most_angular));
    let mut speeds = speeds.iter();
    let next = |[vx, vy, w, flags]: [F4; LANES], _| {
        let step = speeds.next().copied().unwrap_or_default();
        let (x, y) = (vx * step.damping + step.x, vy * step.damping + step.y);
        let turn = w * step.turn_damping + step.turn;
        let limit = M4::above(turn, F4::ZERO).pick(most_turn, most_turn.flipped());
        let turn = M4::above(turn * turn, most_turn * most_turn).pick(limit, turn);
        let squared = x * x + y * y;
        let less = M4::above(squared, most * most).pick(most / squared.sqrt(), F4::ONE);
        let moves = M4::any_bit(flags.0.map(f32::to_bits), DYNAMIC);
        [moves.pick(x * less, vx), moves.pick(y * less, vy), moves.pick(turn, w), flags]
    };
    each_four(bodies, states, next, SharedState::set_motion);
}

fn places(h: f32, bodies: &[i32], states: &[SharedState]) {
    let h = F4::splat(h);
    let next = |[vx, vy, w, _]: [F4; LANES], [px, py, qx, qy]: [F4; LANES]| {
        let turn = h * w;
        let (x, y) = (qx - turn * qy, qy + turn * qx);
        let length = (x * x + y * y).sqrt();
        let turns = M4::above(length, F4::ZERO);
        [px + h * vx, py + h * vy, turns.pick(x / length, F4::ONE), turns.pick(y / length, F4::ZERO)]
    };
    each_four(bodies, states, next, SharedState::set_place_row);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::math::{integrate_rotation, length_squared, rotation};
    use crate::physics_world::body_flags::AWAKE;
    use crate::types::BodyState;

    fn body(i: i32) -> BodyState {
        let n = i as f32;
        BodyState {
            v: V2::new(n * 3.7 - 40.0, 25.0 - n * 1.9),
            w: n * 11.0 - 120.0,
            flags: AWAKE | if i % 5 == 3 { 0 } else { DYNAMIC },
            dp: V2::new(n * 0.01, -n * 0.02),
            dq: if i == 6 { V2::ZERO } else { rotation(n * 0.3) },
        }
    }

    fn sim(i: i32) -> BodySim {
        BodySim {
            mass: 2.0,
            inv_mass: 0.5,
            inv_i: 0.25,
            gravity_scale: 1.0,
            force: V2::new(i as f32, 3.0),
            torque: 5.0 - i as f32,
            linear_damping: 0.1 * i as f32,
            angular_damping: 0.2,
            ..BodySim::default()
        }
    }

    #[test]
    fn four_bodies_at_once_move_like_one_by_one() {
        let (h, most, most_turn, gravity) = (1.0 / 240.0, 30.0, 90.0, V2::new(0.0, -10.0));
        for count in 0..=19 {
            let bodies: Vec<i32> = (0..count).map(|i| (i * 7) % 19).collect();
            let states: Vec<_> = (0..19).map(|i| SharedState::from(body(i))).collect();
            let mut speeds = vec![Speeds::default(); bodies.len().div_ceil(LANES)];
            for (k, &i) in bodies.iter().enumerate() {
                speeds[k / LANES].set(k % LANES, &sim(i), gravity, h);
            }
            let faster = BodyStage::Velocities { most_linear: most, most_angular: most_turn };
            for stage in [faster, BodyStage::Places { h }] {
                run(stage, &bodies, &speeds, &states);
            }
            for i in 0..19 {
                let (mut state, sim) = (body(i), sim(i));
                if bodies.contains(&i) {
                    if state.flags & DYNAMIC != 0 {
                        let push = h * sim.inv_mass * (sim.mass * gravity + sim.force);
                        state.v = state.v * (1.0 / (1.0 + h * sim.linear_damping)) + push;
                        state.w = state.w * (1.0 / (1.0 + h * sim.angular_damping)) + h * sim.inv_i * sim.torque;
                        state.w = state.w.clamp(-most_turn, most_turn);
                        if length_squared(state.v) > most * most {
                            state.v *= most / length_squared(state.v).sqrt();
                        }
                    }
                    state.dp += h * state.v;
                    state.dq = integrate_rotation(state.dq, h * state.w);
                }
                assert_eq!(states[i as usize].load(), state, "{i} of {count}");
            }
        }
    }
}
