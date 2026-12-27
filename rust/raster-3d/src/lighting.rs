use crate::math::*;
use crate::{ShadowMap, ShadowProjection, Surface};

const CONTACT_LIMIT: usize = 4;

#[derive(Debug, Clone, Copy)]
pub struct PointLight {
    pub position: [f32; 3],
    pub range: f32,
    pub color: [f32; 3],
}

#[derive(Debug, Clone)]
pub struct Light {
    pub sun: [f32; 3],
    pub ambient: [f32; 3],
    pub towards_sun: [f32; 3],
    pub points: Vec<PointLight>,
    pub contacts: Vec<Contact>,
    pub projection: Option<ShadowProjection>,
    pub strength: f32,
    pub shadow_ambient: f32,
    pub fog: Option<[f32; 2]>,
    pub fog_color: [f32; 3],
    pub mist: f32,
    pub clouds: Option<Clouds>,
}

impl Default for Light {
    fn default() -> Self {
        Self {
            sun: [0.75; 3],
            ambient: [0.45; 3],
            towards_sun: unit([0.4, 1., 0.3]),
            points: Vec::new(),
            contacts: Vec::new(),
            projection: None,
            strength: 0.65,
            shadow_ambient: 1.,
            fog: None,
            fog_color: [0.; 3],
            mist: 0.,
            clouds: None,
        }
    }
}

impl Light {
    pub fn linear_default() -> Self {
        Self { sun: [0.8; 3], ambient: [0.2; 3], ..Self::default() }
    }

    pub fn consider_contact(&mut self, lo: [f32; 3], hi: [f32; 3], target: [f32; 3]) -> bool {
        let bounds = sub(hi, lo);
        let width = bounds[0].min(bounds[2]);
        let height = bounds[1];
        if !bounds.into_iter().all(f32::is_finite) || width <= 0.01 || height <= 0.01 {
            return false;
        }
        let [x, _, z] = scale(add(lo, hi), 0.5);
        let distance = |center: [f32; 3]| {
            let delta = [center[0] - target[0], 0., center[2] - target[2]];
            dot(delta, delta).sqrt()
        };
        let reach = distance([x, 0., z]);
        if !reach.is_finite() {
            return false;
        }
        let index = self
            .contacts
            .iter()
            .take(CONTACT_LIMIT)
            .position(|contact| reach < distance(contact.center))
            .unwrap_or(self.contacts.len());
        if index >= CONTACT_LIMIT {
            return false;
        }
        let radius = (width * 0.35).min(height * 0.45);
        let bottom = lo[1] + radius;
        let top = bottom.max(hi[1] - radius);
        self.contacts.truncate(CONTACT_LIMIT - 1);
        self.contacts.insert(index, Contact::new([x, bottom, z], [x, top, z], radius));
        true
    }

    pub(crate) fn prepare(&mut self, source: &Self) {
        self.sun = source.sun;
        self.ambient = source.ambient;
        self.towards_sun = source.towards_sun;
        self.points.clear();
        self.points.extend_from_slice(&source.points[..source.points.len().min(4)]);
        self.contacts.clear();
        if source.ambient != [0.; 3] || !self.points.is_empty() {
            self.contacts.extend_from_slice(&source.contacts[..source.contacts.len().min(CONTACT_LIMIT)]);
        }
        self.projection = source.projection;
        self.strength = source.strength;
        self.shadow_ambient = source.shadow_ambient;
        self.fog = source.fog;
        self.fog_color = source.fog_color;
        self.mist = source.mist;
        self.clouds = source.clouds;
    }

    pub(crate) fn bytes(&self) -> usize {
        self.points.capacity() * size_of::<PointLight>() + self.contacts.capacity() * size_of::<Contact>()
    }

    #[inline]
    pub fn fogs(&self) -> bool {
        self.fog.is_some() || self.mist > 0.
    }

    #[inline]
    pub fn distance_fogged(&self, eye: [f32; 3], color: [f32; 3], world: [f32; 3]) -> [f32; 3] {
        let Some([start, end]) = self.fog else {
            return color;
        };
        let offset = sub(eye, world);
        let amount = (dot(offset, offset).sqrt() - start) / (end - start).max(1e-3);
        mix(color, self.fog_color, share(amount))
    }

    #[inline]
    pub fn fogged(&self, eye: [f32; 3], color: [f32; 3], world: [f32; 3]) -> [f32; 3] {
        self.fogged_lanes(eye, wide(color), wide(world)).map(|[c]| c)
    }

