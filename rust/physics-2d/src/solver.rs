use crate::collision::ManifoldPoint;
use crate::contact_coloring::{ContactColoring, OVERFLOW, Run};
use crate::contact_softness::ContactSoftness;
#[cfg(target_arch = "x86_64")]
use crate::lanes::Fused;
use crate::lanes::{F4, I4, LANES, Lanes, Two, transpose};
use crate::math::{V2, cross, cross_sv, dot, right_perp};
use crate::physics_world::body_flags::DYNAMIC;
use crate::types::{BodySim, BodyState, Contact};
use std::array::from_mut;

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

#[derive(Clone, Copy)]
pub struct PrepareParams {
    pub soft: ContactSoftness,
    pub static_soft: ContactSoftness,
}

impl Bundle {
    #[inline(always)]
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

#[derive(Clone, Copy)]
struct Motion<T> {
    vx: T,
    vy: T,
    w: T,
    flags: T,
}

struct Turn<T> {
    dpx: T,
    dpy: T,
    dqs: T,
}

struct Pair<T> {
    a: Motion<T>,
    b: Motion<T>,
}

struct Shares<T> {
    m_a: T,
    i_a: T,
    m_b: T,
    i_b: T,
}

struct Arms<T> {
    ax: T,
    ay: T,
    bx: T,
    by: T,
}

#[inline(always)]
fn wide<T: Lanes, R, const N: usize>(rows: &[R; N], field: impl Fn(&R) -> F4) -> T {
    T::load(0, &|i| field(&rows[i]))
}

#[inline(always)]
fn put<T: Lanes, R, const N: usize>(rows: &mut [R; N], value: T, field: impl Fn(&mut R) -> &mut F4) {
    value.store(0, &mut |i, value| *field(&mut rows[i]) = value);
}

#[inline(always)]
fn gather<const HALF: usize>(states: &[BodyState], ids: I4) -> [F4; LANES] {
    let row = |i: i32| {
        let s = &states[i as usize];
        if HALF == 0 {
            F4([s.v.x, s.v.y, s.w, f32::from_bits(s.flags)])
        } else {
            F4([s.dp.x, s.dp.y, s.dq.x, s.dq.y])
        }
    };
    let [a, b, c, d] = ids.0;
    transpose([row(a), row(b), row(c), row(d)])
}

impl<T: Lanes> Motion<T> {
    #[inline(always)]
    fn gather<const N: usize>(states: &[BodyState], c: &[Bundle; N], ids: impl Fn(&Bundle) -> I4) -> Self {
        let mut rows = [[F4::ZERO; LANES]; N];
        for (row, c) in rows.iter_mut().zip(c) {
            *row = gather::<0>(states, ids(c));
        }
        Self {
            vx: wide(&rows, |r| r[0]),
            vy: wide(&rows, |r| r[1]),
            w: wide(&rows, |r| r[2]),
            flags: wide(&rows, |r| r[3]),
        }
    }

