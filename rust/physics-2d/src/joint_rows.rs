use std::array::from_fn;

use crate::contact_softness::ContactSoftness;
#[cfg(target_arch = "x86_64")]
use crate::fused;
use crate::joint_plan::{JointPlan, STEP_OF_TWO};
use crate::joint_solver;
use crate::joints::Joint;
use crate::lanes::{F4, I4, LANES, transpose};
use crate::math::relative_angle;
use crate::shared_state::{SharedState, pack, unpack};
use crate::types::BodySim;
use crate::wide_vector::V2W;

pub(crate) const MOTOR: usize = 1;
pub(crate) const LIMIT: usize = 2;

#[derive(Clone, Copy, Debug)]
pub(crate) enum JointStage {
    WarmStart,
    Solve(bool),
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Timing {
    pub soft: ContactSoftness,
    pub h: f32,
}

impl Default for Timing {
    fn default() -> Self {
        Self { soft: ContactSoftness::RIGID, h: 0.0 }
    }
}

pub(crate) type JointRun = fn(JointStage, &mut JointPlan, &mut [Joint], &[SharedState]);

#[derive(Debug, Default)]
pub(crate) struct RevoluteRow {
    pub a: I4,
    pub b: I4,
    pub joints: I4,
    pub moves_a: u8,
    pub moves_b: u8,
    pub fixed_a: u8,
    pub fixed_b: u8,
    pub kind: u8,
    pub count: u8,
    pub turns: u32,
    pub anchor_a: V2W,
    pub anchor_b: V2W,
    pub delta_center: V2W,
    pub m_a: F4,
    pub i_a: F4,
    pub m_b: F4,
    pub i_b: F4,
    pub linear_impulse: V2W,
    pub axial: F4,
}

#[derive(Debug, Default)]
pub(crate) struct Turns {
    axial_mass: F4,
    motor_speed: F4,
    most_motor: F4,
    delta_angle: F4,
    lower: F4,
    upper: F4,
    motor_impulse: F4,
    lower_impulse: F4,
    upper_impulse: F4,
}

struct Motion {
    v: V2W,
    w: F4,
    flags: F4,
}

struct Place {
    dp: V2W,
    dq: V2W,
}

struct Bodies {
    a: Motion,
    b: Motion,
    at_a: Place,
    at_b: Place,
}

#[inline(always)]
fn columns(rows: [[u64; 2]; LANES]) -> [F4; LANES] {
    transpose(rows.map(|[low, high]| {
        let ([a, b], [c, d]) = (unpack(low), unpack(high));
        F4([a, b, c, d])
    }))
}

#[inline(always)]
fn rows(columns: [F4; LANES]) -> [[u64; 2]; LANES] {
    transpose(columns).map(|F4([a, b, c, d])| [pack(a, b), pack(c, d)])
}

macro_rules! load {
    ($states:expr, $ids:expr, $columns:path) => {{
        let (I4([a, b, c, d]), states): (I4, &[SharedState]) = ($ids, $states);
        let bodies = [a, b, c, d].map(|i| &states[i as usize]);
        let [x, y, w, flags] = $columns(bodies.map(SharedState::motion_words));
        let [px, py, qx, qy] = $columns(bodies.map(SharedState::place_words));
        (Motion { v: V2W { x, y }, w, flags }, Place { dp: V2W { x: px, y: py }, dq: V2W { x: qx, y: qy } })
    }};
}

macro_rules! keep {
    ($states:expr, $ids:expr, $motion:expr, $writes:expr, $rows:path) => {{
        let (motion, writes): (Motion, u8) = ($motion, $writes);
        let words = $rows([motion.v.x, motion.v.y, motion.w, motion.flags]);
        for (lane, words) in words.into_iter().enumerate() {
            if writes & (1 << lane) != 0 {
                $states[$ids.0[lane] as usize].set_words(words);
            }
        }
    }};
}

macro_rules! run_row {
    ($stage:expr, $row:expr, $turns:expr, $timing:expr, $states:expr, $columns:path, $rows:path) => {{
        let (row, states): (&mut RevoluteRow, &[SharedState]) = ($row, $states);
        let ((a, at_a), (b, at_b)) = (load!(states, row.a, $columns), load!(states, row.b, $columns));
        let mut bodies = Bodies { a, b, at_a, at_b };
        match $stage {
            JointStage::WarmStart => row.warm_start(&mut bodies),
            JointStage::Solve(use_bias) => {
                if let Some(turns) = $turns.get_mut(row.turns as usize) {
                    turns.solve(row, &mut bodies, $timing, use_bias);
                }
                row.solve(&mut bodies, $timing, use_bias);
            }
        }
        let writes = (bodies.a.writes(row.moves_a, row.fixed_a), bodies.b.writes(row.moves_b, row.fixed_b));
        keep!(states, row.a, bodies.a, writes.0, $rows);
        keep!(states, row.b, bodies.b, writes.1, $rows);
    }};
}

macro_rules! run_steps {
    ($stage:expr, $plan:expr, $joints:expr, $states:expr, |$row:ident| $one:expr, |$pair:ident| $two:expr) => {
        for &step in &$plan.steps {
            if step < 0 {
                let single = &$plan.singles[!step as usize];
                let joint = &mut $joints[single.joint as usize];
                match $stage {
                    JointStage::WarmStart => joint_solver::warm_start(joint, &single.ready, $states),
                    JointStage::Solve(use_bias) => joint_solver::solve(joint, &single.ready, $states, use_bias),
                }
            } else if step & STEP_OF_TWO == 0 {
                let $row = &mut $plan.rows[step as usize / 2];
                $one;
            } else if let Some($pair) = $plan.rows[step as usize / 2..].first_chunk_mut::<2>() {
                $two;
            }
        }
    };
}

pub(crate) fn run(stage: JointStage, plan: &mut JointPlan, joints: &mut [Joint], states: &[SharedState]) {
    let (turns, timing) = (&mut plan.turns, plan.timing);
    let mut one = |row: &mut RevoluteRow| run_row!(stage, row, turns, timing, states, columns, rows);
    run_steps!(stage, plan, joints, states, |row| one(row), |pair| pair.iter_mut().for_each(&mut one));
}

#[cfg(target_arch = "x86_64")]
#[target_feature(enable = "avx2,fma")]
pub(crate) fn run_fused(stage: JointStage, plan: &mut JointPlan, joints: &mut [Joint], states: &[SharedState]) {
    let (turns, timing) = (&mut plan.turns, plan.timing);
    run_steps!(
        stage,
        plan,
        joints,
        states,
        |row| run_row!(stage, row, turns, timing, states, fused::columns, fused::rows),
        |pair| fused::revolute(stage, pair, timing.soft, states)
    );
}

impl Motion {
    #[inline(always)]
    fn writes(&self, moves: u8, fixed: u8) -> u8 {
        let mut writes = moves;
        if fixed != 0 {
            for lane in 0..LANES {
                let finite = self.v.x.0[lane] * 0.0 + self.v.y.0[lane] * 0.0 + self.w.0[lane] * 0.0 == 0.0;
                writes |= (fixed >> lane & u8::from(!finite)) << lane;
            }
        }
        writes
    }
}

impl RevoluteRow {
    pub fn fill(&mut self, joints: &[Joint], sims: &[BodySim], turns: &mut [Turns], h: f32) {
        for lane in 0..LANES {
            let j = &joints[self.joints.0[lane] as usize];
            let (a, b) = (&sims[self.a.0[lane] as usize], &sims[self.b.0[lane] as usize]);
            self.anchor_a.set(lane, a.anchor(j.local_a));
            self.anchor_b.set(lane, b.anchor(j.local_b));
            self.delta_center.set(lane, b.c - a.c);
            self.m_a.0[lane] = a.inv_mass;
            self.i_a.0[lane] = a.inv_i;
            self.m_b.0[lane] = b.inv_mass;
            self.i_b.0[lane] = b.inv_i;
            self.linear_impulse.set(lane, j.linear_impulse);
            self.axial.0[lane] = j.motor_impulse + j.lower_impulse - j.upper_impulse;
            let Some(turns) = turns.get_mut(self.turns as usize) else { continue };
            turns.axial_mass.0[lane] = axial_mass(a.inv_i, b.inv_i);
            turns.motor_speed.0[lane] = j.motor_speed;
            turns.most_motor.0[lane] = h * j.max_motor_torque;
            turns.delta_angle.0[lane] = j.delta_angle;
            turns.lower.0[lane] = j.lower;
            turns.upper.0[lane] = j.upper;
            turns.motor_impulse.0[lane] = j.motor_impulse;
            turns.lower_impulse.0[lane] = j.lower_impulse;
            turns.upper_impulse.0[lane] = j.upper_impulse;
        }
    }

