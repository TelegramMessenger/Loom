use crate::math::{D3, F4, V3};
use crate::shapes::{Face, HullBuild, HullBuilder};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct I3 {
    x: i64,
    y: i64,
    z: i64,
}

impl I3 {
    const ZERO: Self = Self { x: 0, y: 0, z: 0 };

    #[inline(always)]
    const fn new(x: i64, y: i64, z: i64) -> Self {
        Self { x, y, z }
    }

    #[inline(always)]
    fn wrapping_add(self, b: Self) -> Self {
        Self::new(
            self.x.wrapping_add(b.x),
            self.y.wrapping_add(b.y),
            self.z.wrapping_add(b.z),
        )
    }

    #[inline(always)]
    fn wrapping_sub(self, b: Self) -> Self {
        Self::new(
            self.x.wrapping_sub(b.x),
            self.y.wrapping_sub(b.y),
            self.z.wrapping_sub(b.z),
        )
    }

    #[inline(always)]
    fn cross(self, b: Self) -> Self {
        Self::new(
            self.y
                .wrapping_mul(b.z)
                .wrapping_sub(self.z.wrapping_mul(b.y)),
            self.z
                .wrapping_mul(b.x)
                .wrapping_sub(self.x.wrapping_mul(b.z)),
            self.x
                .wrapping_mul(b.y)
                .wrapping_sub(self.y.wrapping_mul(b.x)),
        )
    }

    #[inline(always)]
    fn dot(self, b: Self) -> i64 {
        self.x
            .wrapping_mul(b.x)
            .wrapping_add(self.y.wrapping_mul(b.y))
            .wrapping_add(self.z.wrapping_mul(b.z))
    }

    #[inline(always)]
    fn to_d3(self) -> D3 {
        D3::new(self.x as f64, self.y as f64, self.z as f64)
    }

    #[inline(always)]
    fn length(self) -> f64 {
        self.to_d3().len()
    }

    #[inline(always)]
    fn axis(self, i: usize) -> i64 {
        match i {
            0 => self.x,
            1 => self.y,
            _ => self.z,
        }
    }

    #[inline(always)]
    fn add_axis(&mut self, i: usize, delta: i64) {
        match i {
            0 => self.x += delta,
            1 => self.y += delta,
            _ => self.z += delta,
        }
    }
}

#[derive(Clone, Debug)]
struct ShellSide {
    corners: Vec<usize>,
    normal: D3,
    offset: f64,
    highest: f64,
    outermost: usize,
}

pub struct HullShell {
    origin: D3,
    step: f64,
    tolerance: f64,
    least: f64,
    pts: Vec<I3>,
    sides: Vec<Option<ShellSide>>,
    owners: Vec<i32>,
}

impl HullShell {
    const STEPS: f64 = 1_048_576.0;

    pub fn new(points: &[V3], tolerance: f32) -> Option<Self> {
        if points.len() < 4 {
            return None;
        }
        let wide: Vec<D3> = points.iter().map(|&p| p.to_d3()).collect();
        let low = wide.iter().copied().fold(wide[0], |a, b| a.min(b));
        let high = wide.iter().copied().fold(wide[0], |a, b| a.max(b));
        let size = high - low;
        let max_size = size.x.max(size.y).max(size.z);
        let step = max_size / Self::STEPS;
        if !(step > 0.0 && step.is_finite()) {
            return None;
        }
        let pts: Vec<I3> = wide
            .iter()
            .map(|&p| {
                let scaled = (p - low) / step;
                I3::new(
                    scaled.x.round() as i64,
                    scaled.y.round() as i64,
                    scaled.z.round() as i64,
                )
            })
            .collect();
        let n = pts.len();
        let mut shell = Self {
            origin: low,
            step,
            tolerance: (tolerance as f64) / step,
            least: 0.0,
            pts,
            sides: Vec::new(),
            owners: vec![-1i32; n * n],
        };
        let a = shell.farthest(|p| -(p.x as f64));
        let pa = shell.pts[a];
        let b = shell.farthest(|p| p.wrapping_sub(pa).length());
        let pb = shell.pts[b];
        let ab = pb.wrapping_sub(pa);
        let c = shell.farthest(|p| p.wrapping_sub(pa).cross(ab).length());
        let pc = shell.pts[c];
        let up = ab.cross(pc.wrapping_sub(pa));
        let mut d = shell.farthest(|p| up.dot(p.wrapping_sub(pa)).unsigned_abs() as f64);
        if up.dot(shell.pts[d].wrapping_sub(pa)) == 0 {
            let spare = (0..n).find(|&i| i != a && i != b && i != c)?;
            let mut axis = 0usize;
            let mut best_mag = up.axis(0).unsigned_abs();
            for i in 1..3 {
                let mag = up.axis(i).unsigned_abs();
                if mag > best_mag {
                    best_mag = mag;
                    axis = i;
                }
            }
            if up.axis(axis) == 0 {
                return None;
            }
            d = spare;
            shell.pts[d].add_axis(axis, 1);
        }
        let height = up.dot(shell.pts[d].wrapping_sub(pa));
        let thickness = (height.unsigned_abs() as f64) / up.length();
        shell.least = (shell.tolerance * (10.0 * thickness * step / size.len()).min(1.0)).max(1e-3);
        let initial = if height < 0 {
            [[a, b, c], [a, d, b], [b, d, c], [c, d, a]]
        } else {
            [[a, c, b], [a, b, d], [b, c, d], [c, a, d]]
        };
        for corners in initial {
            let s = shell.make_side(corners.to_vec());
            shell.add_side(s);
        }
        for _ in 0..n {
            if !shell.grow() {
                break;
            }
        }
        shell.flatten();
        Some(shell)
    }

