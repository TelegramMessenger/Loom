use std::{array, sync::OnceLock};

pub type Vec2 = [f32; 2];
pub type Vec3 = [f32; 3];
pub type RgbQuad = [Vec3; 4];

const SMOOTHEST: f32 = 0.089;
const CODES: usize = 16_384;
const RESOLVE_FIRST: u32 = 0x3900;
const RESOLVE_END: u32 = 0x3f80;
const RESOLVE_CODES: usize = (RESOLVE_END - RESOLVE_FIRST) as usize;

pub fn decode_color([red, green, blue, alpha]: [u8; 4]) -> [f32; 4] {
    let [red, green, blue] = [red, green, blue].map(decode_byte);
    [red, green, blue, f32::from(alpha) / 255.0]
}

pub fn encode_color(color: Vec3) -> [u8; 4] {
    let table = ENCODED.get_or_init(|| {
        array::from_fn(|index| {
            let code = index as f32 / CODES as f32;
            (srgb_encode(code.powf(2.0)) * 255.0).round() as u8
        })
    });
    let [red, green, blue] =
        color.map(|channel| table[(within_one(channel).sqrt() * CODES as f32 + 0.5) as usize]);
    [red, green, blue, 255]
}

pub fn encode_quad(colors: RgbQuad) -> [u32; 4] {
    colors.map(|color| u32::from_le_bytes(encode_color(color)))
}

pub fn resolve_samples(samples: [u32; 4]) -> [u8; 4] {
    let [a, b, c, d] = samples.map(u32::to_le_bytes);
    if a == b && b == c && c == d {
        return a;
    }

    let rgb = array::from_fn::<_, 3, _>(|channel| {
        let sum = decode_byte(a[channel])
            + decode_byte(b[channel])
            + decode_byte(c[channel])
            + decode_byte(d[channel]);
        resolve_channel(sum * 0.25)
    });
    let alpha = (u16::from(a[3]) + u16::from(b[3]) + u16::from(c[3]) + u16::from(d[3]) + 2) / 4;
    [rgb[0], rgb[1], rgb[2], alpha as u8]
}

static ENCODED: OnceLock<[u8; CODES + 1]> = OnceLock::new();
static DECODED: OnceLock<[f32; 256]> = OnceLock::new();
static RESOLVED: OnceLock<[(u8, f32); RESOLVE_CODES]> = OnceLock::new();

fn resolve_channel(light: f32) -> u8 {
    let place = light.to_bits() >> 16;
    if place < RESOLVE_FIRST {
        return 0;
    }
    if place >= RESOLVE_END {
        return 255;
    }
    let table = RESOLVED.get_or_init(|| {
        let encode = |bits| (srgb_encode(f32::from_bits(bits)).min(1.0) * 255.0 + 0.5) as u8;
        array::from_fn(|index| {
            let mut low = (RESOLVE_FIRST + index as u32) << 16;
            let mut high = low + 0xffff;
            let code = encode(low);
            if encode(high) == code {
                return (code, f32::INFINITY);
            }
            while high - low > 1 {
                let middle = (low + high) / 2;
                if encode(middle) > code {
                    high = middle;
                } else {
                    low = middle;
                }
            }
            (code, f32::from_bits(high))
        })
    });
    let (code, next) = table[(place - RESOLVE_FIRST) as usize];
    code + u8::from(light >= next)
}

fn decode_byte(value: u8) -> f32 {
    let table = DECODED.get_or_init(|| array::from_fn(|code| srgb_decode(code as f32 / 255.0)));
    table[usize::from(value)]
}

fn srgb_decode(value: f32) -> f32 {
    if value <= 0.04045 {
        value / 12.92
    } else {
        ((value + 0.055) / 1.055).powf(2.4)
    }
}

