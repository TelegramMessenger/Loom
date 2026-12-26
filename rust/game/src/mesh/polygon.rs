use super::{MAX_POLYGON_POINTS, MAX_POLYGONS};
use crate::{
    Point3,
    number::{max, min},
};

const MAX_COORDINATE: f32 = 1e7;
const MIN_NORMAL_Y: f32 = 0.01;
pub(super) const SLACK: f32 = 1e-4;
const SLOTS: usize = MAX_POLYGON_POINTS + 2;
pub(super) const LANES: usize = 4;

pub(super) struct Shape {
    pub centroid: Point3,
    normal: Point3,
    thickness: f32,
    pub first: u32,
    pub count: u32,
}

#[derive(Clone, Copy)]
pub(super) struct Bounds {
    pub low: [f32; 2],
    pub high: [f32; 2],
}

#[derive(Default)]
pub(super) struct Polygons {
    pub shapes: Vec<Shape>,
    pub bounds: Vec<Bounds>,
    pub xs: Vec<f32>,
    pub ys: Vec<f32>,
    pub zs: Vec<f32>,
    pub owners: Vec<u16>,
}

pub(super) fn minus(a: Point3, b: Point3) -> Point3 {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}

pub(super) fn dot(a: Point3, b: Point3) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

#[inline(always)]
fn each<A: Copy, B: Copy, C>(a: [A; LANES], b: [B; LANES], of: impl Fn(A, B) -> C) -> [C; LANES] {
    std::array::from_fn(|lane| of(a[lane], b[lane]))
}

#[inline(always)]
pub(super) fn distance_squared(a: Point3, b: Point3) -> f32 {
    let offset = minus(a, b);
    dot(offset, offset)
}

#[inline(always)]
pub(super) fn orient(a: Point3, b: Point3, c: Point3) -> f32 {
    (b[2] - a[2]) * (c[0] - a[0]) - (b[0] - a[0]) * (c[2] - a[2])
}

#[inline(always)]
pub(super) fn flat_distance_squared(a: Point3, b: Point3) -> f32 {
    let (dx, dz) = (a[0] - b[0], a[2] - b[2]);
    dx * dx + dz * dz
}

fn normal_of(points: &[Point3; SLOTS], count: usize) -> Option<Point3> {
    let mut normal = [0.0; 3];
    let mut b = [0.0; 3];
    for point in &points[1..=count] {
        let a = b;
        b = minus(*point, points[0]);
        normal[0] += (a[1] - b[1]) * (a[2] + b[2]);
        normal[1] += (a[2] - b[2]) * (a[0] + b[0]);
        normal[2] += (a[0] - b[0]) * (a[1] + b[1]);
    }
    let length = dot(normal, normal).sqrt();
    (length.is_finite() && length > 1e-10).then(|| normal.map(|axis| axis / length))
}

#[inline(always)]
fn bends_inwards(a: Point3, b: Point3, c: Point3) -> bool {
    let turn = orient(a, b, c);
    turn < 0.0 && turn * turn > 1e-8 * (flat_distance_squared(a, b) * flat_distance_squared(b, c))
}

impl Bounds {
    #[inline(always)]
    pub fn flat_distance_squared(&self, point: Point3) -> f32 {
        let gap_x = max(max(0.0, self.low[0] - point[0]), point[0] - self.high[0]);
        let gap_z = max(max(0.0, self.low[1] - point[2]), point[2] - self.high[1]);
        gap_x * gap_x + gap_z * gap_z
    }
}

impl Shape {
    #[inline(always)]
    pub fn height(&self, x: f32, z: f32) -> f32 {
        let (normal, center) = (self.normal, self.centroid);
        center[1] - (normal[0] * (x - center[0]) + normal[2] * (z - center[2])) / normal[1]
    }
}

impl Polygons {
    pub fn new<P: AsRef<[Point3]>>(input: &[P]) -> Self {
        let count = input.len().min(MAX_POLYGONS);
        let mut polygons = Self {
            shapes: Vec::with_capacity(count),
            bounds: Vec::with_capacity(count),
            xs: Vec::with_capacity(count * 5),
            ys: Vec::with_capacity(count * 5),
            zs: Vec::with_capacity(count * 5),
            owners: Vec::with_capacity(count * 5),
        };
        for polygon in input {
            if polygons.len() >= MAX_POLYGONS {
                break;
            }
            polygons.admit(polygon.as_ref());
        }
        polygons
    }

