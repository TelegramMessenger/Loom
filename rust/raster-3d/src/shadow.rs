pub const MAP_SIZE: usize = 1024;
const MAP_AREA: usize = MAP_SIZE * MAP_SIZE;
const MAX_OVERDRAW: usize = 16;

#[derive(Clone, Copy)]
pub struct Projection {
    pub columns: [[f32; 4]; 4],
    pub texel: f32,
    pub bias: f32,
}

#[derive(Clone, Copy)]
pub struct CutoutSamples {
    pub origin: [f32; 3],
    pub dx: [f32; 3],
    pub dy: [f32; 3],
    pub steps: [f32; 4],
    pub seen: [bool; 4],
}

impl CutoutSamples {
    pub fn weights(&self, lane: usize) -> [f32; 3] {
        std::array::from_fn(|axis| self.origin[axis] + self.dx[axis] * self.steps[lane])
    }
}

pub type Cutout<'a> = dyn FnMut(CutoutSamples) -> [bool; 4] + 'a;
pub type Opacity<'a> = dyn FnMut([f32; 3]) -> bool + 'a;

#[derive(Default)]
pub struct ShadowMap {
    columns: [[f32; 3]; 4],
    offset: f32,
    bias: f32,
    depth: Vec<f32>,
    remaining: isize,
    corners: Vec<[f32; 3]>,
}

impl ShadowMap {
    pub fn begin(&mut self, projection: Projection) {
        let half = MAP_SIZE as f32 * 0.5;
        self.columns = projection
            .columns
            .map(|[x, y, z, _]| [x * half, y * -half, z]);
        self.columns[3][0] += half;
        self.columns[3][1] += half;
        self.offset = projection.texel * 1.5;
        self.bias = projection.bias;
        self.remaining = (MAP_AREA * MAX_OVERDRAW) as isize;
        if self.depth.is_empty() {
            self.depth.resize(MAP_AREA, 1.0);
        } else {
            self.depth.fill(1.0);
        }
    }

    pub fn bytes(&self) -> usize {
        self.depth.capacity() * size_of::<f32>() + self.corners.capacity() * size_of::<[f32; 3]>()
    }

    pub fn depth(&self) -> &[f32] {
        &self.depth
    }

    pub fn remaining(&self) -> isize {
        self.remaining
    }

    pub fn project(&self, point: [f32; 3]) -> [f32; 3] {
        project(self.columns, point)
    }

    pub fn cast(
        &mut self,
        points: [[f32; 3]; 3],
        culls: bool,
        cutout: Option<&mut Cutout<'_>>,
        opacity: Option<&mut Opacity<'_>>,
    ) {
        if self.remaining < 0 || self.depth.is_empty() {
            return;
        }
        let corners = points.map(|point| self.project(point));
        if let Some(triangle) = Triangle::new(corners, culls) {
            triangle.rasterize(&mut self.depth, &mut self.remaining, cutout, opacity);
        }
    }

    pub fn cast_plain(
        &mut self,
        indices: &[u32],
        base: usize,
        vertices: &[[f32; 3]],
        casters: &[[f32; 3]],
        culls: bool,
    ) {
        if self.remaining < 0 || self.depth.is_empty() {
            return;
        }
        let points = if casters.is_empty() {
            vertices.get(base..).unwrap_or_default()
        } else {
            casters
        };
        self.corners.clear();
        let columns = self.columns;
        self.corners
            .extend(points.iter().map(|&point| project(columns, point)));
        for &[a, b, c] in indices.as_chunks::<3>().0 {
            if self.remaining < 0 {
                break;
            }
            let (Some(&a), Some(&b), Some(&c)) = (
                self.corners.get(a as usize),
                self.corners.get(b as usize),
                self.corners.get(c as usize),
            ) else {
                continue;
            };
            if let Some(triangle) = Triangle::new([a, b, c], culls) {
                triangle.rasterize(&mut self.depth, &mut self.remaining, None, None);
            }
        }
    }

