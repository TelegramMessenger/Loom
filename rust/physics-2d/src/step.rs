use std::mem::take;

use crate::body_islands::IslandWorld;
use crate::collision::{AABB_MARGIN, SPECULATIVE_DISTANCE};
use crate::contact_coloring::OVERFLOW;
use crate::contact_softness::ContactSoftness;
use crate::joint_solver;
use crate::joints::JointType;
use crate::math::{PI, V2, integrate_rotation, length, length_squared, min, mul_rot, normalize, vmax, vmin};
use crate::physics_world::body_flags::{ALIVE, AWAKE, BULLET, DYNAMIC, KINEMATIC, SLEEP_ENABLED};
use crate::physics_world::contact_flags::{LEFT_OUT, SENSOR, TOUCHING};
use crate::physics_world::{IslandSim, IslandState};
use crate::solver::{self, Bundle, PointW, PrepareParams};
use crate::types::{BodyState, shape_flags};
use crate::world::{Bodies, VelocityStep, World};

const MOVED: u8 = 1;
const FAST: u8 = 2;

impl World {
    pub fn step(&mut self, dt: f32, substeps: i32) {
        self.begin_events.clear();
        self.end_events.clear();
        self.sensor_begin_events.clear();
        self.sensor_end_events.clear();
        if !(1e-7..=1.0).contains(&dt) {
            return;
        }
        self.step_count += 1;
        self.update_pairs();
        self.collide(dt);
        let states = &self.states;
        self.awake.list(states.len(), |i| states[i].flags & (AWAKE | ALIVE) == AWAKE | ALIVE);
        self.awake_body_count = self.awake.len();
        if self.awake.is_empty() {
            return;
        }
        self.solve(dt, substeps.clamp(1, 16));
        self.finalize(dt);
        if !self.fast.is_empty() {
            self.continuous();
        }
        if self.def.enable_sleep {
            self.sleep_islands();
        }
    }

    pub fn step_count(&self) -> usize {
        self.step_count
    }

    fn solve(&mut self, dt: f32, substeps: i32) {
        let def = self.def;
        let h = dt / substeps as f32;
        let inv_h = 1.0 / h;
        let contact_hertz = min(def.contact_hertz, 0.25 * substeps as f32 / dt);
        let soft = ContactSoftness::new(contact_hertz, def.contact_damping_ratio, h);
        let static_soft = ContactSoftness::new(2.0 * contact_hertz, def.contact_damping_ratio, h);
        let joint_soft = ContactSoftness::new(2.0 * def.contact_hertz, def.joint_damping_ratio, h);
        self.plan_velocities(h);
        self.prepare_joints(h, joint_soft);
        self.color_contacts();
        solver::prepare_bundles(
            &self.states,
            &self.sims,
            &self.contacts,
            &self.coloring,
            &mut self.bundles,
            &mut self.bundle_points,
            PrepareParams { soft, static_soft },
        );
        let overflow = self.coloring.bundles(OVERFLOW).start;
        let (colored, rest) = self.bundles.split_at_mut(overflow);
        let (states, points) = (&mut self.states[..], &mut self.bundle_points[..]);
        let (joints, active) = (&mut self.joints[..], self.active_joints.as_slice());
        let awake = self.awake.as_slice();
        let max_bias = def.contact_push_max_velocity;
        for _ in 0..substeps {
            integrate_velocities(states, awake, &self.velocity_steps, 0.25 * PI * inv_h, def.max_linear_speed);
            joint_solver::warm_start(joints, active, states);
            solver::warm_start(states, rest, points);
            solver::warm_start(states, colored, points);
            joint_solver::solve(joints, active, states, true);
            solver::solve(states, rest, points, inv_h, max_bias, true);
            solver::solve(states, colored, points, inv_h, max_bias, true);
            for &i in awake {
                let state = &mut states[i as usize];
                state.dq = integrate_rotation(state.dq, h * state.w);
                state.dp += h * state.v;
            }
            joint_solver::solve(joints, active, states, false);
            solver::solve(states, rest, points, inv_h, max_bias, false);
            solver::solve(states, colored, points, inv_h, max_bias, false);
        }
        solver::restitution(states, rest, points, def.restitution_threshold);
        solver::restitution(states, colored, points, def.restitution_threshold);
        solver::store_bundles(&mut self.contacts, &self.bundles, &self.bundle_points);
    }

    fn plan_velocities(&mut self, h: f32) {
        let gravity = self.def.gravity;
        self.velocity_steps.clear();
        for &i in self.awake.as_slice() {
            let s = &mut self.sims[i as usize];
            self.velocity_steps.push(VelocityStep {
                linear: h * s.inv_mass * (s.mass * s.gravity_scale * gravity + s.force),
                angular: h * s.inv_i * s.torque,
                linear_damping: 1.0 / (1.0 + h * s.linear_damping),
                angular_damping: 1.0 / (1.0 + h * s.angular_damping),
            });
            s.c0 = s.c;
            s.q0 = s.q;
            let state = &mut self.states[i as usize];
            state.dp = V2::ZERO;
            state.dq = V2::new(1.0, 0.0);
        }
    }

