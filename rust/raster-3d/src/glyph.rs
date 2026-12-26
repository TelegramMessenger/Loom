#![forbid(unsafe_code)]

pub const WIDTH: usize = 40;
pub const HEIGHT: usize = 64;
pub const TEXEL_COUNT: usize = 3411;
pub const FIRST_EXTENDED: usize = 128;
pub const MATERIAL_LETTERS: usize = 16;
pub const MASK_SLOTS: usize = 3 * 256;

const LEVELS: [(usize, usize, usize); 7] = [
    (40, 64, 0),
    (20, 32, 2560),
    (10, 16, 3200),
    (5, 8, 3360),
    (2, 4, 3400),
    (1, 2, 3408),
    (1, 1, 3410),
];
const LAST_LEVEL: usize = LEVELS.len() - 1;

pub fn card_character(code: u8, extended: &[u32]) -> Option<char> {
    let code = usize::from(code);
    let scalar = if code < FIRST_EXTENDED {
        code as u32
    } else {
        *extended.get(code - FIRST_EXTENDED)?
    };
    (scalar > 32).then(|| char::from_u32(scalar)).flatten()
}

pub fn surface_character(slot: usize, extended: &[u32]) -> Option<char> {
    let code = slot % 256;
    if slot >= MASK_SLOTS || code <= 32 || code == 127 {
        return None;
    }
    card_character(code as u8, extended)
}

pub fn card_texels(mask: &[u8], weight: usize) -> Option<Vec<u32>> {
    if mask.len() != WIDTH * HEIGHT || !mask.iter().any(|&pixel| pixel != 0) {
        return None;
    }
    if weight != 2 {
        return pack_texels(mask);
    }
    let mut image = mask.to_vec();
    for (source, row) in mask
        .as_chunks::<WIDTH>()
        .0
        .iter()
        .zip(image.as_chunks_mut::<WIDTH>().0)
    {
        for (pair, pixel) in source.windows(2).zip(row.iter_mut().skip(1)) {
            *pixel = pair[0].max(pair[1]);
        }
    }
    pack_texels(&image)
}

pub fn pack_texels(mask: &[u8]) -> Option<Vec<u32>> {
    if mask.len() != WIDTH * HEIGHT {
        return None;
    }
    let mut texels = Vec::with_capacity(TEXEL_COUNT);
    let mut reduced = [0; WIDTH / 2 * (HEIGHT / 2)];
    for (level, &(width, height, _)) in LEVELS.iter().enumerate() {
        let pixels = if level == 0 { mask } else { &reduced[..] };
        for y in 0..height {
            let row = y * width;
            let below = (y + 1).min(height - 1) * width;
            for x in 0..width {
                let right = (x + 1).min(width - 1);
                texels.push(u32::from_le_bytes([
                    pixels[row + x],
                    pixels[row + right],
                    pixels[below + x],
                    pixels[below + right],
                ]));
            }
        }
        if let Some(&(next_width, next_height, _)) = LEVELS.get(level + 1) {
            for y in 0..next_height {
                let row = y * 2 * width;
                let below = row + if height > 1 { width } else { 0 };
                for x in 0..next_width {
                    let left = x * 2;
                    let right = left + usize::from(width > 1);
                    let source = if level == 0 { mask } else { &reduced[..] };
                    let sum = u16::from(source[row + left])
                        + u16::from(source[row + right])
                        + u16::from(source[below + left])
                        + u16::from(source[below + right]);
                    reduced[y * next_width + x] = ((sum + 2) / 4) as u8;
                }
            }
        }
    }
    Some(texels)
}

fn glyph_texels(texels: &[u32], start: i32) -> Option<&[u32]> {
    texels
        .get(usize::try_from(start).ok()?..)?
        .get(..TEXEL_COUNT)
}

fn bilinear(texels: &[u32], uv: [f32; 2], level: usize) -> f32 {
    let (width, height, start) = LEVELS[level];
    let x = (uv[0] * width as f32 - 0.5).clamp(0.0, (width - 1) as f32);
    let y = (uv[1] * height as f32 - 0.5).clamp(0.0, (height - 1) as f32);
    let (left, top) = (x as usize, y as usize);
    let (dx, dy) = (x - left as f32, y - top as f32);
    let [a, b, c, d] = texels[start + top * width + left]
        .to_le_bytes()
        .map(f32::from);
    let upper = a * (1.0 - dx) + b * dx;
    let lower = c * (1.0 - dx) + d * dx;
    (upper * (1.0 - dy) + lower * dy) / 255.0
}