    pub fn visibility(&self, world: [f32; 3], normal: [f32; 3]) -> f32 {
        if self.remaining < 0 {
            return 1.0;
        }
        let point = std::array::from_fn(|axis| world[axis] + normal[axis] * self.offset);
        visibility(&self.depth, self.project(point), self.bias)
    }
}

fn project(columns: [[f32; 3]; 4], [x, y, z]: [f32; 3]) -> [f32; 3] {
    std::array::from_fn(|i| {
        columns[0][i] * x + columns[1][i] * y + columns[2][i] * z + columns[3][i]
    })
}

impl crate::shading::Shadow for ShadowMap {
    fn visibility(&self, world: [f32; 3], normal: [f32; 3]) -> f32 {
        ShadowMap::visibility(self, world, normal)
    }
}

pub fn card_axes(direction: [f32; 3]) -> ([f32; 3], [f32; 3]) {
    let across = cross([0.0, 1.0, 0.0], direction);
    let [x, y, z] = across;
    let length = (x * x + y * y + z * z).sqrt();
    let right = if length > 1e-3 {
        across.map(|component| component / length)
    } else {
        [1.0, 0.0, 0.0]
    };
    (right, cross(direction, right))
}

fn cross([ax, ay, az]: [f32; 3], [bx, by, bz]: [f32; 3]) -> [f32; 3] {
    [ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx]
}

enum EdgeSide {
    Left,
    Right,
    Open,
    Closed,
}

struct Edge {
    side: EdgeSide,
    start: f64,
    slope: f64,
}

impl Edge {
    fn new([ax, ay, _]: [f64; 3], [bx, by, _]: [f64; 3]) -> Self {
        let across = ay - by;
        let down = bx - ax;
        let offset = by * ax - bx * ay;
        if across == 0.0 {
            Self {
                side: if down > 0.0 {
                    EdgeSide::Closed
                } else {
                    EdgeSide::Open
                },
                start: offset,
                slope: down,
            }
        } else {
            Self {
                side: if across > 0.0 {
                    EdgeSide::Left
                } else {
                    EdgeSide::Right
                },
                start: -offset / across,
                slope: -down / across,
            }
        }
    }

    fn clip(&self, line: f64, left: &mut f64, right: &mut f64) {
        let at = self.start + self.slope * line;
        match self.side {
            EdgeSide::Left => *left = left.max(at - 0.5),
            EdgeSide::Right => *right = right.min(at - 0.5),
            EdgeSide::Open if at <= 0.0 => *right = 0.0,
            EdgeSide::Closed if at < 0.0 => *right = 0.0,
            EdgeSide::Open | EdgeSide::Closed => {}
        }
    }
}

struct Triangle {
    origin: [f64; 3],
    next: [f64; 3],
    last: [f64; 3],
    area: f64,
    flipped: bool,
    across: f64,
    down: f64,
    bias: f64,
    top: usize,
    bottom: usize,
    edges: [Edge; 3],
}

impl Triangle {
    fn new(points: [[f32; 3]; 3], culls: bool) -> Option<Self> {
        let [p, s, t] = points.map(|point| point.map(f64::from));
        let turn = (s[0] - p[0]) * (t[1] - p[1]) - (s[1] - p[1]) * (t[0] - p[0]);
        let flipped = turn < 0.0;
        if !turn.is_finite() || turn == 0.0 || (culls && !flipped) {
            return None;
        }

        let top = (p[1].min(s[1].min(t[1])) - 0.5).ceil().max(0.0);
        let bottom = (p[1].max(s[1].max(t[1])) - 0.5)
            .floor()
            .min((MAP_SIZE - 1) as f64);
        if top > bottom
            || p[0].min(s[0].min(t[0])) >= MAP_SIZE as f64
            || p[0].max(s[0].max(t[0])) < 0.0
        {
            return None;
        }

        let (q, r) = if flipped { (t, s) } else { (s, t) };
        let area = turn.abs();
        let dz1 = q[2] - p[2];
        let dz2 = r[2] - p[2];
        let across = (dz1 * (r[1] - p[1]) - dz2 * (q[1] - p[1])) / area;
        let down = (dz2 * (q[0] - p[0]) - dz1 * (r[0] - p[0])) / area;
        let bias = (2.5 * across.abs().max(down.abs()) + f64::from(f32::EPSILON) * 2.0).min(0.02);
        Some(Self {
            origin: p,
            next: q,
            last: r,
            area,
            flipped,
            across,
            down,
            bias,
            top: top as usize,
            bottom: bottom as usize,
            edges: [Edge::new(p, q), Edge::new(q, r), Edge::new(r, p)],
        })
    }

