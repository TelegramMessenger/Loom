use crate::math::{lane_max, lane_min, max};
use std::ops::{Add, AddAssign, Div, Mul, Neg, Sub, SubAssign};

pub const LANES: usize = 4;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
#[repr(C, align(16))]
pub struct I4(pub [i32; LANES]);

#[derive(Clone, Copy, Debug, Default, PartialEq)]
#[repr(C, align(16))]
pub struct F4(pub [f32; LANES]);

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
#[repr(C, align(16))]
pub struct M4(pub [u32; LANES]);

macro_rules! each {
    ($i:ident => $lane:expr) => {
        F4([
            {
                let $i = 0;
                $lane
            },
            {
                let $i = 1;
                $lane
            },
            {
                let $i = 2;
                $lane
            },
            {
                let $i = 3;
                $lane
            },
        ])
    };
}

impl F4 {
    pub const ZERO: Self = Self::splat(0.0);
    pub const ONE: Self = Self::splat(1.0);

    #[inline(always)]
    pub const fn splat(x: f32) -> Self {
        Self([x, x, x, x])
    }

    #[inline(always)]
    pub fn min(self, rhs: Self) -> Self {
        each!(i => lane_min(self.0[i], rhs.0[i]))
    }

    #[inline(always)]
    pub fn max(self, rhs: Self) -> Self {
        each!(i => lane_max(self.0[i], rhs.0[i]))
    }

    #[inline(always)]
    pub fn max_one_by_one(self, rhs: Self) -> Self {
        each!(i => max(self.0[i], rhs.0[i]))
    }

    #[inline(always)]
    pub fn clamp(self, lo: Self, hi: Self) -> Self {
        self.max(lo).min(hi)
    }

    #[inline(always)]
    pub fn flipped(self) -> Self {
        each!(i => -self.0[i])
    }

    #[inline(always)]
    pub fn sqrt(self) -> Self {
        each!(i => self.0[i].sqrt())
    }

    #[inline(always)]
    pub fn or_zero(self, divisor: Self) -> Self {
        each!(i => if divisor.0[i] != 0.0 { self.0[i] } else { divisor.0[i] })
    }
}

impl M4 {
    #[inline(always)]
    fn of(at: [bool; LANES]) -> Self {
        Self([
            if at[0] { u32::MAX } else { 0 },
            if at[1] { u32::MAX } else { 0 },
            if at[2] { u32::MAX } else { 0 },
            if at[3] { u32::MAX } else { 0 },
        ])
    }

    #[inline(always)]
    pub fn above(a: F4, b: F4) -> Self {
        Self::of([a.0[0] > b.0[0], a.0[1] > b.0[1], a.0[2] > b.0[2], a.0[3] > b.0[3]])
    }

    #[inline(always)]
    pub fn at_most(a: F4, b: F4) -> Self {
        Self::of([a.0[0] <= b.0[0], a.0[1] <= b.0[1], a.0[2] <= b.0[2], a.0[3] <= b.0[3]])
    }

    #[inline(always)]
    pub fn any_bit(flags: [u32; LANES], bits: u32) -> Self {
        Self::of([
            flags[0] & bits != 0,
            flags[1] & bits != 0,
            flags[2] & bits != 0,
            flags[3] & bits != 0,
        ])
    }

    #[inline(always)]
    pub fn both(self, rhs: Self) -> Self {
        let (a, b) = (self.0, rhs.0);
        Self([a[0] & b[0], a[1] & b[1], a[2] & b[2], a[3] & b[3]])
    }

    #[inline(always)]
    pub fn either(self, rhs: Self) -> Self {
        let (a, b) = (self.0, rhs.0);
        Self([a[0] | b[0], a[1] | b[1], a[2] | b[2], a[3] | b[3]])
    }

    #[inline(always)]
    pub fn all(self) -> bool {
        self.0[0] & self.0[1] & self.0[2] & self.0[3] != 0
    }

