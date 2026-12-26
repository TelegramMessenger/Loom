use crate::collision::ManifoldPoint;
use crate::contact_coloring::ContactColoring;
use crate::contact_softness::ContactSoftness;
use crate::lanes::{F4, I4, LANES, mad, nmad, step, transpose};
use crate::math::{V2, cross, cross_sv, dot, right_perp};
use crate::physics_world::body_flags::DYNAMIC;
use crate::types::{BodySim, BodyState, Contact};

const ROLLING: u32 = 1;
const RESTITUTION: u32 = 2;
const TWO_POINTS: u32 = 4;

#[derive(Clone, Copy, Debug, Default)]
pub struct PointW {
    pub ax: F4,
    pub ay: F4,
    pub bx: F4,
    pub by: F4,
    pub base: F4,
    pub rel_v: F4,
    pub n_imp: F4,
    pub t_imp: F4,
    pub max_n: F4,
    pub n_mass: F4,
    pub t_mass: F4,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Masses {
    pub m_a: F4,
    pub i_a: F4,
    pub m_b: F4,
    pub i_b: F4,
}

#[derive(Clone, Copy, Debug)]
pub struct Bundle {
    pub a: I4,
    pub b: I4,
    pub contact: I4,
    pub write_a: u32,
    pub write_b: u32,
    pub flags: u32,
    pub point: usize,
    pub nx: F4,
    pub ny: F4,
    pub friction: F4,
    pub restitution: F4,
    pub roll_res: F4,
    pub roll_mass: F4,
    pub roll_imp: F4,
    pub masses: Masses,
    pub bias_rate: F4,
    pub mass_scale: F4,
    pub impulse_scale: F4,
}

impl Default for Bundle {
    fn default() -> Self {
        Self {
            a: I4::default(),
            b: I4::default(),
            contact: I4([-1; LANES]),
            write_a: 0,
            write_b: 0,
            flags: 0,
            point: 0,
            nx: F4::ZERO,
            ny: F4::ZERO,
            friction: F4::ZERO,
            restitution: F4::ZERO,
            roll_res: F4::ZERO,
            roll_mass: F4::ZERO,
            roll_imp: F4::ZERO,
            masses: Masses::default(),
            bias_rate: F4::ZERO,
            mass_scale: F4::ZERO,
            impulse_scale: F4::ZERO,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct VelW {
    pub vx: F4,
    pub vy: F4,
    pub w: F4,
    pub flags: F4,
}

#[derive(Clone, Copy, Debug)]
pub struct DeltaW {
    pub dpx: F4,
    pub dpy: F4,
    pub dqc: F4,
    pub dqs: F4,
}

#[inline]
pub fn gather_velocities(states: &[BodyState], indices: I4) -> VelW {
    let [vx, vy, w, flags] = transpose(indices.0.map(|i| {
        let s = &states[i as usize];
        F4([s.v.x, s.v.y, s.w, f32::from_bits(s.flags)])
    }));
    VelW { vx, vy, w, flags }
}

#[inline]
pub fn gather_deltas(states: &[BodyState], indices: I4) -> DeltaW {
    let [dpx, dpy, dqc, dqs] = transpose(indices.0.map(|i| {
        let s = &states[i as usize];
        F4([s.dp.x, s.dp.y, s.dq.x, s.dq.y])
    }));
    DeltaW { dpx, dpy, dqc, dqs }
}

#[inline]
pub fn scatter_velocities(states: &mut [BodyState], indices: I4, mask: u32, v: VelW) {
    for (lane, row) in transpose([v.vx, v.vy, v.w, v.flags]).into_iter().enumerate() {
        if mask & (1 << lane) != 0 {
            let s = &mut states[indices.0[lane] as usize];
            let [vx, vy, w, flags] = row.0;
            s.v = V2::new(vx, vy);
            s.w = w;
            s.flags = flags.to_bits();
        }
    }
}

#[derive(Clone, Copy)]
pub struct PrepareParams {
    pub soft: ContactSoftness,
    pub static_soft: ContactSoftness,
}

impl Bundle {
    #[inline]
    fn point_range(&self) -> std::ops::Range<usize> {
        let count = if self.flags & TWO_POINTS != 0 { 2 } else { 1 };
        self.point..self.point + count
    }
}

pub fn prepare_bundles(
    states: &[BodyState],
    sims: &[BodySim],
    contacts: &[Contact],
    coloring: &ContactColoring,
    bundles: &mut [Bundle],
    points: &mut [PointW],
    params: PrepareParams,
) {
    for (k, (bundle, slots)) in bundles.iter_mut().zip(coloring.slots().chunks_exact(LANES)).enumerate() {
        let (point, count) = coloring.span(k);
        let two_points = count == 2;
        *bundle = Bundle { point, flags: if two_points { TWO_POINTS } else { 0 }, ..Bundle::default() };
        let ps = &mut points[bundle.point_range()];
        ps.fill(PointW::default());
        let first = &contacts[slots[0] as usize];
        for (j, ci) in slots.iter().copied().enumerate() {
            if ci < 0 {
                bundle.a.0[j] = first.body_a;
                bundle.b.0[j] = first.body_b;
                continue;
            }
            let c = &contacts[ci as usize];
            let a = c.body_a as usize;
            let b = c.body_b as usize;
            bundle.a.0[j] = c.body_a;
            bundle.b.0[j] = c.body_b;
            bundle.contact.0[j] = ci;
            if states[a].flags & DYNAMIC != 0 {
                bundle.write_a |= 1 << j;
            }
            if states[b].flags & DYNAMIC != 0 {
                bundle.write_b |= 1 << j;
            }
            let BodySim { inv_mass: ma, inv_i: ia, .. } = sims[a];
            let BodySim { inv_mass: mb, inv_i: ib, .. } = sims[b];
            bundle.masses.m_a.0[j] = ma;
            bundle.masses.i_a.0[j] = ia;
            bundle.masses.m_b.0[j] = mb;
            bundle.masses.i_b.0[j] = ib;
            let s = if ma == 0.0 || mb == 0.0 { params.static_soft } else { params.soft };
            bundle.bias_rate.0[j] = s.bias_rate;
            bundle.mass_scale.0[j] = s.mass_scale;
            bundle.impulse_scale.0[j] = s.impulse_scale;
            let n = c.manifold.normal;
            let t = right_perp(n);
            bundle.nx.0[j] = n.x;
            bundle.ny.0[j] = n.y;
            bundle.friction.0[j] = c.friction;
            if c.restitution > 0.0 {
                bundle.restitution.0[j] = c.restitution;
                bundle.flags |= RESTITUTION;
            }
            if c.rolling_resistance > 0.0 {
                bundle.roll_res.0[j] = c.rolling_resistance;
                let kr = ia + ib;
                bundle.roll_mass.0[j] = if kr > 0.0 { 1.0 / kr } else { 0.0 };
                bundle.flags |= ROLLING;
            }
            let prep = |mp: &ManifoldPoint, p: &mut PointW| {
                let ra = mp.anchor_a;
                let rb = mp.anchor_b;
                p.ax.0[j] = ra.x;
                p.ay.0[j] = ra.y;
                p.bx.0[j] = rb.x;
                p.by.0[j] = rb.y;
                p.n_imp.0[j] = mp.normal_impulse;
                p.t_imp.0[j] = mp.tangent_impulse;
                p.base.0[j] = mp.separation - dot(rb - ra, n);
                let mass = |axis| {
                    let ca = cross(ra, axis);
                    let cb = cross(rb, axis);
                    let k = ma + mb + ia * ca * ca + ib * cb * cb;
                    if k > 0.0 { 1.0 / k } else { 0.0 }
                };
                p.n_mass.0[j] = mass(n);
                p.t_mass.0[j] = mass(t);
                let va = &states[a];
                let vb = &states[b];
                p.rel_v.0[j] = dot(n, vb.v + cross_sv(vb.w, rb) - va.v - cross_sv(va.w, ra));
            };
            prep(&c.manifold.p0, &mut ps[0]);
            if two_points && c.manifold.count > 1 {
                prep(&c.manifold.p1, &mut ps[1]);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::physics_buffer::PhysicsBuffer;
    use crate::physics_world::body_flags::AWAKE;
    use crate::physics_world::contact_flags::TOUCHING;

    fn prepare(states: &[BodyState; 2], contact: Contact) -> ([Bundle; 1], [PointW; 2]) {
        let sims = [BodySim::default(), BodySim { inv_mass: 1.0, inv_i: 1.0, ..BodySim::default() }];
        let params = PrepareParams {
            soft: ContactSoftness { bias_rate: 0.0, mass_scale: 0.5, impulse_scale: 0.5 },
            static_soft: ContactSoftness { bias_rate: 8.0, mass_scale: 1.0, impulse_scale: 0.0 },
        };
        let mut contacts = [Contact { flags: TOUCHING, ..contact }];
        let mut coloring = ContactColoring::default();
        let mut solved = PhysicsBuffer::default();
        coloring.color(&mut contacts, states, &mut solved, TOUCHING, |c, _| c.manifold.count as usize);
        let mut bundles = [Bundle::default()];
        let mut points = [PointW::default(); 2];
        prepare_bundles(states, &sims, &contacts, &coloring, &mut bundles, &mut points, params);
        (bundles, points)
    }

    #[test]
    fn scatter_masks_duplicate_indices_and_keeps_flag_bits() {
        let mut states = [BodyState::default(); 2];
        states[1].flags = 0x7fc0_1234;
        states[1].dp = V2::new(2.0, -1.0);
        let ids = I4([0, 1, 1, 0]);
        let mut v = gather_velocities(&states, ids);
        v.vx = F4([1.0, 2.0, 3.0, 4.0]);
        scatter_velocities(&mut states, ids, 2, v);
        assert_eq!(states[0], BodyState::default());
        assert_eq!(states[1].v.x, 2.0);
        assert_eq!(states[1].flags, 0x7fc0_1234);
        assert_eq!(gather_deltas(&states, ids).dpx, F4([0.0, 2.0, 2.0, 0.0]));
    }

    #[test]
    fn warm_start_applies_both_cached_impulses() {
        let mut states = [BodyState::default(); 2];
        states[1].flags = AWAKE | DYNAMIC;
        let mut c = Contact { body_b: 1, ..Contact::default() };
        c.manifold.normal = V2::new(0.0, 1.0);
        c.manifold.count = 2;
        c.manifold.p0.normal_impulse = 2.0;
        c.manifold.p0.tangent_impulse = -0.5;
        c.manifold.p1.anchor_b = V2::new(-1.0, 0.0);
        c.manifold.p1.normal_impulse = 1.0;
        let (bundles, points) = prepare(&states, c);
        assert_eq!(bundles[0].write_b, 1);
        assert_eq!(points[1].n_mass.0[0], 0.5);
        warm_start(&mut states, &bundles, &points);
        assert_eq!(states[1].v, V2::new(-0.5, 3.0));
        assert_eq!(states[1].w, -1.0);
    }

    #[test]
    fn bias_relaxation_and_restitution_at_threshold() {
        let mut states = [BodyState::default(); 2];
        states[1].flags = AWAKE | DYNAMIC;
        states[1].v = V2::new(3.0, -4.0);
        states[1].w = 2.0;
        let mut contacts = [Contact {
            body_b: 1,
            friction: 0.5,
            restitution: 0.5,
            rolling_resistance: 0.25,
            ..Contact::default()
        }];
        let m = &mut contacts[0].manifold;
        m.normal = V2::new(0.0, 1.0);
        m.count = 1;
        m.p0.separation = -0.25;
        let (mut bundles, mut points) = prepare(&states, contacts[0]);
        solve(&mut states, &mut bundles, &mut points, 60.0, 1.0, true);
        assert_eq!(states[1].v, V2::new(0.5, 1.0));
        assert_eq!(states[1].w, 0.75);
        relax(&mut states, &mut bundles, &mut points, 60.0);
        assert_eq!(states[1].v, V2::new(1.0, 0.0));
        assert_eq!(states[1].w, 1.0);
        restitution(&mut states, &bundles, &mut points, 4.0);
        assert_eq!(states[1].v.y.to_bits(), 2.0_f32.to_bits());
        store_bundles(&mut contacts, &bundles, &points);
        let p = contacts[0].manifold.p0;
        assert_eq!(p.normal_impulse, 6.0);
        assert_eq!(p.tangent_impulse, -2.0);
        assert_eq!(p.max_normal_impulse, 5.0);
    }
}

#[inline]
fn apply_impulse(a: &mut VelW, b: &mut VelW, p: &PointW, px: F4, py: F4, m: &Masses) {
    a.vx = nmad(m.m_a, px, a.vx);
    a.vy = nmad(m.m_a, py, a.vy);
    a.w = nmad(m.i_a, nmad(p.ay, px, p.ax * py), a.w);
    b.vx = mad(m.m_b, px, b.vx);
    b.vy = mad(m.m_b, py, b.vy);
    b.w = mad(m.i_b, nmad(p.by, px, p.bx * py), b.w);
}

pub fn warm_start(states: &mut [BodyState], bundles: &[Bundle], points: &[PointW]) {
    for c in bundles {
        let mut a = gather_velocities(states, c.a);
        let mut b = gather_velocities(states, c.b);
        for p in &points[c.point_range()] {
            let px = mad(p.n_imp, c.nx, p.t_imp * c.ny);
            let py = nmad(p.t_imp, c.nx, p.n_imp * c.ny);
            apply_impulse(&mut a, &mut b, p, px, py, &c.masses);
        }
        if c.flags & ROLLING != 0 {
            a.w = nmad(c.masses.i_a, c.roll_imp, a.w);
            b.w = mad(c.masses.i_b, c.roll_imp, b.w);
        }
        scatter_velocities(states, c.a, c.write_a, a);
        scatter_velocities(states, c.b, c.write_b, b);
    }
}

pub fn store_bundles(contacts: &mut [Contact], bundles: &[Bundle], points: &[PointW]) {
    for c in bundles {
        let ps = &points[c.point_range()];
        for (lane, ci) in c.contact.0.into_iter().enumerate() {
            if ci < 0 {
                continue;
            }
            let m = &mut contacts[ci as usize].manifold;
            let store = |mp: &mut ManifoldPoint, p: &PointW| {
                mp.normal_impulse = p.n_imp.0[lane];
                mp.tangent_impulse = p.t_imp.0[lane];
                mp.max_normal_impulse = p.max_n.0[lane];
            };
            store(&mut m.p0, &ps[0]);
            if ps.len() == 2 && m.count > 1 {
                store(&mut m.p1, &ps[1]);
            }
        }
    }
}

#[inline]
fn relative_velocity(a: &VelW, b: &VelW, p: &PointW) -> (F4, F4) {
    (
        nmad(b.w, p.by, b.vx) - nmad(a.w, p.ay, a.vx),
        mad(b.w, p.bx, b.vy) - mad(a.w, p.ax, a.vy),
    )
}

#[inline]
fn apply_normal(a: &mut VelW, b: &mut VelW, p: &mut PointW, c: &Bundle, next: F4) {
    let applied = next - p.n_imp;
    p.n_imp = next;
    p.max_n = p.max_n.max(applied);
    apply_impulse(a, b, p, applied * c.nx, applied * c.ny, &c.masses);
}

pub fn solve(
    states: &mut [BodyState],
    bundles: &mut [Bundle],
    points: &mut [PointW],
    inv_h: f32,
    max_bias: f32,
    use_bias: bool,
) {
    let neg_max_bias = F4::splat(-max_bias);
    let inv_h = F4::splat(inv_h);
    for c in bundles {
        let mut a = gather_velocities(states, c.a);
        let mut b = gather_velocities(states, c.b);
        let da = gather_deltas(states, c.a);
        let db = gather_deltas(states, c.b);
        let dpx = db.dpx - da.dpx;
        let dpy = db.dpy - da.dpy;
        let bias_rate = if use_bias { c.bias_rate } else { F4::ZERO };
        let mass_scale = if use_bias { c.mass_scale } else { F4::ONE };
        let impulse_scale = if use_bias { c.impulse_scale } else { F4::ZERO };
        let ps = &mut points[c.point_range()];
        let mut total = F4::ZERO;
        for p in ps.iter_mut() {
            let pr_ax = nmad(da.dqs, p.ay, p.ax);
            let pr_ay = mad(da.dqs, p.ax, p.ay);
            let pr_bx = nmad(db.dqs, p.by, p.bx);
            let pr_by = mad(db.dqs, p.bx, p.by);
            let s = mad(dpx + pr_bx - pr_ax, c.nx, mad(dpy + pr_by - pr_ay, c.ny, p.base));
            let soft = step(s, F4::ZERO);
            let hard = F4::ONE - soft;
            let bias = soft * (bias_rate * s).max(neg_max_bias) + hard * (s * inv_h);
            let ms = mad(soft, mass_scale, hard);
            let isc = soft * impulse_scale;
            let (dvx, dvy) = relative_velocity(&a, &b, p);
            let vn = mad(dvx, c.nx, dvy * c.ny);
            let impulse = nmad(p.n_mass * ms, vn + bias, -(isc * p.n_imp));
            let next = (p.n_imp + impulse).max(F4::ZERO);
            total += next;
            apply_normal(&mut a, &mut b, p, c, next);
        }
        let (tx, ty) = (c.ny, -c.nx);
        for p in ps {
            let (dvx, dvy) = relative_velocity(&a, &b, p);
            let vt = mad(dvx, tx, dvy * ty);
            let max_f = c.friction * p.n_imp;
            let next = nmad(p.t_mass, vt, p.t_imp).clamp(-max_f, max_f);
            let applied = next - p.t_imp;
            p.t_imp = next;
            apply_impulse(&mut a, &mut b, p, applied * tx, applied * ty, &c.masses);
        }
        if c.flags & ROLLING != 0 {
            let delta = -c.roll_mass * (b.w - a.w);
            let lambda = c.roll_imp;
            let limit = c.roll_res * total;
            c.roll_imp = (lambda + delta).clamp(-limit, limit);
            let applied = c.roll_imp - lambda;
            a.w = nmad(c.masses.i_a, applied, a.w);
            b.w = mad(c.masses.i_b, applied, b.w);
        }
        scatter_velocities(states, c.a, c.write_a, a);
        scatter_velocities(states, c.b, c.write_b, b);
    }
}

pub fn relax(states: &mut [BodyState], bundles: &mut [Bundle], points: &mut [PointW], inv_h: f32) {
    solve(states, bundles, points, inv_h, 0.0, false);
}

pub fn restitution(states: &mut [BodyState], bundles: &[Bundle], points: &mut [PointW], threshold: f32) {
    let neg_threshold = F4::splat(-threshold);
    for c in bundles {
        if c.flags & RESTITUTION == 0 {
            continue;
        }
        let mut a = gather_velocities(states, c.a);
        let mut b = gather_velocities(states, c.b);
        let has_e = F4::ONE - step(c.restitution, F4::ZERO);
        for p in &mut points[c.point_range()] {
            let active = has_e * step(p.rel_v, neg_threshold) * (F4::ONE - step(p.max_n, F4::ZERO));
            let (dvx, dvy) = relative_velocity(&a, &b, p);
            let vn = mad(dvx, c.nx, dvy * c.ny);
            let impulse = -p.n_mass * mad(c.restitution, p.rel_v, vn);
            let candidate = (p.n_imp + impulse).max(F4::ZERO);
            let next = active * candidate + (F4::ONE - active) * p.n_imp;
            apply_normal(&mut a, &mut b, p, c, next);
        }
        scatter_velocities(states, c.a, c.write_a, a);
        scatter_velocities(states, c.b, c.write_b, b);
    }
}