    pub fn store(&self, joints: &mut [Joint], turns: &[Turns]) {
        for lane in 0..usize::from(self.count) {
            let j = &mut joints[self.joints.0[lane] as usize];
            j.linear_impulse = self.linear_impulse.get(lane);
            let Some(turns) = turns.get(self.turns as usize) else { continue };
            j.motor_impulse = turns.motor_impulse.0[lane];
            j.lower_impulse = turns.lower_impulse.0[lane];
            j.upper_impulse = turns.upper_impulse.0[lane];
        }
    }

    #[inline(always)]
    fn push(&self, Bodies { a, b, .. }: &mut Bodies, (ra, rb): (V2W, V2W), p: V2W, axial: F4) {
        a.v = a.v - self.m_a * p;
        a.w -= self.i_a * (ra.cross(p) + axial);
        b.v = b.v + self.m_b * p;
        b.w += self.i_b * (rb.cross(p) + axial);
    }

    #[inline(always)]
    fn warm_start(&self, bodies: &mut Bodies) {
        let arms = (bodies.at_a.dq.rotate(self.anchor_a), bodies.at_b.dq.rotate(self.anchor_b));
        self.push(bodies, arms, self.linear_impulse, self.axial);
    }

    #[inline(always)]
    fn solve(&mut self, bodies: &mut Bodies, Timing { soft, .. }: Timing, use_bias: bool) {
        let Bodies { a, b, at_a, at_b } = bodies;
        let (ra, rb) = (at_a.dq.rotate(self.anchor_a), at_b.dq.rotate(self.anchor_b));
        let mut cdot = b.v + rb.turned(b.w) - a.v - ra.turned(a.w);
        let old = self.linear_impulse;
        let mut bias = V2W::default();
        let (mut mass_scale, mut impulse_scale) = (F4::ONE, F4::ZERO);
        if use_bias {
            bias = F4::splat(soft.bias_rate) * (at_b.dp - at_a.dp + rb - ra + self.delta_center);
            (mass_scale, impulse_scale) = (F4::splat(soft.mass_scale), F4::splat(soft.impulse_scale));
        }
        cdot = cdot + bias;
        let impulse = mass_scale.flipped() * self.point_mass(ra, rb, cdot) - impulse_scale * old;
        self.linear_impulse = old + impulse;
        a.v = a.v - self.m_a * impulse;
        a.w -= self.i_a * ra.cross(impulse);
        b.v = b.v + self.m_b * impulse;
        b.w += self.i_b * rb.cross(impulse);
    }