fn srgb_encode(value: f32) -> f32 {
    if value <= 0.0031308 {
        value * 12.92
    } else {
        1.055 * value.powf(1.0 / 2.4) - 0.055
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Material {
    pub emission: f32,
    pub metalness: f32,
    pub roughness: f32,
    pub coat: f32,
    pub coat_roughness: f32,
    pub fill: f32,
    pub is_lit: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct Finish {
    pub metalness: f32,
    pub spread: f32,
    pub open: f32,
}

fn base_spread(roughness: f32) -> f32 {
    let rough = if roughness < SMOOTHEST {
        SMOOTHEST
    } else {
        roughness
    };
    rough * rough
}

impl Material {
    pub fn finishing(self, texels: Option<RgbQuad>) -> [Finish; 4] {
        match texels {
            Some(texels) => texels.map(|[open, roughness, metalness]| {
                let rough = (roughness * self.roughness).max(SMOOTHEST);
                Finish {
                    open,
                    spread: rough * rough,
                    metalness: metalness * self.metalness,
                }
            }),
            None => {
                [Finish {
                    open: 1.0,
                    spread: base_spread(self.roughness),
                    metalness: self.metalness,
                }; 4]
            }
        }
    }

    pub fn glowing(self, texels: [[f32; 4]; 4]) -> RgbQuad {
        texels.map(|[red, green, blue, alpha]| {
            let light = if alpha > 0.0 {
                let denominator = alpha.max(1e-4);
                let [red, green, blue] = [red, green, blue].map(|channel| channel / denominator);
                let decoded = srgb_decode(red);
                [
                    decoded,
                    if green == red {
                        decoded
                    } else {
                        srgb_decode(green)
                    },
                    if blue == red {
                        decoded
                    } else {
                        srgb_decode(blue)
                    },
                ]
            } else {
                [0.0; 3]
            };
            scale(light, alpha * self.emission)
        })
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Vertex {
    pub world: Vec3,
    pub normal: Vec3,
    pub tint: Vec3,
    pub uv: Vec2,
}

#[derive(Clone, Copy, Debug)]
pub struct Triangle {
    pub vertices: [Vertex; 3],
    pub weight: Vec3,
    pub weight_x: Vec3,
    pub weight_y: Vec3,
    pub turned: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct MapPoint {
    pub at: Vec2,
    pub across: Vec2,
    pub down: Vec2,
}

impl MapPoint {
    pub fn transformed(self, [sx, sy, tx, ty]: [f32; 4]) -> Self {
        Self {
            at: [self.at[0] * sx + tx, self.at[1] * sy + ty],
            across: [self.across[0] * sx, self.across[1] * sy],
            down: [self.down[0] * sx, self.down[1] * sy],
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Fragment {
    pub world: Vec3,
    pub normal: Vec3,
    pub tint: Vec3,
    pub picture: MapPoint,
    pub finish_uv: Vec2,
}

impl Triangle {
    pub fn interpolate(self, x: f32, y: f32, is_reduced: bool) -> [Fragment; 4] {
        let uv = self.vertices.map(|vertex| vertex.uv);
        let dx = mixed(uv, self.weight_x);
        let dy = mixed(uv, self.weight_y);
        let total_x = sum(self.weight_x);
        let total_y = sum(self.weight_y);

        array::from_fn(|lane| {
            let weight = add(
                add(self.weight, scale(self.weight_x, lane as f32 + x)),
                scale(self.weight_y, y),
            );
            let total = sum(weight);
            let inside = total > 0.0;
            let shares = if inside {
                weight.map(|part| part / total)
            } else {
                [1.0 / 3.0; 3]
            };
            let at = mixed(uv, shares);
            let slope = |delta: Vec2, sum: f32| {
                if is_reduced && inside {
                    array::from_fn(|axis| (delta[axis] - at[axis] * sum) / total)
                } else {
                    [0.0; 2]
                }
            };
            Fragment {
                world: mixed(self.vertices.map(|vertex| vertex.world), shares),
                normal: mixed(self.vertices.map(|vertex| vertex.normal), shares),
                tint: mixed(self.vertices.map(|vertex| vertex.tint), shares),
                picture: MapPoint {
                    at,
                    across: slope(dx, total_x),
                    down: slope(dy, total_y),
                },
                finish_uv: [at[0], 1.0 - at[1]],
            }
        })
    }

    pub fn relief(self) -> Relief {
        let [a, b, c] = self.vertices;
        let p1 = sub(b.world, a.world);
        let p2 = sub(c.world, a.world);
        let t1 = sub(b.uv, a.uv);
        let t2 = sub(c.uv, a.uv);
        let mut along_u = sub(scale(p1, t2[0]), scale(p2, t1[0]));
        let mut along_v = sub(scale(p2, t1[1]), scale(p1, t2[1])).map(|part| -part);
        let normals = add(add(a.normal, b.normal), c.normal);
        if dot(cross(p1, p2), normals) < 0.0 {
            along_u = along_u.map(|part| -part);
            along_v = along_v.map(|part| -part);
        }
        Relief { along_u, along_v }
    }

    pub fn facing(self, fragments: &[Fragment; 4], relief: Option<(RgbQuad, f32)>) -> RgbQuad {
        let direction = if self.turned { -1.0 } else { 1.0 };
        let relief = relief.map(|(texels, amount)| (self.relief(), texels, amount));
        array::from_fn(|lane| {
            let plain = fragments[lane].normal;
            let bent = match relief {
                Some((basis, texels, amount)) => basis.bend(plain, texels[lane], amount),
                None => plain,
            };
            scale(unit(bent), direction)
        })
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Relief {
    pub along_u: Vec3,
    pub along_v: Vec3,
}

impl Relief {
    pub fn bend(self, plain: Vec3, texel: Vec3, amount: f32) -> Vec3 {
        let up = unit(plain);
        let right = cross(up, self.along_u);
        let above = cross(up, self.along_v);
        let longest = dot(right, right).max(dot(above, above)).sqrt();
        let usable = longest > 0.0;
        let share = if usable { amount / longest } else { 0.0 };
        let across = (texel[0] * 2.0 - 1.0) * share;
        let along = (texel[1] * 2.0 - 1.0) * share;
        let outwards = if usable { texel[2] * 2.0 - 1.0 } else { 1.0 };
        add(
            add(scale(right, across), scale(above, along)),
            scale(up, outwards),
        )
    }
}

#[derive(Clone, Copy, Debug)]
pub struct PointLight {
    pub place: Vec3,
    pub range: f32,
    pub color: Vec3,
}

#[derive(Clone, Copy, Debug)]
pub struct Lights<'a> {
    pub eye: Vec3,
    pub ambient: Vec3,
    pub towards_sun: Vec3,
    pub sun: Vec3,
    pub points: &'a [PointLight],
}

#[derive(Clone, Copy, Debug)]
pub struct SurfaceSample {
    pub albedo: Vec3,
    pub emission: Vec3,
    pub world: Vec3,
    pub normal: Vec3,
    pub finish: Finish,
    pub seen: bool,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Texels {
    pub texture: Option<RgbQuad>,
    pub glow: Option<[[f32; 4]; 4]>,
    pub relief: Option<(RgbQuad, f32)>,
    pub finish: Option<RgbQuad>,
}

pub fn shade_triangle(
    lights: Lights<'_>,
    triangle: Triangle,
    material: Material,
    fragments: &[Fragment; 4],
    texels: Texels,
    seen: [bool; 4],
) -> [u32; 4] {
    let normal = triangle.facing(fragments, texels.relief);
    let emission = texels
        .glow
        .map_or([[0.0; 3]; 4], |glow| material.glowing(glow));
    let finish = material.finishing(texels.finish);
    let samples = array::from_fn(|lane| {
        let fragment = fragments[lane];
        let albedo = match texels.texture {
            Some(colors) => multiply(fragment.tint, colors[lane]),
            None => fragment.tint,
        };
        SurfaceSample {
            albedo,
            emission: emission[lane],
            world: fragment.world,
            normal: normal[lane],
            finish: finish[lane],
            seen: seen[lane],
        }
    });
    encode_quad(lights.color(material, samples))
}

fn graze(facing: f32) -> f32 {
    let part = 1.0 - facing;
    let squared = part * part;
    squared * squared * part
}

fn peak(facing: f32, spread: f32) -> f32 {
    let squared = spread * spread;
    let part = facing * facing * (squared - 1.0) + 1.0;
    squared / (part * part)
}

impl Lights<'_> {
    pub fn color(self, material: Material, samples: [SurfaceSample; 4]) -> RgbQuad {
        let coat_spread = base_spread(material.coat_roughness);
        samples.map(|sample| self.color_one(material, sample, coat_spread))
    }

    fn color_one(self, material: Material, sample: SurfaceSample, coat_spread: f32) -> Vec3 {
        let SurfaceSample {
            albedo,
            emission,
            world,
            normal,
            finish,
            seen,
        } = sample;
        if !material.is_lit {
            return add(albedo, emission);
        }

        let towards_eye = unit(sub(self.eye, world));
        let plastic = [0.04; 3];
        let mirror = add(plastic, scale(sub(albedo, plastic), finish.metalness));
        let facing = dot(normal, towards_eye);
        let eyed = facing.max(1e-4);
        let mut diffuse = [0.0; 3];
        let mut specular = [0.0; 3];
        let mut light = |towards: Vec3, power: Vec3| {
            let lit = dot(normal, towards);
            if lit > 0.0 {
                let half = unit(add(towards, towards_eye));
                let tilt = within_one(dot(normal, half));
                let turn = within_one(dot(towards, half));
                let squared = finish.spread * finish.spread;
                let rest = 1.0 - squared;
                let fresnel = graze(turn);
                let away = (eyed * eyed * rest + squared).sqrt();
                let back = (lit * lit * rest + squared).sqrt();
                let shade = 0.5 / (lit * away + eyed * back);
                let reflected = add(mirror, scale(sub([1.0; 3], mirror), fresnel));
                let mut reflected = scale(reflected, peak(tilt, finish.spread) * shade);
                if material.coat > 0.0 {
                    let layer = (0.04 + 0.96 * fresnel) * material.coat;
                    let left = 1.0 - layer;
                    let shine = layer * peak(tilt, coat_spread) * 0.25 / (turn * turn).max(1e-4);
                    reflected = add(scale(reflected, left * left), [shine; 3]);
                }
                let given = scale(power, lit);
                diffuse = add(diffuse, given);
                specular = add(specular, multiply(given, reflected));
            }
        };
        if seen {
            if self.sun != [0.0; 3] {
                light(self.towards_sun, self.sun);
            }
            for point in self.points {
                let offset = sub(point.place, world);
                let squared = dot(offset, offset).max(1e-4);
                let share = squared / (point.range * point.range);
                if share < 1.0 {
                    let window = 1.0 - share * share;
                    let power = window * window / squared;
                    let distance = squared.sqrt();
                    let towards = offset.map(|part| part / distance);
                    light(towards, scale(point.color, power));
                }
            }
        }

        let matte = scale(albedo, 1.0 - finish.metalness);
        let direct = add(multiply(matte, diffuse), specular);
        let ambient = scale(multiply(albedo, self.ambient), finish.open);
        let color = add(add(direct, ambient), emission);
        if material.fill > 0.0 {
            let rim = 1.0 - 1.1 * finish.spread;
            let even = 1.0 - 0.2772 * finish.spread;
            let bounced = multiply(matte, add([even; 3], scale(matte, 0.3631 * finish.spread)));
            let level = 1.0 - graze(within_one(facing)) * rim;
            add(color, scale(bounced, level * material.fill * finish.open))
        } else {
            color
        }
    }
}

pub fn owner_visibility(owner: u32, following: &[[u32; 4]]) -> [bool; 4] {
    array::from_fn(|lane| {
        lane == 0
            || following
                .get(lane - 1)
                .is_some_and(|ids| ids.contains(&owner))
    })
}

pub fn colors_for_owners(owners: [u32; 4], mut shade_owner: impl FnMut(u32) -> u32) -> [u32; 4] {
    let first = shade_owner(owners[0]);
    let mut colors = [first; 4];
    for lane in 1..4 {
        colors[lane] = if owners[lane] == owners[lane - 1] {
            colors[lane - 1]
        } else {
            shade_owner(owners[lane])
        };
    }
    colors
}

fn mixed<const N: usize>(vertices: [[f32; N]; 3], [a, b, c]: Vec3) -> [f32; N] {
    array::from_fn(|part| vertices[0][part] * a + vertices[1][part] * b + vertices[2][part] * c)
}

fn sum([x, y, z]: Vec3) -> f32 {
    x + y + z
}

fn add<const N: usize>(left: [f32; N], right: [f32; N]) -> [f32; N] {
    array::from_fn(|part| left[part] + right[part])
}

fn sub<const N: usize>(left: [f32; N], right: [f32; N]) -> [f32; N] {
    array::from_fn(|part| left[part] - right[part])
}

fn multiply(left: Vec3, right: Vec3) -> Vec3 {
    array::from_fn(|part| left[part] * right[part])
}

fn scale(value: Vec3, amount: f32) -> Vec3 {
    value.map(|part| part * amount)
}

fn dot(left: Vec3, right: Vec3) -> f32 {
    sum(multiply(left, right))
}

fn cross([x, y, z]: Vec3, [a, b, c]: Vec3) -> Vec3 {
    [y * c - z * b, z * a - x * c, x * b - y * a]
}

fn unit(vector: Vec3) -> Vec3 {
    let squared = dot(vector, vector);
    let length = if squared > 0.0 { squared.sqrt() } else { 1.0 };
    vector.map(|part| part / length)
}

fn within_one(value: f32) -> f32 {
    if value > 0.0 { value.min(1.0) } else { 0.0 }
}

#[cfg(test)]
mod tests {
    use super::*;

    const MATERIAL: Material = Material {
        emission: 2.0,
        metalness: 0.125,
        roughness: 0.125,
        coat: 0.6,
        coat_roughness: 0.3,
        fill: 0.0,
        is_lit: true,
    };

    #[test]
    fn освещение_совпадает_с_выходом_swift() {
        let lights = Lights {
            eye: [0.3, 0.5, 1.5],
            ambient: [0.03, 0.06, 0.1],
            towards_sun: [0.0, 0.0, 1.0],
            sun: [0.3, 0.2, 0.1],
            points: &[
                PointLight {
                    place: [0.5, 1.0, 1.4],
                    range: 2.8,
                    color: [0.3, 0.7, 0.1],
                },
                PointLight {
                    place: [0.0, 0.0, -1.0],
                    range: 3.0,
                    color: [0.5; 3],
                },
            ],
        };
        let finish = MATERIAL.finishing(Some([
            [0.3, 1.0, 1.0],
            [0.5, 0.6, 1.0],
            [1.0, 0.8, 0.5],
            [0.0, 0.9, 0.0],
        ]));
        let samples = array::from_fn(|lane| SurfaceSample {
            albedo: [
                [0.25, 0.15, 0.3],
                [0.5, 0.07, 0.125],
                [0.02, 0.6, 0.08],
                [0.8, 0.4, 0.1],
            ][lane],
            world: [
                [0.0; 3],
                [0.125, -0.2, 0.0],
                [-0.3, 0.125, 0.0],
                [3.0, 1.0, 0.0],
            ][lane],
            normal: [
                [0.0, 0.0, 1.0],
                [0.0, 0.0, -1.0],
                [0.0, 0.6, 0.8],
                [0.0, 0.0, 1.0],
            ][lane],
            emission: [0.01, 0.02, 0.03],
            finish: finish[lane],
            seen: true,
        });
        assert_eq!(
            encode_quad(lights.color(MATERIAL, samples)),
            [0xff4c4b58, 0xff534080, 0xff3c8022, 0xff385989],
        );
    }

    #[test]
    fn интерполяция_граничных_точек_и_рельеф() {
        let triangle = Triangle {
            vertices: [
                Vertex {
                    world: [0.0; 3],
                    normal: [0.0, 0.0, 2.0],
                    tint: [1.0, 0.0, 0.0],
                    uv: [0.0, 0.0],
                },
                Vertex {
                    world: [2.0, 0.0, 0.0],
                    normal: [0.0, 0.0, 2.0],
                    tint: [0.0, 1.0, 0.0],
                    uv: [1.0, 0.0],
                },
                Vertex {
                    world: [0.0, 2.0, 0.0],
                    normal: [0.0, 0.0, 2.0],
                    tint: [0.0, 0.0, 1.0],
                    uv: [0.0, 1.0],
                },
            ],
            weight: [1.0, 1.0, 0.0],
            weight_x: [0.0, 1.0, 0.0],
            weight_y: [0.0, 0.0, 1.0],
            turned: true,
        };
        let fragments = triangle.interpolate(0.0, 0.0, true);
        assert_eq!(fragments[0].world, [1.0, 0.0, 0.0]);
        assert_eq!(fragments[0].tint, [0.5, 0.5, 0.0]);
        assert_eq!(fragments[0].finish_uv, [0.5, 1.0]);
        assert_eq!(fragments[1].picture.at, [2.0 / 3.0, 0.0]);
        let map = fragments[0].picture.transformed([2.0, -2.0, 0.5, 1.0]);
        assert_eq!(map.at, [1.5, 1.0]);
        assert_eq!(map.across, [0.5, 0.0]);
        assert_eq!(map.down, [-0.5, -1.0]);
        assert_eq!(
            triangle.facing(&fragments, Some(([[0.5, 0.5, 1.0]; 4], 2.0))),
            [[0.0, 0.0, -1.0]; 4]
        );
        assert_eq!(
            triangle.facing(&fragments, Some(([[1.0, 0.5, 0.5]; 4], 2.0))),
            [[-1.0, 0.0, 0.0]; 4]
        );

        let outside = triangle.interpolate(-2.0, 0.0, true);
        assert_eq!(outside[0].tint, [1.0 / 3.0; 3]);
        assert_eq!(outside[0].picture.across, [0.0; 2]);
        assert_eq!(outside[0].picture.down, [0.0; 2]);
    }

    #[test]
    fn свечение_и_цветовые_границы() {
        let glow = MATERIAL.glowing([
            [0.25, 0.125, 0.0, 0.5],
            [0.1; 4],
            [1.0, 1.0, 1.0, 0.0],
            [0.0; 4],
        ]);
        assert!((glow[0][0] - 0.214_041_14).abs() < 1e-7);
        assert!((glow[0][1] - 0.050_876_09).abs() < 1e-7);
        assert_eq!(glow[1], [0.2; 3]);
        assert_eq!(glow[2], [0.0; 3]);
        assert_eq!(
            decode_color([0, 255, 0, 128]),
            [0.0, 1.0, 0.0, 128.0 / 255.0]
        );
        assert_eq!(
            encode_color([f32::NAN, f32::NEG_INFINITY, f32::INFINITY]),
            [0, 0, 255, 255]
        );
        assert_eq!(
            resolve_samples([0xffff_ffff, 0, 0xffff_ffff, 0]),
            [188, 188, 188, 128]
        );
        assert_eq!(resolve_samples([0x1234_5678; 4]), [0x78, 0x56, 0x34, 0x12]);
    }

    #[test]
    fn владельцы_четырёх_сэмплов_и_край_строки() {
        assert_eq!(
            owner_visibility(7, &[[0, 7, 9, 2], [3; 4]]),
            [true, true, false, false]
        );
        let mut called = Vec::new();
        let samples = colors_for_owners([7, 7, 3, 7], |owner| {
            called.push(owner);
            owner
        });
        assert_eq!(called, [7, 3, 7]);
        assert_eq!(samples, [7, 7, 3, 7]);
    }
}