    pub fn len(&self) -> usize {
        self.shapes.len()
    }

    fn admit(&mut self, polygon: &[Point3]) -> Option<()> {
        if !(3..=MAX_POLYGON_POINTS).contains(&polygon.len()) {
            return None;
        }
        let mut points = [[0.0; 3]; SLOTS];
        let (mut count, mut widest) = (0, 0.0f32);
        for point in polygon {
            let [x, y, z] = point.map(f32::abs);
            if !((x <= MAX_COORDINATE) & (y <= MAX_COORDINATE) & (z <= MAX_COORDINATE)) {
                return None;
            }
            widest = widest.max(x).max(y).max(z);
            if count == 0 || distance_squared(points[count - 1], *point) > 1e-12 {
                points[count] = *point;
                count += 1;
            }
        }
        while count > 1 && distance_squared(points[count - 1], points[0]) <= 1e-12 {
            count -= 1;
        }
        if count < 3 {
            return None;
        }
        points[count] = points[0];
        let mut normal = normal_of(&points, count)?;
        if normal[1].abs() < MIN_NORMAL_Y {
            return None;
        }
        if normal[1] < 0.0 {
            points[..count].reverse();
            points[count] = points[0];
            normal = normal.map(|axis| 0.0 - axis);
        }
        points[count + 1] = points[1];
        let mut centroid = [0.0; 3];
        let mut bounds = Bounds { low: [f32::INFINITY; 2], high: [f32::NEG_INFINITY; 2] };
        for corner in points[..count + 2].windows(3) {
            let [a, b, c] = [corner[0], corner[1], corner[2]];
            if bends_inwards(a, b, c) {
                return None;
            }
            centroid = [centroid[0] + a[0], centroid[1] + a[1], centroid[2] + a[2]];
            bounds.low = [bounds.low[0].min(a[0]), bounds.low[1].min(a[2])];
            bounds.high = [bounds.high[0].max(a[0]), bounds.high[1].max(a[2])];
        }
        let centroid = centroid.map(|axis| axis / count as f32);
        let first = self.xs.len() as u32;
        let mut depth = 0.0f32;
        for slot in 0..count.next_multiple_of(LANES) + 1 {
            let point = if slot < count { points[slot] } else { points[0] };
            depth = depth.max(dot(normal, minus(point, centroid)).abs());
            self.xs.push(point[0]);
            self.ys.push(point[1]);
            self.zs.push(point[2]);
            self.owners.push(self.shapes.len() as u16);
        }
        let steepness = (normal[0].abs() + normal[2].abs()) / normal[1];
        let thickness = depth + widest * 1e-6 * (1.0 + steepness);
        self.shapes.push(Shape { centroid, normal, thickness, first, count: count as u32 });
        self.bounds.push(bounds);
        Some(())
    }

    pub fn heights(&self) -> [f32; 2] {
        let (mut low, mut high) = (f32::INFINITY, f32::NEG_INFINITY);
        for (shape, bounds) in self.shapes.iter().zip(&self.bounds) {
            let sizes = [bounds.high[0] - bounds.low[0], bounds.high[1] - bounds.low[1]];
            let climb = shape.normal[0].abs() * sizes[0] + shape.normal[2].abs() * sizes[1];
            let spare = (climb * 1.001 + 1e-3) / shape.normal[1] + shape.thickness * 2.0;
            low = low.min(shape.centroid[1] - spare);
            high = high.max(shape.centroid[1] + spare);
        }
        [low, high]
    }

    #[inline(always)]
    fn blocks_of(&self, polygon: usize) -> impl Iterator<Item = [[f32; LANES + 1]; 3]> {
        let Shape { first, count, .. } = self.shapes[polygon];
        let block = |values: &[f32], slot: usize| values[slot..].first_chunk().copied().unwrap_or([0.0; LANES + 1]);
        (0..(count as usize).div_ceil(LANES)).map(move |place| {
            let slot = first as usize + place * LANES;
            [block(&self.xs, slot), block(&self.ys, slot), block(&self.zs, slot)]
        })
    }