    fn farthest(&self, distance: impl Fn(I3) -> f64) -> usize {
        let mut best = 0usize;
        let mut most = distance(self.pts[0]);
        for (i, &p) in self.pts.iter().enumerate() {
            let d = distance(p);
            if d > most {
                best = i;
                most = d;
            }
        }
        best
    }

    fn make_side(&self, corners: Vec<usize>) -> ShellSide {
        let first = self.pts[corners[0]];
        let mut normal = I3::ZERO;
        let mut sum = I3::ZERO;
        let len = corners.len();
        for i in 0..len {
            let next = if i + 1 == len { 0 } else { i + 1 };
            normal = normal.wrapping_add(
                self.pts[corners[i]]
                    .wrapping_sub(first)
                    .cross(self.pts[corners[next]].wrapping_sub(first)),
            );
            sum = sum.wrapping_add(self.pts[corners[i]]);
        }
        let n = normal.to_d3().normalize();
        let offset = n.dot(sum.to_d3() / (len as f64));
        let mut highest = f64::NEG_INFINITY;
        let mut outermost = 0usize;
        for (m, &p) in self.pts.iter().enumerate() {
            let height = n.dot(p.to_d3()) - offset;
            if height > highest {
                highest = height;
                outermost = m;
            }
        }
        ShellSide {
            corners,
            normal: n,
            offset,
            highest,
            outermost,
        }
    }

    fn side_edges(&self, index: usize) -> Vec<(usize, usize, i32)> {
        let Some(side) = self.sides[index].as_ref() else {
            return Vec::new();
        };
        let corners = &side.corners;
        let len = corners.len();
        let n = self.pts.len();
        let mut out = Vec::with_capacity(len);
        for i in 0..len {
            let from = corners[i];
            let to = corners[if i + 1 == len { 0 } else { i + 1 }];
            out.push((from, to, self.owners[to * n + from]));
        }
        out
    }

    fn add_side(&mut self, side: ShellSide) {
        let idx = self.sides.len();
        let n = self.pts.len();
        let corners = &side.corners;
        let len = corners.len();
        for i in 0..len {
            let from = corners[i];
            let to = corners[if i + 1 == len { 0 } else { i + 1 }];
            self.owners[from * n + to] = idx as i32;
        }
        self.sides.push(Some(side));
    }

    fn replace(&mut self, old: &[usize], new_sides: Vec<ShellSide>) {
        for &index in old {
            self.sides[index] = None;
        }
        for side in new_sides {
            self.add_side(side);
        }
    }

    fn rim(&self, inner: &[usize]) -> Option<Vec<usize>> {
        let n = self.pts.len();
        let mut next = vec![-1i32; n];
        let mut start = -1i32;
        let mut count = 0usize;
        for &index in inner {
            for (from, to, across) in self.side_edges(index) {
                if across >= 0 && inner.contains(&(across as usize)) {
                    continue;
                }
                if next[from] >= 0 {
                    return None;
                }
                next[from] = to as i32;
                start = from as i32;
                count += 1;
            }
        }
        if count <= 2 || start < 0 {
            return None;
        }
        let start = start as usize;
        let mut loop_verts = Vec::with_capacity(count);
        loop_verts.push(start);
        let mut corner = next[start];
        while corner >= 0 && (corner as usize) != start && loop_verts.len() < count {
            loop_verts.push(corner as usize);
            corner = next[corner as usize];
        }
        if corner >= 0 && (corner as usize) == start && loop_verts.len() == count {
            Some(loop_verts)
        } else {
            None
        }
    }

