use std::mem::{replace, size_of};
use std::ops::{Add, Mul, Sub};

use crate::joint_solver;
use crate::joints::{Joint, JointType};
use crate::lanes::{F4, I4, LANES, transpose};
use crate::math::{V2, relative_angle};
use crate::physics_world::body_flags::DYNAMIC;
use crate::types::BodyState;

const MOTOR: usize = 1;
const LIMIT: usize = 2;
const KINDS: usize = 4;

#[derive(Clone, Copy, Debug, Default)]
struct V2W {
    x: F4,
    y: F4,
}

impl V2W {
    #[inline(always)]
    fn set(&mut self, lane: usize, v: V2) {
        self.x.0[lane] = v.x;
        self.y.0[lane] = v.y;
    }

    #[inline(always)]
    fn get(&self, lane: usize) -> V2 {
        V2::new(self.x.0[lane], self.y.0[lane])
    }

    #[inline(always)]
    fn rotate(self, v: Self) -> Self {
        Self { x: self.x * v.x - self.y * v.y, y: self.y * v.x + self.x * v.y }
    }

    #[inline(always)]
    fn cross(self, v: Self) -> F4 {
        self.x * v.y - self.y * v.x
    }

    #[inline(always)]
    fn turned(self, speed: F4) -> Self {
        Self { x: speed.flipped() * self.y, y: speed * self.x }
    }
}

impl Add for V2W {
    type Output = Self;

    #[inline(always)]
    fn add(self, v: Self) -> Self {
        Self { x: self.x + v.x, y: self.y + v.y }
    }
}

impl Sub for V2W {
    type Output = Self;

    #[inline(always)]
    fn sub(self, v: Self) -> Self {
        Self { x: self.x - v.x, y: self.y - v.y }
    }
}

impl Mul<V2W> for F4 {
    type Output = V2W;

    #[inline(always)]
    fn mul(self, v: V2W) -> V2W {
        V2W { x: self * v.x, y: self * v.y }
    }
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

impl Motion {
    #[inline(always)]
    fn gather(states: &[BodyState], ids: I4) -> Self {
        let row = |i: i32| {
            let s = &states[i as usize];
            F4([s.v.x, s.v.y, s.w, f32::from_bits(s.flags)])
        };
        let [a, b, c, d] = ids.0;
        let [x, y, w, flags] = transpose([row(a), row(b), row(c), row(d)]);
        Self { v: V2W { x, y }, w, flags }
    }

    #[inline(always)]
    fn scatter(self, states: &mut [BodyState], ids: I4, moves: u32, fixed: u32) {
        let mut writes = moves;
        if fixed != 0 {
            for lane in 0..LANES {
                let finite = self.v.x.0[lane] * 0.0 + self.v.y.0[lane] * 0.0 + self.w.0[lane] * 0.0 == 0.0;
                writes |= (fixed >> lane & u32::from(!finite)) << lane;
            }
        }
        let rows = transpose([self.v.x, self.v.y, self.w, self.flags]);
        for (lane, F4([x, y, w, flags])) in rows.into_iter().enumerate() {
            if writes & (1 << lane) != 0 {
                let s = &mut states[ids.0[lane] as usize];
                s.v = V2::new(x, y);
                s.w = w;
                s.flags = flags.to_bits();
            }
        }
    }
}

impl Place {
    #[inline(always)]
    fn gather(states: &[BodyState], ids: I4) -> Self {
        let row = |i: i32| {
            let s = &states[i as usize];
            F4([s.dp.x, s.dp.y, s.dq.x, s.dq.y])
        };
        let [a, b, c, d] = ids.0;
        let [px, py, qx, qy] = transpose([row(a), row(b), row(c), row(d)]);
        Self { dp: V2W { x: px, y: py }, dq: V2W { x: qx, y: qy } }
    }
}

#[derive(Debug, Default)]
struct RevoluteRow {
    a: I4,
    b: I4,
    joints: I4,
    moves_a: u32,
    moves_b: u32,
    fixed_a: u32,
    fixed_b: u32,
    kind: usize,
    count: usize,
    anchor_a: V2W,
    anchor_b: V2W,
    delta_center: V2W,
    m_a: F4,
    i_a: F4,
    m_b: F4,
    i_b: F4,
    bias_rate: F4,
    mass_scale: F4,
    impulse_scale: F4,
    axial_mass: F4,
    motor_speed: F4,
    most_motor: F4,
    delta_angle: F4,
    lower: F4,
    upper: F4,
    h: F4,
    linear_impulse: V2W,
    motor_impulse: F4,
    lower_impulse: F4,
    upper_impulse: F4,
}

impl RevoluteRow {
    fn new(joints: &[Joint], states: &[BodyState], ids: &[i32], kind: usize) -> Self {
        let mut row = Self { kind, count: ids.len(), ..Self::default() };
        for lane in 0..LANES {
            let real = lane < ids.len();
            let id = ids[if real { lane } else { 0 }];
            let j = &joints[id as usize];
            row.joints.0[lane] = id;
            row.a.0[lane] = j.body_a;
            row.b.0[lane] = j.body_b;
            let moves_a = moves(j.m_a, j.i_a, &states[j.body_a as usize]);
            let moves_b = moves(j.m_b, j.i_b, &states[j.body_b as usize]);
            row.moves_a |= u32::from(real && moves_a) << lane;
            row.moves_b |= u32::from(real && moves_b) << lane;
            row.fixed_a |= u32::from(real && !moves_a) << lane;
            row.fixed_b |= u32::from(real && !moves_b) << lane;
            row.anchor_a.set(lane, j.anchor_a);
            row.anchor_b.set(lane, j.anchor_b);
            row.delta_center.set(lane, j.delta_center);
            row.m_a.0[lane] = j.m_a;
            row.i_a.0[lane] = j.i_a;
            row.m_b.0[lane] = j.m_b;
            row.i_b.0[lane] = j.i_b;
            row.bias_rate.0[lane] = j.softness.bias_rate;
            row.mass_scale.0[lane] = j.softness.mass_scale;
            row.impulse_scale.0[lane] = j.softness.impulse_scale;
            row.axial_mass.0[lane] = j.axial_mass;
            row.motor_speed.0[lane] = j.motor_speed;
            row.most_motor.0[lane] = j.h * j.max_motor_torque;
            row.delta_angle.0[lane] = j.delta_angle;
            row.lower.0[lane] = j.lower;
            row.upper.0[lane] = j.upper;
            row.h.0[lane] = j.h;
            row.linear_impulse.set(lane, j.linear_impulse);
            row.motor_impulse.0[lane] = j.motor_impulse;
            row.lower_impulse.0[lane] = j.lower_impulse;
            row.upper_impulse.0[lane] = j.upper_impulse;
        }
        row
    }