    fn weight_steps(&self) -> ([f32; 3], [f32; 3]) {
        let [px, py, _] = self.origin;
        let [qx, qy, _] = self.next;
        let [rx, ry, _] = self.last;
        let mut dx = [qy - ry, ry - py, py - qy].map(|value| (value / self.area) as f32);
        let mut dy = [rx - qx, px - rx, qx - px].map(|value| (value / self.area) as f32);
        if self.flipped {
            dx.swap(1, 2);
            dy.swap(1, 2);
        }
        (dx, dy)
    }

    fn rasterize(
        &self,
        depth: &mut [f32],
        remaining: &mut isize,
        mut cutout: Option<&mut Cutout<'_>>,
        mut opacity: Option<&mut Opacity<'_>>,
    ) {
        let masked = cutout.is_some() || opacity.is_some();
        let (dx, dy) = if masked {
            self.weight_steps()
        } else {
            ([0.0; 3], [0.0; 3])
        };
        let [px, py, pz] = self.origin;
        *remaining -= (self.bottom - self.top + 1) as isize;
        for row in self.top..=self.bottom {
            let line = row as f64 + 0.5;
            let (mut left, mut right) = (0.0, MAP_SIZE as f64);
            for edge in &self.edges {
                edge.clip(line, &mut left, &mut right);
            }
            if left >= right {
                continue;
            }
            let (start, end) = (left.ceil() as usize, right.ceil() as usize);
            if start == end && !masked {
                continue;
            }
            *remaining -= (end - start) as isize;
            if *remaining < 0 {
                return;
            }
            let initial = pz + self.down * (line - py) + self.across * (start as f64 + 0.5 - px);
            let span = &mut depth[row * MAP_SIZE + start..row * MAP_SIZE + end];
            if !masked {
                write_depth(span, initial, self.across, self.bias);
                continue;
            }
            let origin = [
                1.0 + dy[0] * (line - py) as f32,
                dy[1] * (line - py) as f32,
                dy[2] * (line - py) as f32,
            ];
            for (group, texels) in span.chunks_mut(4).enumerate() {
                let mut input = CutoutSamples {
                    origin,
                    dx,
                    dy,
                    steps: [0.0; 4],
                    seen: [false; 4],
                };
                let mut values = [0.0; 4];
                for (lane, &texel) in texels.iter().enumerate() {
                    let index = group * 4 + lane;
                    let z = initial + index as f64 * self.across;
                    let value = (z + self.bias) as f32;
                    if z >= 0.0 && value < texel {
                        values[lane] = value;
                        input.steps[lane] = ((start + index) as f64 + 0.5 - px) as f32;
                        input.seen[lane] = true;
                    }
                }
                if !input.seen.iter().any(|&seen| seen) {
                    continue;
                }
                let covered = cutout.as_mut().map_or(input.seen, |test| test(input));
                for (lane, texel) in texels.iter_mut().enumerate() {
                    if input.seen[lane]
                        && covered[lane]
                        && opacity
                            .as_mut()
                            .is_none_or(|test| test(input.weights(lane)))
                    {
                        *texel = values[lane];
                    }
                }
            }
        }
    }
}