    #[inline(always)]
    fn scatter<const N: usize>(
        self,
        states: &mut [BodyState],
        c: &[Bundle; N],
        ids: impl Fn(&Bundle) -> (I4, u32),
    ) {
        let mut rows = [[F4::ZERO; LANES]; N];
        put(&mut rows, self.vx, |r| &mut r[0]);
        put(&mut rows, self.vy, |r| &mut r[1]);
        put(&mut rows, self.w, |r| &mut r[2]);
        put(&mut rows, self.flags, |r| &mut r[3]);
        for (rows, c) in rows.into_iter().zip(c) {
            let (ids, mask) = ids(c);
            for (lane, F4([vx, vy, w, flags])) in transpose(rows).into_iter().enumerate() {
                if mask & (1 << lane) != 0 {
                    let s = &mut states[ids.0[lane] as usize];
                    s.v = V2::new(vx, vy);
                    s.w = w;
                    s.flags = flags.to_bits();
                }
            }
        }
    }
}

impl<T: Lanes> Turn<T> {
    #[inline(always)]
    fn gather<const N: usize>(states: &[BodyState], c: &[Bundle; N], ids: impl Fn(&Bundle) -> I4) -> Self {
        let mut rows = [[F4::ZERO; LANES]; N];
        for (row, c) in rows.iter_mut().zip(c) {
            *row = gather::<1>(states, ids(c));
        }
        Self { dpx: wide(&rows, |r| r[0]), dpy: wide(&rows, |r| r[1]), dqs: wide(&rows, |r| r[3]) }
    }
}

impl<T: Lanes> Shares<T> {
    #[inline(always)]
    fn load<const N: usize>(c: &[Bundle; N]) -> Self {
        Self {
            m_a: wide(c, |c| c.masses.m_a),
            i_a: wide(c, |c| c.masses.i_a),
            m_b: wide(c, |c| c.masses.m_b),
            i_b: wide(c, |c| c.masses.i_b),
        }
    }
}

impl<T: Lanes> Arms<T> {
    #[inline(always)]
    fn load<const N: usize, const P: usize>(p: &[[PointW; P]; N], j: usize) -> Self {
        Self { ax: wide(p, |p| p[j].ax), ay: wide(p, |p| p[j].ay), bx: wide(p, |p| p[j].bx), by: wide(p, |p| p[j].by) }
    }
}

impl<T: Lanes> Pair<T> {
    #[inline(always)]
    fn gather<const N: usize>(states: &[BodyState], c: &[Bundle; N]) -> Self {
        Self { a: Motion::gather(states, c, |c| c.a), b: Motion::gather(states, c, |c| c.b) }
    }

    #[inline(always)]
    fn scatter<const N: usize>(self, states: &mut [BodyState], c: &[Bundle; N]) {
        self.a.scatter(states, c, |c| (c.a, c.write_a));
        self.b.scatter(states, c, |c| (c.b, c.write_b));
    }

    #[inline(always)]
    fn speed(&self, r: &Arms<T>) -> (T, T) {
        let (a, b) = (&self.a, &self.b);
        (
            T::nmad(b.w, r.by, b.vx) - T::nmad(a.w, r.ay, a.vx),
            T::mad(b.w, r.bx, b.vy) - T::mad(a.w, r.ax, a.vy),
        )
    }

    #[inline(always)]
    fn push(&mut self, r: &Arms<T>, px: T, py: T, m: &Shares<T>) {
        let (a, b) = (&mut self.a, &mut self.b);
        a.vx = T::nmad(m.m_a, px, a.vx);
        a.vy = T::nmad(m.m_a, py, a.vy);
        a.w = T::nmad(m.i_a, T::nmad(r.ay, px, r.ax * py), a.w);
        b.vx = T::mad(m.m_b, px, b.vx);
        b.vy = T::mad(m.m_b, py, b.vy);
        b.w = T::mad(m.i_b, T::nmad(r.by, px, r.bx * py), b.w);
    }

    #[inline(always)]
    fn push_normal<const N: usize, const P: usize>(
        &mut self,
        points: &mut [[PointW; P]; N],
        j: usize,
        r: &Arms<T>,
        (nx, ny): (T, T),
        next: T,
        m: &Shares<T>,
    ) {
        let applied = next - wide(points, |p| p[j].n_imp);
        put(points, next, |p| &mut p[j].n_imp);
        let most = T::max(wide(points, |p| p[j].max_n), applied);
        put(points, most, |p| &mut p[j].max_n);
        self.push(r, applied * nx, applied * ny, m);
    }

