use crate::contact_softness::ContactSoftness;
use crate::joints::{Joint, JointType};
use crate::math::{V2, cross, cross_sv, dot, left_perp, length, max, min, normalize, relative_angle, rotate};
use crate::types::BodyState;

#[derive(Clone, Copy)]
struct Motion {
    va: V2,
    wa: f32,
    vb: V2,
    wb: f32,
}

#[derive(Clone, Copy)]
struct Terms {
    bias: f32,
    mass_scale: f32,
    impulse_scale: f32,
}

impl Terms {
    const HARD: Self = Self { bias: 0.0, mass_scale: 1.0, impulse_scale: 0.0 };

    #[inline]
    fn soft(s: ContactSoftness, c: f32) -> Self {
        Self { bias: s.bias_rate * c, mass_scale: s.mass_scale, impulse_scale: s.impulse_scale }
    }

    #[inline]
    fn limit(j: &Joint, c: f32, use_bias: bool) -> Self {
        if c > 0.0 {
            Self { bias: c / j.h, ..Self::HARD }
        } else if use_bias {
            Self::soft(j.softness, c)
        } else {
            Self::HARD
        }
    }
}

impl Motion {
    #[inline]
    fn load(a: &BodyState, b: &BodyState) -> Self {
        Self { va: a.v, wa: a.w, vb: b.v, wb: b.w }
    }

    #[inline]
    fn store(self, states: &mut [BodyState], a: usize, b: usize) {
        states[a].v = self.va;
        states[a].w = self.wa;
        states[b].v = self.vb;
        states[b].w = self.wb;
    }

    #[inline]
    fn relative_velocity(&self, ra: V2, rb: V2) -> V2 {
        self.vb + cross_sv(self.wb, rb) - self.va - cross_sv(self.wa, ra)
    }

    #[inline]
    fn apply(&mut self, j: &Joint, ra: V2, rb: V2, impulse: V2) {
        self.va -= j.m_a * impulse;
        self.wa -= j.i_a * cross(ra, impulse);
        self.vb += j.m_b * impulse;
        self.wb += j.i_b * cross(rb, impulse);
    }

    #[inline]
    fn turn(&mut self, j: &Joint, impulse: f32) {
        self.wa -= j.i_a * impulse;
        self.wb += j.i_b * impulse;
    }
}

#[inline]
fn solve22(k11: f32, k12: f32, k22: f32, b: V2) -> V2 {
    let mut det = k11 * k22 - k12 * k12;
    if det != 0.0 {
        det = 1.0 / det;
    }
    V2::new(det * (k22 * b.x - k12 * b.y), det * (k11 * b.y - k12 * b.x))
}

#[inline]
fn clamp(x: f32, limit: f32) -> f32 {
    min(max(x, -limit), limit)
}

#[inline]
fn point_mass(j: &Joint, ra: V2, rb: V2, b: V2) -> V2 {
    let k11 = j.m_a + j.m_b + ra.y * ra.y * j.i_a + rb.y * rb.y * j.i_b;
    let k12 = -ra.y * ra.x * j.i_a - rb.y * rb.x * j.i_b;
    let k22 = j.m_a + j.m_b + ra.x * ra.x * j.i_a + rb.x * rb.x * j.i_b;
    solve22(k11, k12, k22, b)
}

pub fn warm_start(rows: &[Joint], active: &[i32], states: &mut [BodyState]) {
    for &i in active {
        let j = &rows[i as usize];
        let (a, b) = (j.body_a as usize, j.body_b as usize);
        let ra = rotate(states[a].dq, j.anchor_a);
        let rb = rotate(states[b].dq, j.anchor_b);
        let mut p = j.linear_impulse;
        let mut axial = 0.0;
        match j.kind {
            JointType::Revolute => axial = j.motor_impulse + j.lower_impulse - j.upper_impulse,
            JointType::Distance => {
                let d = states[b].dp - states[a].dp + j.delta_center + rb - ra;
                let axis = normalize(d);
                p = (j.linear_impulse.x + j.spring_impulse + j.lower_impulse - j.upper_impulse) * axis;
            }
            JointType::Weld | JointType::Motor | JointType::Mouse => axial = j.angular_impulse,
            JointType::Prismatic | JointType::Wheel => {
                warm_start_axis(j, states, ra, rb);
                continue;
            }
        }
        if j.kind != JointType::Mouse {
            states[a].v -= j.m_a * p;
            states[a].w -= j.i_a * (cross(ra, p) + axial);
        }
        states[b].v += j.m_b * p;
        states[b].w += j.i_b * (cross(rb, p) + axial);
    }
}