fn write_depth(depth: &mut [f32], first: f64, step: f64, bias: f64) {
    if depth.len() >= 4 && first >= 0.0 && first + (depth.len() - 1) as f64 * step >= 0.0 {
        let (groups, tail) = depth.as_chunks_mut::<4>();
        for (group, texels) in groups.iter_mut().enumerate() {
            for (lane, texel) in texels.iter_mut().enumerate() {
                let value = (first + (group * 4 + lane) as f64 * step + bias) as f32;
                if value < *texel {
                    *texel = value;
                }
            }
        }
        write_tail(tail, groups.len() * 4, first, step, bias);
    } else {
        write_tail(depth, 0, first, step, bias);
    }
}

fn write_tail(depth: &mut [f32], start: usize, first: f64, step: f64, bias: f64) {
    for (index, texel) in depth.iter_mut().enumerate() {
        let z = first + (start + index) as f64 * step;
        let value = (z + bias) as f32;
        if z >= 0.0 && value < *texel {
            *texel = value;
        }
    }
}

pub fn visibility(depth: &[f32], [x, y, z]: [f32; 3], bias: f32) -> f32 {
    let side = MAP_SIZE as f32;
    if !(x > 0.0 && x < side && y > 0.0 && y < side && z < 1.0) {
        return 1.0;
    }
    let (left, top, reference) = (x - 1.25, y - 1.25, z - bias);
    let share = match nearer(depth, left, top, reference) {
        Some(u16::MAX) => return 1.0,
        Some(0) => 0.0,
        Some(bits) => blended(bits, x, y, left as usize, top as usize),
        None => filtered(depth, x, y, reference),
    };
    let fade = (x.min(side - x).min(y.min(side - y)) * (24.0 / side)).min(1.0);
    1.0 + (share - 1.0) * fade
}

pub fn nearer(depth: &[f32], x: f32, y: f32, z: f32) -> Option<u16> {
    let last = (MAP_SIZE - 3) as f32;
    if !(x >= 0.0 && y >= 0.0 && x < last && y < last) {
        return None;
    }
    let start = y as usize * MAP_SIZE + x as usize;
    let block = depth.get(start..start + 3 * MAP_SIZE + 4)?;
    let mut bits = 0;
    for row in 0..4 {
        for column in 0..4 {
            bits |= u16::from(z < block[row * MAP_SIZE + column]) << (row * 4 + column);
        }
    }
    Some(bits)
}

fn blended(bits: u16, x: f32, y: f32, column: usize, row: usize) -> f32 {
    taps(x, y, |x, y| {
        let (i, j) = (x as usize, y as usize);
        let bits = bits >> ((j - row) * 4 + i - column);
        let values = [0, 1, 4, 5].map(|shift| f32::from((bits >> shift) & 1));
        bilinear(values, x - i as f32, y - j as f32)
    })
}

pub fn filtered(depth: &[f32], x: f32, y: f32, z: f32) -> f32 {
    if depth.len() < MAP_AREA || !x.is_finite() || !y.is_finite() {
        return 1.0;
    }
    taps(x, y, |x, y| {
        let (left, top) = (x.floor(), y.floor());
        let last = (MAP_SIZE - 1) as f32;
        let x0 = left.clamp(0.0, last) as usize;
        let x1 = (left + 1.0).clamp(0.0, last) as usize;
        let y0 = top.clamp(0.0, last) as usize * MAP_SIZE;
        let y1 = (top + 1.0).clamp(0.0, last) as usize * MAP_SIZE;
        let values =
            [y0 + x0, y0 + x1, y1 + x0, y1 + x1].map(|index| f32::from(u8::from(z < depth[index])));
        bilinear(values, x - left, y - top)
    })
}

fn taps(x: f32, y: f32, mut tap: impl FnMut(f32, f32) -> f32) -> f32 {
    let (left, right, top, bottom) = (x - 1.25, x + 0.25, y - 1.25, y + 0.25);
    let upper = tap(left, top) + tap(right, top);
    let lower = tap(left, bottom) + tap(right, bottom);
    (upper + lower) * 0.25
}

