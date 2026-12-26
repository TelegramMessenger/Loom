#![forbid(unsafe_code)]

pub type Point = [f32; 3];
pub type Matrix = [[f32; 4]; 4];
pub type Texel = [u8; 4];

const MAX_SIDE: usize = 1 << 22;
const QUARTER: f32 = f32::from_bits(0x3fc9_0fda);
const BEND_STEPS: f32 = 20.0;
const SHARED_EDGE: f32 = 0.008;
const FACING: f32 = 0.0005;
const FAINTEST: f32 = 0.004;
const ALPHA_BIAS: f32 = 0.001;
pub const SOLID_ALPHA: f32 = 0.999;
pub const MAX_BLEND_LAYERS: f32 = 16.0;
pub const NEAR: u8 = 16;
pub const OUTSIDE: u8 = 63;
pub const WIDE: u8 = 64;
pub const INVALID: u8 = 128;

fn add<const N: usize>(a: [f32; N], b: [f32; N]) -> [f32; N] {
    std::array::from_fn(|i| a[i] + b[i])
}

fn sub<const N: usize>(a: [f32; N], b: [f32; N]) -> [f32; N] {
    std::array::from_fn(|i| a[i] - b[i])
}

fn scale<const N: usize>(a: [f32; N], factor: f32) -> [f32; N] {
    a.map(|v| v * factor)
}

fn dot(a: Point, b: Point) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn length(a: Point) -> f32 {
    dot(a, a).sqrt()
}

fn unit(a: Point) -> Point {
    let size = length(a);
    a.map(|value| value / size)
}

fn xyz([x, y, z, _]: [f32; 4]) -> Point {
    [x, y, z]
}

fn weights(weight: Point) -> Point {
    let sum = weight[0] + weight[1] + weight[2];
    if sum > 0.0 {
        weight.map(|part| part / sum)
    } else {
        [1.0 / 3.0; 3]
    }
}

fn interpolate<const N: usize>([a, b, c]: [[f32; N]; 3], share: Point) -> [f32; N] {
    std::array::from_fn(|i| a[i] * share[0] + b[i] * share[1] + c[i] * share[2])
}

#[derive(Clone, Copy)]
pub struct Picture<'a> {
    width: usize,
    height: usize,
    extent: [f32; 2],
    texels: &'a [Texel],
}

impl<'a> Picture<'a> {
    pub fn new(width: usize, height: usize, extent: [f32; 2], texels: &'a [Texel]) -> Option<Self> {
        if width == 0
            || height == 0
            || width.max(height) > MAX_SIDE
            || width.checked_mul(height) != Some(texels.len())
        {
            return None;
        }
        Some(Self {
            width,
            height,
            extent,
            texels,
        })
    }

    fn bilinear(
        &self,
        (left, right, across): (usize, usize, f32),
        (top, bottom, down): (usize, usize, f32),
    ) -> [f32; 4] {
        let a = self.texels[top * self.width + left];
        let b = self.texels[top * self.width + right];
        let c = self.texels[bottom * self.width + left];
        let d = self.texels[bottom * self.width + right];
        std::array::from_fn(|channel| {
            let upper = f32::from(a[channel]) * (1.0 - across) + f32::from(b[channel]) * across;
            let lower = f32::from(c[channel]) * (1.0 - across) + f32::from(d[channel]) * across;
            (upper * (1.0 - down) + lower * down) / 255.0
        })
    }

    pub fn sample(&self, uv: [f32; 2], seen: bool) -> [f32; 4] {
        if !seen || !uv.into_iter().all(f32::is_finite) {
            return [0.0; 4];
        }
        let axis = |index: usize, size: usize| {
            let last = size - 1;
            let at = (uv[index] * self.extent[index] - 0.5)
                .max(0.0)
                .min(last as f32);
            let first = at.floor() as usize;
            (first, (first + 1).min(last), at - first as f32)
        };
        self.bilinear(axis(0, self.width), axis(1, self.height))
    }

    pub fn sample_four(&self, uv: [[f32; 2]; 4], seen: [bool; 4]) -> [[f32; 4]; 4] {
        std::array::from_fn(|lane| self.sample(uv[lane], seen[lane]))
    }

