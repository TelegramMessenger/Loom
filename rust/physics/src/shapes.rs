use core::ops::Range;

use crate::hull_lanes::HullLanes;
use crate::hull_shell::HullShell;
use crate::hull_wrap::HullWrap;
use crate::math::{Aabb, F4, M3, Transform, V3, tangent_basis};

pub const MAX_POLY_VERTICES: usize = 64;
pub const MAX_POLY_FACES: usize = 2 * MAX_POLY_VERTICES;
pub const LANES: usize = 4;

#[derive(Clone, Debug, PartialEq)]
pub enum Geometry {
    Sphere {
        radius: f32,
    },
    Box {
        half_extents: V3,
    },
    Capsule {
        half_height: f32,
        radius: f32,
    },
    Hull {
        points: Vec<V3>,
    },
    Mesh {
        vertices: Vec<V3>,
        indices: Vec<i32>,
    },
    Heightfield {
        heights: Vec<f32>,
        rows: usize,
        columns: usize,
        cell_size: V3,
    },
}

impl Geometry {
    #[inline(always)]
    pub fn is_solid(&self) -> bool {
        matches!(
            self,
            Self::Sphere { .. } | Self::Box { .. } | Self::Capsule { .. } | Self::Hull { .. }
        )
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum ShapeKind {
    Sphere = 0,
    Capsule = 1,
    Poly = 2,
    Triangle = 3,
    Heightfield = 4,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Face {
    pub first: i32,
    pub count: i32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Edge {
    pub v1: i32,
    pub v2: i32,
    pub f1: i32,
    pub f2: i32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct PolyData {
    pub v_start: i32,
    pub v_count: i32,
    pub plane_start: i32,
    pub f_count: i32,
    pub face_start: i32,
    pub e_start: i32,
    pub e_count: i32,
    pub flat: bool,
    pub is_box: bool,
    pub center_and_radius: F4,
}

impl PolyData {
    #[inline(always)]
    pub fn centroid(&self) -> V3 {
        self.center_and_radius.xyz()
    }

    #[inline(always)]
    pub fn interior_radius(&self) -> f32 {
        self.center_and_radius.0[3]
    }
}

#[derive(Clone, Copy, Debug)]
pub struct GeometryRows<'a> {
    pub verts: &'a [V3],
    pub planes: &'a [F4],
    pub faces: &'a [Face],
    pub face_verts: &'a [i32],
    pub edges: &'a [Edge],
}

impl<'a> GeometryRows<'a> {
    #[inline(always)]
    pub fn view(&self, d: &PolyData) -> PolyView<'a> {
        let v_start = d.v_start as usize;
        let v_count = d.v_count as usize;
        let p_start = d.plane_start as usize;
        let f_count = d.f_count as usize;
        let f_start = d.face_start as usize;
        let e_start = d.e_start as usize;
        let e_count = d.e_count as usize;
        PolyView {
            verts: &self.verts[v_start..v_start + v_count],
            planes: &self.planes[p_start..p_start + f_count],
            faces: &self.faces[f_start..f_start + f_count],
            face_verts: self.face_verts,
            edges: &self.edges[e_start..e_start + e_count],
            v_count,
            f_count,
            e_count,
            flat: d.flat,
            centroid: d.centroid(),
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct PolyView<'a> {
    pub verts: &'a [V3],
    pub planes: &'a [F4],
    pub faces: &'a [Face],
    pub face_verts: &'a [i32],
    pub edges: &'a [Edge],
    pub v_count: usize,
    pub f_count: usize,
    pub e_count: usize,
    pub flat: bool,
    pub centroid: V3,
}

#[derive(Clone, Copy, Debug)]
pub struct Proxy<'a> {
    pub verts: Option<&'a [V3]>,
    vertex_count: i32,
    pub radius: f32,
    p0: V3,
    p1: V3,
    p2: V3,
    size: f32,
}

impl<'a> Proxy<'a> {
    #[inline(always)]
    pub const fn point(point: V3, radius: f32) -> Proxy<'static> {
        Proxy {
            verts: None,
            vertex_count: 1,
            radius,
            p0: point,
            p1: point,
            p2: point,
            size: 1.0,
        }
    }

    #[inline(always)]
    pub const fn segment(a: V3, b: V3, radius: f32) -> Proxy<'static> {
        Proxy {
            verts: None,
            vertex_count: 2,
            radius,
            p0: a,
            p1: b,
            p2: b,
            size: 1.0,
        }
    }

    #[inline(always)]
    pub const fn triangle(a: V3, b: V3, c: V3) -> Proxy<'static> {
        Proxy {
            verts: None,
            vertex_count: 3,
            radius: 0.0,
            p0: a,
            p1: b,
            p2: c,
            size: 1.0,
        }
    }

    #[inline(always)]
    pub const fn from_box(half_extents: V3) -> Proxy<'static> {
        Proxy {
            verts: None,
            vertex_count: 8,
            radius: 0.0,
            p0: half_extents,
            p1: V3::ZERO,
            p2: V3::ZERO,
            size: 1.0,
        }
    }

