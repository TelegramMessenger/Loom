mod buckets;
mod field;
mod grid;
mod queries;
mod regions;
mod search;
mod shape;
mod sweep;

#[cfg(test)]
mod tests;

pub use grid::{NavGrid, NavPath};
pub use shape::{COORDINATE_LIMIT, NavShape, NavShapeKind, SIZE_LIMIT};

use std::ops::Range;

#[inline(always)]
fn max(a: f32, b: f32) -> f32 {
    if b >= a { b } else { a }
}

#[inline(always)]
fn min(a: f32, b: f32) -> f32 {
    if b < a { b } else { a }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct Rect {
    j0: i32,
    i0: i32,
    j1: i32,
    i1: i32,
}

impl Rect {
    fn is_empty(&self) -> bool {
        self.i0 > self.i1 || self.j0 > self.j1
    }

    fn count(&self) -> i64 {
        if self.is_empty() { 0 } else { i64::from(self.i1 - self.i0 + 1) * i64::from(self.j1 - self.j0 + 1) }
    }

    fn intersection(&self, other: &Self) -> Self {
        Self {
            j0: self.j0.max(other.j0),
            i0: self.i0.max(other.i0),
            j1: self.j1.min(other.j1),
            i1: self.i1.min(other.i1),
        }
    }

    fn union(&self, other: &Self) -> Self {
        Self {
            j0: self.j0.min(other.j0),
            i0: self.i0.min(other.i0),
            j1: self.j1.max(other.j1),
            i1: self.i1.max(other.i1),
        }
    }

    fn rows(&self) -> Range<usize> {
        self.j0 as usize..(self.j1 + 1) as usize
    }

    fn columns(&self) -> Range<usize> {
        self.i0 as usize..(self.i1 + 1) as usize
    }
}