    #[inline]
    pub(crate) fn fogged_lanes<const N: usize>(&self, eye: [f32; 3], mut color: Lanes<N>, world: Lanes<N>) -> Lanes<N> {
        let mut fade = |amount: [f32; N]| {
            color = std::array::from_fn(|k| mix_lanes(color[k], [self.fog_color[k]; N], amount));
        };
        if let Some([start, end]) = self.fog {
            let offset: Lanes<N> = std::array::from_fn(|k| sub([eye[k]; N], world[k]));
            fade(dot_lanes(offset, offset).map(|d| share((d.sqrt() - start) / (end - start).max(1e-3))));
        }
        if self.mist > 0. {
            fade(world[1].map(|y| self.mist * 0.4 * (-y.max(0.) * 1.2).exp()));
        }
        color
    }

    pub fn is_uniform(&self, surface: &Surface, shadow: Option<&ShadowMap>) -> bool {
        surface.kind == 0
            || (surface.kind == 1
                && (self.clouds.is_none() || self.sun == [0.; 3])
                && self.points.is_empty()
                && self.contacts.is_empty()
                && (shadow.is_none() || !surface.receives))
    }

    pub fn glyph_level(&self, world: [f32; 3], normal: [f32; 3], shadow: Option<&ShadowMap>) -> f32 {
        let normal = unit(normal);
        let facing = dot(normal, self.towards_sun).max(0.);
        let mut visibility = 1.;
        if facing > 0. {
            if let Some(map) = shadow {
                visibility = map.visibility(world, normal);
            }
            if let Some(clouds) = self.clouds
                && self.sun != [0.; 3]
            {
                visibility *= clouds.sunlight(world);
            }
        }
        let weights = [0.3, 0.5, 0.2];
        8. * facing * visibility * dot(self.sun, weights).min(2.) + 2. * dot(self.ambient, weights)
    }

    #[inline]
    #[allow(clippy::too_many_arguments)]
    pub fn color(
        &self,
        eye: [f32; 3],
        surface: &Surface,
        base: [f32; 3],
        occlusion: f32,
        world: [f32; 3],
        normal: [f32; 3],
        shadow: Option<&ShadowMap>,
    ) -> [f32; 3] {
        let (base, world, normal) = (wide(base), wide(world), wide(normal));
        self.mapped_color(eye, surface, base, [occlusion], world, normal, shadow, None, [true]).map(|[c]| c)
    }