fn warm_start_axis(j: &Joint, states: &mut [BodyState], ra: V2, rb: V2) {
    let (a, b) = (j.body_a as usize, j.body_b as usize);
    let prismatic = j.kind == JointType::Prismatic;
    let axis = rotate(states[a].dq, j.axis_a);
    let perp = left_perp(axis);
    let d = states[b].dp - states[a].dp + j.delta_center + rb - ra;
    let motor = j.motor_impulse * if prismatic { 1.0 } else { 0.0 };
    let axial = j.spring_impulse + motor + j.lower_impulse - j.upper_impulse;
    let across = j.linear_impulse.x;
    let p = axial * axis + across * perp;
    let (a1, a2) = (cross(d + ra, axis), cross(rb, axis));
    let (s1, s2) = (cross(d + ra, perp), cross(rb, perp));
    let angular = if prismatic { j.angular_impulse } else { j.motor_impulse };
    states[a].v -= j.m_a * p;
    states[a].w -= j.i_a * (axial * a1 + across * s1 + angular);
    states[b].v += j.m_b * p;
    states[b].w += j.i_b * (axial * a2 + across * s2 + angular);
}

pub fn solve(rows: &mut [Joint], active: &[i32], states: &mut [BodyState], use_bias: bool) {
    for &i in active {
        let j = &mut rows[i as usize];
        match j.kind {
            JointType::Revolute => solve_revolute(j, use_bias, states),
            JointType::Distance => solve_distance(j, use_bias, states),
            JointType::Weld => solve_weld(j, use_bias, states),
            JointType::Mouse => solve_mouse(j, states),
            JointType::Motor => solve_motor(j, states),
            JointType::Prismatic | JointType::Wheel => solve_axis(j, use_bias, states),
        }
    }
}

fn point_constraint(
    j: &mut Joint,
    m: &mut Motion,
    (a, b): (&BodyState, &BodyState),
    soft: ContactSoftness,
    use_bias: bool,
) {
    let ra = rotate(a.dq, j.anchor_a);
    let rb = rotate(b.dq, j.anchor_b);
    let cdot = m.relative_velocity(ra, rb);
    let (mut bias, mut mass_scale, mut impulse_scale) = (V2::ZERO, 1.0, 0.0);
    if use_bias {
        let sep = b.dp - a.dp + rb - ra + j.delta_center;
        bias = soft.bias_rate * sep;
        mass_scale = soft.mass_scale;
        impulse_scale = soft.impulse_scale;
    }
    let solved = point_mass(j, ra, rb, cdot + bias);
    let impulse = -mass_scale * solved - impulse_scale * j.linear_impulse;
    j.linear_impulse += impulse;
    m.apply(j, ra, rb, impulse);
}

fn solve_revolute(j: &mut Joint, use_bias: bool, states: &mut [BodyState]) {
    let (a, b) = (j.body_a as usize, j.body_b as usize);
    let (sa, sb) = (states[a], states[b]);
    let mut m = Motion::load(&sa, &sb);
    let fixed_rotation = j.i_a + j.i_b == 0.0;
    if j.enable_motor && !fixed_rotation {
        let cdot = m.wb - m.wa - j.motor_speed;
        let impulse = -j.axial_mass * cdot;
        let old = j.motor_impulse;
        j.motor_impulse = clamp(old + impulse, j.h * j.max_motor_torque);
        m.turn(j, j.motor_impulse - old);
    }
    if j.enable_limit && !fixed_rotation {
        let joint_angle = j.delta_angle + relative_angle(sb.dq, sa.dq);
        let t = Terms::limit(j, joint_angle - j.lower, use_bias);
        let cdot = m.wb - m.wa;
        let impulse = -j.axial_mass * t.mass_scale * (cdot + t.bias) - t.impulse_scale * j.lower_impulse;
        let next = max(j.lower_impulse + impulse, 0.0);
        let change = next - j.lower_impulse;
        j.lower_impulse = next;
        m.turn(j, change);
        let t = Terms::limit(j, j.upper - joint_angle, use_bias);
        let cdot = m.wa - m.wb;
        let impulse = -j.axial_mass * t.mass_scale * (cdot + t.bias) - t.impulse_scale * j.upper_impulse;
        let next = max(j.upper_impulse + impulse, 0.0);
        let change = next - j.upper_impulse;
        j.upper_impulse = next;
        m.wa += j.i_a * change;
        m.wb -= j.i_b * change;
    }
    point_constraint(j, &mut m, (&sa, &sb), j.softness, use_bias);
    m.store(states, a, b);
}