    #[inline(always)]
    pub fn pick_bits(self, yes: [u32; LANES], no: [u32; LANES]) -> [u32; LANES] {
        [
            if self.0[0] != 0 { yes[0] } else { no[0] },
            if self.0[1] != 0 { yes[1] } else { no[1] },
            if self.0[2] != 0 { yes[2] } else { no[2] },
            if self.0[3] != 0 { yes[3] } else { no[3] },
        ]
    }

    #[inline(always)]
    pub fn pick(self, yes: F4, no: F4) -> F4 {
        F4([
            if self.0[0] != 0 { yes.0[0] } else { no.0[0] },
            if self.0[1] != 0 { yes.0[1] } else { no.0[1] },
            if self.0[2] != 0 { yes.0[2] } else { no.0[2] },
            if self.0[3] != 0 { yes.0[3] } else { no.0[3] },
        ])
    }
}

impl Add for F4 {
    type Output = Self;

    #[inline(always)]
    fn add(self, rhs: Self) -> Self {
        each!(i => self.0[i] + rhs.0[i])
    }
}

impl Sub for F4 {
    type Output = Self;

    #[inline(always)]
    fn sub(self, rhs: Self) -> Self {
        each!(i => self.0[i] - rhs.0[i])
    }
}

impl Neg for F4 {
    type Output = Self;

    #[inline(always)]
    fn neg(self) -> Self {
        Self::ZERO - self
    }
}

impl Mul for F4 {
    type Output = Self;

    #[inline(always)]
    fn mul(self, rhs: Self) -> Self {
        each!(i => self.0[i] * rhs.0[i])
    }
}

impl Div for F4 {
    type Output = Self;

    #[inline(always)]
    fn div(self, rhs: Self) -> Self {
        each!(i => self.0[i] / rhs.0[i])
    }
}

impl AddAssign for F4 {
    #[inline(always)]
    fn add_assign(&mut self, rhs: Self) {
        *self = *self + rhs;
    }
}

impl SubAssign for F4 {
    #[inline(always)]
    fn sub_assign(&mut self, rhs: Self) {
        *self = *self - rhs;
    }
}

#[inline(always)]
pub fn step(edge: F4, x: F4) -> F4 {
    each!(i => if x.0[i] < edge.0[i] { 0.0 } else { 1.0 })
}

#[cfg(all(target_arch = "x86_64", not(target_feature = "fma")))]
#[inline(always)]
fn rounds_twice(sum: f64) -> bool {
    const HALFWAY: i32 = 1 << 28;
    const SMALLEST_NORMAL: i32 = 897 << 20;
    let bits = sum.to_bits();
    let high = (bits >> 32) as i32 & i32::MAX;
    (bits as i32 & (2 * HALFWAY - 1) == HALFWAY) | ((high > 0) & (high < SMALLEST_NORMAL))
}

#[inline(always)]
fn fuse(a: F4, b: F4, c: F4) -> F4 {
    each!(i => a.0[i].mul_add(b.0[i], c.0[i]))
}

#[cfg(all(target_arch = "x86_64", not(target_feature = "fma")))]
#[cold]
#[inline(never)]
fn fuse_slowly(a: F4, b: F4, c: F4) -> F4 {
    fuse(a, b, c)
}

#[cfg(not(all(target_arch = "x86_64", not(target_feature = "fma"))))]
#[inline(always)]
pub fn mad(a: F4, b: F4, c: F4) -> F4 {
    fuse(a, b, c)
}

#[cfg(all(target_arch = "x86_64", not(target_feature = "fma")))]
#[inline(always)]
pub fn mad(a: F4, b: F4, c: F4) -> F4 {
    let [a0, a1, a2, a3] = a.0.map(f64::from);
    let [b0, b1, b2, b3] = b.0.map(f64::from);
    let [c0, c1, c2, c3] = c.0.map(f64::from);
    let (s0, s1, s2, s3) = (a0 * b0 + c0, a1 * b1 + c1, a2 * b2 + c2, a3 * b3 + c3);
    if rounds_twice(s0) | rounds_twice(s1) | rounds_twice(s2) | rounds_twice(s3) {
        fuse_slowly(a, b, c)
    } else {
        F4([s0 as f32, s1 as f32, s2 as f32, s3 as f32])
    }
}