    #[inline(always)]
    pub const fn from_verts(verts: &'a [V3], count: usize, radius: f32, size: f32, shift: V3) -> Self {
        Self {
            verts: Some(verts),
            vertex_count: count as i32,
            radius,
            p0: shift,
            p1: V3::ZERO,
            p2: V3::ZERO,
            size,
        }
    }

    #[inline(always)]
    pub const fn count(&self) -> usize {
        self.vertex_count as usize
    }

    #[inline(always)]
    pub fn vertex(&self, i: usize) -> V3 {
        if let Some(v) = self.verts {
            return self.p0 + v[i] * self.size;
        }
        if self.vertex_count == 8 {
            return V3::new(
                if i & 4 == 0 { -self.p0.x } else { self.p0.x },
                if i & 2 == 0 { -self.p0.y } else { self.p0.y },
                if i & 1 == 0 { -self.p0.z } else { self.p0.z },
            );
        }
        match i {
            0 => self.p0,
            2 => self.p2,
            _ => self.p1,
        }
    }

    #[inline(always)]
    pub fn support(&self, d: V3) -> usize {
        if let Some(v) = self.verts {
            let mut best = 0;
            let mut best_value = v[0].dot(d);
            for (i, vert) in v.iter().enumerate().take(self.count()).skip(1) {
                let s = vert.dot(d);
                if s > best_value {
                    best = i;
                    best_value = s;
                }
            }
            return best;
        }
        if self.vertex_count == 8 {
            let mut best = 0;
            let mut best_value = self.vertex(0).dot(d);
            for i in 1..8 {
                let s = self.vertex(i).dot(d);
                if s > best_value {
                    best = i;
                    best_value = s;
                }
            }
            return best;
        }
        if self.vertex_count <= 1 {
            return 0;
        }
        let first = self.p0.dot(d);
        let second = self.p1.dot(d);
        let best = if second > first { 1 } else { 0 };
        if self.vertex_count == 3 && self.p2.dot(d) > if best == 0 { first } else { second } {
            return 2;
        }
        best
    }