    fn color_contacts(&mut self) {
        let mask = TOUCHING | SENSOR | LEFT_OUT;
        let (bundles, points) =
            self.coloring.color(&mut self.contacts, &self.states, &mut self.solved_contacts, mask, |c, color| {
                if color == OVERFLOW || c.manifold.count > 1 { 2 } else { 1 }
            });
        self.bundles.resize(bundles, Bundle::default());
        self.bundle_points.resize(points, PointW::default());
    }

    fn finalize(&mut self, dt: f32) {
        let mut sims = take(&mut self.sims);
        let mut results = take(&mut self.results);
        results.clear();
        for &i in self.awake.as_slice() {
            let i = i as usize;
            let state = &self.states[i];
            let sim = &mut sims[i];
            sim.c = sim.c0 + state.dp;
            sim.q = normalize(mul_rot(state.dq, sim.q0));
            sim.force = V2::ZERO;
            sim.torque = 0.0;
            let (v, w) = (state.v, state.w);
            let threshold = self.def.sleep_threshold * self.def.sleep_threshold;
            let travels = state.flags & KINEMATIC != 0
                && ((v != V2::ZERO && sim.c != sim.c0) || (w != 0.0 && sim.q != normalize(sim.q0)));
            let swing = w * w * sim.max_extent * sim.max_extent;
            if travels || state.flags & SLEEP_ENABLED == 0 || length_squared(v) > threshold || swing > threshold {
                sim.sleep_time = 0.0;
            } else {
                sim.sleep_time += dt;
            }
            if self.def.enable_continuous && state.flags & DYNAMIC != 0 {
                let most = length(v) * dt + w.abs() * dt * sim.max_extent;
                if sim.min_extent * 0.5 < most || (state.flags & BULLET != 0 && sim.min_extent < most) {
                    results.push(FAST);
                    continue;
                }
            }
            let xf = sim.transform();
            let mut shape = sim.first_shape;
            let mut moved = 0;
            while shape != -1 {
                let s = &self.shapes[shape as usize];
                let bounds = self.bodies().shape_aabb(shape, xf);
                if !s.fat.contains(bounds.inflated(SPECULATIVE_DISTANCE)) {
                    moved = MOVED;
                    break;
                }
                shape = s.next;
            }
            results.push(moved);
        }
        self.sims = sims;
        self.fast.clear();
        for (k, &result) in results.iter().enumerate() {
            let body = self.awake.as_slice()[k];
            match result {
                FAST => self.fast.push(body),
                MOVED => self.update_body_aabbs(body, dt),
                _ => {}
            }
        }
        self.results = results;
    }

    pub(crate) fn update_body_aabbs(&mut self, body: i32, dt: f32) {
        let sim = &self.sims[body as usize];
        let xf = sim.transform();
        let d = 2.0 * dt * self.states[body as usize].v;
        let mut id = sim.first_shape;
        while id != -1 {
            let bodies = Bodies {
                states: &self.states,
                sims: &self.sims,
                shapes: &self.shapes,
                polygons: &self.polygons,
            };
            let bounds = bodies.shape_aabb(id, xf);
            let shape = &mut self.shapes[id as usize];
            if !shape.fat.contains(bounds.inflated(SPECULATIVE_DISTANCE)) {
                let mut fat = bounds.inflated(AABB_MARGIN);
                fat.lower += vmin(d, V2::ZERO);
                fat.upper += vmax(d, V2::ZERO);
                shape.fat = fat;
                self.dynamic_tree.enlarge(shape.proxy, fat);
                if !shape.has(shape_flags::MOVED) {
                    shape.flags |= shape_flags::MOVED;
                    self.moves.push(id);
                }
            }
            id = shape.next;
        }
    }

    fn sleep_islands(&mut self) {
        let world = IslandWorld {
            awake: &mut self.awake,
            states: &mut self.states,
            sims: &mut self.sims,
            contacts: &self.contacts,
            solved_contacts: &mut self.solved_contacts,
            contact_mask: TOUCHING | SENSOR,
            joints: &self.joints,
            active_joints: &mut self.active_joints,
        };
        self.awake_body_count = self.islands.sleep_world(
            world,
            self.def.time_to_sleep,
            |body, states, _| states[body as usize].stop(),
            |j, states, sims| {
                let driven = j.is_driven();
                if driven || matches!(j.kind, JointType::Mouse | JointType::Motor) {
                    sims[j.body_b as usize].set_sleep_time(0.0);
                }
                if driven && states[j.body_a as usize].flags & DYNAMIC != 0 {
                    sims[j.body_a as usize].set_sleep_time(0.0);
                }
                (j.body_a, j.body_b)
            },
        );
    }
}

fn integrate_velocities(
    states: &mut [BodyState],
    awake: &[i32],
    steps: &[VelocityStep],
    max_angular: f32,
    max_linear: f32,
) {
    for (&i, step) in awake.iter().zip(steps) {
        let state = &mut states[i as usize];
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
        state.v = v;
        state.w = w;
    }
}