fn bilinear([a, b, c, d]: [f32; 4], x: f32, y: f32) -> f32 {
    let upper = a + (b - a) * x;
    let lower = c + (d - c) * x;
    upper + (lower - upper) * y
}

#[cfg(test)]
mod tests {
    use super::*;

    fn projection() -> Projection {
        Projection {
            columns: [
                [0.25, 0.0, 0.0, 0.0],
                [0.0, 0.25, 0.0, 0.0],
                [0.0, 0.0, -0.125, 0.0],
                [0.0, 0.0, 0.5, 1.0],
            ],
            texel: 8.0 / 1024.0,
            bias: 0.001,
        }
    }

    struct Random(u64);

    impl Random {
        fn next(&mut self, count: usize) -> usize {
            self.0 = self
                .0
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            (self.0 >> 33) as usize % count
        }

        fn signed(&mut self, reach: f32) -> f32 {
            (self.next(1 << 24) as f32 / (1 << 24) as f32 * 2.0 - 1.0) * reach
        }
    }

    fn compare(points: &[[f32; 3]], indices: &[u32], casters: &[[f32; 3]], culls: bool) -> bool {
        let (mut batch, mut single) = (ShadowMap::default(), ShadowMap::default());
        batch.begin(projection());
        single.begin(projection());
        batch.cast_plain(indices, 0, points, casters, culls);
        let places = if casters.is_empty() { points } else { casters };
        for &[a, b, c] in indices.as_chunks::<3>().0 {
            if let (Some(&a), Some(&b), Some(&c)) = (
                places.get(a as usize),
                places.get(b as usize),
                places.get(c as usize),
            ) {
                single.cast([a, b, c], culls, None, None);
            }
        }
        assert_eq!(batch.remaining(), single.remaining());
        assert!(
            batch
                .depth()
                .iter()
                .zip(single.depth())
                .all(|(a, b)| a.to_bits() == b.to_bits())
        );
        batch.remaining() < 0
    }

    #[test]
    fn batch_and_single_triangles_produce_the_same_depth() {
        let mut random = Random(11);
        for (count, reach, size) in [
            (400, 5.0, 0.02),
            (300, 4.0, 0.3),
            (60, 6.0, 3.0),
            (12, 3.0, 40.0),
            (8, 1.0, 3e4),
        ] {
            let mut points = Vec::with_capacity(count * 3);
            for _ in 0..count {
                let position: [f32; 3] = std::array::from_fn(|_| random.signed(reach));
                for _ in 0..3 {
                    points.push(position.map(|coordinate| coordinate + random.signed(size)));
                }
            }
            let indices: Vec<_> = (0..points.len() as u32).collect();
            for culls in [false, true] {
                compare(&points, &indices, &[], culls);
            }
        }
    }

    #[test]
    fn pixel_lines_invalid_vertices_and_explicit_casters() {
        let mut points = vec![
            [f32::NAN, 0.0, 0.0],
            [f32::INFINITY, 0.0, 0.0],
            [0.0, 0.0, f32::NAN],
            [0.0, 0.0, f32::INFINITY],
            [1e30, 1.0, 0.0],
            [-1e30, -1.0, 0.0],
            [1.0, 1e38, 0.0],
            [0.0, 0.0, 1e38],
        ];
        let mut random = Random(5);
        for _ in 0..60 {
            let row = random.signed(512.0).round();
            let column = random.signed(512.0).round();
            let half = random.next(2) as f32 * 0.5;
            points.push([
                (column + half) / 128.0,
                (row + half) / 128.0,
                random.signed(4.5),
            ]);
        }
        let mut indices = vec![0, 0, 0, 8, 8, 9, 200, 8, 9];
        indices.extend((0..450).map(|_| random.next(points.len()) as u32));
        indices.push(9);
        compare(&points, &indices, &[], false);
        compare(&points, &indices, &[], true);
        let casters: Vec<_> = points
            .iter()
            .map(|point| point.map(|value| value * 0.5))
            .collect();
        compare(&points, &indices, &casters, false);
        compare(&points, &[], &[], false);
        compare(&[], &[0, 1, 2], &[], false);
    }

