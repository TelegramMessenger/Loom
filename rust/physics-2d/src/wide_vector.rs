use std::ops::{Add, Mul, Sub};

use crate::lanes::{F4, M4};
use crate::math::V2;

#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct V2W {
    pub x: F4,
    pub y: F4,
}

impl V2W {
    #[inline(always)]
    pub fn set(&mut self, lane: usize, v: V2) {
        self.x.0[lane] = v.x;
        self.y.0[lane] = v.y;
    }

    #[inline(always)]
    pub fn get(&self, lane: usize) -> V2 {
        V2::new(self.x.0[lane], self.y.0[lane])
    }

    #[inline(always)]
    pub fn rotate(self, v: Self) -> Self {
        Self { x: self.x * v.x - self.y * v.y, y: self.y * v.x + self.x * v.y }
    }

    #[inline(always)]
    pub fn rotate_back(self, v: Self) -> Self {
        Self { x: self.x * v.x + self.y * v.y, y: self.y.flipped() * v.x + self.x * v.y }
    }

    #[inline(always)]
    pub fn dot(self, v: Self) -> F4 {
        self.x * v.x + self.y * v.y
    }

    #[inline(always)]
    pub fn pick(at: M4, yes: Self, no: Self) -> Self {
        Self { x: at.pick(yes.x, no.x), y: at.pick(yes.y, no.y) }
    }

    #[inline(always)]
    pub fn cross(self, v: Self) -> F4 {
        self.x * v.y - self.y * v.x
    }

    #[inline(always)]
    pub fn turned(self, speed: F4) -> Self {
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