    #[inline(always)]
    fn turn<const N: usize>(&mut self, c: &[Bundle; N], impulses: &[F4; N], m: &Shares<T>) {
        let rolls = |w: T, turned: T| {
            let mut rows = [F4::ZERO; N];
            put(&mut rows, w, |row| row);
            turned.store(0, &mut |i, turned| {
                if c[i].flags & ROLLING != 0 {
                    rows[i] = turned;
                }
            });
            wide(&rows, |&row| row)
        };
        let impulse: T = wide(impulses, |&row| row);
        self.a.w = rolls(self.a.w, T::nmad(m.i_a, impulse, self.a.w));
        self.b.w = rolls(self.b.w, T::mad(m.i_b, impulse, self.b.w));
    }
}

trait Kernel {
    fn run<T: Lanes, const N: usize, const P: usize>(
        &self,
        states: &mut [BodyState],
        c: &mut [Bundle; N],
        points: &mut [[PointW; P]; N],
    );
}

struct WarmStart;

impl Kernel for WarmStart {
    #[inline(always)]
    fn run<T: Lanes, const N: usize, const P: usize>(
        &self,
        states: &mut [BodyState],
        c: &mut [Bundle; N],
        points: &mut [[PointW; P]; N],
    ) {
        let mut pair = Pair::<T>::gather(states, c);
        let m = Shares::load(c);
        let (nx, ny) = (wide(c, |c| c.nx), wide(c, |c| c.ny));
        for j in 0..P {
            let (n_imp, t_imp) = (wide(points, |p| p[j].n_imp), wide(points, |p| p[j].t_imp));
            let px = T::mad(n_imp, nx, t_imp * ny);
            let py = T::nmad(t_imp, nx, n_imp * ny);
            pair.push(&Arms::load(points, j), px, py, &m);
        }
        if c.iter().any(|c| c.flags & ROLLING != 0) {
            pair.turn(c, &c.each_ref().map(|c| c.roll_imp), &m);
        }
        pair.scatter(states, c);
    }
}

#[derive(Clone, Copy)]
pub struct Solve {
    pub inv_h: f32,
    pub max_bias: f32,
    pub use_bias: bool,
}

impl Kernel for Solve {
    #[inline(always)]
    fn run<T: Lanes, const N: usize, const P: usize>(
        &self,
        states: &mut [BodyState],
        c: &mut [Bundle; N],
        points: &mut [[PointW; P]; N],
    ) {
        let neg_max_bias = T::splat(-self.max_bias);
        let inv_h = T::splat(self.inv_h);
        let mut pair = Pair::<T>::gather(states, c);
        let da = Turn::<T>::gather(states, c, |c| c.a);
        let db = Turn::<T>::gather(states, c, |c| c.b);
        let m = Shares::load(c);
        let (nx, ny) = (wide(c, |c| c.nx), wide(c, |c| c.ny));
        let (dpx, dpy) = (db.dpx - da.dpx, db.dpy - da.dpy);
        let (bias_rate, mass_scale, impulse_scale) = if self.use_bias {
            (wide(c, |c| c.bias_rate), wide(c, |c| c.mass_scale), wide(c, |c| c.impulse_scale))
        } else {
            (T::splat(0.0), T::splat(1.0), T::splat(0.0))
        };
        let mut total = T::splat(0.0);
        let mut normal = [T::splat(0.0); P];
        for j in 0..P {
            let r = Arms::load(points, j);
            let ax = T::nmad(da.dqs, r.ay, r.ax);
            let ay = T::mad(da.dqs, r.ax, r.ay);
            let bx = T::nmad(db.dqs, r.by, r.bx);
            let by = T::mad(db.dqs, r.bx, r.by);
            let s = T::mad(dpx + bx - ax, nx, T::mad(dpy + by - ay, ny, wide(points, |p| p[j].base)));
            let soft = T::step(s, T::splat(0.0));
            let hard = T::splat(1.0) - soft;
            let bias = soft * (bias_rate * s).max(neg_max_bias) + hard * (s * inv_h);
            let (dvx, dvy) = pair.speed(&r);
            let vn = T::mad(dvx, nx, dvy * ny);
            let n_imp: T = wide(points, |p| p[j].n_imp);
            let mass: T = wide(points, |p| p[j].n_mass);
            let mass = mass * T::mad(soft, mass_scale, hard);
            let impulse = T::nmad(mass, vn + bias, -(soft * impulse_scale * n_imp));
            let next = (n_imp + impulse).max(T::splat(0.0));
            total = total + next;
            normal[j] = next;
            pair.push_normal(points, j, &r, (nx, ny), next, &m);
        }
        let (tx, ty) = (ny, -nx);
        let friction: T = wide(c, |c| c.friction);
        for j in 0..P {
            let r = Arms::load(points, j);
            let (dvx, dvy) = pair.speed(&r);
            let vt = T::mad(dvx, tx, dvy * ty);
            let most = friction * normal[j];
            let t_imp = wide(points, |p| p[j].t_imp);
            let next = T::nmad(wide(points, |p| p[j].t_mass), vt, t_imp).clamp(-most, most);
            put(points, next, |p| &mut p[j].t_imp);
            let applied = next - t_imp;
            pair.push(&r, applied * tx, applied * ty, &m);
        }
        if c.iter().any(|c| c.flags & ROLLING != 0) {
            let mut applied = [F4::ZERO; N];
            let mut limits = [F4::ZERO; N];
            put(&mut applied, pair.b.w - pair.a.w, |row| row);
            put(&mut limits, total, |row| row);
            for ((applied, limit), c) in applied.iter_mut().zip(limits).zip(c.iter_mut()) {
                let limit = c.roll_res * limit;
                let next = (c.roll_imp + -c.roll_mass * *applied).clamp(-limit, limit);
                *applied = next - c.roll_imp;
                c.roll_imp = next;
            }
            pair.turn(c, &applied, &m);
        }
        pair.scatter(states, c);
    }
}

#[derive(Clone, Copy)]
pub struct Restitution {
    pub threshold: f32,
}

impl Kernel for Restitution {
    #[inline(always)]
    fn run<T: Lanes, const N: usize, const P: usize>(
        &self,
        states: &mut [BodyState],
        c: &mut [Bundle; N],
        points: &mut [[PointW; P]; N],
    ) {
        if c.iter().all(|c| c.flags & RESTITUTION == 0) {
            return;
        }
        let neg_threshold = T::splat(-self.threshold);
        let mut pair = Pair::<T>::gather(states, c);
        let m = Shares::load(c);
        let (nx, ny) = (wide(c, |c| c.nx), wide(c, |c| c.ny));
        let restitution = wide(c, |c| c.restitution);
        let has_e = T::splat(1.0) - T::step(restitution, T::splat(0.0));
        for j in 0..P {
            let r = Arms::load(points, j);
            let rel_v = wide(points, |p| p[j].rel_v);
            let pressed = T::splat(1.0) - T::step(wide(points, |p| p[j].max_n), T::splat(0.0));
            let active = has_e * T::step(rel_v, neg_threshold) * pressed;
            let (dvx, dvy) = pair.speed(&r);
            let vn = T::mad(dvx, nx, dvy * ny);
            let n_imp: T = wide(points, |p| p[j].n_imp);
            let mass: T = wide(points, |p| p[j].n_mass);
            let impulse = -mass * T::mad(restitution, rel_v, vn);
            let next = active * (n_imp + impulse).max(T::splat(0.0)) + (T::splat(1.0) - active) * n_imp;
            pair.push_normal(points, j, &r, (nx, ny), next, &m);
        }
        pair.scatter(states, c);
    }
}

#[derive(Clone, Copy)]
pub enum Stage {
    WarmStart,
    Solve(Solve),
    Restitution(Restitution),
}

pub struct Rows<'a> {
    pub bundles: &'a mut [Bundle],
    pub points: &'a mut [PointW],
}