#[inline(always)]
pub fn nmad(a: F4, b: F4, c: F4) -> F4 {
    mad(-a, b, c)
}

#[inline(always)]
pub fn transpose(rows: [F4; LANES]) -> [F4; LANES] {
    let [F4(a), F4(b), F4(c), F4(d)] = rows;
    [
        F4([a[0], b[0], c[0], d[0]]),
        F4([a[1], b[1], c[1], d[1]]),
        F4([a[2], b[2], c[2], d[2]]),
        F4([a[3], b[3], c[3], d[3]]),
    ]
}

pub trait Lanes:
    Copy + Add<Output = Self> + Sub<Output = Self> + Mul<Output = Self> + Neg<Output = Self>
{
    const COUNT: usize;

    fn load(from: usize, row: &impl Fn(usize) -> F4) -> Self;
    fn store(self, from: usize, row: &mut impl FnMut(usize, F4));
    fn splat(x: f32) -> Self;
    fn max(self, rhs: Self) -> Self;
    fn clamp(self, lo: Self, hi: Self) -> Self;
    fn step(edge: Self, x: Self) -> Self;
    fn mad(a: Self, b: Self, c: Self) -> Self;

    #[inline(always)]
    fn nmad(a: Self, b: Self, c: Self) -> Self {
        Self::mad(-a, b, c)
    }
}

impl Lanes for F4 {
    const COUNT: usize = 1;

    #[inline(always)]
    fn load(from: usize, row: &impl Fn(usize) -> F4) -> Self {
        row(from)
    }

    #[inline(always)]
    fn store(self, from: usize, row: &mut impl FnMut(usize, F4)) {
        row(from, self);
    }

    #[inline(always)]
    fn splat(x: f32) -> Self {
        F4::splat(x)
    }

    #[inline(always)]
    fn max(self, rhs: Self) -> Self {
        self.max(rhs)
    }

    #[inline(always)]
    fn clamp(self, lo: Self, hi: Self) -> Self {
        self.clamp(lo, hi)
    }

    #[inline(always)]
    fn step(edge: Self, x: Self) -> Self {
        step(edge, x)
    }