    #[inline(always)]
    fn point_mass(&self, ra: V2W, rb: V2W, b: V2W) -> V2W {
        let both = self.m_a + self.m_b;
        let k11 = both + ra.y * ra.y * self.i_a + rb.y * rb.y * self.i_b;
        let k12 = ra.y.flipped() * ra.x * self.i_a - rb.y * rb.x * self.i_b;
        let k22 = both + ra.x * ra.x * self.i_a + rb.x * rb.x * self.i_b;
        let det = k11 * k22 - k12 * k12;
        let det = (F4::ONE / det).or_zero(det);
        V2W { x: det * (k22 * b.x - k12 * b.y), y: det * (k11 * b.y - k12 * b.x) }
    }
}

pub(crate) fn axial_mass(i_a: f32, i_b: f32) -> f32 {
    let k = i_a + i_b;
    if k > 0.0 { 1.0 / k } else { 0.0 }
}

impl Turns {
    #[inline(always)]
    fn solve(&mut self, row: &mut RevoluteRow, bodies: &mut Bodies, timing: Timing, use_bias: bool) {
        let Bodies { a, b, at_a, at_b } = bodies;
        if usize::from(row.kind) & MOTOR != 0 {
            let old = self.motor_impulse;
            let impulse = self.axial_mass.flipped() * (b.w - a.w - self.motor_speed);
            let (next, most) = (old + impulse, self.most_motor);
            self.motor_impulse = F4(from_fn(|lane| joint_solver::clamp(next.0[lane], most.0[lane])));
            turn(row, a, b, self.motor_impulse - old);
        }
        if usize::from(row.kind) & LIMIT != 0 {
            self.solve_limits(row, a, b, (&at_a.dq, &at_b.dq), timing, use_bias);
        }
        row.axial = self.motor_impulse + self.lower_impulse - self.upper_impulse;
    }

    fn limit_terms(c: F4, Timing { soft, h }: Timing, use_bias: bool) -> (F4, F4, F4) {
        let (mut bias, mut mass_scale, mut impulse_scale) = (F4::ZERO, F4::ONE, F4::ZERO);
        for (lane, &c) in c.0.iter().enumerate() {
            if c > 0.0 {
                bias.0[lane] = c / h;
            } else if use_bias {
                bias.0[lane] = soft.bias_rate * c;
                mass_scale.0[lane] = soft.mass_scale;
                impulse_scale.0[lane] = soft.impulse_scale;
            }
        }
        (bias, mass_scale, impulse_scale)
    }

    fn solve_limits(
        &mut self,
        row: &RevoluteRow,
        a: &mut Motion,
        b: &mut Motion,
        (qa, qb): (&V2W, &V2W),
        timing: Timing,
        use_bias: bool,
    ) {
        let mut angle = F4::ZERO;
        for (lane, angle) in angle.0.iter_mut().enumerate() {
            *angle = self.delta_angle.0[lane] + relative_angle(qb.get(lane), qa.get(lane));
        }
        let old = self.lower_impulse;
        let (bias, mass_scale, impulse_scale) = Self::limit_terms(angle - self.lower, timing, use_bias);
        let impulse = self.axial_mass.flipped() * mass_scale * (b.w - a.w + bias) - impulse_scale * old;
        self.lower_impulse = (old + impulse).max_one_by_one(F4::ZERO);
        turn(row, a, b, self.lower_impulse - old);
        let old = self.upper_impulse;
        let (bias, mass_scale, impulse_scale) = Self::limit_terms(self.upper - angle, timing, use_bias);
        let impulse = self.axial_mass.flipped() * mass_scale * (a.w - b.w + bias) - impulse_scale * old;
        self.upper_impulse = (old + impulse).max_one_by_one(F4::ZERO);
        let change = self.upper_impulse - old;
        a.w += row.i_a * change;
        b.w -= row.i_b * change;
    }
}

#[inline(always)]
fn turn(row: &RevoluteRow, a: &mut Motion, b: &mut Motion, impulse: F4) {
    a.w -= row.i_a * impulse;
    b.w += row.i_b * impulse;
}