    #[inline]
    #[allow(clippy::too_many_arguments)]
    pub(crate) fn mapped_color<const N: usize>(
        &self,
        eye: [f32; 3],
        surface: &Surface,
        base: Lanes<N>,
        occlusion: [f32; N],
        world: Lanes<N>,
        normal: Lanes<N>,
        shadow: Option<&ShadowMap>,
        finish: Option<[[f32; N]; 2]>,
        seen: [bool; N],
    ) -> Lanes<N> {
        if surface.kind == 0 {
            return base;
        }
        let n = unit_lanes(normal);
        let facing = dot_lanes(n, wide(self.towards_sun)).map(|v| v.max(0.));
        let visibility: Option<[f32; N]> = shadow.filter(|_| surface.receives).map(|map| {
            std::array::from_fn(|i| {
                if seen[i] && facing[i] > 0. { map.visibility(lane(&world, i), lane(&n, i)) } else { 1. }
            })
        });
        let mut sky: [f32; N] = std::array::from_fn(|i| (0.8 + 0.2 * n[1][i]) * occlusion[i]);
        let mut sun_keep = [1.; N];
        if let Some(visibility) = visibility {
            sky = std::array::from_fn(|i| {
                let t = (facing[i] * 5.).min(1.);
                let lit = (1. - self.shadow_ambient) * visibility[i] * t * t * (3. - 2. * t);
                sky[i] * (self.shadow_ambient + lit)
            });
            sun_keep = visibility.map(|v| 1. - self.strength * (1. - v));
        }
        if let Some(clouds) = self.clouds
            && self.sun != [0.; 3]
        {
            for i in 0..N {
                if seen[i] && facing[i] > 0. {
                    sun_keep[i] *= clouds.sunlight(lane(&world, i));
                }
            }
        }
        let contacts = &self.contacts[..self.contacts.len().min(CONTACT_LIMIT)];
        let contact: [f32; N] = std::array::from_fn(|i| {
            let mut contact = 1.;
            if seen[i] {
                for capsule in contacts {
                    contact *= capsule.ambient(lane(&world, i), lane(&n, i));
                }
            }
            contact
        });
        sky = mul(sky, contact);
        let sun: [f32; N] = std::array::from_fn(|i| facing[i] * (0.75 + 0.25 * occlusion[i]) * sun_keep[i]);
        let mut light: Lanes<N> = std::array::from_fn(|k| add(scale(sky, self.ambient[k]), scale(sun, self.sun[k])));
        for point in self.points.iter().take(4) {
            let offset: Lanes<N> = std::array::from_fn(|k| sub([point.position[k]; N], world[k]));
            let distance = dot_lanes(offset, offset).map(f32::sqrt);
            let toward = dot_lanes(n, offset);
            let mut diffuse: [f32; N] = std::array::from_fn(|i| {
                let fade = share(1. - distance[i] / point.range);
                (toward[i] / distance[i].max(1e-4)).max(0.) * fade * fade
            });
            if !contacts.is_empty() && surface.receives {
                for i in 0..N {
                    if seen[i] && diffuse[i] > 0. {
                        let reach = distance[i].max(1e-4);
                        let direction = lane(&offset, i).map(|v| v / reach);
                        let mut visible = 1.;
                        for capsule in contacts {
                            visible *= capsule.visibility(lane(&world, i), direction, distance[i]);
                        }
                        diffuse[i] *= visible * contact[i];
                    }
                }
            }
            light = std::array::from_fn(|k| add(light[k], scale(diffuse, point.color[k])));
        }
        let diffuse: Lanes<N> = std::array::from_fn(|k| mul(base[k], light[k]));
        if surface.kind != 2 {
            return diffuse;
        }
        let (metalness, gloss) = match finish {
            Some([rough, metal]) => {
                (scale(metal, surface.metalness), rough.map(|rough| 1. - rough * (1. - surface.gloss)))
            }
            None => ([surface.metalness; N], [surface.gloss; N]),
        };
        let towards_eye = unit_lanes(std::array::from_fn(|k| sub([eye[k]; N], world[k])));
        let halfway = unit_lanes(std::array::from_fn(|k| add(towards_eye[k], [self.towards_sun[k]; N])));
        let mirrored = dot_lanes(n, halfway);
        let highlight: [f32; N] = std::array::from_fn(|i| {
            if !seen[i] || facing[i] <= 0. {
                return 0.;
            }
            let (shininess, edge) = if finish.is_some() {
                let shininess = (10. * gloss[i] + 1.).exp2();
                (shininess, (-20. / shininess).exp2())
            } else {
                (surface.shininess, surface.highlight_edge)
            };
            if mirrored[i] > edge {
                mirrored[i].powf(shininess) * (shininess + 8.) / 25. * facing[i] * visibility.map_or(1., |v| v[i])
            } else {
                0.
            }
        });
        let graze = dot_lanes(n, towards_eye).map(|v| 1. - v.max(0.));
        std::array::from_fn(|k| {
            std::array::from_fn(|i| {
                let mirror = 0.04 + (base[k][i] - 0.04) * metalness[i];
                let squared = graze[i] * graze[i];
                let reflected = mirror + (1. - mirror) * (squared * squared * graze[i] * gloss[i] * 0.5);
                let radiance = self.sun[k] * highlight[i] + self.ambient[k] * (0.5 * occlusion[i]);
                diffuse[k][i] * (1. - metalness[i]) + reflected * radiance
            })
        })
    }
}

#[inline]
fn share(v: f32) -> f32 {
    if v >= 0. { v.min(1.) } else { 0. }
}

#[derive(Clone, Copy, Debug)]
pub struct Relief {
    along_u: [f32; 3],
    along_v: [f32; 3],
}

impl Relief {
    pub fn new(world: [[f32; 3]; 3], normal: [[f32; 3]; 3], uv: [[f32; 2]; 3], upside_down: bool) -> Self {
        let p1 = sub(world[1], world[0]);
        let p2 = sub(world[2], world[0]);
        let t1 = sub(uv[1], uv[0]);
        let t2 = sub(uv[2], uv[0]);
        let mut along_u = sub(scale(p1, t2[0]), scale(p2, t1[0]));
        let mut along_v = sub(scale(p2, t1[1]), scale(p1, t2[1]));
        if upside_down {
            along_v = scale(along_v, -1.);
        }
        if dot(cross(p1, p2), add(add(normal[0], normal[1]), normal[2])) < 0. {
            along_u = scale(along_u, -1.);
            along_v = scale(along_v, -1.);
        }
        Self { along_u, along_v }
    }

