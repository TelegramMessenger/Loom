use crate::math::{add, dot, mix, mul, scale, sub, unit, xyz};
use crate::{Filter, Light, Relief, Surface, Texture, Wrap, WrapMode};
use std::array::from_fn;
use std::sync::LazyLock;

const CODES: usize = 16_384;
static DECODED: LazyLock<[f32; 256]> = LazyLock::new(|| from_fn(|i| linear(i as f32 / 255.)));
static ENCODED: LazyLock<[u8; CODES + 1]> = LazyLock::new(|| {
    from_fn(|i| {
        let step = i as f32 / CODES as f32;
        (encoded(step * step) * 255.).round() as u8
    })
});

pub(crate) fn linear(c: f32) -> f32 {
    if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}

pub(crate) fn encoded(c: f32) -> f32 {
    if c <= 0.0031308 { c * 12.92 } else { 1.055 * c.powf(1. / 2.4) - 0.055 }
}

#[inline]
pub(crate) fn decode([r, g, b, a]: [u8; 4]) -> [f32; 4] {
    let table = &*DECODED;
    [table[r as usize], table[g as usize], table[b as usize], a as f32 / 255.]
}

pub(crate) fn bytes(rgb: [f32; 3]) -> u32 {
    let table = &*ENCODED;
    let [r, g, b] = rgb.map(|v| table[(v.clamp(0., 1.).sqrt() * CODES as f32 + 0.5) as usize]);
    u32::from_le_bytes([r, g, b, 255])
}

const FIRST: usize = 0x3900;
static THRESHOLDS: LazyLock<[(u8, f32); 0x3f80 - FIRST]> = LazyLock::new(|| {
    from_fn(|i| {
        let byte = |bits: u32| (encoded(f32::from_bits(bits)).min(1.) * 255. + 0.5) as u8;
        let mut lo = ((FIRST + i) as u32) << 16;
        let mut hi = lo + 0xffff;
        let base = byte(lo);
        if byte(hi) == base {
            return (base, f32::INFINITY);
        }
        while hi - lo > 1 {
            let mid = lo + (hi - lo) / 2;
            if byte(mid) > base {
                hi = mid;
            } else {
                lo = mid;
            }
        }
        (base, f32::from_bits(hi))
    })
});

pub(crate) fn encode(rgb: [f32; 3], alpha: u8) -> [u8; 4] {
    let table = &*THRESHOLDS;
    let [r, g, b] = rgb.map(|v| {
        let index = (v.to_bits() >> 16) as usize;
        if index < FIRST {
            return 0;
        }
        let Some(&(base, next)) = table.get(index - FIRST) else {
            return 255;
        };
        base.saturating_add(u8::from(v >= next))
    });
    [r, g, b, alpha]
}

pub(crate) fn resolve(samples: [u32; 4]) -> u32 {
    if samples == [samples[0]; 4] {
        return samples[0];
    }
    let mut rgb = [0.; 3];
    let mut alpha = 2u16;
    for sample in samples {
        let pixel = sample.to_le_bytes();
        rgb = add(rgb, xyz(decode(pixel)));
        alpha += pixel[3] as u16;
    }
    u32::from_le_bytes(encode(scale(rgb, 0.25), (alpha / 4) as u8))
}

#[derive(Clone, Debug)]
pub struct GlossMap {
    pub texture: Texture,
    pub transform: [f32; 4],
    pub wrap: WrapMode,
    pub filter: Filter,
}

impl GlossMap {
    fn sample(&self, input: &GlossInput, decodes: bool) -> [f32; 4] {
        let [u, v, x, y] = self.transform;
        let place = add(mul(input.uv, [u, v]), [x, y]);
        let across = mul(input.across, [u, v]);
        let down = mul(input.down, [u, v]);
        self.texture.filtered(place, across, down, self.wrap, self.filter, decodes)
    }
}

#[derive(Debug, Clone)]
pub struct Gloss {
    pub texture: Option<GlossMap>,
    pub glow: Option<GlossMap>,
    pub emission: f32,
    pub metalness: f32,
    pub roughness: f32,
    pub clearcoat: f32,
    pub coat_roughness: f32,
    pub fill: f32,
    pub lit: bool,
}

impl Default for Gloss {
    fn default() -> Self {
        Self {
            texture: None,
            glow: None,
            emission: 0.,
            metalness: 0.,
            roughness: 0.5,
            clearcoat: 0.,
            coat_roughness: 0.,
            fill: 0.,
            lit: true,
        }
    }
}

impl Gloss {
    pub(crate) fn plain(surface: &Surface) -> Self {
        let metal = surface.kind == 2;
        Self {
            lit: surface.kind != 0,
            metalness: if metal { surface.metalness } else { 0. },
            roughness: if metal { ((1. - surface.gloss) * 255.).round() / 255. } else { 1. },
            ..Self::default()
        }
    }
}