    #[inline(always)]
    fn mad(a: Self, b: Self, c: Self) -> Self {
        mad(a, b, c)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Two<T>(pub T, pub T);

impl<T: Lanes> Lanes for Two<T> {
    const COUNT: usize = 2 * T::COUNT;

    #[inline(always)]
    fn load(from: usize, row: &impl Fn(usize) -> F4) -> Self {
        Self(T::load(from, row), T::load(from + T::COUNT, row))
    }

    #[inline(always)]
    fn store(self, from: usize, row: &mut impl FnMut(usize, F4)) {
        self.0.store(from, row);
        self.1.store(from + T::COUNT, row);
    }

    #[inline(always)]
    fn splat(x: f32) -> Self {
        Self(T::splat(x), T::splat(x))
    }

    #[inline(always)]
    fn max(self, rhs: Self) -> Self {
        Self(self.0.max(rhs.0), self.1.max(rhs.1))
    }

    #[inline(always)]
    fn clamp(self, lo: Self, hi: Self) -> Self {
        Self(self.0.clamp(lo.0, hi.0), self.1.clamp(lo.1, hi.1))
    }

    #[inline(always)]
    fn step(edge: Self, x: Self) -> Self {
        Self(T::step(edge.0, x.0), T::step(edge.1, x.1))
    }

    #[inline(always)]
    fn mad(a: Self, b: Self, c: Self) -> Self {
        Self(T::mad(a.0, b.0, c.0), T::mad(a.1, b.1, c.1))
    }
}

impl<T: Lanes> Add for Two<T> {
    type Output = Self;

    #[inline(always)]
    fn add(self, rhs: Self) -> Self {
        Self(self.0 + rhs.0, self.1 + rhs.1)
    }
}

impl<T: Lanes> Sub for Two<T> {
    type Output = Self;

    #[inline(always)]
    fn sub(self, rhs: Self) -> Self {
        Self(self.0 - rhs.0, self.1 - rhs.1)
    }
}

impl<T: Lanes> Mul for Two<T> {
    type Output = Self;

    #[inline(always)]
    fn mul(self, rhs: Self) -> Self {
        Self(self.0 * rhs.0, self.1 * rhs.1)
    }
}

impl<T: Lanes> Neg for Two<T> {
    type Output = Self;

    #[inline(always)]
    fn neg(self) -> Self {
        Self(-self.0, -self.1)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::array::from_fn;

    #[test]
    fn transpose_preserves_flag_bits() {
        assert_eq!(size_of::<F4>(), 16);
        assert_eq!(align_of::<F4>(), 16);
        assert_eq!(align_of::<I4>(), 16);
        let rows = from_fn(|i| F4([i as f32, 2.0, -1.0, f32::from_bits(0x7fc0_0000 | i as u32)]));
        let cols = transpose(rows);
        assert_eq!(cols[0], F4([0.0, 1.0, 2.0, 3.0]));
        assert_eq!(transpose(cols)[3].0[3].to_bits(), 0x7fc0_0003);
    }

    #[test]
    fn product_rounds_once() {
        let a = F4::splat(1.0 + f32::EPSILON);
        let b = F4::splat(1.0 - f32::EPSILON);
        assert_eq!(a * b, F4::ONE);
        let residual = F4::splat(f32::EPSILON * f32::EPSILON);
        assert_eq!(mad(a, b, -F4::ONE), -residual);
        assert_eq!(nmad(a, b, F4::ONE), residual);
    }

    #[test]
    fn product_and_sum_match_one_rounding_for_ties_and_tiny_numbers() {
        let mut state = 0x9e37_79b9_7f4a_7c15u64;
        let mut next = || {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            state
        };
        for round in 0..400_000 {
            let mut lane = |kind: u64| {
                let bits = next();
                let sign = (bits as u32) & 0x8000_0000;
                let exponent = match kind {
                    0 => 1 + (bits >> 32) as u32 % 254,
                    1 => 120 + (bits >> 32) as u32 % 14,
                    2 => (bits >> 32) as u32 % 90,
                    _ => 100 + (bits >> 32) as u32 % 60,
                };
                let mantissa = bits as u32 & 0x7f_ffff;
                let mantissa = if bits >> 60 & 3 == 0 { mantissa & 0x7f_f000 } else { mantissa };
                f32::from_bits(sign | exponent << 23 | if bits >> 58 & 3 == 0 { 1 } else { mantissa })
            };
            let kind = round % 4;
            let [a, b, mut c] = from_fn(|_| F4(from_fn(|_| lane(kind))));
            if round % 8 >= 4 {
                c = F4(from_fn(|i| {
                    let product = f64::from(a.0[i]) * f64::from(b.0[i]);
                    let near = product as f32;
                    let half_step = f32::from_bits((near.to_bits() & 0x7f80_0000).saturating_sub(24 << 23));
                    if round % 16 >= 12 { half_step } else { -near + half_step }
                }));
            }
            let got = mad(a, b, c);
            for i in 0..LANES {
                let want = a.0[i].mul_add(b.0[i], c.0[i]);
                assert!(
                    got.0[i].to_bits() == want.to_bits() || got.0[i].is_nan() && want.is_nan(),
                    "{:x} {:x} {:x}",
                    a.0[i].to_bits(),
                    b.0[i].to_bits(),
                    c.0[i].to_bits()
                );
            }
        }
    }

    #[test]
    fn simd_negation_subtracts_from_positive_zero() {
        let a = F4([0.0, -0.0, 1.0, -1.0]);
        assert_eq!((-a).0.map(f32::to_bits), [0, 0, 0xbf80_0000, 0x3f80_0000]);
    }

    #[test]
    fn step_takes_the_upper_branch_on_ties_and_nan() {
        assert_eq!(step(F4::ZERO, F4([-0.0, -1.0, f32::NAN, 2.0])), F4([1.0, 0.0, 1.0, 1.0]));
    }
}