    pub fn normal(&self, plain: [f32; 3], texel: [f32; 3], strength: f32) -> [f32; 3] {
        let up = unit(plain);
        let right = cross(up, self.along_u);
        let above = cross(up, self.along_v);
        let longest = dot(right, right).max(dot(above, above)).sqrt();
        let share = if longest > 0. { strength / longest } else { 0. };
        let outward = if longest > 0. { texel[2] * 2. - 1. } else { 1. };
        let across = scale(right, (texel[0] * 2. - 1.) * share);
        let along = scale(above, (texel[1] * 2. - 1.) * share);
        add(add(across, along), scale(up, outward))
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Contact {
    a: [f32; 3],
    center: [f32; 3],
    axis: f32,
    axis_squared: f32,
    radius: f32,
    radius_squared: f32,
    ambient_reach: f32,
    point_reach: f32,
}

impl Contact {
    pub fn new(a: [f32; 3], b: [f32; 3], radius: f32) -> Self {
        let axis = b[1] - a[1];
        let reach = axis * 0.5 + radius * 5.;
        let span = axis * 0.5 + radius * 12.;
        Self {
            a,
            center: scale(add(a, b), 0.5),
            axis,
            axis_squared: axis * axis,
            radius,
            radius_squared: radius * radius,
            ambient_reach: reach * reach,
            point_reach: span * span,
        }
    }

    fn ambient(&self, world: [f32; 3], normal: [f32; 3]) -> f32 {
        let offset = sub(world, self.center);
        if dot(offset, offset) > self.ambient_reach {
            return 1.;
        }
        let fraction = (world[1] - self.a[1]) * self.axis / self.axis_squared.max(1e-6);
        let mut delta = sub(self.a, world);
        if fraction > 0. {
            delta[1] = self.a[1] + self.axis * fraction.min(1.) - world[1];
        }
        let length = dot(delta, delta).sqrt();
        if length < 1e-4 || length > self.radius * 6. {
            return 1.;
        }
        let facing = dot(normal, delta.map(|v| v / length)).max(0.);
        1. - (facing * (self.radius_squared / (length * length)).min(1.)).min(1.) * 0.8
    }

    fn visibility(&self, world: [f32; 3], direction: [f32; 3], distance: f32) -> f32 {
        let offset = sub(world, self.center);
        if dot(offset, offset) > self.point_reach {
            return 1.;
        }
        let mut delta = sub(world, self.a);
        let along = self.axis * direction[1];
        let denominator = self.axis_squared - along * along;
        let mut projected = dot(delta, direction);
        let numerator = self.axis * delta[1] - projected * along;
        if numerator > 0. && denominator > 1e-6 {
            delta[1] = world[1] - (self.a[1] + self.axis * (numerator / denominator).min(1.));
            projected = dot(delta, direction);
        }
        if projected >= 0. {
            return 1.;
        }
        let discriminant = projected * projected - (dot(delta, delta) - self.radius_squared);
        let hit = if discriminant > 0. { -projected - discriminant.sqrt() } else { -projected };
        if hit <= 0. || hit > distance {
            return 1.;
        }
        let gap = (self.radius_squared - discriminant).max(0.).sqrt() - self.radius;
        let width = 7.5 * gap;
        if width >= hit {
            return 1.;
        }
        if width <= 0. {
            return 0.;
        }
        let t = width / hit;
        t * t * (3. - 2. * t)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Clouds {
    drift: [f32; 2],
    scale: f32,
    darkness: f32,
    low: f32,
    width: f32,
}

impl Clouds {
    pub fn new([coverage, scale, softness, darkness]: [f32; 4], drift: [f32; 2]) -> Self {
        let edge = 0.02 + 0.28 * softness;
        Self { drift, scale: scale.max(0.5), darkness, low: 1. - coverage - edge, width: 2. * edge }
    }

    pub fn sunlight(&self, world: [f32; 3]) -> f32 {
        let x = (world[0] + self.drift[0]) / self.scale;
        let y = (world[2] + self.drift[1]) / self.scale;
        let n = noise(x, y) * 0.65 + noise(x * 2.13 + 17.3, y * 2.13 + 17.3) * 0.35;
        let t = share((n - self.low) / self.width);
        1. - self.darkness * t * t * (3. - 2. * t)
    }
}

fn noise(x: f32, y: f32) -> f32 {
    let left = x.floor();
    let top = y.floor();
    let range = -2_147_483_648.0..2_147_483_648.0;
    if !range.contains(&left) || !range.contains(&top) {
        return 0.;
    }
    let smooth = |t: f32| t * t * (3. - 2. * t);
    let i = smooth(x - left);
    let j = smooth(y - top);
    const RIGHT: u32 = 0x8da6b343;
    const DOWN: u32 = 0xd8163841;
    let seed = (left as i32 as u32).wrapping_mul(RIGHT).wrapping_add((top as i32 as u32).wrapping_mul(DOWN));
    let sample = |mut h: u32| {
        h ^= h >> 15;
        h = h.wrapping_mul(0x2c1b3c6d);
        h ^= h >> 12;
        h = h.wrapping_mul(0x297a2d39);
        h ^= h >> 15;
        (h & 0xffff) as f32 / 65535.
    };
    let a = sample(seed);
    let b = sample(seed.wrapping_add(RIGHT));
    let c = sample(seed.wrapping_add(DOWN));
    let d = sample(seed.wrapping_add(RIGHT.wrapping_add(DOWN)));
    let upper = a + (b - a) * i;
    let lower = c + (d - c) * i;
    upper + (lower - upper) * j
}