fn mip_sample(texels: &[u32], uv: [f32; 2], level: usize, mix: f32) -> f32 {
    let near = bilinear(texels, uv, level);
    if mix > 0.0 {
        near + (bilinear(texels, uv, level + 1) - near) * mix
    } else {
        near
    }
}

fn squared_texels([x, y]: [f32; 2]) -> f32 {
    let (x, y) = (x * WIDTH as f32, y * HEIGHT as f32);
    x * x + y * y
}

fn coverage(alpha: f32, edge: f32, fade: f32) -> f32 {
    let sharp = (edge + 0.5).clamp(0.0, 1.0);
    sharp + ((alpha * 1.25).min(1.0) - sharp) * fade
}

pub fn ink(texels: &[u32], start: i32, uv: [f32; 2], dx: [f32; 2], dy: [f32; 2]) -> f32 {
    let across = squared_texels(dx);
    let down = squared_texels(dy);
    if !uv.iter().all(|value| value.is_finite()) || !across.is_finite() || !down.is_finite() {
        return 0.0;
    }
    let Some(texels) = glyph_texels(texels, start) else {
        return 0.0;
    };
    let major = across.max(down).sqrt();
    let minor = across.min(down).sqrt().max(1.0);
    let taps = (major / minor).min(4.0).round().max(1.0) as usize;
    let detail = (major / taps as f32).max(minor);
    let lod = if detail > 1.0 {
        detail.log2().min(LAST_LEVEL as f32)
    } else {
        0.0
    };
    let level = lod as usize;
    let axis = if across > down { dx } else { dy };
    let mut sum = 0.0;
    for tap in 0..taps {
        let share = (tap as f32 + 0.5) / taps as f32 - 0.5;
        let place = [uv[0] + axis[0] * share, uv[1] + axis[1] * share];
        sum += mip_sample(texels, place, level, lod - level as f32);
    }
    let alpha = sum / taps as f32;
    let edge = (alpha - 0.45) * 1.6 / major.clamp(0.04, 1.0);
    coverage(alpha, edge, (major - 1.5).clamp(0.0, 1.0))
}