#[derive(Clone, Copy, Debug)]
pub struct Kernels {
    contacts: fn(Stage, Run, Rows, &mut [BodyState]),
}

impl Default for Kernels {
    fn default() -> Self {
        Self { contacts: run::<F4> }
    }
}

#[cfg(target_arch = "x86_64")]
impl Kernels {
    #[target_feature(enable = "avx2,fma")]
    pub fn fused() -> Self {
        Self { contacts: run_fused }
    }
}

#[cfg(target_arch = "x86_64")]
#[target_feature(enable = "avx2,fma")]
fn run_fused(stage: Stage, run: Run, rows: Rows, states: &mut [BodyState]) {
    self::run::<Fused>(stage, run, rows, states);
}

#[inline(always)]
fn run<T: Lanes>(stage: Stage, run: Run, rows: Rows, states: &mut [BodyState]) {
    match stage {
        Stage::WarmStart => run_kernel::<T>(&WarmStart, run, rows, states),
        Stage::Solve(solve) => run_kernel::<T>(&solve, run, rows, states),
        Stage::Restitution(restitution) => run_kernel::<T>(&restitution, run, rows, states),
    }
}

#[inline(always)]
fn run_kernel<T: Lanes>(kernel: &impl Kernel, run: Run, rows: Rows, states: &mut [BodyState]) {
    match (run.apart, run.points) {
        (true, 1) => run_groups::<Two<T>, T, 2, 1>(kernel, rows, states),
        (true, _) => run_groups::<Two<T>, T, 2, 2>(kernel, rows, states),
        _ => run_groups::<T, T, 1, 2>(kernel, rows, states),
    }
}