    #[test]
    fn stops_when_the_shadow_map_is_spent() {
        let points = [
            [-9.0, -9.0, 0.0],
            [9.0, -9.0, 1.0],
            [0.0, 12.0, -1.0],
            [-1.0, -1.0, 3.0],
            [1.0, -1.0, 3.0],
            [0.0, 1.0, 3.0],
        ];
        let mut indices = [0, 1, 2].repeat(40);
        indices.extend([3, 4, 5]);
        assert!(compare(&points, &indices, &[], false));
        let mut map = ShadowMap::default();
        map.begin(projection());
        map.cast_plain(&indices, 0, &points, &[], false);
        assert_eq!(map.visibility([0.0, 0.0, -3.0], [0.0; 3]), 1.0);
        map.begin(projection());
        assert_eq!(map.remaining(), (MAP_AREA * MAX_OVERDRAW) as isize);
        assert!(map.depth().iter().all(|&depth| depth == 1.0));
    }

    #[test]
    fn block_lookups_read_only_whole_blocks_inside_the_map() {
        let last = (MAP_SIZE - 4) as f32;
        let mut depth = vec![0.5; MAP_AREA];
        let all = u16::MAX;
        assert_eq!(nearer(&depth, 0.0, 0.0, 0.25), Some(all));
        assert_eq!(nearer(&depth, last, last, 0.25), Some(all));
        assert_eq!(nearer(&depth, last.next_up(), 0.75, 0.25), Some(all));
        assert_eq!(nearer(&depth, last, last, 0.5), Some(0));
        assert_eq!(nearer(&depth, 4.0, 4.0, f32::NAN), Some(0));
        assert_eq!(nearer(&depth, last + 1.0, 4.0, 0.25), None);
        assert_eq!(nearer(&depth, 4.0, last + 1.0, 0.25), None);
        assert_eq!(nearer(&depth, -0.5, 4.0, 0.25), None);
        assert_eq!(nearer(&depth, 4.0, -0.5, 0.25), None);
        assert_eq!(nearer(&depth[..MAP_AREA - 1], last, last, 0.25), None);
        assert_eq!(nearer(&[], 0.0, 0.0, 0.25), None);
        for texel in 0..16 {
            depth[(MAP_SIZE - 4 + texel / 4) * MAP_SIZE + MAP_SIZE - 4 + texel % 4] = 0.0;
            assert_eq!(
                nearer(&depth, last, last, 0.25),
                Some(((u32::from(all) >> (texel + 1)) << (texel + 1)) as u16)
            );
        }
    }