fn solve_weld(j: &mut Joint, use_bias: bool, states: &mut [BodyState]) {
    let (a, b) = (j.body_a as usize, j.body_b as usize);
    let (sa, sb) = (states[a], states[b]);
    let mut m = Motion::load(&sa, &sb);
    let t = if use_bias || j.angular_hertz > 0.0 {
        Terms::soft(j.angular_softness, relative_angle(sb.dq, sa.dq) + j.delta_angle)
    } else {
        Terms::HARD
    };
    let cdot = m.wb - m.wa;
    let impulse = -j.axial_mass * t.mass_scale * (cdot + t.bias) - t.impulse_scale * j.angular_impulse;
    j.angular_impulse += impulse;
    m.turn(j, impulse);
    point_constraint(j, &mut m, (&sa, &sb), j.spring_softness, use_bias || j.linear_hertz > 0.0);
    m.store(states, a, b);
}

fn solve_distance(j: &mut Joint, use_bias: bool, states: &mut [BodyState]) {
    let (a, b) = (j.body_a as usize, j.body_b as usize);
    let (sa, sb) = (states[a], states[b]);
    let mut m = Motion::load(&sa, &sb);
    let ra = rotate(sa.dq, j.anchor_a);
    let rb = rotate(sb.dq, j.anchor_b);
    let d = sb.dp - sa.dp + j.delta_center + rb - ra;
    let len = length(d);
    let axis = normalize(d);
    let cra = cross(ra, axis);
    let crb = cross(rb, axis);
    let k = j.m_a + j.m_b + j.i_a * cra * cra + j.i_b * crb * crb;
    let axial_mass = if k > 0.0 { 1.0 / k } else { 0.0 };
    let solve = |t: Terms, cdot: f32, held: f32| {
        -t.mass_scale * axial_mass * (cdot + t.bias) - t.impulse_scale * held
    };
    if j.enable_spring && j.min_length < j.max_length {
        if j.hertz > 0.0 {
            let cdot = dot(axis, m.relative_velocity(ra, rb));
            let impulse = solve(Terms::soft(j.spring_softness, len - j.length), cdot, j.spring_impulse);
            j.spring_impulse += impulse;
            m.apply(j, ra, rb, impulse * axis);
        }
        if j.min_length > 0.0 || j.enable_limit {
            let t = Terms::limit(j, len - j.min_length, use_bias);
            let cdot = dot(axis, m.relative_velocity(ra, rb));
            let next = max(0.0, j.lower_impulse + solve(t, cdot, j.lower_impulse));
            let change = next - j.lower_impulse;
            j.lower_impulse = next;
            m.apply(j, ra, rb, change * axis);
        }
        if j.max_length < f32::MAX {
            let t = Terms::limit(j, j.max_length - len, use_bias);
            let cdot = -dot(axis, m.relative_velocity(ra, rb));
            let next = max(0.0, j.upper_impulse + solve(t, cdot, j.upper_impulse));
            let change = next - j.upper_impulse;
            j.upper_impulse = next;
            m.apply(j, ra, rb, -change * axis);
        }
    } else {
        let t = if use_bias { Terms::soft(j.softness, len - j.length) } else { Terms::HARD };
        let cdot = dot(axis, m.relative_velocity(ra, rb));
        let impulse = solve(t, cdot, j.linear_impulse.x);
        j.linear_impulse.x += impulse;
        m.apply(j, ra, rb, impulse * axis);
    }
    m.store(states, a, b);
}