    pub fn sample_wrapped(&self, uv: [f32; 2], wrap: [Wrap; 2]) -> [f32; 4] {
        if !uv.into_iter().all(f32::is_finite) {
            return [1.0; 4];
        }
        self.bilinear(
            wrap[0].place(uv[0], self.width),
            wrap[1].place(uv[1], self.height),
        )
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Wrap {
    #[default]
    Repeat,
    Clamp,
    Mirror,
}

impl Wrap {
    fn place(self, part: f32, size: usize) -> (usize, usize, f32) {
        let folded = match self {
            Self::Repeat => part - part.floor(),
            Self::Clamp => part.clamp(0.0, 1.0),
            Self::Mirror => {
                let folded = part - 2.0 * (part / 2.0).floor();
                if folded > 1.0 { 2.0 - folded } else { folded }
            }
        };
        let at = folded * size as f32 - 0.5;
        let left = at.floor();
        let first = left as i32;
        let share = at - left;
        if self == Self::Repeat {
            let start = first.rem_euclid(size as i32) as usize;
            (start, (start + 1) % size, share)
        } else {
            (
                first.max(0) as usize,
                ((first + 1) as usize).min(size - 1),
                share,
            )
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Place {
    pub world: Point,
    pub normal: Point,
    pub uv: [f32; 2],
}

impl Place {
    pub fn clip(self, view_projection: Matrix) -> [f32; 4] {
        let [x, y, z] = self.world;
        let [a, b, c, d] = view_projection;
        add(add(add(scale(a, x), scale(b, y)), scale(c, z)), d)
    }
}

pub struct PanelMesh {
    pub vertices: Vec<Place>,
    pub indices: Vec<u32>,
    pub corners: [Point; 4],
    pub bend: Option<Bend>,
}

pub fn panel_mesh(world: Matrix, bevel: f32) -> PanelMesh {
    let across = scale(xyz(world[0]), 0.5);
    let down = scale(xyz(world[1]), 0.5);
    let left = sub(xyz(world[3]), across);
    let right = add(xyz(world[3]), across);
    let corners = [
        sub(left, down),
        sub(right, down),
        add(right, down),
        add(left, down),
    ];
    let bend = (bevel > 0.0).then(|| Bend::new(world, bevel));
    let (vertices, indices) = if let Some(bend) = bend {
        let (columns, vertices) = bend.mesh();
        let rows = vertices.len() / columns;
        let mut indices = Vec::with_capacity((rows - 1) * (columns - 1) * 6);
        for row in 0..rows - 1 {
            for column in 0..columns - 1 {
                let i = (row * columns + column) as u32;
                let below = i + columns as u32;
                indices.extend([i, i + 1, below + 1, i, below + 1, below]);
            }
        }
        (vertices, indices)
    } else {
        let normal = unit(xyz(world[2]));
        let uv = [[0.0, 1.0], [1.0, 1.0], [1.0, 0.0], [0.0, 0.0]];
        let vertices = corners
            .into_iter()
            .zip(uv)
            .map(|(world, uv)| Place { world, normal, uv })
            .collect();
        (vertices, vec![0, 1, 2, 0, 2, 3])
    };
    PanelMesh {
        vertices,
        indices,
        corners,
        bend,
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Bend {
    pub sides: [Point; 3],
    pub centre: Point,
    pub core: Point,
    pub radius: f32,
    extent: [f32; 2],
    flat: [f32; 2],
}

impl Bend {
    pub fn new(world: Matrix, bevel: f32) -> Self {
        let normalized = |column| {
            let v = xyz(column);
            let size = length(v).max(1e-6);
            (v.map(|component| component / size), size)
        };
        let (x, width) = normalized(world[0]);
        let (y, height) = normalized(world[1]);
        let (z, _) = normalized(world[2]);
        let depth = width * 0.5;
        let radius = (bevel * width).min(width.min(height) * 0.5);
        let inner = [width * 0.5 - radius, height * 0.5 - radius];
        Self {
            sides: [x, y, z],
            centre: sub(xyz(world[3]), scale(z, depth)),
            core: [inner[0], inner[1], depth - radius],
            radius,
            extent: [width, height],
            flat: inner.map(|v| v / (v + radius * QUARTER)),
        }
    }

    fn stops(flat: f32) -> Vec<f32> {
        let count = ((BEND_STEPS * (1.0 - flat)).ceil() as usize).clamp(2, BEND_STEPS as usize);
        let stop = |i| flat + (1.0 - flat) * i as f32 / count as f32;
        (0..=count)
            .rev()
            .map(|i| -stop(i))
            .chain((usize::from(flat <= 0.0)..=count).map(stop))
            .collect()
    }

    fn reach(&self, at: f32, axis: usize) -> (f32, f32) {
        let flat = self.flat[axis];
        let inner = self.core[axis];
        let share = at.abs().min(1.0);
        if share > flat {
            (
                inner,
                self.radius * ((share - flat) / (1.0 - flat).max(1e-6) * QUARTER).sin(),
            )
        } else {
            (share / flat.max(1e-6) * inner, 0.0)
        }
    }

    pub fn mesh(&self) -> (usize, Vec<Place>) {
        let across = Self::stops(self.flat[0]);
        let down = Self::stops(self.flat[1]);
        let mut points = Vec::with_capacity(across.len() * down.len());
        let [sx, sy, sz] = self.sides;
        for y in down {
            for &x in &across {
                let (run_x, mut out_x) = self.reach(x, 0);
                let (run_y, mut out_y) = self.reach(y, 1);
                let size = (out_x * out_x + out_y * out_y).sqrt();
                if size > self.radius {
                    let factor = self.radius / size;
                    out_x *= factor;
                    out_y *= factor;
                }
                let lift = (self.radius * self.radius - (out_x * out_x + out_y * out_y))
                    .max(0.0)
                    .sqrt();
                let sign_x = if x < 0.0 { -1.0 } else { 1.0 };
                let sign_y = if y < 0.0 { -1.0 } else { 1.0 };
                let place = [sign_x * (run_x + out_x), sign_y * (run_y + out_y)];
                let bent = add(
                    add(scale(sx, sign_x * out_x), scale(sy, sign_y * out_y)),
                    scale(sz, lift),
                );
                points.push(Place {
                    world: add(
                        add(add(self.centre, scale(sx, place[0])), scale(sy, place[1])),
                        scale(sz, self.core[2] + lift),
                    ),
                    normal: bent.map(|v| v / self.radius.max(1e-6)),
                    uv: [
                        place[0] / self.extent[0] + 0.5,
                        0.5 - place[1] / self.extent[1],
                    ],
                });
            }
        }
        (across.len(), points)
    }

    pub fn normal(&self, world: Point, eye: Point) -> (Point, bool) {
        let offset = sub(world, self.centre);
        let local = self.sides.map(|side| dot(side, offset));
        let near = std::array::from_fn(|i| local[i].min(self.core[i]).max(-self.core[i]));
        let out = sub(local, near);
        let size = length(out);
        let [nx, ny, nz] = if size > 1e-6 {
            out.map(|v| v / size)
        } else {
            [0.0, 0.0, 1.0]
        };
        let view = unit(sub(eye, world));
        let [x, y, z] = self.sides.map(|side| dot(side, view));
        let own = nz + z + SHARED_EDGE;
        let foreign = (nx > FACING && nx + x > own)
            || (-nx > FACING && -nx - x > own)
            || (ny > FACING && ny + y > own)
            || (-ny > FACING && -ny - y > own);
        (interpolate(self.sides, [nx, ny, nz]), !foreign)
    }
}

pub fn tint(rgb: u32) -> Point {
    std::array::from_fn(|channel| ((rgb >> (channel * 8)) & 255) as f32 / 255.0)
}

#[derive(Clone, Copy)]
pub struct Paint<'a> {
    pub picture: Picture<'a>,
    pub tint: Point,
    pub shade: f32,
    pub bend: Option<Bend>,
}

#[derive(Clone, Copy, Default)]
pub struct LightingSample {
    pub base: Point,
    pub world: Point,
    pub normal: Point,
    pub seen: bool,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Painted {
    pub color: Point,
    pub alpha: f32,
    pub normal: Point,
    pub seen: bool,
}

#[derive(Clone, Copy)]
pub struct AsciiStyle {
    pub style: u8,
    pub set: u8,
}

impl AsciiStyle {
    pub fn sample(self, eye: Point, world: Point, normal: Point) -> u32 {
        fn byte(value: f32) -> u32 {
            (crate::shading::share(value) * 255.0 + 8_388_608.0).to_bits() & 255
        }
        let distance = length(sub(eye, world));
        let squared = dot(normal, normal);
        let size = if 1e-8 >= squared { 1e-8 } else { squared }.sqrt();
        let unit = normal.map(|value| value / size);
        let facing = dot(unit, [0.36, 0.8, 0.48]) * 0.5 + 0.5;
        byte(distance / (distance + 8.0))
            | u32::from(self.style) << 8
            | u32::from(self.set) << 16
            | byte(facing) << 24
    }
}

pub struct AsciiPaint {
    pub colors: [u32; 4],
    pub infos: [u32; 4],
    pub seen: [bool; 4],
}

impl Paint<'_> {
    pub fn shade(
        &self,
        places: [Place; 4],
        turned: [bool; 4],
        seen: [bool; 4],
        eye: Point,
        light: impl FnOnce([LightingSample; 4]) -> [Point; 4],
    ) -> [Painted; 4] {
        let mut painted = std::array::from_fn(|lane| {
            let place = places[lane];
            let (normal, owned) = self
                .bend
                .map_or((place.normal, true), |bend| bend.normal(place.world, eye));
            let [r, g, b, alpha] = self.picture.sample(place.uv, seen[lane] && owned);
            Painted {
                color: [r, g, b],
                alpha,
                normal,
                seen: seen[lane] && owned && alpha >= FAINTEST,
            }
        });
        if !painted.iter().any(|pixel| pixel.seen) {
            return painted;
        }
        let lighting = std::array::from_fn(|lane| {
            let pixel = painted[lane];
            let base = if pixel.seen {
                std::array::from_fn(|i| pixel.color[i] / pixel.alpha * self.tint[i])
            } else {
                [0.0; 3]
            };
            let normal = if turned[lane] {
                pixel.normal.map(|v| -v)
            } else {
                pixel.normal
            };
            LightingSample {
                base,
                world: places[lane].world,
                normal,
                seen: pixel.seen,
            }
        });
        let lit = light(lighting);
        let shade = crate::shading::share(self.shade);
        for (lane, pixel) in painted
            .iter_mut()
            .enumerate()
            .filter(|(_, pixel)| pixel.seen)
        {
            pixel.color = std::array::from_fn(|i| {
                let base = lighting[lane].base[i];
                crate::shading::share((base + (lit[lane][i] - base) * shade) * pixel.alpha)
            });
        }
        painted
    }

    #[allow(clippy::too_many_arguments)]
    pub fn ascii(
        &self,
        triangle: &PanelTriangle,
        weights: [Point; 4],
        under: [u32; 4],
        seen: [bool; 4],
        eye: Point,
        style: AsciiStyle,
        light: impl FnOnce([LightingSample; 4]) -> [Point; 4],
    ) -> AsciiPaint {
        let places = weights.map(|weight| triangle.place(weight, self.bend.is_none()));
        let painted = self.shade(places, [triangle.turned; 4], seen, eye, light);
        let colors = std::array::from_fn(|i| {
            let pixel = painted[i];
            if pixel.seen {
                blend(pixel.color, pixel.alpha, under[i])
            } else {
                under[i]
            }
        });
        let seen = painted.map(|pixel| pixel.seen);
        let infos = if seen.into_iter().any(|visible| visible) {
            std::array::from_fn(|i| style.sample(eye, places[i].world, painted[i].normal))
        } else {
            under
        };
        AsciiPaint {
            colors,
            infos,
            seen,
        }
    }
}

pub fn blend(color: Point, alpha: f32, under: u32) -> u32 {
    let keep = 1.0 - alpha;
    [color[0], color[1], color[2], alpha]
        .into_iter()
        .enumerate()
        .fold(0, |packed, (index, source)| {
            let shift = index * 8;
            let byte = (source * 255.0 + ((under >> shift) & 255) as f32 * keep + 0.5)
                .min(255.0)
                .floor() as u32;
            packed | (byte << shift)
        })
}

const SAMPLE_X: [f64; 4] = [0.375, 0.875, 0.125, 0.625];
const SAMPLE_Y: [f64; 4] = [0.125, 0.375, 0.625, 0.875];

#[derive(Clone, Copy)]
enum Side {
    Left,
    Right,
    Open,
    Closed,
}

#[derive(Clone, Copy)]
pub struct Edge {
    side: Side,
    start: f64,
    slope: f64,
}

impl Edge {
    pub fn new(a: [f64; 2], b: [f64; 2]) -> Self {
        let across = a[1] - b[1];
        let down = b[0] - a[0];
        let offset = b[1] * a[0] - b[0] * a[1];
        if across == 0.0 {
            let side = if down > 0.0 { Side::Closed } else { Side::Open };
            Self {
                side,
                start: offset,
                slope: down,
            }
        } else {
            let side = if across > 0.0 {
                Side::Left
            } else {
                Side::Right
            };
            Self {
                side,
                start: -offset / across,
                slope: -down / across,
            }
        }
    }
}

pub struct PanelTriangle {
    pub vertices: [Place; 3],
    pub turned: bool,
    pub x: [i32; 2],
    pub y: [i32; 2],
    pub edges: [Edge; 3],
    pub depth: Point,
    pub weight: Point,
    pub weight_x: Point,
    pub weight_y: Point,
}

impl PanelTriangle {
    pub fn place(&self, weight: Point, flat: bool) -> Place {
        let share = weights(weight);
        Place {
            world: interpolate(self.vertices.map(|vertex| vertex.world), share),
            normal: if flat {
                interpolate(self.vertices.map(|vertex| vertex.normal), share)
            } else {
                [0.0; 3]
            },
            uv: interpolate(self.vertices.map(|vertex| vertex.uv), share),
        }
    }

    pub fn span(&self, y: i32) -> ([i32; 4], [i32; 4], [f32; 4]) {
        let low = f64::from(self.x[0]);
        let high = f64::from(self.x[1]) + 1.0;
        let mut from = [0; 4];
        let mut to = [0; 4];
        let base = self.depth[0] + self.depth[2] * (i64::from(y) - i64::from(self.y[0])) as f32;
        let depth = std::array::from_fn(|lane| {
            let sy = SAMPLE_Y[lane];
            let sx = SAMPLE_X[lane];
            let line = f64::from(y) + sy;
            let (mut left, mut right) = (low, high);
            for edge in self.edges {
                let value = edge.start + edge.slope * line;
                let crossing = value - sx;
                match edge.side {
                    Side::Left => left = left.max(crossing),
                    Side::Right => right = right.min(crossing),
                    Side::Open if value <= 0.0 => right = f64::NEG_INFINITY,
                    Side::Closed if value < 0.0 => right = f64::NEG_INFINITY,
                    _ => {}
                }
            }
            from[lane] = left.max(low).min(high).ceil() as i32;
            to[lane] = (right.max(low).min(high).ceil() as i64 - 1).max(i64::from(i32::MIN)) as i32;
            (sx as f32 * self.depth[1] + sy as f32 * self.depth[2]) + base
        });
        (from, to, depth)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pixel {
    pub depth: [f32; 4],
    pub samples: [u32; 4],
}

pub struct Band<'a> {
    top: i32,
    width: usize,
    pixels: &'a mut [Pixel],
}

impl<'a> Band<'a> {
    pub fn new(top: i32, width: usize, pixels: &'a mut [Pixel]) -> Option<Self> {
        if width == 0 || i32::try_from(width).is_err() || !pixels.len().is_multiple_of(width) {
            return None;
        }
        let height = i32::try_from(pixels.len() / width).ok()?;
        top.checked_add(height)?;
        Some(Self { top, width, pixels })
    }

    pub fn draw(
        &mut self,
        triangle: &PanelTriangle,
        paint: &Paint<'_>,
        eye: Point,
        mut light: impl FnMut([LightingSample; 4]) -> [Point; 4],
    ) {
        let bottom = self.top + (self.pixels.len() / self.width) as i32;
        for y in self.top.max(triangle.y[0])..bottom.min(triangle.y[1].saturating_add(1)) {
            let (from, to, base) = triangle.span(y);
            let first = from.into_iter().min().unwrap_or(0).max(0);
            let last = to
                .into_iter()
                .max()
                .unwrap_or(-1)
                .min(self.width as i32 - 1);
            if first > last {
                continue;
            }
            let origin = add(
                triangle.weight,
                scale(
                    triangle.weight_y,
                    (i64::from(y) - i64::from(triangle.y[0])) as f32,
                ),
            );
            let row = (y - self.top) as usize * self.width;
            let mut start = first;
            while start <= last {
                let used = (last - start + 1).min(4) as usize;
                let mut places = [Place::default(); 4];
                let mut depths = [[0.0; 4]; 4];
                let mut covers = [[false; 4]; 4];
                let mut seen = [false; 4];
                for lane in 0..used {
                    let x = start + lane as i32;
                    let dx = (i64::from(x) - i64::from(triangle.x[0])) as f32;
                    let previous = self.pixels[row + x as usize].depth;
                    depths[lane] = base.map(|v| v + triangle.depth[1] * dx);
                    covers[lane] = std::array::from_fn(|i| {
                        x >= from[i] && x <= to[i] && depths[lane][i] < previous[i]
                    });
                    seen[lane] = covers[lane].into_iter().any(|covered| covered);
                    if seen[lane] {
                        places[lane] = triangle.place(
                            add(origin, scale(triangle.weight_x, dx)),
                            paint.bend.is_none(),
                        );
                    }
                }
                if !seen.into_iter().any(|visible| visible) {
                    start += used as i32;
                    continue;
                }
                let painted = paint.shade(places, [triangle.turned; 4], seen, eye, &mut light);
                for lane in 0..used {
                    if painted[lane].seen {
                        let target = &mut self.pixels[row + start as usize + lane];
                        if covers[lane].into_iter().all(|covered| covered)
                            && target.samples[1..]
                                .iter()
                                .all(|&sample| sample == target.samples[0])
                        {
                            let color =
                                blend(painted[lane].color, painted[lane].alpha, target.samples[0]);
                            target.samples.fill(color);
                            target.depth = depths[lane];
                            continue;
                        }
                        for i in 0..4 {
                            if covers[lane][i] {
                                target.depth[i] = depths[lane][i];
                                target.samples[i] = blend(
                                    painted[lane].color,
                                    painted[lane].alpha,
                                    target.samples[i],
                                );
                            }
                        }
                    }
                }
                start += used as i32;
            }
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct BlendVertex {
    pub world: Point,
    pub screen: [f32; 2],
    pub clip: [f32; 4],
    pub code: u8,
}

pub struct BlendDraw<'a> {
    pub indices: &'a [u32],
    pub base: usize,
    pub culls: bool,
    pub opacity: f32,
    pub textured: bool,
}

impl BlendDraw<'_> {
    fn vertex<'a>(&self, vertices: &'a [BlendVertex], index: u32) -> Option<&'a BlendVertex> {
        vertices.get(self.base.checked_add(index as usize)?)
    }

    fn triangle(&self, vertices: &[BlendVertex], corners: &[u32]) -> Option<[BlendVertex; 3]> {
        let a = *self.vertex(vertices, corners[0])?;
        let b = *self.vertex(vertices, corners[1])?;
        let c = *self.vertex(vertices, corners[2])?;
        if (a.code | b.code | c.code) & INVALID != 0 || a.code & b.code & c.code & OUTSIDE != 0 {
            return None;
        }
        Some([a, b, c])
    }

    pub fn distance(&self, vertices: &[BlendVertex], eye: Point) -> f32 {
        let mut lo = [f32::MAX; 3];
        let mut hi = [-f32::MAX; 3];
        for vertex in self
            .indices
            .iter()
            .filter_map(|&index| self.vertex(vertices, index))
        {
            if vertex.code & INVALID == 0 {
                lo = std::array::from_fn(|i| lo[i].min(vertex.world[i]));
                hi = std::array::from_fn(|i| hi[i].max(vertex.world[i]));
            }
        }
        let offset = sub(scale(add(lo, hi), 0.5), eye);
        dot(offset, offset)
    }

    pub fn sorted_indices(&self, vertices: &[BlendVertex]) -> Vec<u32> {
        let mut keys = Vec::with_capacity(self.indices.len() / 3);
        for (i, corners) in self.indices.as_chunks::<3>().0.iter().enumerate() {
            if let Some([a, b, c]) = self.triangle(vertices, corners) {
                if self.culls
                    && (a.code | b.code | c.code) & (NEAR | WIDE) == 0
                    && twice_area(a.screen, b.screen, c.screen) > 0.0
                {
                    continue;
                }
                let depth = a.clip[2] + b.clip[2] + c.clip[2];
                let bits = if depth.is_finite() {
                    depth.to_bits()
                } else {
                    0
                };
                let key = if bits >> 31 == 1 {
                    bits
                } else {
                    !bits & 0x7fff_ffff
                };
                keys.push((key, i));
            }
        }
        keys.sort_unstable();
        keys.into_iter()
            .flat_map(|(_, i)| self.indices[i * 3..i * 3 + 3].iter().copied())
            .collect()
    }

    pub fn visible_area(&self, vertices: &[BlendVertex], half: [f32; 2], limit: f32) -> f32 {
        let mut area = 0.0;
        for corners in self.indices.as_chunks::<3>().0 {
            if area > limit {
                break;
            }
            if let Some([a, b, c]) = self.triangle(vertices, corners) {
                let piece = if (a.code | b.code | c.code) & (OUTSIDE | WIDE) == 0 {
                    twice_area(a.screen, b.screen, c.screen) / 2.0
                } else {
                    clipped_area([a.clip, b.clip, c.clip], half)
                };
                area += if self.culls {
                    piece.min(0.0).abs()
                } else {
                    piece.abs()
                };
            }
        }
        area
    }
}

fn twice_area(a: [f32; 2], b: [f32; 2], c: [f32; 2]) -> f32 {
    let p = sub(b, a);
    let q = sub(c, a);
    p[0] * q[1] - p[1] * q[0]
}

pub fn clipped_area(corners: [[f32; 4]; 3], half: [f32; 2]) -> f32 {
    const PLANES: usize = 5;
    const MAX_POINTS: usize = 3 << PLANES;
    let mut polygon = [[0.0; 4]; MAX_POINTS];
    polygon[..3].copy_from_slice(&corners);
    let mut count = 3;
    let mut kept = polygon;
    for plane in 0..PLANES {
        let reach = |[x, y, z, w]: [f32; 4]| match plane {
            0 => z,
            1 => w - x,
            2 => w + x,
            3 => w - y,
            _ => w + y,
        };
        let mut next_count = 0;
        for i in 0..count {
            let v = polygon[i];
            let next = polygon[(i + 1) % count];
            let (here, there) = (reach(v), reach(next));
            if here >= 0.0 {
                kept[next_count] = v;
                next_count += 1;
            }
            if (here >= 0.0 && there < 0.0) || (here < 0.0 && there >= 0.0) {
                kept[next_count] = add(v, scale(sub(next, v), here / (here - there)));
                next_count += 1;
            }
        }
        if next_count < 3 {
            return 0.0;
        }
        std::mem::swap(&mut polygon, &mut kept);
        count = next_count;
    }
    let project = |[x, y, _, w]: [f32; 4]| [(x / w + 1.0) * half[0], (1.0 - y / w) * half[1]];
    let mut sum = 0.0;
    for i in 0..count {
        let [px, py] = project(polygon[i]);
        let [qx, qy] = project(polygon[(i + 1) % count]);
        sum += px * qy - py * qx;
    }
    if sum.is_finite() { sum / 2.0 } else { 0.0 }
}

pub struct BlendPass {
    pub draw: usize,
    pub indices: Vec<u32>,
    pub split_sides: bool,
}

pub struct BlendPlan {
    pub cutout: Vec<(usize, f32)>,
    pub blended: Vec<BlendPass>,
}

pub fn blend_plan(
    draws: &[BlendDraw<'_>],
    vertices: &[BlendVertex],
    eye: Point,
    size: [usize; 2],
    half: [f32; 2],
) -> BlendPlan {
    let mut ordered: Vec<_> = draws
        .iter()
        .enumerate()
        .map(|(i, draw)| (i, draw.distance(vertices, eye)))
        .collect();
    ordered.sort_unstable_by(|a, b| {
        let finite_order = |distance: f32| {
            if distance.is_nan() {
                f32::INFINITY
            } else {
                distance
            }
        };
        finite_order(a.1)
            .total_cmp(&finite_order(b.1))
            .then(a.0.cmp(&b.0))
    });
    let mut available = (size[0] as u128 * size[1] as u128) as f32 * MAX_BLEND_LAYERS;
    let kept = ordered
        .iter()
        .take_while(|(i, _)| {
            available -= draws[*i].visible_area(vertices, half, available);
            available >= 0.0
        })
        .count();
    let cutout = ordered[kept..]
        .iter()
        .map(|&(i, _)| {
            (
                i,
                if draws[i].textured {
                    0.5 * draws[i].opacity
                } else {
                    0.0
                },
            )
        })
        .collect();
    let blended = ordered[..kept]
        .iter()
        .rev()
        .map(|&(i, _)| BlendPass {
            draw: i,
            indices: draws[i].sorted_indices(vertices),
            split_sides: !draws[i].culls,
        })
        .collect();
    BlendPlan { cutout, blended }
}

pub struct Opacity<'a> {
    alpha: Point,
    uv: [[f32; 2]; 3],
    texture: Option<Picture<'a>>,
    wrap: [Wrap; 2],
    cutoff: f32,
}

impl<'a> Opacity<'a> {
    pub fn new(
        alpha: Point,
        uv: [[f32; 2]; 3],
        texture: Option<Picture<'a>>,
        wrap: [Wrap; 2],
        cutoff: f32,
        blends: bool,
    ) -> Option<Self> {
        if !blends && (cutoff < 0.0 || cutoff.is_nan()) {
            return None;
        }
        Some(Self {
            alpha,
            uv,
            texture,
            wrap,
            cutoff: cutoff - ALPHA_BIAS,
        })
    }

    pub fn value(&self, weight: Point) -> f32 {
        let share = weights(weight);
        let level = dot(self.alpha, share).min(1.0);
        self.texture.map_or(level, |texture| {
            level * texture.sample_wrapped(interpolate(self.uv, share), self.wrap)[3]
        })
    }

    pub fn covers(&self, weight: Point) -> bool {
        self.value(weight) >= self.cutoff
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const WORLD: Matrix = [
        [2.0, 0.0, 0.0, 0.0],
        [0.0, 2.0, 0.0, 0.0],
        [0.0, 0.0, 1.0, 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ];

    #[test]
    fn four_lanes_sample_premultiplied_pixels_and_discard_bad_uv() {
        let texels = [[255, 0, 0, 255], [0, 128, 0, 128], [0; 4], [0, 0, 255, 255]];
        let picture = Picture::new(2, 2, [2.0; 2], &texels).unwrap();
        let uv = [[0.25, 0.25], [0.5, 0.5], [1.5, -1.0], [f32::NAN, 0.5]];
        let samples = picture.sample_four(uv, [true; 4]);
        assert_eq!(samples[0], [1.0, 0.0, 0.0, 1.0]);
        assert_eq!(samples[1], [0.25, 32.0 / 255.0, 0.25, 159.5 / 255.0]);
        assert_eq!(samples[2], [0.0, 128.0 / 255.0, 0.0, 128.0 / 255.0]);
        assert_eq!(samples[3], [0.0; 4]);
        assert_eq!(picture.sample(uv[0], false), [0.0; 4]);
        assert!(Picture::new(0, 2, [2.0; 2], &texels).is_none());
        assert!(Picture::new(2, 3, [2.0; 2], &texels).is_none());
        assert!(Picture::new(usize::MAX, 3, [2.0; 2], &texels).is_none());
    }

    #[test]
    fn bevel_builds_a_rounded_grid_and_selects_the_owning_face() {
        let flat = panel_mesh(WORLD, 0.0);
        assert_eq!(flat.indices, [0, 1, 2, 0, 2, 3]);
        assert_eq!(flat.vertices[0].world, [-1.0, -1.0, 0.0]);
        assert_eq!(flat.vertices[0].uv, [0.0, 1.0]);

        let grid = panel_mesh(WORLD, 0.25);
        let bend = grid.bend.unwrap();
        let (columns, points) = bend.mesh();
        assert_eq!(columns, 28);
        assert_eq!(grid.vertices, points);
        assert_eq!(grid.indices.len(), (columns - 1) * (columns - 1) * 6);
        assert_eq!(
            bend.normal([0.0; 3], [0.0, 0.0, 3.0]),
            ([0.0, 0.0, 1.0], true)
        );
        assert_eq!(
            bend.normal([1.0, 0.0, -0.5], [3.0, 0.0, -0.5]),
            ([1.0, 0.0, 0.0], false)
        );
        for point in points {
            assert!((length(point.normal) - 1.0).abs() < 0.000_01);
            assert!(point.uv.iter().all(|part| (0.0..=1.0).contains(part)));
        }
    }

    #[test]
    fn packed_blend_uses_premultiplied_color_and_rounds_each_byte() {
        assert_eq!(blend([0.5, 0.0, 0.0], 0.5, 0xffff_0000), 0xff80_0080);
        assert_eq!(blend([0.0; 3], 0.0, 0x0102_0304), 0x0102_0304);
        assert_eq!(blend([0.0, 1.0, 0.0], 1.0, 0xff00_00ff), 0xff00_ff00);
    }

    fn triangle() -> PanelTriangle {
        let points = [[0.0, 0.0], [8.0, 0.0], [0.0, 4.0]];
        let place = Place {
            world: [0.0; 3],
            normal: [0.0, 0.0, 1.0],
            uv: [0.5; 2],
        };
        PanelTriangle {
            vertices: [place; 3],
            turned: false,
            x: [0, 7],
            y: [0, 3],
            edges: std::array::from_fn(|i| Edge::new(points[i], points[(i + 1) % 3])),
            depth: [0.25, 0.0, 0.0],
            weight: [1.0; 3],
            weight_x: [0.0; 3],
            weight_y: [0.0; 3],
        }
    }

    #[test]
    fn band_matches_individual_pixels_respects_depth_and_skips_clear_texels() {
        let triangle = triangle();
        let picture = Picture::new(1, 1, [1.0; 2], &[[128, 0, 0, 128]]).unwrap();
        let paint = Paint {
            picture,
            tint: [1.0; 3],
            shade: 1.0,
            bend: None,
        };
        let light = |lanes: [LightingSample; 4]| lanes.map(|lane| lane.base);
        let eye = [0.0, 0.0, 3.0];
        let before = Pixel {
            depth: [0.1, 1.0, 0.25, 1.0],
            samples: [0xff00_00ff, 0xffff_0000, 0xff00_ff00, 0],
        };
        let mut pixels = [before; 32];
        Band::new(0, 8, &mut pixels)
            .unwrap()
            .draw(&triangle, &paint, eye, light);
        assert_eq!(
            pixels[0],
            Pixel {
                depth: [0.1, 0.25, 0.25, 0.25],
                samples: [0xff00_00ff, 0xff7f_0080, 0xff00_ff00, 0x8000_0080]
            }
        );
        let mut partial = [before; 32];
        for column in 0..8 {
            let mut test = partial;
            for (i, pixel) in test.iter_mut().enumerate() {
                if i % 8 != column {
                    pixel.depth = [f32::NEG_INFINITY; 4];
                }
            }
            Band::new(0, 8, &mut test)
                .unwrap()
                .draw(&triangle, &paint, eye, light);
            for row in 0..4 {
                partial[row * 8 + column] = test[row * 8 + column];
            }
        }
        assert_eq!(pixels, partial);
        let transparent = Paint {
            picture: Picture::new(1, 1, [1.0; 2], &[[0; 4]]).unwrap(),
            ..paint
        };
        pixels.fill(before);
        Band::new(0, 8, &mut pixels)
            .unwrap()
            .draw(&triangle, &transparent, eye, |_| {
                panic!("Прозрачная панель не освещается")
            });
        assert_eq!(pixels, [before; 32]);
        assert!(Band::new(0, 3, &mut pixels).is_none());
    }

    #[test]
    fn ascii_keeps_uncovered_color_and_packs_scene_info() {
        let paint = Paint {
            picture: Picture::new(1, 1, [1.0; 2], &[[0, 64, 0, 128]]).unwrap(),
            tint: [1.0; 3],
            shade: 0.0,
            bend: None,
        };
        let eye = [0.0, 0.0, 8.0];
        let style = AsciiStyle { style: 2, set: 7 };
        let result = paint.ascii(
            &triangle(),
            [[1.0, 0.0, 0.0]; 4],
            [0; 4],
            [true, false, true, false],
            eye,
            style,
            |lanes| lanes.map(|lane| lane.base),
        );
        assert_eq!(result.colors, [0x8000_4000, 0, 0x8000_4000, 0]);
        assert_eq!(result.infos, [0xbd07_0280; 4]);
        assert_eq!(result.seen, [true, false, true, false]);
    }

    #[test]
    fn clipping_and_depth_sort_preserve_visible_triangle_order() {
        let corners = [
            [-2.0, 1.0, 0.5, 1.0],
            [1.0, 1.0, 0.5, 1.0],
            [1.0, -1.0, 0.5, 1.0],
        ];
        assert!((clipped_area(corners, [3.0; 2]) - 24.0).abs() < 0.000_01);
        assert_eq!(
            clipped_area(
                corners.map(|mut corner| {
                    corner[2] = -1.0;
                    corner
                }),
                [3.0; 2]
            ),
            0.0
        );
        let vertices: [_; 12] = std::array::from_fn(|i| {
            let depth = [1.0, 3.0, 3.0, 5.0][i / 3];
            let screen = [[0.0, 0.0], [0.0, 2.0], [2.0, 0.0]][i % 3];
            BlendVertex {
                world: [0.0, 0.0, depth],
                screen,
                clip: [0.0, 0.0, depth, 1.0],
                code: if i == 9 { INVALID } else { 0 },
            }
        });
        let indices: [u32; 13] = std::array::from_fn(|i| i as u32);
        let draw = BlendDraw {
            indices: &indices,
            base: 0,
            culls: true,
            opacity: 0.8,
            textured: true,
        };
        assert_eq!(draw.sorted_indices(&vertices), [3, 4, 5, 6, 7, 8, 0, 1, 2]);
        assert_eq!(draw.visible_area(&vertices, [1.0; 2], f32::INFINITY), 6.0);
        assert_eq!(draw.visible_area(&vertices, [1.0; 2], 1.0), 2.0);
    }

    #[test]
    fn blend_plan_keeps_sixteen_layers_in_reverse_order() {
        let vertices: [_; 51] = std::array::from_fn(|i| BlendVertex {
            world: [0.0, 0.0, (i / 3) as f32],
            screen: [[0.0, 0.0], [0.0, 2.0], [1.0, 0.0]][i % 3],
            clip: [0.0; 4],
            code: 0,
        });
        let draws: [_; 17] = std::array::from_fn(|i| BlendDraw {
            indices: &[0, 1, 2],
            base: i * 3,
            culls: false,
            opacity: 0.8,
            textured: true,
        });
        let plan = blend_plan(&draws, &vertices, [0.0; 3], [1; 2], [0.5; 2]);
        assert_eq!(plan.cutout, [(16, 0.4)]);
        assert!(plan.blended.iter().all(|pass| pass.split_sides));
        assert_eq!(
            plan.blended
                .iter()
                .map(|pass| pass.draw)
                .collect::<Vec<_>>(),
            (0..16).rev().collect::<Vec<_>>()
        );
    }

    #[test]
    fn opacity_interpolates_vertex_alpha_and_uses_texture_wrap_and_bias() {
        let texture = Picture::new(2, 1, [2.0, 1.0], &[[0, 0, 0, 255], [0; 4]]).unwrap();
        let uv = [[1.25, 0.5]; 3];
        let alpha = [0.0, 1.0, 0.5];
        let repeat =
            Opacity::new(alpha, uv, Some(texture), [Wrap::Repeat; 2], 0.501, false).unwrap();
        let clamp = Opacity::new(alpha, uv, Some(texture), [Wrap::Clamp; 2], 0.501, false).unwrap();
        assert_eq!(repeat.value([0.0; 3]), 0.5);
        assert!(repeat.covers([0.0; 3]));
        assert_eq!(clamp.value([0.0; 3]), 0.0);
        assert!(!clamp.covers([0.0; 3]));
        assert_eq!(texture.sample_wrapped(uv[0], [Wrap::Mirror; 2])[3], 0.0);
        assert!(Opacity::new(alpha, uv, None, [Wrap::Repeat; 2], -1.0, false).is_none());
    }
}