    fn grow(&mut self) -> bool {
        let mut first: Option<usize> = None;
        let mut corner = 0usize;
        let mut highest = self.least;
        for (index, side_opt) in self.sides.iter().enumerate() {
            if let Some(side) = side_opt
                && side.highest > highest
            {
                first = Some(index);
                corner = side.outermost;
                highest = side.highest;
            }
        }
        let Some(first_idx) = first else {
            return false;
        };
        let mut seen = vec![first_idx];
        let mut place = 0usize;
        while place < seen.len() {
            let cur = seen[place];
            for (_, _, across) in self.side_edges(cur) {
                if across < 0 {
                    continue;
                }
                let across_idx = across as usize;
                if seen.contains(&across_idx) {
                    continue;
                }
                let Some(side) = self.sides[across_idx].as_ref() else {
                    continue;
                };
                let c = &side.corners;
                let n = self.pts[c[1]]
                    .wrapping_sub(self.pts[c[0]])
                    .cross(self.pts[c[2]].wrapping_sub(self.pts[c[0]]));
                if n.dot(self.pts[corner].wrapping_sub(self.pts[c[0]])) >= 0 {
                    seen.push(across_idx);
                }
            }
            place += 1;
        }
        let Some(loop_verts) = self.rim(&seen) else {
            return false;
        };
        let len = loop_verts.len();
        let new_sides: Vec<ShellSide> = (0..len)
            .map(|i| {
                let next = if i + 1 == len { 0 } else { i + 1 };
                self.make_side(vec![loop_verts[i], loop_verts[next], corner])
            })
            .collect();
        self.replace(&seen, new_sides);
        true
    }

    fn flatten(&mut self) {
        let mut index = 0usize;
        while index < self.sides.len() {
            let edges = self.side_edges(index);
            for (_, _, across) in edges {
                if across < 0 {
                    continue;
                }
                let across_idx = across as usize;
                let Some(whole) = self.joined(index, across_idx) else {
                    continue;
                };
                self.replace(&[index, across_idx], vec![whole]);
                break;
            }
            index += 1;
        }
    }

    fn joined(&self, a: usize, b: usize) -> Option<ShellSide> {
        let first = self.sides[a].as_ref()?;
        let second = self.sides[b].as_ref()?;
        if first.normal.dot(second.normal) <= 0.9 {
            return None;
        }
        let loop_verts = self.rim(&[a, b])?;
        let whole = self.make_side(loop_verts.clone());
        if whole.highest > self.tolerance {
            return None;
        }
        let corners: Vec<D3> = loop_verts.iter().map(|&m| self.pts[m].to_d3()).collect();
        let len = corners.len();
        for i in 0..len {
            let p = corners[i];
            let q = corners[(i + 1) % len];
            let r = corners[(i + 2) % len];
            if whole.normal.dot(p) - whole.offset < -self.tolerance
                || (q - p).cross(r - q).dot(whole.normal) < 0.0
            {
                return None;
            }
        }
        Some(whole)
    }

    pub fn build(&self, points: &[V3]) -> HullBuild {
        let mut verts: Vec<V3> = Vec::new();
        let mut faces: Vec<Face> = Vec::new();
        let mut face_verts: Vec<i32> = Vec::new();
        let mut planes: Vec<F4> = Vec::new();
        let mut places = vec![-1i32; self.pts.len()];
        for side in self.sides.iter().flatten() {
            faces.push(Face {
                first: face_verts.len() as i32,
                count: side.corners.len() as i32,
            });
            for &m in &side.corners {
                if places[m] < 0 {
                    places[m] = verts.len() as i32;
                    verts.push(points[m]);
                }
                face_verts.push(places[m]);
            }
            planes.push(F4::from_v3(
                side.normal.to_v3(),
                (side.offset * self.step + side.normal.dot(self.origin)) as f32,
            ));
        }
        let edges = HullBuilder::edges(&faces, &face_verts, verts.len());
        HullBuild {
            verts,
            faces,
            face_verts,
            planes,
            edges,
        }
    }
}