fn solve_mouse(j: &mut Joint, states: &mut [BodyState]) {
    let state = &mut states[j.body_b as usize];
    let (mut v, mut w) = (state.v, state.w);
    let most = j.max_force * j.h;
    if j.i_b > 0.0 {
        let s = j.angular_softness;
        let impulse = s.mass_scale * (-w / j.i_b) - s.impulse_scale * j.angular_impulse;
        let old = j.angular_impulse;
        j.angular_impulse = clamp(old + impulse, most);
        w += j.i_b * (j.angular_impulse - old);
    }
    let rb = rotate(state.dq, j.anchor_b);
    let cdot = v + cross_sv(w, rb);
    let sep = state.dp + rb + j.delta_center;
    let s = j.spring_softness;
    let (mb, ib) = (j.m_b, j.i_b);
    let k11 = mb + ib * rb.y * rb.y;
    let k12 = -ib * rb.x * rb.y;
    let k22 = mb + ib * rb.x * rb.x;
    let solved = solve22(k11, k12, k22, cdot + s.bias_rate * sep);
    let impulse = held_impulse(j, -s.mass_scale * solved - s.impulse_scale * j.linear_impulse, most);
    v += mb * impulse;
    w += ib * cross(rb, impulse);
    state.v = v;
    state.w = w;
}

fn held_impulse(j: &mut Joint, impulse: V2, most: f32) -> V2 {
    let old = j.linear_impulse;
    j.linear_impulse += impulse;
    let l = length(j.linear_impulse);
    if l > most && l > 0.0 {
        j.linear_impulse *= most / l;
    }
    j.linear_impulse - old
}

fn solve_motor(j: &mut Joint, states: &mut [BodyState]) {
    let (a, b) = (j.body_a as usize, j.body_b as usize);
    let (sa, sb) = (states[a], states[b]);
    let mut m = Motion::load(&sa, &sb);
    let c = relative_angle(sb.dq, sa.dq) + j.delta_angle - j.angular_offset;
    let s = j.angular_softness;
    let cdot = m.wb - m.wa;
    let impulse = -j.axial_mass * s.mass_scale * (cdot + s.bias_rate * c) - s.impulse_scale * j.angular_impulse;
    let old = j.angular_impulse;
    j.angular_impulse = clamp(old + impulse, j.max_torque * j.h);
    m.turn(j, j.angular_impulse - old);
    let ra = rotate(sa.dq, j.anchor_a);
    let rb = rotate(sb.dq, j.anchor_b);
    let sep = sb.dp - sa.dp + rb - ra + j.delta_center - rotate(sa.dq, j.linear_offset);
    let s = j.spring_softness;
    let cdot = m.relative_velocity(ra, rb);
    let solved = point_mass(j, ra, rb, cdot + s.bias_rate * sep);
    let impulse = held_impulse(j, -s.mass_scale * solved - s.impulse_scale * j.linear_impulse, j.max_force * j.h);
    m.apply(j, ra, rb, impulse);
    m.store(states, a, b);
}

struct Axis {
    axis: V2,
    a1: f32,
    a2: f32,
    mass: f32,
}

impl Axis {
    #[inline]
    fn speed(&self, m: &Motion) -> f32 {
        dot(self.axis, m.vb - m.va) + self.a2 * m.wb - self.a1 * m.wa
    }

    #[inline]
    fn apply(&self, j: &Joint, m: &mut Motion, impulse: f32) {
        let p = impulse * self.axis;
        m.va -= j.m_a * p;
        m.wa -= j.i_a * impulse * self.a1;
        m.vb += j.m_b * p;
        m.wb += j.i_b * impulse * self.a2;
    }
}