    fn store(&self, joints: &mut [Joint]) {
        for lane in 0..self.count {
            let j = &mut joints[self.joints.0[lane] as usize];
            j.linear_impulse = self.linear_impulse.get(lane);
            j.motor_impulse = self.motor_impulse.0[lane];
            j.lower_impulse = self.lower_impulse.0[lane];
            j.upper_impulse = self.upper_impulse.0[lane];
        }
    }

    #[inline(always)]
    fn push(&self, a: &mut Motion, b: &mut Motion, (ra, rb): (V2W, V2W), p: V2W, axial: F4) {
        a.v = a.v - self.m_a * p;
        a.w -= self.i_a * (ra.cross(p) + axial);
        b.v = b.v + self.m_b * p;
        b.w += self.i_b * (rb.cross(p) + axial);
    }

    fn warm_start(&self, states: &mut [BodyState]) {
        let (mut a, mut b) = (Motion::gather(states, self.a), Motion::gather(states, self.b));
        let ra = Place::gather(states, self.a).dq.rotate(self.anchor_a);
        let rb = Place::gather(states, self.b).dq.rotate(self.anchor_b);
        let axial = self.motor_impulse + self.lower_impulse - self.upper_impulse;
        self.push(&mut a, &mut b, (ra, rb), self.linear_impulse, axial);
        a.scatter(states, self.a, self.moves_a, self.fixed_a);
        b.scatter(states, self.b, self.moves_b, self.fixed_b);
    }

    fn solve(&mut self, states: &mut [BodyState], use_bias: bool) {
        let (mut a, mut b) = (Motion::gather(states, self.a), Motion::gather(states, self.b));
        let (pa, pb) = (Place::gather(states, self.a), Place::gather(states, self.b));
        if self.kind & MOTOR != 0 {
            let old = self.motor_impulse;
            let impulse = self.axial_mass.flipped() * (b.w - a.w - self.motor_speed);
            self.motor_impulse = (old + impulse).clamp(self.most_motor.flipped(), self.most_motor);
            self.turn(&mut a, &mut b, self.motor_impulse - old);
        }
        if self.kind & LIMIT != 0 {
            self.solve_limits(&mut a, &mut b, &pa.dq, &pb.dq, use_bias);
        }
        let (ra, rb) = (pa.dq.rotate(self.anchor_a), pb.dq.rotate(self.anchor_b));
        let mut cdot = b.v + rb.turned(b.w) - a.v - ra.turned(a.w);
        let old = self.linear_impulse;
        if use_bias {
            cdot = cdot + self.bias_rate * (pb.dp - pa.dp + rb - ra + self.delta_center);
        } else {
            cdot = cdot + V2W::default();
        }
        let solved = self.point_mass(ra, rb, cdot);
        let (mass_scale, impulse_scale) =
            if use_bias { (self.mass_scale, self.impulse_scale) } else { (F4::ONE, F4::ZERO) };
        let impulse = mass_scale.flipped() * solved - impulse_scale * old;
        self.linear_impulse = old + impulse;
        a.v = a.v - self.m_a * impulse;
        a.w -= self.i_a * ra.cross(impulse);
        b.v = b.v + self.m_b * impulse;
        b.w += self.i_b * rb.cross(impulse);
        a.scatter(states, self.a, self.moves_a, self.fixed_a);
        b.scatter(states, self.b, self.moves_b, self.fixed_b);
    }