pub fn ink_four(
    texels: &[u32],
    starts: [i32; 4],
    uv: [[f32; 2]; 4],
    dx: [[f32; 2]; 4],
    dy: [[f32; 2]; 4],
    seen: [bool; 4],
) -> [f32; 4] {
    std::array::from_fn(|lane| {
        if seen[lane] {
            ink(texels, starts[lane], uv[lane], dx[lane], dy[lane])
        } else {
            0.0
        }
    })
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CardFilter {
    level: usize,
    mix: f32,
    sharpness: f32,
    fade: f32,
}

impl CardFilter {
    pub fn new(dx: [f32; 2], dy: [f32; 2]) -> Self {
        let texels = squared_texels(dx).sqrt().max(squared_texels(dy).sqrt());
        let lod = texels.max(1.0).log2().min(LAST_LEVEL as f32);
        let level = lod as usize;
        Self {
            level,
            mix: lod - level as f32,
            sharpness: 1.6 / texels.clamp(0.04, 1.0),
            fade: (texels - 1.5).clamp(0.0, 1.0),
        }
    }

    pub fn covers(self, texels: &[u32], start: i32, uv: [f32; 2]) -> bool {
        if !uv.iter().all(|value| value.is_finite()) {
            return false;
        }
        let Some(texels) = glyph_texels(texels, start) else {
            return false;
        };
        let alpha = mip_sample(texels, uv, self.level, self.mix);
        coverage(alpha, (alpha - 0.45) * self.sharpness, self.fade) >= 0.4
    }
}

pub fn hash(x: u32, y: u32) -> u32 {
    let h = x
        .wrapping_mul(0x8da6_b343)
        .wrapping_add(y.wrapping_mul(0xd816_3841));
    let h = (h ^ (h >> 15)).wrapping_mul(0x2c1b_3c6d);
    let h = (h ^ (h >> 12)).wrapping_mul(0x297a_2d39);
    h ^ (h >> 15)
}

pub fn hash_four(x: [i32; 4], y: [i32; 4]) -> [u32; 4] {
    std::array::from_fn(|lane| hash(x[lane] as u32, y[lane] as u32))
}

pub fn pick(hash: u32, slot: u32) -> u32 {
    let value = hash ^ slot.wrapping_mul(0x9e37_79b9);
    let value = (value ^ (value >> 16)).wrapping_mul(0x7feb_352d);
    value ^ (value >> 15)
}

pub fn picked_letter(letters: &[i32], material: usize, count: usize, hash: u32) -> Option<i32> {
    if count > MATERIAL_LETTERS {
        return None;
    }
    let index = ((hash as usize & 65_535) * count) >> 16;
    letters
        .get(material.checked_mul(MATERIAL_LETTERS)?.checked_add(index)?)
        .copied()
}

pub fn picked_four(
    letters: &[i32],
    material: usize,
    count: usize,
    hashes: [u32; 4],
) -> [Option<i32>; 4] {
    hashes.map(|hash| picked_letter(letters, material, count, hash))
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Material {
    pub cell_fill_grain: [f32; 4],
    pub count_sparse_ink: [f32; 4],
    pub codes: [u32; 4],
    pub extra: [f32; 4],
    pub live: [f32; 4],
}

impl Material {
    pub fn is_water(self) -> bool {
        self.count_sparse_ink[3] >= 4.0
    }

    pub fn uses_local_space(self) -> bool {
        !self.is_water()
    }

    pub fn cutout(self) -> bool {
        self.uses_local_space() && self.extra[0] > 0.0
    }

    pub fn driven_by_light(self) -> bool {
        self.uses_local_space() && self.extra[2] > 0.0
    }

    pub fn mask_offset(self) -> usize {
        256 * (self.count_sparse_ink[3] as i32 & 3) as usize
    }

    pub fn letter_count(self) -> usize {
        (self.count_sparse_ink[0] as usize).min(MATERIAL_LETTERS)
    }

    pub fn slot(self, index: usize) -> Option<usize> {
        let packed = self.codes.get(index / 4)?;
        Some(((packed >> (index % 4 * 8)) & 255) as usize + self.mask_offset())
    }

    pub fn water_slots(self) -> Option<[usize; 2]> {
        self.is_water().then(|| {
            let offset = self.mask_offset();
            [offset + usize::from(b'-'), offset + usize::from(b'=')]
        })
    }

    pub fn letter_starts(self, starts: &[i32]) -> [i32; MATERIAL_LETTERS] {
        std::array::from_fn(|index| {
            if index >= self.letter_count() {
                return 0;
            }
            self.slot(index)
                .and_then(|slot| starts.get(slot).copied())
                .unwrap_or(0)
        })
    }

    pub fn triangle_vertices(
        self,
        local: [Option<Vertex>; 3],
        world: [[f32; 3]; 3],
    ) -> Option<[Vertex; 3]> {
        if self.is_water() {
            return Some(world.map(|point| Vertex {
                point,
                ..Vertex::default()
            }));
        }
        let [a, b, c] = local;
        Some([a?, b?, c?])
    }
}

fn add<const N: usize>(a: [f32; N], b: [f32; N]) -> [f32; N] {
    std::array::from_fn(|i| a[i] + b[i])
}

fn subtract<const N: usize>(a: [f32; N], b: [f32; N]) -> [f32; N] {
    std::array::from_fn(|i| a[i] - b[i])
}

fn scale<const N: usize>(a: [f32; N], factor: f32) -> [f32; N] {
    a.map(|value| value * factor)
}

fn dot(a: [f32; 3], b: [f32; 3]) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn unit(value: [f32; 3]) -> [f32; 3] {
    let squared = dot(value, value);
    if squared > 0.0 {
        value.map(|component| component / squared.sqrt())
    } else {
        value
    }
}

fn weighted(corners: [[f32; 3]; 3], share: [f32; 3]) -> [f32; 3] {
    add(
        add(scale(corners[0], share[0]), scale(corners[1], share[1])),
        scale(corners[2], share[2]),
    )
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Vertex {
    pub point: [f32; 3],
    pub normal: [f32; 3],
    pub card: u32,
}

impl Vertex {
    pub fn mixed(self, other: Self, share: f32) -> Self {
        Self {
            point: add(self.point, scale(subtract(other.point, self.point), share)),
            normal: add(
                self.normal,
                scale(subtract(other.normal, self.normal), share),
            ),
            card: self.card,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Gust {
    pub time: f64,
    pub turns: f64,
    pub wind: f64,
    pub strength: f64,
    pub direction: [f32; 3],
}

impl Gust {
    pub fn at(self, world: [f32; 3]) -> f64 {
        const CLOCK_WRAP: f64 = 4096.0;
        let time = (self.time % CLOCK_WRAP) as f32;
        let first = (std::f64::consts::TAU * 847.0 / CLOCK_WRAP) as f32;
        let second = (std::f64::consts::TAU * 1890.0 / CLOCK_WRAP) as f32;
        let phase = dot(world, self.direction) * 0.8;
        let wave = -0.3 / first * (first * time - phase).cos()
            - 0.15 / second * (second * time - phase * 1.7 + world[0] * 0.3).cos();
        self.turns + f64::from((self.wind * self.strength) as f32 * wave)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Turn {
    pub slot: u32,
    pub share: f32,
}

fn floor_i64(value: f64) -> Option<i64> {
    let whole = value.floor();
    (whole >= i64::MIN as f64 && whole < -(i64::MIN as f64)).then_some(whole as i64)
}

pub fn turn(
    material: Material,
    hash: u32,
    time: f64,
    motion: f32,
    gust: f64,
    light: f32,
) -> Option<Turn> {
    let idle = time * f64::from(material.live[0]) + f64::from((hash >> 8) & 255) / 255.0;
    let mut driven = f64::from((hash >> 12) & 255) / 255.0 + f64::from(motion * material.live[1]);
    if material.live[2] > 0.0 {
        driven += gust * f64::from(material.live[2]);
    }
    if material.extra[2] > 0.0 {
        driven += f64::from(light * material.extra[2]);
    }
    let resting = floor_i64(idle)? as u32;
    let rotating = floor_i64(driven)? as u32;
    let fade = (material.live[0] * 0.06).min(0.5);
    let phase = (idle - idle.floor()) as f32;
    Some(Turn {
        slot: resting.wrapping_add(rotating.wrapping_mul(7919)),
        share: if phase < fade { phase / fade } else { 1.0 },
    })
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Marks {
    pub ink: f32,
    pub grain: f32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Sample {
    pub share: [f32; 3],
    pub dx: [f32; 3],
    pub dy: [f32; 3],
    pub world: [f32; 3],
    pub light_level: Option<f32>,
}

pub struct Triangle<'a> {
    pub texels: &'a [u32],
    pub letters: &'a [i32],
    pub material_index: usize,
    pub material: Material,
    pub vertices: [Vertex; 3],
    pub motion: f32,
    pub time: f64,
    pub gust: Gust,
}

fn integer_cell(value: f32) -> Option<i32> {
    (value >= i32::MIN as f32 && value < -(i32::MIN as f32)).then_some(value as i32)
}

impl Triangle<'_> {
    pub fn sample(&self, sample: Sample) -> Marks {
        let points = self.vertices.map(|vertex| vertex.point);
        let normal = weighted(self.vertices.map(|vertex| vertex.normal), sample.share);
        let point = weighted(points, sample.share);
        let [x, y, z] = normal.map(f32::abs);
        let card = self.vertices[0].card;
        let material = self.material;
        let plane = |[vx, vy, vz]: [f32; 3]| {
            if card != 0 {
                return [vx, vy];
            }
            let [u, v] = if y >= x && y >= z {
                [vx, if normal[1] >= 0.0 { vz } else { -vz }]
            } else if x >= z {
                [if normal[0] >= 0.0 { -vz } else { vz }, -vy]
            } else {
                [if normal[2] >= 0.0 { vx } else { -vx }, -vy]
            };
            [
                u / material.cell_fill_grain[0],
                v / material.cell_fill_grain[1],
            ]
        };
        let mut uv = plane(point);
        let mut choice = card;
        if card == 0 {
            let corner = uv.map(f32::floor);
            let (Some(x), Some(y)) = (integer_cell(corner[0]), integer_cell(corner[1])) else {
                return Marks {
                    ink: 0.0,
                    grain: 1.0,
                };
            };
            choice = hash(x as u32, y as u32);
            uv = subtract(uv, corner);
        }
        let grain = 1.0 + ((choice >> 24) as f32 / 255.0 - 0.5) * material.cell_fill_grain[3];
        if card == 0 && ((choice >> 16) & 255) as f32 / 255.0 < material.count_sparse_ink[1] {
            return Marks { ink: 0.0, grain };
        }
        let gradient = |d: [f32; 3]| {
            plane(subtract(
                weighted(points, d),
                scale(point, d[0] + d[1] + d[2]),
            ))
        };
        let dx = gradient(sample.dx);
        let dy = gradient(sample.dy);
        let sample_ink = |choice| {
            picked_letter(
                self.letters,
                self.material_index,
                material.letter_count(),
                choice,
            )
            .map_or(0.0, |start| ink(self.texels, start, uv, dx, dy))
        };
        let output = if let Some(light) = sample
            .light_level
            .filter(|_| material.live[3] > 0.0 && card == 0)
        {
            let gust = if material.live[2] > 0.0 {
                self.gust.at(sample.world)
            } else {
                0.0
            };
            turn(material, choice, self.time, self.motion, gust, light).map_or(0.0, |turn| {
                let now = sample_ink(pick(choice, turn.slot));
                if turn.share < 1.0 {
                    let old = sample_ink(pick(choice, turn.slot.wrapping_sub(1)));
                    old + (now - old) * turn.share
                } else {
                    now
                }
            })
        } else {
            sample_ink(choice)
        };
        Marks { ink: output, grain }
    }

    pub fn sample_four(&self, samples: [Sample; 4], seen: [bool; 4]) -> [Marks; 4] {
        let inactive_grain = if seen.iter().filter(|&&active| active).count() == 1 {
            0.0
        } else {
            1.0
        };
        std::array::from_fn(|lane| {
            if seen[lane] {
                self.sample(samples[lane])
            } else {
                Marks {
                    ink: 0.0,
                    grain: inactive_grain,
                }
            }
        })
    }

    #[allow(clippy::too_many_arguments)]
    pub fn covers(
        &self,
        weights: [[f32; 3]; 4],
        dx: [f32; 3],
        dy: [f32; 3],
        seen: [bool; 4],
        lighting: impl Fn([f32; 3], [f32; 3]) -> Option<f32>,
        world: [[f32; 3]; 3],
        normals: [[f32; 3]; 3],
    ) -> [bool; 4] {
        std::array::from_fn(|lane| {
            let w = weights[lane];
            let sum = w[0] + w[1] + w[2];
            if !seen[lane] || sum <= 0.0 || sum.is_nan() {
                return false;
            }
            let share = w.map(|value| value / sum);
            let (position, normal) = if self.material.live[2] > 0.0 || self.material.extra[2] > 0.0
            {
                (weighted(world, share), weighted(normals, share))
            } else {
                ([0.0; 3], [0.0; 3])
            };
            let sample = Sample {
                share,
                dx: dx.map(|value| value / sum),
                dy: dy.map(|value| value / sum),
                world: position,
                light_level: lighting(position, normal),
            };
            self.sample(sample).ink >= self.material.extra[0]
        })
    }

    pub fn covers_span(
        &self,
        origin: [f32; 3],
        dx: [f32; 3],
        dy: [f32; 3],
        steps: [f32; 4],
        seen: [bool; 4],
    ) -> [bool; 4] {
        std::array::from_fn(|lane| {
            seen[lane]
                && self
                    .sample(Sample {
                        share: add(origin, scale(dx, steps[lane])),
                        dx,
                        dy,
                        ..Sample::default()
                    })
                    .ink
                    >= self.material.extra[0]
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ColorSample {
    pub marks: Marks,
    pub base: [f32; 3],
    pub occlusion: f32,
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub turned: bool,
    pub seen: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ColorEnvironment {
    pub frost: f32,
    pub wetness: f32,
    pub eye: [f32; 3],
    pub towards_sun: [f32; 3],
    pub sun: [f32; 3],
}

pub trait Lighting {
    fn light(
        &self,
        albedo: [f32; 3],
        occlusion: f32,
        world: [f32; 3],
        normal: [f32; 3],
        seen: bool,
    ) -> [f32; 3];
    fn fog(&self, color: [f32; 3], world: [f32; 3]) -> [f32; 3];
    fn distance_fog(&self, color: [f32; 3], world: [f32; 3]) -> [f32; 3];
}

pub fn color(
    material: Material,
    environment: ColorEnvironment,
    sample: ColorSample,
    lighting: &impl Lighting,
) -> [f32; 3] {
    let Marks { ink, grain } = sample.marks;
    let stroke = scale(sample.base, grain);
    let fill = material.cell_fill_grain[2];
    let mut albedo = scale(stroke, fill + (material.count_sparse_ink[2] - fill) * ink);
    let normal = unit(sample.normal);
    if environment.frost > 0.0 || environment.wetness > 0.0 {
        let up = crate::shading::share(normal[1] * 1.5 - 0.3);
        albedo = add(
            albedo,
            scale(subtract([0.92; 3], albedo), environment.frost * up * ink),
        );
        albedo = scale(albedo, 1.0 - 0.28 * environment.wetness * (0.4 + 0.6 * up));
    }
    let facing_normal = if sample.turned {
        scale(sample.normal, -1.0)
    } else {
        sample.normal
    };
    let lit = lighting.light(
        albedo,
        sample.occlusion,
        sample.world,
        facing_normal,
        sample.seen,
    );
    let mut result = lighting.fog(lit, sample.world);
    if environment.wetness > 0.0 {
        let view = unit(subtract(environment.eye, sample.world));
        let reflected = subtract(scale(normal, 2.0 * dot(normal, view)), view);
        let specular = if sample.seen {
            dot(reflected, environment.towards_sun).max(0.0).powf(40.0)
        } else {
            0.0
        };
        let sheen = scale(
            environment.sun,
            specular * 0.3 * environment.wetness * normal[1].max(0.0),
        );
        for (channel, sheen) in result.iter_mut().zip(sheen) {
            let capped = sheen.min(*channel * 0.3);
            let room = (1.0 - *channel).max(0.0);
            *channel += capped * room / (room + capped).max(1e-3);
        }
    }
    if material.extra[1] > 0.0 && ink > 0.0 {
        let glow = scale(
            lighting.distance_fog(scale(stroke, material.extra[1]), sample.world),
            ink,
        );
        result = std::array::from_fn(|channel| result[channel].max(glow[channel]));
    }
    result
}

pub fn color_four(
    material: Material,
    environment: ColorEnvironment,
    samples: [ColorSample; 4],
    lighting: &impl Lighting,
) -> [[f32; 3]; 4] {
    samples.map(|sample| color(material, environment, sample, lighting))
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Generator(u64);

    impl Generator {
        fn next(&mut self) -> u64 {
            self.0 = self
                .0
                .wrapping_mul(6364136223846793005)
                .wrapping_add(1442695040888963407);
            self.0 ^ (self.0 >> 31)
        }

        fn signed(&mut self, reach: f32) -> f32 {
            ((self.next() as u16 as f32 / 65535.0) * 2.0 - 1.0) * reach
        }

        fn point(&mut self, reach: f32) -> [f32; 2] {
            [self.signed(reach), self.signed(reach)]
        }
    }

    #[test]
    fn packed_mips_match_independent_row_reduction() {
        let mut random = Generator(11);
        let mask: Vec<_> = (0..WIDTH * HEIGHT).map(|_| random.next() as u8).collect();
        let actual = pack_texels(&mask).unwrap();
        assert_eq!(actual.len(), TEXEL_COUNT);
        let mut pixels = mask;
        let (mut width, mut height) = (WIDTH, HEIGHT);
        let mut offset = 0;
        loop {
            let pixel = |x: usize, y: usize| pixels[y.min(height - 1) * width + x.min(width - 1)];
            for y in 0..height {
                for x in 0..width {
                    assert_eq!(
                        actual[offset].to_le_bytes(),
                        [
                            pixel(x, y),
                            pixel(x + 1, y),
                            pixel(x, y + 1),
                            pixel(x + 1, y + 1)
                        ]
                    );
                    offset += 1;
                }
            }
            if (width, height) == (1, 1) {
                break;
            }
            let nw = (width / 2).max(1);
            let nh = (height / 2).max(1);
            pixels = (0..nw * nh)
                .map(|index| {
                    let (x, y) = (2 * (index % nw), 2 * (index / nw));
                    let sum: u16 = [
                        pixel(x, y),
                        pixel(x + 1, y),
                        pixel(x, y + 1),
                        pixel(x + 1, y + 1),
                    ]
                    .into_iter()
                    .map(u16::from)
                    .sum();
                    ((sum + 2) / 4) as u8
                })
                .collect();
            (width, height) = (nw, nh);
        }
        assert_eq!(offset, TEXEL_COUNT);
    }

    #[test]
    fn masks_fail_closed_and_filter_fine_detail_at_a_distance() {
        let zero = [0.0; 2];
        assert!(pack_texels(&[255]).is_none());
        let mask: Vec<_> = (0..WIDTH * HEIGHT)
            .map(|i| if i % 2 == 0 { 0 } else { 255 })
            .collect();
        let texels = pack_texels(&mask).unwrap();
        assert_eq!(ink(&texels, 0, zero, zero, zero), 0.0);
        assert_eq!(ink(&texels, 0, [1.0; 2], zero, zero), 1.0);
        assert!((ink(&texels, 0, zero, [1.0, 0.0], [0.0, 1.0]) - 0.625).abs() < 0.01);
        assert_eq!(ink(&texels, 0, zero, zero, [0.0, 4.0 / HEIGHT as f32]), 0.0);
        assert_eq!(ink(&texels, 0, [f32::NAN, 0.0], zero, zero), 0.0);
        assert_eq!(ink(&texels, 0, zero, zero, [0.0, f32::INFINITY]), 0.0);
        assert_eq!(ink(&texels, 1, zero, zero, zero), 0.0);
        let filter = CardFilter::new(zero, zero);
        assert!(!filter.covers(&texels, 0, zero));
        assert!(filter.covers(&texels, 0, [1.0; 2]));
    }

    #[test]
    fn four_lanes_keep_their_own_mips_masks_and_glyphs() {
        let mut random = Generator(11);
        let mut atlas = vec![0; TEXEL_COUNT];
        for _ in 0..3 {
            let image: Vec<_> = (0..WIDTH * HEIGHT).map(|_| random.next() as u8).collect();
            atlas.extend(pack_texels(&image).unwrap());
        }
        let mut nonzero = 0;
        for step in 0..12_000 {
            let mut starts = [0; 4];
            let mut uv = [[0.0; 2]; 4];
            let mut dx = uv;
            let mut dy = uv;
            let mut seen = [false; 4];
            let size = 10f32.powf(random.signed(3.0) - 1.0);
            for lane in 0..4 {
                starts[lane] = ((random.next() % 4) as usize * TEXEL_COUNT) as i32;
                uv[lane] = add(random.point(1.0), [0.5; 2]);
                dx[lane] = random.point(size);
                dy[lane] = random.point(size);
                if step % 50 == lane {
                    dy[lane][0] = f32::INFINITY;
                }
                if step % 50 == lane + 4 {
                    uv[lane][1] = f32::NAN;
                }
                if step % 50 == lane + 8 {
                    dx[lane][0] = 3e30;
                }
                seen[lane] = step % 3 != 0 || random.next() % 2 == 0;
            }
            let actual = ink_four(&atlas, starts, uv, dx, dy, seen);
            for lane in 0..4 {
                let expected = if seen[lane] {
                    ink(&atlas, starts[lane], uv[lane], dx[lane], dy[lane])
                } else {
                    0.0
                };
                assert_eq!(actual[lane], expected, "итерация {step}, дорожка {lane}");
            }
            nonzero += usize::from(actual.iter().any(|&value| value > 0.0));
        }
        assert!(nonzero > 6_000);
    }

    #[test]
    fn bold_cards_extend_only_to_the_right_and_keep_mask_boundaries() {
        let mut image = [0; WIDTH * HEIGHT];
        image[1] = 255;
        image[WIDTH - 1] = 200;
        let normal = card_texels(&image, 1).unwrap();
        let bold = card_texels(&image, 2).unwrap();
        assert_eq!(normal[1].to_le_bytes(), [255, 0, 0, 0]);
        assert_eq!(bold[1].to_le_bytes(), [255, 255, 0, 0]);
        assert_eq!(bold[WIDTH - 1].to_le_bytes(), [200, 200, 0, 0]);
        assert_eq!(bold[WIDTH].to_le_bytes(), [0; 4]);
        assert!(card_texels(&[0; WIDTH * HEIGHT], 2).is_none());
        assert_eq!(card_character(128, &[0x1f30a]), Some('🌊'));
        assert_eq!(surface_character(127, &[]), None);
        assert_eq!(surface_character(512 + 65, &[]), Some('A'));
    }

    #[test]
    fn triangle_sampling_handles_card_coordinates_cutout_and_sparse_cells() {
        let mut atlas = vec![0; TEXEL_COUNT];
        atlas.extend(pack_texels(&[255; WIDTH * HEIGHT]).unwrap());
        let mut letters = [0; MATERIAL_LETTERS];
        letters[0] = TEXEL_COUNT as i32;
        let vertices = [
            Vertex {
                point: [0.5, 0.5, 0.0],
                normal: [0.0, 0.0, 1.0],
                card: 1,
            },
            Vertex {
                point: [0.6, 0.5, 0.0],
                normal: [0.0, 0.0, 1.0],
                card: 1,
            },
            Vertex {
                point: [0.5, 0.6, 0.0],
                normal: [0.0, 0.0, 1.0],
                card: 1,
            },
        ];
        let material = Material {
            cell_fill_grain: [0.1, 0.15, 0.2, 0.6],
            count_sparse_ink: [1.0, 1.0, 1.0, 0.0],
            extra: [0.4, 0.0, 0.0, 0.0],
            ..Material::default()
        };
        let mut triangle = Triangle {
            texels: &atlas,
            letters: &letters,
            material_index: 0,
            material,
            vertices,
            motion: 0.0,
            time: 0.0,
            gust: Gust {
                time: 0.0,
                turns: 0.0,
                wind: 1.0,
                strength: 1.0,
                direction: [0.94, 0.0, 0.34],
            },
        };
        let sample = Sample {
            share: [1.0, 0.0, 0.0],
            ..Sample::default()
        };
        assert_eq!(
            triangle.sample(sample),
            Marks {
                ink: 1.0,
                grain: 0.7
            }
        );
        let masks = [true, false, true, true];
        assert_eq!(
            triangle.covers_span(sample.share, [0.0; 3], [0.0; 3], [0.0; 4], masks),
            masks
        );
        let back = triangle.vertices[0].mixed(triangle.vertices[1], 0.5);
        assert_eq!(back.card, 1);
        assert!((back.point[0] - 0.55).abs() <= f32::EPSILON);

        triangle.vertices[0].card = 0;
        assert_eq!(triangle.sample(sample).ink, 0.0);
        triangle.vertices[0].point[0] = f32::INFINITY;
        assert_eq!(
            triangle.sample(sample),
            Marks {
                ink: 0.0,
                grain: 1.0
            }
        );
    }

    #[test]
    fn selection_and_turns_preserve_unsigned_wrap() {
        let letters = std::array::from_fn::<_, MATERIAL_LETTERS, _>(|i| i as i32 * 17);
        let material = Material {
            cell_fill_grain: [1.0, 1.0, 0.2, 0.0],
            count_sparse_ink: [3.0, 0.0, 1.0, 5.0],
            codes: [0x0043_4241, 0, 0, 0],
            extra: [0.4, 0.0, 1.0, 0.0],
            live: [2.0, 1.0, 1.0, 1.0],
        };
        assert!(material.is_water());
        assert!(!material.cutout());
        assert_eq!(material.slot(2), Some(256 + 67));
        assert_eq!(material.water_slots(), Some([256 + 45, 256 + 61]));
        let starts = std::array::from_fn::<_, MASK_SLOTS, _>(|i| i as i32 * 17);
        let letters_in_atlas = material.letter_starts(&starts);
        assert_eq!(letters_in_atlas[..4], [321 * 17, 322 * 17, 323 * 17, 0]);
        let world = [[0.0; 3], [1.0, 2.0, 3.0], [4.0, 5.0, 6.0]];
        let vertices = material.triangle_vertices([None; 3], world).unwrap();
        assert_eq!(vertices.map(|vertex| vertex.point), world);
        assert_eq!(vertices.map(|vertex| vertex.normal), [[0.0; 3]; 3]);
        assert_eq!(
            Material::default().triangle_vertices([None; 3], world),
            None
        );

        assert_eq!(
            picked_four(&letters, 0, 3, [0, 21_846, 43_691, u32::MAX]),
            [Some(0), Some(17), Some(34), Some(34)]
        );
        assert_eq!(
            turn(material, 0, -0.5, 0.0, 0.0, 0.0),
            Some(Turn {
                slot: u32::MAX,
                share: 0.0
            })
        );
        assert_eq!(turn(material, 0, 0.5, 0.0, f64::INFINITY, 0.0), None);
        let driven = turn(material, 0, 0.53, 1.0, 1.0, 1.0).unwrap();
        assert_eq!(driven.slot, 1 + 3 * 7919);
        assert!((driven.share - 0.5).abs() <= f32::EPSILON);
    }
}