#[inline(always)]
fn run_groups<T: Lanes, One: Lanes, const N: usize, const P: usize>(
    kernel: &impl Kernel,
    rows: Rows,
    states: &mut [BodyState],
) {
    let (points, _) = rows.points.as_chunks_mut::<P>();
    let (groups, last) = rows.bundles.as_chunks_mut::<N>();
    let (group_points, last_points) = points.as_chunks_mut::<N>();
    for (c, p) in groups.iter_mut().zip(group_points) {
        kernel.run::<T, N, P>(states, c, p);
    }
    for (c, p) in last.iter_mut().zip(last_points) {
        kernel.run::<One, 1, P>(states, from_mut(c), from_mut(p));
    }
}

impl Kernels {
    pub fn run(self, stage: Stage, coloring: &ContactColoring, mut rows: Rows, states: &mut [BodyState]) {
        let overflow = coloring.bundles(OVERFLOW);
        let points = rows.points.len() - overflow.len() * 2;
        self.run_colors(stage, coloring.runs(OVERFLOW..OVERFLOW + 1), (overflow.start, points), &mut rows, states);
        self.run_colors(stage, coloring.runs(0..OVERFLOW), (0, 0), &mut rows, states);
    }

    fn run_colors(
        self,
        stage: Stage,
        runs: impl Iterator<Item = Run>,
        (mut bundle, mut point): (usize, usize),
        rows: &mut Rows,
        states: &mut [BodyState],
    ) {
        for run in runs {
            let (first, first_point) = (bundle, point);
            bundle += run.bundles;
            point += run.bundles * run.points;
            let bundles = &mut rows.bundles[first..bundle];
            let points = &mut rows.points[first_point..point];
            (self.contacts)(stage, run, Rows { bundles, points }, states);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::physics_buffer::PhysicsBuffer;
    use crate::physics_world::body_flags::AWAKE;
    use crate::physics_world::contact_flags::TOUCHING;

    struct Rig {
        states: Vec<BodyState>,
        contacts: Vec<Contact>,
        coloring: ContactColoring,
        bundles: Vec<Bundle>,
        points: Vec<PointW>,
    }

    impl Rig {
        fn new(state: BodyState, contact: Contact, copies: usize) -> Self {
            let mut states = vec![BodyState { flags: AWAKE | DYNAMIC, ..state }; copies + 1];
            states[0] = BodyState::default();
            let mut sims = vec![BodySim { inv_mass: 1.0, inv_i: 1.0, ..BodySim::default() }; copies + 1];
            sims[0] = BodySim::default();
            let mut contacts: Vec<_> =
                (1..=copies).map(|i| Contact { flags: TOUCHING, body_b: i as i32, ..contact }).collect();
            let params = PrepareParams {
                soft: ContactSoftness { bias_rate: 0.0, mass_scale: 0.5, impulse_scale: 0.5 },
                static_soft: ContactSoftness { bias_rate: 8.0, mass_scale: 1.0, impulse_scale: 0.0 },
            };
            let mut coloring = ContactColoring::default();
            let mut solved = PhysicsBuffer::default();
            let count = |c: &Contact, _| c.manifold.count as usize;
            let (bundles, points) = coloring.color(&mut contacts, &states, &mut solved, TOUCHING, count);
            let mut bundles = vec![Bundle::default(); bundles];
            let mut points = vec![PointW::default(); points];
            prepare_bundles(&states, &sims, &contacts, &coloring, &mut bundles, &mut points, params);
            Self { states, contacts, coloring, bundles, points }
        }

        fn run(&mut self, stage: Stage) -> BodyState {
            let rows = Rows { bundles: &mut self.bundles, points: &mut self.points };
            Kernels::default().run(stage, &self.coloring, rows, &mut self.states);
            assert!(self.states[2..].iter().all(|state| *state == self.states[1]));
            assert_eq!(self.states[0], BodyState::default());
            self.states[1]
        }
    }

    #[test]
    fn scatter_masks_duplicate_indices_and_keeps_flag_bits() {
        let mut states = [BodyState::default(); 2];
        states[1].flags = 0x7fc0_1234;
        states[1].dp = V2::new(2.0, -1.0);
        let c = [Bundle { a: I4([0, 1, 1, 0]), write_a: 2, ..Bundle::default() }];
        let mut v = Motion::<F4>::gather(&states, &c, |c| c.a);
        v.vx = F4([1.0, 2.0, 3.0, 4.0]);
        v.scatter(&mut states, &c, |c| (c.a, c.write_a));
        assert_eq!(states[0], BodyState::default());
        assert_eq!(states[1].v.x, 2.0);
        assert_eq!(states[1].flags, 0x7fc0_1234);
        assert_eq!(Turn::<F4>::gather(&states, &c, |c| c.a).dpx, F4([0.0, 2.0, 2.0, 0.0]));
    }

    #[test]
    fn warm_start_applies_both_cached_impulses() {
        let mut c = Contact::default();
        c.manifold.normal = V2::new(0.0, 1.0);
        c.manifold.count = 2;
        c.manifold.p0.normal_impulse = 2.0;
        c.manifold.p0.tangent_impulse = -0.5;
        c.manifold.p1.anchor_b = V2::new(-1.0, 0.0);
        c.manifold.p1.normal_impulse = 1.0;
        for copies in [1, 4, 5, 13] {
            let mut rig = Rig::new(BodyState::default(), c, copies);
            assert_eq!(rig.bundles[0].write_b & 1, 1);
            assert_eq!(rig.points[1].n_mass.0[0], 0.5);
            let state = rig.run(Stage::WarmStart);
            assert_eq!(state.v, V2::new(-0.5, 3.0));
            assert_eq!(state.w, -1.0);
        }
    }

    #[test]
    fn bias_relaxation_and_restitution_at_threshold() {
        let state = BodyState { v: V2::new(3.0, -4.0), w: 2.0, ..BodyState::default() };
        let mut c =
            Contact { friction: 0.5, restitution: 0.5, rolling_resistance: 0.25, ..Contact::default() };
        c.manifold.normal = V2::new(0.0, 1.0);
        c.manifold.count = 1;
        c.manifold.p0.separation = -0.25;
        for copies in [1, 4, 5, 13] {
            let mut rig = Rig::new(state, c, copies);
            let state = rig.run(Stage::Solve(Solve { inv_h: 60.0, max_bias: 1.0, use_bias: true }));
            assert_eq!(state.v, V2::new(0.5, 1.0));
            assert_eq!(state.w, 0.75);
            let state = rig.run(Stage::Solve(Solve { inv_h: 60.0, max_bias: 0.0, use_bias: false }));
            assert_eq!(state.v, V2::new(1.0, 0.0));
            assert_eq!(state.w, 1.0);
            let state = rig.run(Stage::Restitution(Restitution { threshold: 4.0 }));
            assert_eq!(state.v.y.to_bits(), 2.0_f32.to_bits());
            store_bundles(&mut rig.contacts, &rig.bundles, &rig.points);
            for contact in &rig.contacts {
                let p = contact.manifold.p0;
                assert_eq!(p.normal_impulse, 6.0);
                assert_eq!(p.tangent_impulse, -2.0);
                assert_eq!(p.max_normal_impulse, 5.0);
            }
        }
    }
}