    #[inline(always)]
    fn turn(&self, a: &mut Motion, b: &mut Motion, impulse: F4) {
        a.w -= self.i_a * impulse;
        b.w += self.i_b * impulse;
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

    fn limit_terms(&self, c: F4, use_bias: bool) -> (F4, F4, F4) {
        let (mut bias, mut mass_scale, mut impulse_scale) = (F4::ZERO, F4::ONE, F4::ZERO);
        for lane in 0..LANES {
            if c.0[lane] > 0.0 {
                bias.0[lane] = c.0[lane] / self.h.0[lane];
            } else if use_bias {
                bias.0[lane] = self.bias_rate.0[lane] * c.0[lane];
                mass_scale.0[lane] = self.mass_scale.0[lane];
                impulse_scale.0[lane] = self.impulse_scale.0[lane];
            }
        }
        (bias, mass_scale, impulse_scale)
    }

    fn solve_limits(&mut self, a: &mut Motion, b: &mut Motion, qa: &V2W, qb: &V2W, use_bias: bool) {
        let mut angle = F4::ZERO;
        for (lane, angle) in angle.0.iter_mut().enumerate() {
            *angle = self.delta_angle.0[lane] + relative_angle(qb.get(lane), qa.get(lane));
        }
        let old = self.lower_impulse;
        let (bias, mass_scale, impulse_scale) = self.limit_terms(angle - self.lower, use_bias);
        let impulse = self.axial_mass.flipped() * mass_scale * (b.w - a.w + bias) - impulse_scale * old;
        self.lower_impulse = (old + impulse).max(F4::ZERO);
        self.turn(a, b, self.lower_impulse - old);
        let old = self.upper_impulse;
        let (bias, mass_scale, impulse_scale) = self.limit_terms(self.upper - angle, use_bias);
        let impulse = self.axial_mass.flipped() * mass_scale * (a.w - b.w + bias) - impulse_scale * old;
        self.upper_impulse = (old + impulse).max(F4::ZERO);
        let change = self.upper_impulse - old;
        a.w += self.i_a * change;
        b.w -= self.i_b * change;
    }
}

fn moves(inv_mass: f32, inv_i: f32, state: &BodyState) -> bool {
    let changes = |x: f32| !x.is_finite() || (x + 0.0).to_bits() != x.to_bits();
    let pushed = inv_mass != 0.0 || inv_i != 0.0 || state.flags & DYNAMIC != 0;
    pushed || changes(state.v.x) || changes(state.v.y) || changes(state.w)
}

fn row_kind(j: &Joint) -> Option<usize> {
    let turns = j.i_a + j.i_b != 0.0;
    let motor = if j.enable_motor && turns { MOTOR } else { 0 };
    let limit = if j.enable_limit && turns { LIMIT } else { 0 };
    (j.kind == JointType::Revolute).then_some(motor | limit)
}

#[derive(Debug, Default)]
pub struct JointPlan {
    last: Vec<u32>,
    ends: Vec<u32>,
    levels: Vec<u32>,
    sorted: Vec<i32>,
    steps: Vec<i32>,
    rows: Vec<RevoluteRow>,
    fixed: Vec<i32>,
    speeds: Vec<(V2, f32)>,
    impulses: Vec<Impulses>,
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

impl JointPlan {
    pub fn bytes(&self) -> usize {
        let words = self.last.capacity() + self.ends.capacity() + self.levels.capacity();
        (words + self.sorted.capacity() + self.steps.capacity()) * 4
            + self.rows.capacity() * size_of::<RevoluteRow>()
            + self.fixed.capacity() * 4
            + self.speeds.capacity() * size_of::<(V2, f32)>()
            + self.impulses.capacity() * size_of::<Impulses>()
    }

