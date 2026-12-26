use crate::math::{Quat, V3};

pub const MAX_MAGNITUDE: f32 = 1e12;
pub const MAX_SHAPES: usize = 1 << 22;
pub const MAX_CONTACTS: usize = 1 << 22;
pub const MAX_GEOMETRY_ROWS: usize = 1 << 24;
pub const MAX_WORKERS: usize = 64;

#[inline(always)]
pub fn valid_f32(x: f32) -> bool {
    x.abs() <= MAX_MAGNITUDE
}

#[inline(always)]
pub fn valid_v3(v: V3) -> bool {
    v.x.abs() <= MAX_MAGNITUDE && v.y.abs() <= MAX_MAGNITUDE && v.z.abs() <= MAX_MAGNITUDE
}

#[inline(always)]
pub fn valid_quat(q: Quat) -> bool {
    q.x.abs() <= MAX_MAGNITUDE
        && q.y.abs() <= MAX_MAGNITUDE
        && q.z.abs() <= MAX_MAGNITUDE
        && q.w.abs() <= MAX_MAGNITUDE
}
