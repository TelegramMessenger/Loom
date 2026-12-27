use std::arch::x86_64::*;

use crate::lanes::{F4, I4};
use crate::shared_state::SharedState;
use crate::solver::{Bounce, Bundle, PointW, Restitution, Rolling, Solve};

type V = __m256;
type Bundles<'a> = [&'a mut Bundle; 2];
type Points<'a, const P: usize> = [&'a mut [PointW; P]; 2];

#[target_feature(enable = "avx2,fma")]
#[inline]
fn splat(x: f32) -> V {
    _mm256_set1_ps(x)
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn mad(a: V, b: V, c: V) -> V {
    _mm256_fmadd_ps(a, b, c)
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn nmad(a: V, b: V, c: V) -> V {
    _mm256_fnmadd_ps(a, b, c)
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn mul(a: V, b: V) -> V {
    _mm256_mul_ps(a, b)
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn add(a: V, b: V) -> V {
    _mm256_add_ps(a, b)
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn sub(a: V, b: V) -> V {
    _mm256_sub_ps(a, b)
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn neg(a: V) -> V {
    _mm256_sub_ps(_mm256_setzero_ps(), a)
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn most(a: V, b: V) -> V {
    _mm256_blendv_ps(a, b, _mm256_cmp_ps::<_CMP_GE_OQ>(b, a))
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn least(a: V, b: V) -> V {
    _mm256_blendv_ps(a, b, _mm256_cmp_ps::<_CMP_LT_OQ>(b, a))
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn step(edge: V, x: V) -> V {
    _mm256_andnot_ps(_mm256_cmp_ps::<_CMP_LT_OQ>(x, edge), _mm256_set1_ps(1.0))
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn both(low: F4, high: F4) -> V {
    let four = |F4([a, b, c, d]): F4| _mm_setr_ps(a, b, c, d);
    _mm256_set_m128(four(high), four(low))
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn halves(v: V) -> [F4; 2] {
    let four = |v: __m128| {
        F4([
            _mm_cvtss_f32(v),
            _mm_cvtss_f32(_mm_movehdup_ps(v)),
            _mm_cvtss_f32(_mm_movehl_ps(v, v)),
            _mm_cvtss_f32(_mm_shuffle_ps::<3>(v, v)),
        ])
    };
    [four(_mm256_castps256_ps128(v)), four(_mm256_extractf128_ps::<1>(v))]
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn wide<R>(rows: &[&mut R; 2], field: impl Fn(&R) -> F4) -> V {
    both(field(rows[0]), field(rows[1]))
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn put<R>(rows: &mut [&mut R; 2], v: V, field: impl Fn(&mut R) -> &mut F4) {
    let [low, high] = halves(v);
    let [first, second] = rows;
    *field(first) = low;
    *field(second) = high;
}

static NOBODY: SharedState = SharedState::new();

macro_rules! held {
    ($states:expr, $ids:expr) => {{
        let ([I4([a, b, c, d]), I4([e, f, g, h])], states) = ($ids, $states);
        [a, b, c, d, e, f, g, h].map(|i| states.get(i as usize).unwrap_or(&NOBODY))
    }};
}

macro_rules! gather {
    ($word:literal, $held:expr) => {{
        let [a, b, c, d, e, f, g, h] = $held;
        let four = |a: &SharedState, b: &SharedState, c: &SharedState, d: &SharedState| {
            let word = |state: &SharedState| state.word::<$word>() as i64;
            _mm256_castsi256_ps(_mm256_setr_epi64x(word(a), word(b), word(c), word(d)))
        };
        let (first, last) = (four(a, b, e, f), four(c, d, g, h));
        (_mm256_shuffle_ps::<0x88>(first, last), _mm256_shuffle_ps::<0xdd>(first, last))
    }};
}

macro_rules! scatter {
    ($motion:expr, $held:expr, $writes:expr) => {{
        let (motion, held, writes): (Motion, _, u8) = ($motion, $held, $writes);
        let [a, b, c, d, e, f, g, h]: [&SharedState; 8] = held;
        let two = |bits: u8, places: __m128, turns: __m128, first: &SharedState, second: &SharedState| {
            let (places, turns) = (_mm_castps_si128(places), _mm_castps_si128(turns));
            if writes & bits & 0x55 != 0 {
                first.set_words([_mm_cvtsi128_si64(places) as u64, _mm_cvtsi128_si64(turns) as u64]);
            }
            if writes & bits & 0xaa != 0 {
                second.set_words([_mm_extract_epi64::<1>(places) as u64, _mm_extract_epi64::<1>(turns) as u64]);
            }
        };
        let (places, turns) = (_mm256_unpacklo_ps(motion.x, motion.y), _mm256_unpacklo_ps(motion.w, motion.flags));
        two(0x03, _mm256_castps256_ps128(places), _mm256_castps256_ps128(turns), a, b);
        two(0x30, _mm256_extractf128_ps::<1>(places), _mm256_extractf128_ps::<1>(turns), e, f);
        let (places, turns) = (_mm256_unpackhi_ps(motion.x, motion.y), _mm256_unpackhi_ps(motion.w, motion.flags));
        two(0x0c, _mm256_castps256_ps128(places), _mm256_castps256_ps128(turns), c, d);
        two(0xc0, _mm256_extractf128_ps::<1>(places), _mm256_extractf128_ps::<1>(turns), g, h);
    }};
}

macro_rules! motion {
    ($held:expr) => {{
        let ((x, y), (w, flags)) = (gather!(0, $held), gather!(1, $held));
        Motion { x, y, w, flags }
    }};
}

#[derive(Clone, Copy)]
struct Motion {
    x: V,
    y: V,
    w: V,
    flags: V,
}

#[derive(Clone, Copy)]
struct Arms {
    ax: V,
    ay: V,
    bx: V,
    by: V,
}

struct Pair {
    a: Motion,
    b: Motion,
    m_a: V,
    i_a: V,
    m_b: V,
    i_b: V,
    nx: V,
    ny: V,
}

#[target_feature(enable = "avx2,fma")]
#[inline]
fn arms<const P: usize>(p: &Points<P>, j: usize) -> Arms {
    Arms { ax: wide(p, |p| p[j].ax), ay: wide(p, |p| p[j].ay), bx: wide(p, |p| p[j].bx), by: wide(p, |p| p[j].by) }
}

impl Pair {
    #[target_feature(enable = "avx2,fma")]
    #[inline]
    fn new(a: Motion, b: Motion, c: &Bundles) -> Self {
        Self {
            a,
            b,
            m_a: wide(c, |c| c.masses.m_a),
            i_a: wide(c, |c| c.masses.i_a),
            m_b: wide(c, |c| c.masses.m_b),
            i_b: wide(c, |c| c.masses.i_b),
            nx: wide(c, |c| c.nx),
            ny: wide(c, |c| c.ny),
        }
    }

    #[target_feature(enable = "avx2,fma")]
    #[inline]
    fn speed(&self, r: &Arms) -> (V, V) {
        let (a, b) = (&self.a, &self.b);
        (sub(nmad(b.w, r.by, b.x), nmad(a.w, r.ay, a.x)), sub(mad(b.w, r.bx, b.y), mad(a.w, r.ax, a.y)))
    }

    #[target_feature(enable = "avx2,fma")]
    #[inline]
    fn push(&mut self, r: &Arms, px: V, py: V) {
        let (a, b) = (&mut self.a, &mut self.b);
        a.x = nmad(self.m_a, px, a.x);
        a.y = nmad(self.m_a, py, a.y);
        a.w = nmad(self.i_a, nmad(r.ay, px, mul(r.ax, py)), a.w);
        b.x = mad(self.m_b, px, b.x);
        b.y = mad(self.m_b, py, b.y);
        b.w = mad(self.i_b, nmad(r.by, px, mul(r.bx, py)), b.w);
    }

    #[target_feature(enable = "avx2,fma")]
    #[inline]
    fn push_normal<const P: usize>(&mut self, points: &mut Points<P>, j: usize, r: &Arms, old: V, next: V) {
        let applied = sub(next, old);
        put(points, next, |p| &mut p[j].n_imp);
        let max_n = _mm256_max_ps(applied, wide(points, |p| p[j].max_n));
        put(points, max_n, |p| &mut p[j].max_n);
        self.push(r, mul(applied, self.nx), mul(applied, self.ny));
    }

    #[target_feature(enable = "avx2,fma")]
    #[inline]
    fn turn(&mut self, c: &Bundles, impulse: V) {
        let rolls = c.each_ref().map(|c| if c.rolls { -1 } else { 0 });
        let rolls = _mm256_castsi256_ps(_mm256_set_m128i(_mm_set1_epi32(rolls[1]), _mm_set1_epi32(rolls[0])));
        self.a.w = _mm256_blendv_ps(self.a.w, nmad(self.i_a, impulse, self.a.w), rolls);
        self.b.w = _mm256_blendv_ps(self.b.w, mad(self.i_b, impulse, self.b.w), rolls);
    }
}

#[target_feature(enable = "avx2,fma")]
pub fn warm_start<const P: usize>(
    states: &[SharedState],
    c: Bundles,
    points: Points<P>,
    rolling: Option<[&mut Rolling; 2]>,
) {
    let (ha, hb) = (held!(states, [c[0].a, c[1].a]), held!(states, [c[0].b, c[1].b]));
    let mut pair = Pair::new(motion!(ha), motion!(hb), &c);
    for j in 0..P {
        let (n_imp, t_imp) = (wide(&points, |p| p[j].n_imp), wide(&points, |p| p[j].t_imp));
        let px = mad(n_imp, pair.nx, mul(t_imp, pair.ny));
        let py = nmad(t_imp, pair.nx, mul(n_imp, pair.ny));
        pair.push(&arms(&points, j), px, py);
    }
    if let Some(rolling) = rolling {
        pair.turn(&c, wide(&rolling, |row| row.impulse));
    }
    scatter!(pair.a, ha, c[0].write_a | c[1].write_a << 4);
    scatter!(pair.b, hb, c[0].write_b | c[1].write_b << 4);
}

#[target_feature(enable = "avx2,fma")]
pub fn solve<const P: usize>(
    solve: &Solve,
    states: &[SharedState],
    c: Bundles,
    mut points: Points<P>,
    rolling: Option<[&mut Rolling; 2]>,
) {
    let (zero, one) = (splat(0.0), splat(1.0));
    let (neg_max_bias, inv_h) = (splat(-solve.max_bias), splat(solve.inv_h));
    let (ha, hb) = (held!(states, [c[0].a, c[1].a]), held!(states, [c[0].b, c[1].b]));
    let mut pair = Pair::new(motion!(ha), motion!(hb), &c);
    let ((apx, apy), (_, das)) = (gather!(2, ha), gather!(3, ha));
    let ((bpx, bpy), (_, dbs)) = (gather!(2, hb), gather!(3, hb));
    let (dpx, dpy, nx, ny) = (sub(bpx, apx), sub(bpy, apy), pair.nx, pair.ny);
    let soft = [solve.soft_row(c[0]), solve.soft_row(c[1])];
    let bias_rate = both(soft[0].bias_rate, soft[1].bias_rate);
    let mass_scale = both(soft[0].mass_scale, soft[1].mass_scale);
    let impulse_scale = both(soft[0].impulse_scale, soft[1].impulse_scale);
    let mut total = zero;
    let mut normal = [zero; P];
    for j in 0..P {
        let r = arms(&points, j);
        let ax = nmad(das, r.ay, r.ax);
        let ay = mad(das, r.ax, r.ay);
        let bx = nmad(dbs, r.by, r.bx);
        let by = mad(dbs, r.bx, r.by);
        let base = wide(&points, |p| p[j].base);
        let s = mad(sub(add(dpx, bx), ax), nx, mad(sub(add(dpy, by), ay), ny, base));
        let soft = step(s, zero);
        let hard = sub(one, soft);
        let bias = add(mul(soft, _mm256_max_ps(neg_max_bias, mul(bias_rate, s))), mul(hard, mul(s, inv_h)));
        let (dvx, dvy) = pair.speed(&r);
        let vn = mad(dvx, nx, mul(dvy, ny));
        let n_imp = wide(&points, |p| p[j].n_imp);
        let mass = mul(wide(&points, |p| p[j].n_mass), mad(soft, mass_scale, hard));
        let impulse = nmad(mass, add(vn, bias), neg(mul(mul(soft, impulse_scale), n_imp)));
        let next = _mm256_max_ps(zero, add(n_imp, impulse));
        total = add(total, next);
        normal[j] = next;
        pair.push_normal(&mut points, j, &r, n_imp, next);
    }
    let (tx, ty) = (ny, neg(nx));
    let friction = wide(&c, |c| c.friction);
    for j in 0..P {
        let r = arms(&points, j);
        let (dvx, dvy) = pair.speed(&r);
        let vt = mad(dvx, tx, mul(dvy, ty));
        let limit = mul(friction, normal[j]);
        let t_imp = wide(&points, |p| p[j].t_imp);
        let next = nmad(wide(&points, |p| p[j].t_mass), vt, t_imp);
        let next = least(most(next, neg(limit)), limit);
        put(&mut points, next, |p| &mut p[j].t_imp);
        let applied = sub(next, t_imp);
        pair.push(&r, mul(applied, tx), mul(applied, ty));
    }
    if let Some(mut rolling) = rolling {
        let limit = mul(wide(&rolling, |row| row.resistance), total);
        let old = wide(&rolling, |row| row.impulse);
        let turned = mul(neg(wide(&rolling, |row| row.mass)), sub(pair.b.w, pair.a.w));
        let next = least(most(add(old, turned), neg(limit)), limit);
        put(&mut rolling, next, |row| &mut row.impulse);
        pair.turn(&c, sub(next, old));
    }
    scatter!(pair.a, ha, c[0].write_a | c[1].write_a << 4);
    scatter!(pair.b, hb, c[0].write_b | c[1].write_b << 4);
}

#[target_feature(enable = "avx2,fma")]
pub fn restitution<const P: usize>(
    e: &Restitution,
    states: &[SharedState],
    c: Bundles,
    mut points: Points<P>,
    bounces: Option<[&mut Bounce; 2]>,
) {
    let Some(bounces) = bounces else { return };
    let (zero, one, neg_threshold) = (splat(0.0), splat(1.0), splat(-e.threshold));
    let (ha, hb) = (held!(states, [c[0].a, c[1].a]), held!(states, [c[0].b, c[1].b]));
    let mut pair = Pair::new(motion!(ha), motion!(hb), &c);
    let restitution = wide(&bounces, |row| row.restitution);
    let has_e = sub(one, step(restitution, zero));
    for j in 0..P {
        let r = arms(&points, j);
        let rel_v = wide(&bounces, |row| row.speed[j]);
        let pressed = sub(one, step(wide(&points, |p| p[j].max_n), zero));
        let active = mul(mul(has_e, step(rel_v, neg_threshold)), pressed);
        let (dvx, dvy) = pair.speed(&r);
        let vn = mad(dvx, pair.nx, mul(dvy, pair.ny));
        let n_imp = wide(&points, |p| p[j].n_imp);
        let impulse = mul(neg(wide(&points, |p| p[j].n_mass)), mad(restitution, rel_v, vn));
        let next = add(mul(active, _mm256_max_ps(zero, add(n_imp, impulse))), mul(sub(one, active), n_imp));
        pair.push_normal(&mut points, j, &r, n_imp, next);
    }
    scatter!(pair.a, ha, c[0].write_a | c[1].write_a << 4);
    scatter!(pair.b, hb, c[0].write_b | c[1].write_b << 4);
}