pub(crate) struct GlossInput {
    pub albedo: [f32; 3],
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub turned: bool,
    pub uv: [f32; 2],
    pub across: [f32; 2],
    pub down: [f32; 2],
    pub relief: Option<Relief>,
}

pub(crate) fn shade(light: &Light, eye: [f32; 3], surface: &Surface, input: GlossInput) -> u32 {
    let Some(gloss) = &surface.linear else {
        return bytes(input.albedo);
    };
    let mut albedo = input.albedo;
    let own_uv = [input.uv[0], 1. - input.uv[1]];
    if let Some(map) = &gloss.texture {
        albedo = mul(albedo, xyz(map.sample(&input, true)));
    } else if let Some(own) = &surface.texture {
        albedo = mul(albedo, xyz(own.filtered(own_uv, [0.; 2], [0.; 2], WrapMode::Repeat, Filter::Linear, true)));
    }
    let mut emission = [0.; 3];
    if let Some(map) = &gloss.glow {
        let sample = map.sample(&input, false);
        let a = sample[3];
        if a > 0. {
            let straight = xyz(sample).map(|v| v / a.max(1e-4));
            emission = scale(straight.map(linear), a * gloss.emission);
        }
    }
    if !gloss.lit {
        return bytes(add(albedo, emission));
    }
    let mut normal = input.normal;
    if let (Some(relief), Some(texture)) = (input.relief, &surface.normal_map) {
        normal = relief.normal(normal, xyz(texture.sample(own_uv, Wrap::default())), surface.normal_scale);
    }
    normal = unit(normal);
    if input.turned {
        normal = scale(normal, -1.);
    }
    let [open, rough, metal] =
        surface.finish_map.as_ref().map_or([1.; 3], |texture| xyz(texture.sample(own_uv, Wrap::default())));
    let metalness = metal * gloss.metalness;
    let coat_spread = spread(gloss.coat_roughness);
    let spread = spread(rough * gloss.roughness);
    let towards_eye = unit(sub(eye, input.world));
    let mirror = mix([0.04; 3], albedo, metalness);
    let facing = dot(normal, towards_eye);
    let eyed = facing.max(1e-4);
    let mut diffuse = [0.; 3];
    let mut specular = [0.; 3];
    let mut illuminate = |towards: [f32; 3], power: [f32; 3]| {
        let lit = dot(normal, towards);
        if lit <= 0. {
            return;
        }
        let half = unit(add(towards, towards_eye));
        let tilt = dot(normal, half).clamp(0., 1.);
        let turn = dot(towards, half).clamp(0., 1.);
        let squared = spread * spread;
        let rest = 1. - squared;
        let fresnel = graze(turn);
        let away = (eyed * eyed * rest + squared).sqrt();
        let back = (lit * lit * rest + squared).sqrt();
        let shade = 0.5 / (lit * away + eyed * back);
        let mut reflected = scale(mix(mirror, [1.; 3], fresnel), peak(tilt, spread) * shade);
        if gloss.clearcoat > 0. {
            let layer = (0.04 + 0.96 * fresnel) * gloss.clearcoat;
            let left = 1. - layer;
            let shine = layer * peak(tilt, coat_spread) * 0.25 / (turn * turn).max(1e-4);
            reflected = add(scale(reflected, left * left), [shine; 3]);
        }
        let given = scale(power, lit);
        diffuse = add(diffuse, given);
        specular = add(specular, mul(given, reflected));
    };
    if light.sun != [0.; 3] {
        illuminate(light.towards_sun, light.sun);
    }
    for point in light.points.iter().take(4) {
        let offset = sub(point.position, input.world);
        let squared = dot(offset, offset).max(1e-4);
        let share = squared / (point.range * point.range);
        if share < 1. {
            let window = 1. - share * share;
            let power = window * window / squared;
            let distance = squared.sqrt();
            illuminate(offset.map(|v| v / distance), scale(point.color, power));
        }
    }
    let matte = scale(albedo, 1. - metalness);
    let direct = add(mul(matte, diffuse), specular);
    let mut color = add(add(direct, scale(mul(albedo, light.ambient), open)), emission);
    if gloss.fill > 0. {
        let rim = 1. - 1.1 * spread;
        let even = 1. - 0.2772 * spread;
        let bounced = mul(matte, add([even; 3], scale(matte, 0.3631 * spread)));
        let level = 1. - graze(facing.clamp(0., 1.)) * rim;
        color = add(color, scale(bounced, level * gloss.fill * open));
    }
    bytes(color)
}

fn spread(roughness: f32) -> f32 {
    let rough = roughness.max(0.089);
    rough * rough
}

fn graze(facing: f32) -> f32 {
    let part = 1. - facing;
    let squared = part * part;
    squared * squared * part
}

fn peak(facing: f32, spread: f32) -> f32 {
    let squared = spread * spread;
    let part = facing * facing * (squared - 1.) + 1.;
    squared / (part * part)
}