    #[inline(always)]
    pub fn bounds(&self, xf: Transform) -> Aabb {
        let mut lo = xf.apply(self.vertex(0));
        let mut hi = lo;
        for i in 1..self.count() {
            let p = xf.apply(self.vertex(i));
            lo = lo.min(p);
            hi = hi.max(p);
        }
        Aabb::new(lo, hi).inflated(self.radius)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct MassData {
    pub mass: f32,
    pub center: V3,
    pub inertia: M3,
}

impl MassData {
    #[inline(always)]
    pub fn weight(&self) -> F4 {
        F4::from_v3(self.center * self.mass, self.mass)
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct HullBuild {
    pub verts: Vec<V3>,
    pub faces: Vec<Face>,
    pub face_verts: Vec<i32>,
    pub planes: Vec<F4>,
    pub edges: Vec<Edge>,
}

impl HullBuild {
    pub fn is_closed(&self) -> bool {
        self.verts.len() + self.faces.len() == self.edges.len() + 2
            && self.edges.iter().all(|e| e.f1 != e.f2)
    }
}

struct Side {
    normal: V3,
    offset: f32,
    corners: u64,
}

pub struct HullBuilder;

const BOX_FACES: [Face; 6] = [
    Face { first: 0, count: 4 },
    Face { first: 4, count: 4 },
    Face { first: 8, count: 4 },
    Face { first: 12, count: 4 },
    Face { first: 16, count: 4 },
    Face { first: 20, count: 4 },
];

const BOX_FACE_VERTS: [i32; 24] = [
    1, 2, 6, 5, 0, 4, 7, 3, 3, 7, 6, 2, 0, 1, 5, 4, 4, 5, 6, 7, 0, 3, 2, 1,
];

impl HullBuilder {
    pub const BOX_EDGE_DIRECTIONS: [usize; 3] = [0, 1, 8];

    pub fn from_box(h: V3) -> HullBuild {
        let verts = vec![
            V3::new(-h.x, -h.y, -h.z),
            V3::new(h.x, -h.y, -h.z),
            V3::new(h.x, h.y, -h.z),
            V3::new(-h.x, h.y, -h.z),
            V3::new(-h.x, -h.y, h.z),
            V3::new(h.x, -h.y, h.z),
            V3::new(h.x, h.y, h.z),
            V3::new(-h.x, h.y, h.z),
        ];
        let faces = BOX_FACES.to_vec();
        let face_verts = BOX_FACE_VERTS.to_vec();
        let planes = Self::planes(&verts, &faces, &face_verts);
        let edges = Self::edges(&faces, &face_verts, 8);
        HullBuild {
            verts,
            faces,
            face_verts,
            planes,
            edges,
        }
    }

    pub fn triangle_template() -> (Vec<Vec<i32>>, Vec<Edge>) {
        let faces = vec![vec![0, 1, 2], vec![0, 2, 1]];
        let edges = vec![
            Edge {
                v1: 0,
                v2: 1,
                f1: 0,
                f2: 1,
            },
            Edge {
                v1: 1,
                v2: 2,
                f1: 0,
                f2: 1,
            },
            Edge {
                v1: 2,
                v2: 0,
                f1: 0,
                f2: 1,
            },
        ];
        (faces, edges)
    }

    pub fn hull(input: &[V3]) -> Option<HullBuild> {
        let mut pts: Vec<V3> = Vec::new();
        for &p in input {
            if !(p.x.is_finite() && p.y.is_finite() && p.z.is_finite()) {
                continue;
            }
            if !pts.iter().any(|&q| (q - p).len_sq() < 1e-8) {
                pts.push(p);
            }
            if pts.len() >= MAX_POLY_VERTICES {
                break;
            }
        }
        if pts.len() < 4 {
            return None;
        }
        let mut lo = pts[0];
        let mut hi = pts[0];
        for &p in &pts {
            lo = lo.min(p);
            hi = hi.max(p);
        }
        let scale = (hi - lo).len().max(1e-3);
        let eps = 1e-4 * scale;
        let least = 1e-6 * scale * scale;
        let n = pts.len();
        let mut lanes = HullLanes::new();
        lanes.load(&pts);
        let mut sides: Vec<Side> = Vec::new();
        let mut meet = |i: usize, j: usize, k: usize| {
            let mut normal = (pts[j] - pts[i]).cross(pts[k] - pts[i]);
            let l = normal.len();
            if l < least {
                return;
            }
            normal /= l;
            let mut d = normal.dot(pts[i]);
            let (above, below) = lanes.sides(normal, d, eps);
            if above && below {
                return;
            }
            if above {
                normal = -normal;
                d = -d;
            }
            if sides
                .iter()
                .any(|s| s.normal.dot(normal) > 1.0 - 1e-5 && (s.offset - d).abs() < eps)
            {
                return;
            }
            let mut on = 0u64;
            let close = lanes
                .corners_below(normal, d, 2.0 * eps, 2.0 * eps)
                .map_or(0, |found| found.0);
            Self::for_each(close, |m| {
                if (normal.dot(pts[m]) - d).abs() <= eps {
                    on |= 1u64 << m;
                }
            });
            sides.push(Side {
                normal,
                offset: d,
                corners: on,
            });
        };
        if n > 12
            && hi.max(-lo).max_component() < (10.0 * scale).min(1e6)
            && let Some(wrap) = HullWrap::new(&pts, &lanes, 50.0 * eps, eps)
        {
            let mut triples: Vec<usize> = Vec::new();
            for &group in wrap.groups() {
                Self::gather(group, &pts, least, &mut triples);
            }
            lanes.thin(&pts, 2.0 * eps, &mut triples);
            triples.sort_unstable();
            for t in triples {
                meet(t >> 12, (t >> 6) & 63, t & 63);
            }
        } else {
            for i in 0..n {
                for j in (i + 1)..n {
                    for k in (j + 1)..n {
                        meet(i, j, k);
                    }
                }
            }
        }
        if sides.len() < 4 || !sides.iter().all(|s| s.corners.count_ones() > 2) {
            return None;
        }
        let mut faces: Vec<Face> = Vec::with_capacity(sides.len());
        let mut face_verts: Vec<i32> = Vec::with_capacity(4 * n);
        let mut turns: Vec<(f32, i32)> = Vec::new();
        let mut kept = 0u64;
        for side in &sides {
            Self::outline(side, &pts, least, &mut turns);
            faces.push(Face {
                first: face_verts.len() as i32,
                count: turns.len() as i32,
            });
            for &(_, corner) in &turns {
                face_verts.push(corner);
                kept |= 1u64 << (corner as u32);
            }
        }
        let mut verts: Vec<V3> = Vec::with_capacity(n);
        let mut places = vec![0i32; n];
        for side in &sides {
            Self::for_each(side.corners & kept, |m| {
                places[m] = verts.len() as i32;
                verts.push(pts[m]);
            });
            kept &= !side.corners;
        }
        for fv in &mut face_verts {
            *fv = places[*fv as usize];
        }
        let planes = Self::planes(&verts, &faces, &face_verts);
        let edges = Self::edges(&faces, &face_verts, verts.len());
        let build = HullBuild {
            verts,
            faces,
            face_verts,
            planes,
            edges,
        };
        if build.is_closed() {
            Some(build)
        } else {
            HullShell::new(&pts, eps).map(|shell| shell.build(&pts))
        }
    }

    #[inline(always)]
    fn for_each(mut corners: u64, mut body: impl FnMut(usize)) {
        while corners != 0 {
            body(corners.trailing_zeros() as usize);
            corners &= corners - 1;
        }
    }

    fn gather(group: u64, pts: &[V3], least: f32, triples: &mut Vec<usize>) {
        let first = pts[group.trailing_zeros() as usize];
        let mut x = true;
        let mut y = true;
        let mut z = true;
        Self::for_each(group, |m| {
            x = x && pts[m].x == first.x;
            y = y && pts[m].y == first.y;
            z = z && pts[m].z == first.z;
        });
        let level = x || y || z;
        let mut a = group;
        while a != 0 {
            let i = a.trailing_zeros() as usize;
            a &= a - 1;
            let mut b = a;
            while b != 0 {
                let j = b.trailing_zeros() as usize;
                b &= b - 1;
                let mut c = b;
                while c != 0 {
                    let k = c.trailing_zeros() as usize;
                    c &= c - 1;
                    triples.push((i << 12) | (j << 6) | k);
                    if level && (pts[j] - pts[i]).cross(pts[k] - pts[i]).len() >= least {
                        return;
                    }
                }
            }
        }
    }

    fn outline(side: &Side, pts: &[V3], least: f32, turns: &mut Vec<(f32, i32)>) {
        turns.clear();
        let mut c = V3::ZERO;
        Self::for_each(side.corners, |m| c += pts[m]);
        c /= side.corners.count_ones() as f32;
        let (t1, t2) = tangent_basis(side.normal);
        Self::for_each(side.corners, |m| {
            let d = pts[m] - c;
            turns.push((d.dot(t2).atan2(d.dot(t1)), m as i32));
        });
        turns.sort_by(|a, b| a.0.total_cmp(&b.0));
        let mut i = 0usize;
        while turns.len() > 3 && i < turns.len() {
            let prev = if i == 0 { turns.len() - 1 } else { i - 1 };
            let next = if i + 1 == turns.len() { 0 } else { i + 1 };
            let a = pts[turns[prev].1 as usize];
            let b = pts[turns[i].1 as usize];
            let c = pts[turns[next].1 as usize];
            if (b - a).cross(c - b).dot(side.normal) < least {
                turns.remove(i);
                i = 0;
            } else {
                i += 1;
            }
        }
    }

    fn planes(verts: &[V3], faces: &[Face], face_verts: &[i32]) -> Vec<F4> {
        faces
            .iter()
            .map(|face| {
                let start = face.first as usize;
                let end = (face.first + face.count) as usize;
                let mut normal = V3::ZERO;
                let mut c = V3::ZERO;
                for &fv in &face_verts[start..end] {
                    c += verts[fv as usize];
                }
                c /= face.count as f32;
                let mut a = verts[face_verts[start] as usize] - c;
                let first = a;
                for i in start..end {
                    let b = if i + 1 == end {
                        first
                    } else {
                        verts[face_verts[i + 1] as usize] - c
                    };
                    normal += a.cross(b);
                    a = b;
                }
                normal = normal.norm_or_zero();
                F4::from_v3(normal, normal.dot(c))
            })
            .collect()
    }

    pub fn edges(faces: &[Face], face_verts: &[i32], corners: usize) -> Vec<Edge> {
        let mut edges: Vec<Edge> = Vec::with_capacity(face_verts.len() / 2);
        let mut owners = vec![-1i32; corners * corners];
        for (f, face) in faces.iter().enumerate() {
            let first = face.first as usize;
            let count = face.count as usize;
            for i in 0..count {
                let a = face_verts[first + i];
                let b = face_verts[first + if i + 1 == count { 0 } else { i + 1 }];
                let key = (a.min(b) as usize) * corners + (a.max(b) as usize);
                if owners[key] >= 0 {
                    let idx = owners[key] as usize;
                    let edge = edges[idx];
                    edges[idx].f2 = if edge.f2 == -1 && edge.v1 == b {
                        f as i32
                    } else {
                        edge.f1
                    };
                } else {
                    owners[key] = edges.len() as i32;
                    edges.push(Edge {
                        v1: a,
                        v2: b,
                        f1: f as i32,
                        f2: -1,
                    });
                }
            }
        }
        for edge in &mut edges {
            if edge.f2 == -1 {
                edge.f2 = edge.f1;
            }
        }
        edges
    }

    #[inline(always)]
    fn moments(a: V3, b: V3, c: V3, p: V3, q: V3, r: V3) -> V3 {
        let mut sum = a * p + b * q + c * r;
        sum = sum * 2.0 + a * q + p * b;
        sum = sum + a * r + p * c;
        sum + b * r + q * c
    }

    pub fn mass(
        verts: &[V3],
        corners: Range<usize>,
        faces: &[Face],
        sides: Range<usize>,
        face_verts: &[i32],
        density: f32,
    ) -> MassData {
        let mut c0 = V3::ZERO;
        for i in corners.clone() {
            c0 += verts[i];
        }
        c0 /= corners.len() as f32;
        let arm = |i: usize| verts[corners.start + face_verts[i] as usize] - c0;
        let mut volume: f32 = 0.0;
        let mut center = V3::ZERO;
        let mut squares = V3::ZERO;
        let mut products = V3::ZERO;
        for side in sides {
            let first = faces[side].first as usize;
            let a = arm(first);
            let mut b = arm(first + 1);
            for i in 2..(faces[side].count as usize) {
                let c = arm(first + i);
                let det = a.dot(b.cross(c));
                let vol = det / 6.0;
                volume += vol;
                center += (a + b + c) * (vol / 4.0);
                squares += Self::moments(a, b, c, a, b, c) * (det / 120.0);
                products += Self::moments(
                    a,
                    b,
                    c,
                    V3::new(a.y, a.z, a.x),
                    V3::new(b.y, b.z, b.x),
                    V3::new(c.y, c.z, c.x),
                ) * (det / 120.0);
                b = c;
            }
        }
        if volume <= 1e-9 {
            return MassData {
                mass: 0.0,
                center: c0,
                inertia: M3::ZERO,
            };
        }
        center /= volume;
        let mass = density * volume;
        let mut cov = M3::from_rows(
            V3::new(squares.x, products.x, products.z),
            V3::new(products.x, squares.y, products.y),
            V3::new(products.z, products.y, squares.z),
        ) * density;
        cov = cov - Self::outer(center, center) * mass;
        let tr = cov.cols[0].x + cov.cols[1].y + cov.cols[2].z;
        let inertia = M3::from_diagonal(V3::splat(tr)) - cov;
        MassData {
            mass,
            center: center + c0,
            inertia,
        }
    }

    pub fn mass_build(h: &HullBuild, density: f32) -> MassData {
        Self::mass(
            &h.verts,
            0..h.verts.len(),
            &h.faces,
            0..h.faces.len(),
            &h.face_verts,
            density,
        )
    }

    #[inline(always)]
    pub fn outer(a: V3, b: V3) -> M3 {
        M3::from_cols(a * b.x, a * b.y, a * b.z)
    }
}

pub struct Mass;

impl Mass {
    pub fn sphere(r: f32, density: f32) -> MassData {
        let m = density * 4.0 / 3.0 * core::f32::consts::PI * r * r * r;
        MassData {
            mass: m,
            center: V3::ZERO,
            inertia: M3::from_diagonal(V3::splat(0.4 * m * r * r)),
        }
    }

    pub fn from_box(h: V3, density: f32) -> MassData {
        let m = density * 8.0 * h.x * h.y * h.z;
        let s = h * 2.0;
        MassData {
            mass: m,
            center: V3::ZERO,
            inertia: M3::from_diagonal(
                V3::new(
                    s.y * s.y + s.z * s.z,
                    s.x * s.x + s.z * s.z,
                    s.x * s.x + s.y * s.y,
                ) * (m / 12.0),
            ),
        }
    }

    pub fn capsule(half_height: f32, radius: f32, density: f32) -> MassData {
        let cyl_h = 2.0 * half_height;
        let mc = density * core::f32::consts::PI * radius * radius * cyl_h;
        let ms = density * 4.0 / 3.0 * core::f32::consts::PI * radius * radius * radius;
        let iy = mc * radius * radius / 2.0 + ms * 2.0 * radius * radius / 5.0;
        let ixc = mc * (3.0 * radius * radius + cyl_h * cyl_h) / 12.0;
        let ixs = ms
            * (2.0 * radius * radius / 5.0
                + cyl_h * cyl_h / 4.0
                + 3.0 * cyl_h * radius / 8.0);
        let ix = ixc + ixs;
        MassData {
            mass: mc + ms,
            center: V3::ZERO,
            inertia: M3::from_diagonal(V3::new(ix, iy, ix)),
        }
    }

    pub fn transformed(m: MassData, xf: Transform) -> MassData {
        let r = M3::from_quat(xf.q);
        let c = xf.apply(m.center);
        MassData {
            mass: m.mass,
            center: c,
            inertia: r * m.inertia * r.transpose(),
        }
    }

    pub fn shift(inertia: M3, mass: f32, offset: V3) -> M3 {
        inertia + (M3::from_diagonal(V3::splat(offset.dot(offset))) - HullBuilder::outer(offset, offset)) * mass
    }
}