    pub fn plan(&mut self, active: &[i32], joints: &[Joint], states: &[BodyState]) {
        self.steps.clear();
        self.rows.clear();
        self.fixed.clear();
        if active.is_empty() {
            return;
        }
        self.sort(active, joints, states);
        let mut start = 0;
        for level in 0..self.ends.len() {
            let end = self.ends[level] as usize;
            let mut waiting = [[0; LANES]; KINDS];
            let mut counts = [0; KINDS];
            for &i in &self.sorted[start..end] {
                let Some(kind) = row_kind(&joints[i as usize]) else {
                    self.steps.push(!i);
                    continue;
                };
                waiting[kind][counts[kind]] = i;
                counts[kind] += 1;
                if counts[kind] == LANES {
                    self.steps.push(self.rows.len() as i32);
                    self.rows.push(RevoluteRow::new(joints, states, &waiting[kind], kind));
                    counts[kind] = 0;
                }
            }
            for (kind, &count) in counts.iter().enumerate() {
                match count {
                    0 => {}
                    1 => self.steps.push(!waiting[kind][0]),
                    _ => {
                        self.steps.push(self.rows.len() as i32);
                        self.rows.push(RevoluteRow::new(joints, states, &waiting[kind][..count], kind));
                    }
                }
            }
            start = end;
        }
    }

    fn sort(&mut self, active: &[i32], joints: &[Joint], states: &[BodyState]) {
        self.last.clear();
        self.last.resize(states.len(), 0);
        self.levels.clear();
        self.ends.clear();
        for &i in active {
            let j = &joints[i as usize];
            let (a, b) = (j.body_a as usize, j.body_b as usize);
            let (moves_a, moves_b) = (moves(j.m_a, j.i_a, &states[a]), moves(j.m_b, j.i_b, &states[b]));
            let after = |body: usize, moves: bool| if moves { self.last[body] } else { 0 };
            let level = after(a, moves_a).max(after(b, moves_b));
            for (body, moves) in [(a, moves_a), (b, moves_b)] {
                if !moves && self.last[body] == 0 {
                    self.fixed.push(body as i32);
                }
                self.last[body] = level + 1;
            }
            if level as usize == self.ends.len() {
                self.ends.push(0);
            }
            self.ends[level as usize] += 1;
            self.levels.push(level);
        }
        let mut start = 0;
        for end in &mut self.ends {
            start += replace(end, start);
        }
        self.sorted.clear();
        self.sorted.resize(active.len(), 0);
        for (&i, &level) in active.iter().zip(&self.levels) {
            let at = &mut self.ends[level as usize];
            self.sorted[*at as usize] = i;
            *at += 1;
        }
    }

    pub fn warm_start(&self, joints: &[Joint], states: &mut [BodyState]) {
        for &step in &self.steps {
            if step < 0 {
                joint_solver::warm_start(&joints[!step as usize], states);
            } else {
                self.rows[step as usize].warm_start(states);
            }
        }
    }

    pub fn solve(&mut self, joints: &mut [Joint], states: &mut [BodyState], use_bias: bool) {
        for &step in &self.steps {
            if step < 0 {
                joint_solver::solve(&mut joints[!step as usize], states, use_bias);
            } else {
                self.rows[step as usize].solve(states, use_bias);
            }
        }
    }

    pub fn save(&mut self, joints: &[Joint], states: &[BodyState]) {
        self.speeds.clear();
        self.impulses.clear();
        if self.fixed.is_empty() {
            return;
        }
        self.speeds.extend(states.iter().map(|state| (state.v, state.w)));
        self.impulses.extend(self.steps.iter().filter(|step| **step < 0).map(|step| {
            let j = &joints[!step as usize];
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

    pub fn needs_the_first_order(&self, states: &[BodyState]) -> bool {
        self.fixed.iter().any(|&i| {
            let state = &states[i as usize];
            !(state.v.x.is_finite() && state.v.y.is_finite() && state.w.is_finite())
        })
    }

    pub fn go_back(&mut self, active: &[i32], joints: &mut [Joint], states: &mut [BodyState]) {
        for (state, &(v, w)) in states.iter_mut().zip(&self.speeds) {
            (state.v, state.w) = (v, w);
        }
        for (step, saved) in self.steps.iter().filter(|step| **step < 0).zip(&self.impulses) {
            let j = &mut joints[!step as usize];
            j.linear_impulse = saved.linear;
            j.angular_impulse = saved.angular;
            j.spring_impulse = saved.spring;
            j.motor_impulse = saved.motor;
            j.lower_impulse = saved.lower;
            j.upper_impulse = saved.upper;
        }
        self.rows.clear();
        self.fixed.clear();
        self.steps.clear();
        self.steps.extend(active.iter().map(|i| !i));
    }

    pub fn store(&self, joints: &mut [Joint]) {
        self.rows.iter().for_each(|row| row.store(joints));
    }
}