fn solve_axis(j: &mut Joint, use_bias: bool, states: &mut [BodyState]) {
    let (a, b) = (j.body_a as usize, j.body_b as usize);
    let (sa, sb) = (states[a], states[b]);
    let mut m = Motion::load(&sa, &sb);
    let ra = rotate(sa.dq, j.anchor_a);
    let rb = rotate(sb.dq, j.anchor_b);
    let d = sb.dp - sa.dp + j.delta_center + rb - ra;
    let axis = rotate(sa.dq, j.axis_a);
    let translation = dot(axis, d);
    let (a1, a2) = (cross(d + ra, axis), cross(rb, axis));
    let k = j.m_a + j.m_b + j.i_a * a1 * a1 + j.i_b * a2 * a2;
    let along = Axis { axis, a1, a2, mass: if k > 0.0 { 1.0 / k } else { 0.0 } };
    if j.enable_spring && j.hertz > 0.0 {
        let s = j.spring_softness;
        let cdot = along.speed(&m);
        let bias = s.bias_rate * translation;
        let impulse = -along.mass * s.mass_scale * (cdot + bias) - s.impulse_scale * j.spring_impulse;
        j.spring_impulse += impulse;
        along.apply(j, &mut m, impulse);
    }
    if j.enable_motor {
        let prismatic = j.kind == JointType::Prismatic;
        let impulse = if prismatic {
            along.mass * (j.motor_speed - along.speed(&m))
        } else {
            -j.axial_mass * (m.wb - m.wa - j.motor_speed)
        };
        let old = j.motor_impulse;
        j.motor_impulse = clamp(old + impulse, j.max_motor_torque * j.h);
        let change = j.motor_impulse - old;
        if prismatic { along.apply(j, &mut m, change) } else { m.turn(j, change) }
    }
    if j.enable_limit {
        let t = Terms::limit(j, translation - j.lower, use_bias);
        let cdot = along.speed(&m);
        let impulse = -along.mass * t.mass_scale * (cdot + t.bias) - t.impulse_scale * j.lower_impulse;
        let next = max(j.lower_impulse + impulse, 0.0);
        let change = next - j.lower_impulse;
        j.lower_impulse = next;
        along.apply(j, &mut m, change);
        let t = Terms::limit(j, j.upper - translation, use_bias);
        let cdot = dot(axis, m.va - m.vb) + a1 * m.wa - a2 * m.wb;
        let impulse = -along.mass * t.mass_scale * (cdot + t.bias) - t.impulse_scale * j.upper_impulse;
        let next = max(j.upper_impulse + impulse, 0.0);
        let change = next - j.upper_impulse;
        j.upper_impulse = next;
        along.apply(j, &mut m, -change);
    }
    let perp = left_perp(axis);
    let across = Axis { axis: perp, a1: cross(d + ra, perp), a2: cross(rb, perp), mass: 0.0 };
    if j.kind == JointType::Prismatic {
        let turned = relative_angle(sb.dq, sa.dq) + j.delta_angle;
        hold_line_and_angle(j, &mut m, &across, V2::new(dot(perp, d), turned), use_bias);
    } else {
        hold_line(j, &mut m, &across, dot(perp, d), use_bias);
    }
    m.store(states, a, b);
}

fn hold_line_and_angle(j: &mut Joint, m: &mut Motion, across: &Axis, c: V2, use_bias: bool) {
    let (s1, s2) = (across.a1, across.a2);
    let cdot = V2::new(across.speed(m), m.wb - m.wa);
    let (mut bias, mut mass_scale, mut impulse_scale) = (V2::ZERO, 1.0, 0.0);
    if use_bias {
        bias = j.softness.bias_rate * c;
        mass_scale = j.softness.mass_scale;
        impulse_scale = j.softness.impulse_scale;
    }
    let k11 = j.m_a + j.m_b + j.i_a * s1 * s1 + j.i_b * s2 * s2;
    let k12 = j.i_a * s1 + j.i_b * s2;
    let mut k22 = j.i_a + j.i_b;
    if k22 == 0.0 {
        k22 = 1.0;
    }
    let solved = solve22(k11, k12, k22, cdot + bias);
    let old = V2::new(j.linear_impulse.x, j.angular_impulse);
    let impulse = -mass_scale * solved - impulse_scale * old;
    j.linear_impulse.x += impulse.x;
    j.angular_impulse += impulse.y;
    let p = impulse.x * across.axis;
    m.va -= j.m_a * p;
    m.wa -= j.i_a * (impulse.x * s1 + impulse.y);
    m.vb += j.m_b * p;
    m.wb += j.i_b * (impulse.x * s2 + impulse.y);
}

fn hold_line(j: &mut Joint, m: &mut Motion, across: &Axis, c: f32, use_bias: bool) {
    let k = j.m_a + j.m_b + j.i_a * across.a1 * across.a1 + j.i_b * across.a2 * across.a2;
    let mass = if k > 0.0 { 1.0 / k } else { 0.0 };
    let t = if use_bias { Terms::soft(j.softness, c) } else { Terms::HARD };
    let cdot = across.speed(m);
    let impulse = -t.mass_scale * mass * (cdot + t.bias) - t.impulse_scale * j.linear_impulse.x;
    j.linear_impulse.x += impulse;
    across.apply(j, m, impulse);
}
