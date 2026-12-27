use std::array::from_fn;

use crate::collision::{Poly, Vertices};
use crate::geometry::MAX_POLYGON_VERTICES;
use crate::lanes::{F4, LANES};
use crate::math::V2;
use crate::physics_buffer::push_tight;
use crate::types::Shape;

#[derive(Clone, Copy, Debug, Default)]
#[repr(C)]
pub(crate) struct Corners {
    pub x: F4,
    pub y: F4,
    pub nx: F4,
    pub ny: F4,
}

#[derive(Debug, Default)]
pub(crate) struct Polygons {
    first: Vec<Corners>,
    rest: Vec<Corners>,
    free: Vec<i32>,
}

impl Corners {
    pub fn of(poly: &Poly) -> Self {
        Self::part(poly, 0)
    }

    fn part(poly: &Poly, from: usize) -> Self {
        let lanes = |row: &[f32; MAX_POLYGON_VERTICES]| F4(from_fn(|i| row[from + i]));
        Self { x: lanes(&poly.v.x), y: lanes(&poly.v.y), nx: lanes(&poly.n.x), ny: lanes(&poly.n.y) }
    }

    #[inline]
    pub fn corner(&self, i: usize) -> V2 {
        V2::new(self.x.0[i], self.y.0[i])
    }

    #[inline]
    pub fn normal(&self, i: usize) -> V2 {
        V2::new(self.nx.0[i], self.ny.0[i])
    }
}

impl Polygons {
    pub fn bytes(&self) -> usize {
        (self.first.capacity() + self.rest.capacity()) * size_of::<Corners>() + self.free.capacity() * 4
    }

    pub fn put(&mut self, id: usize, shape: &mut Shape, poly: &Poly) {
        let first = Corners::of(poly);
        if id < self.first.len() {
            self.first[id] = first;
        } else {
            push_tight(&mut self.first, first);
        }
        if poly.count > LANES {
            let rest = Corners::part(poly, LANES);
            shape.rest = self.free.pop().unwrap_or(self.rest.len() as i32);
            if (shape.rest as usize) < self.rest.len() {
                self.rest[shape.rest as usize] = rest;
            } else {
                push_tight(&mut self.rest, rest);
            }
        }
    }

    pub fn free(&mut self, shape: &Shape) {
        if shape.count as usize > LANES {
            self.free.push(shape.rest);
        }
    }

    #[inline]
    pub fn first(&self, id: i32) -> &Corners {
        &self.first[id as usize]
    }

    #[inline]
    pub fn get(&self, id: i32, shape: &Shape) -> Poly {
        let first = self.first(id);
        let rest = if shape.count as usize > LANES { self.rest[shape.rest as usize] } else { Corners::default() };
        let row = |a: F4, b: F4| {
            let ([a, b, c, d], [e, f, g, h]) = (a.0, b.0);
            [a, b, c, d, e, f, g, h]
        };
        Poly {
            v: Vertices { x: row(first.x, rest.x), y: row(first.y, rest.y) },
            n: Vertices { x: row(first.nx, rest.nx), y: row(first.ny, rest.ny) },
            count: shape.count as usize,
            radius: shape.radius,
        }
    }
}