    #[inline(always)]
    pub fn least_distance_squared(&self, polygon: usize, point: Point3) -> f32 {
        let Shape { centroid, normal, thickness, .. } = self.shapes[polygon];
        let Bounds { low, high } = self.bounds[polygon];
        let offset = minus(point, centroid);
        let spare = thickness + (offset[0].abs() + offset[1].abs() + offset[2].abs()) * 1e-6;
        let lift = dot(normal, offset);
        let (x, z) = (point[0] - normal[0] * lift, point[2] - normal[2] * lift);
        let above = (lift.abs() - spare).max(0.0);
        let beside = ((low[0] - x).max(x - high[0]) - spare - SLACK).max(0.0);
        let along = ((low[1] - z).max(z - high[1]) - spare - SLACK).max(0.0);
        (above * above + beside * beside + along * along) * 0.99999
    }

    #[inline(always)]
    pub fn corner(&self, slot: usize) -> Point3 {
        [self.xs[slot], self.ys[slot], self.zs[slot]]
    }

    #[inline(always)]
    pub fn contains(&self, polygon: usize, x: f32, z: f32) -> bool {
        let Bounds { low, high } = self.bounds[polygon];
        let is_outside = (x < low[0] - SLACK) | (x > high[0] + SLACK) | (z < low[1] - SLACK) | (z > high[1] + SLACK);
        if is_outside {
            return false;
        }
        for [xs, _, zs] in self.blocks_of(polygon) {
            let lanes = |values: [f32; LANES + 1], from: usize| [0, 1, 2, 3].map(|lane| values[lane + from]);
            let (ax, az) = (lanes(xs, 0), lanes(zs, 0));
            let (dx, dz) = (each(lanes(xs, 1), ax, |b, a| b - a), each(lanes(zs, 1), az, |b, a| b - a));
            let turn =
                each(each(dz, ax, |dz, ax| dz * (x - ax)), each(dx, az, |dx, az| dx * (z - az)), |one, two| one - two);
            let slack = each(dx, dz, |dx, dz| 1e-8 * (dx * dx + dz * dz));
            let beyond = each(turn, slack, |turn, slack| u32::from((turn < 0.0) & (turn * turn > slack)));
            if beyond != [0; LANES] {
                return false;
            }
        }
        true
    }

    #[inline(always)]
    pub fn closest_point(&self, polygon: usize, point: Point3) -> Point3 {
        let Shape { centroid, normal, .. } = self.shapes[polygon];
        let lift = dot(normal, minus(point, centroid));
        let [x, _, z] = minus(point, normal.map(|axis| axis * lift));
        if self.contains(polygon, x, z) {
            return [x, self.shapes[polygon].height(x, z), z];
        }
        let (mut best, mut best_distance) = (self.corner(self.shapes[polygon].first as usize), f32::INFINITY);
        for [xs, ys, zs] in self.blocks_of(polygon) {
            let (mut points, mut distances) = ([[0.0; LANES]; 3], [0.0; LANES]);
            for lane in 0..LANES {
                let a = [xs[lane], ys[lane], zs[lane]];
                let edge = minus([xs[lane + 1], ys[lane + 1], zs[lane + 1]], a);
                let square = dot(edge, edge);
                let part = max(0.0, min(1.0, dot(minus(point, a), edge) / square));
                let on_edge = [a[0] + edge[0] * part, a[1] + edge[1] * part, a[2] + edge[2] * part];
                (points[0][lane], points[1][lane], points[2][lane]) = (on_edge[0], on_edge[1], on_edge[2]);
                distances[lane] = if square > 0.0 { distance_squared(on_edge, point) } else { f32::INFINITY };
            }
            for (lane, distance) in distances.into_iter().enumerate() {
                if distance < best_distance {
                    (best, best_distance) = ([points[0][lane], points[1][lane], points[2][lane]], distance);
                }
            }
        }
        best
    }
}