    #[test]
    fn block_lookups_match_filtered_visibility_bit_for_bit() {
        let depth: Vec<_> = (0..MAP_AREA)
            .map(|i| {
                let block = i / MAP_SIZE / 5 * 31 + i % MAP_SIZE / 7 * 17;
                (block % 4) as f32 / 4.0
                    + if block % 3 == 0 {
                        (i % 8) as f32 / 64.0
                    } else {
                        0.0
                    }
            })
            .collect();
        let mut places: Vec<f32> = vec![
            -1.0,
            0.0,
            1.25,
            1.75,
            2.0,
            3.75,
            20.0,
            24.0,
            255.75,
            511.75,
            1020.0,
            1021.25,
            1022.25,
            1023.0,
            1024.0,
            f32::NAN,
            f32::INFINITY,
        ];
        let limits: Vec<_> = places
            .iter()
            .flat_map(|&value| [value.next_up(), value.next_down()])
            .collect();
        places.extend(limits);
        let depths = [
            f32::NAN,
            f32::NEG_INFINITY,
            -1.0,
            -0.0,
            0.0,
            0.125,
            0.25,
            0.5,
            0.75,
            0.875,
            1.0_f32.next_down(),
            1.0,
            2.0,
            f32::INFINITY,
        ];
        let coordinate = |random: &mut Random| match random.next(8) {
            0 => places[random.next(places.len())],
            1 => random.next(1 << 9) as f32 / 16.0,
            2 => MAP_SIZE as f32 - random.next(1 << 9) as f32 / 16.0,
            _ => random.next(1 << 30) as f32 / (1 << 20) as f32,
        };
        let side = MAP_SIZE as f32;
        let mut random = Random(0x9e3779b97f4a7c15);
        let (mut lit, mut shaded, mut mixed, mut edge, mut faded, mut outside) = (0, 0, 0, 0, 0, 0);
        for step in 0..200_000 {
            let x = coordinate(&mut random);
            let y = coordinate(&mut random);
            let z = if step % 5 == 0 {
                depths[random.next(depths.len())]
            } else {
                random.next(1 << 24) as f32 / (1 << 24) as f32
            };
            let bias = if step % 2 == 0 { 0.0 } else { 0.001 };
            let actual = visibility(&depth, [x, y, z], bias);
            if !(x > 0.0 && x < side && y > 0.0 && y < side && z < 1.0) {
                outside += 1;
                assert_eq!(actual, 1.0);
                continue;
            }
            let distance = x.min(side - x).min(y.min(side - y));
            let fade = (distance * (24.0 / side)).min(1.0);
            let expected = 1.0 + (filtered(&depth, x, y, z - bias) - 1.0) * fade;
            assert_eq!(actual.to_bits(), expected.to_bits(), "{x}, {y}, {z}");
            if distance * 24.0 < side {
                faded += 1;
            }
            match nearer(&depth, x - 1.25, y - 1.25, z - bias) {
                Some(u16::MAX) => lit += 1,
                Some(0) => shaded += 1,
                Some(_) => mixed += 1,
                None => edge += 1,
            }
        }
        assert!(
            [lit, shaded, mixed, edge, faded, outside]
                .into_iter()
                .all(|count| count > 5_000)
        );
    }

    #[test]
    fn coverage_preserves_vertex_order_and_combines_cutout_and_opacity() {
        let [a, b, c] = [[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]];
        let (mut map, mut reversed) = (ShadowMap::default(), ShadowMap::default());
        map.begin(projection());
        reversed.begin(projection());
        let mut cutout = |samples: CutoutSamples| {
            std::array::from_fn(|lane| samples.seen[lane] && samples.weights(lane)[0] >= 0.25)
        };
        map.cast(
            [a, b, c],
            false,
            Some(&mut cutout),
            Some(&mut |weights: [f32; 3]| weights[1] >= 0.25),
        );
        reversed.cast(
            [a, c, b],
            false,
            Some(&mut cutout),
            Some(&mut |weights: [f32; 3]| weights[2] >= 0.25),
        );
        assert!(map.depth() == reversed.depth());
        assert_eq!(map.remaining(), reversed.remaining());
        assert_eq!(map.depth()[480 * MAP_SIZE + 550], 0.5 + f32::EPSILON * 2.0);
        assert_eq!(map.depth()[480 * MAP_SIZE + 520], 1.0);
        assert_eq!(map.depth()[410 * MAP_SIZE + 530], 1.0);
    }

    #[test]
    fn card_axes_cover_vertical_and_horizontal_light() {
        assert_eq!(
            card_axes([0.0, 1.0, 0.0]),
            ([1.0, 0.0, 0.0], [0.0, 0.0, -1.0])
        );
        assert_eq!(
            card_axes([0.0, 0.0, 1.0]),
            ([1.0, 0.0, 0.0], [0.0, 1.0, 0.0])
        );
    }
}
