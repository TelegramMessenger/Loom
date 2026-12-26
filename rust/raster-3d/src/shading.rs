pub type Vector3 = [f32; 3];
pub type Vector4 = [f32; 4];
pub type Quad = [Vector3; 4];
pub type LaneMask = [bool; 4];

const MIN_HIGHLIGHT: f32 = -20.0;
const SKY_SHARE: f32 = 0.8;
const SLOPE_SHARE: f32 = 0.2;
const OCCLUDED_SUN_SHARE: f32 = 0.75;
const PLASTIC_REFLECTANCE: f32 = 0.04;
const RIM_SHARE: f32 = 0.5;
const AMBIENT_REFLECTION: f32 = 0.5;
const MIN_POINT_DISTANCE: f32 = 1e-4;

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum Side {
    #[default]
    Both,
    Front,
    Back,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Surface {
    pub kind: u8,
    pub ascii_style: u8,
    pub ascii_set: u8,
    pub metalness: f32,
    pub gloss: f32,
    pub shininess: f32,
    pub highlight_edge: f32,
    pub texture: isize,
    pub normal_map: isize,
    pub normal_scale: f32,
    pub finish_map: isize,
    pub glyph: isize,
    pub motion: f32,
    pub cutout: bool,
    pub culls: bool,
    pub flips_back: bool,
    pub casts: bool,
    pub receives: bool,
    pub shader: isize,
    pub side: Side,
    pub finish: isize,
}

impl Surface {
    pub const UNLIT: u8 = 0;
    pub const GLYPHS: u8 = 3;
    pub const SHADED_AT_VERTICES: isize = -2;

    pub fn new(material: u8, roughness: u8, metalness: u8, ascii: bool) -> Self {
        const SHADER_KIND: u8 = 4;
        let gloss = 1.0 - f32::from(roughness) / 255.0;
        let (shininess, highlight_edge) = highlights(gloss);
        Self {
            kind: if material == SHADER_KIND && !ascii {
                1
            } else {
                material & 3
            },
            ascii_style: 0,
            ascii_set: 0,
            metalness: f32::from(metalness) / 255.0,
            gloss,
            shininess,
            highlight_edge,
            texture: -1,
            normal_map: -1,
            normal_scale: 1.0,
            finish_map: -1,
            glyph: -1,
            motion: 0.0,
            cutout: false,
            culls: true,
            flips_back: false,
            casts: true,
            receives: true,
            shader: -1,
            side: Side::Both,
            finish: -1,
        }
    }
}

fn highlights(gloss: f32) -> (f32, f32) {
    let shininess = (10.0 * gloss + 1.0).exp2();
    (shininess, (MIN_HIGHLIGHT / shininess).exp2())
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Polish {
    pub metalness: f32,
    pub gloss: f32,
    pub shininess: f32,
    pub highlight_edge: f32,
}

impl Polish {
    pub fn uniform(surface: &Surface) -> Self {
        Self {
            metalness: surface.metalness,
            gloss: surface.gloss,
            shininess: surface.shininess,
            highlight_edge: surface.highlight_edge,
        }
    }

    pub fn mapped(surface: &Surface, roughness: Vector4, metalness: Vector4) -> [Self; 4] {
        std::array::from_fn(|lane| {
            let gloss = 1.0 - roughness[lane] * (1.0 - surface.gloss);
            let (shininess, highlight_edge) = highlights(gloss);
            Self {
                metalness: metalness[lane] * surface.metalness,
                gloss,
                shininess,
                highlight_edge,
            }
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ReliefVertex {
    pub world: Vector3,
    pub normal: Vector3,
    pub uv: [f32; 2],
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Relief {
    along_u: Vector3,
    along_v: Vector3,
}

impl Relief {
    pub fn new([a, b, c]: [ReliefVertex; 3], upside_down: bool) -> Self {
        let p1 = sub(b.world, a.world);
        let p2 = sub(c.world, a.world);
        let [u1, v1] = sub(b.uv, a.uv);
        let [u2, v2] = sub(c.uv, a.uv);
        let mut along_u = sub(scale(p1, u2), scale(p2, u1));
        let mut along_v = sub(scale(p2, v1), scale(p1, v2));
        if upside_down {
            along_v = along_v.map(|value| -value);
        }
        if dot(cross(p1, p2), add(add(a.normal, b.normal), c.normal)) < 0.0 {
            along_u = along_u.map(|value| -value);
            along_v = along_v.map(|value| -value);
        }
        Self { along_u, along_v }
    }

    pub fn normal(&self, plain: Vector3, texel: Vector3, normal_scale: f32) -> Vector3 {
        let up = unit(plain);
        let right = cross(up, self.along_u);
        let above = cross(up, self.along_v);
        let longest = dot(right, right).max(dot(above, above)).sqrt();
        let usable = longest > 0.0;
        let share = if usable { normal_scale / longest } else { 0.0 };
        let across = (texel[0] * 2.0 - 1.0) * share;
        let along = (texel[1] * 2.0 - 1.0) * share;
        let outwards = if usable { texel[2] * 2.0 - 1.0 } else { 1.0 };
        add(
            add(scale(right, across), scale(above, along)),
            scale(up, outwards),
        )
    }

    pub fn normals(&self, plain: Quad, texels: Quad, normal_scale: f32) -> Quad {
        std::array::from_fn(|lane| self.normal(plain[lane], texels[lane], normal_scale))
    }
}

pub trait Shadow: Sync {
    fn visibility(&self, world: Vector3, normal: Vector3) -> f32;
}

pub trait Clouds: Sync {
    fn sunlight(&self, world: Vector4) -> f32;

    fn sunlight_quad(&self, _world: Quad, _lit: LaneMask) -> Option<Vector4> {
        None
    }
}

pub trait ContactShadows: Sync {
    fn ambient(&self, world: Vector3, normal: Vector3) -> f32;
    fn visibility(&self, world: Vector3, direction: Vector3, distance: f32) -> f32;
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PointLight {
    pub position: Vector3,
    pub range: f32,
    pub color: Vector3,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pixels {
    pub base: Quad,
    pub occlusion: Vector4,
    pub world: Quad,
    pub normal: Quad,
    pub seen: LaneMask,
}

pub struct Light<'a> {
    pub eye: Vector3,
    pub towards_sun: Vector3,
    pub sun: Vector4,
    pub ambient: Vector3,
    pub points: &'a [PointLight],
    pub shadow: Option<&'a dyn Shadow>,
    pub shadow_ambient: f32,
    pub shadow_strength: f32,
    pub contacts: Option<&'a dyn ContactShadows>,
    pub clouds: Option<&'a dyn Clouds>,
    pub mist: f32,
    pub fog_start: f32,
    pub fog_depth: f32,
    pub fog_color: Vector3,
}

impl Default for Light<'_> {
    fn default() -> Self {
        Self {
            eye: [0.0; 3],
            towards_sun: [0.0, 1.0, 0.0],
            sun: [0.0; 4],
            ambient: [0.0; 3],
            points: &[],
            shadow: None,
            shadow_ambient: 1.0,
            shadow_strength: 0.65,
            contacts: None,
            clouds: None,
            mist: 0.0,
            fog_start: 0.0,
            fog_depth: 0.0,
            fog_color: [0.0; 3],
        }
    }
}

impl Light<'_> {
    pub fn sun_clouds(&self) -> Option<&dyn Clouds> {
        if self.sun == [0.0; 4] {
            None
        } else {
            self.clouds
        }
    }

    pub fn fogs(&self) -> bool {
        self.fog_depth > 0.0 || self.mist > 0.0
    }

    pub fn glyph_level(&self, world: Vector4, normal: Vector4) -> f32 {
        let normal = unit(rgb(normal));
        let facing = dot(normal, self.towards_sun).max(0.0);
        let mut visibility = 1.0;
        if facing > 0.0 {
            if let Some(shadow) = self.shadow {
                visibility = shadow.visibility(rgb(world), normal);
            }
            if let Some(clouds) = self.sun_clouds() {
                visibility *= clouds.sunlight(world);
            }
        }
        let weights = [0.3, 0.5, 0.2];
        let sun = dot(rgb(self.sun), weights);
        let sun = if sun > 2.0 { 2.0 } else { sun };
        8.0 * facing * visibility * sun + 2.0 * dot(self.ambient, weights)
    }

    pub fn is_uniform(&self, surface: &Surface) -> bool {
        if [
            surface.texture,
            surface.normal_map,
            surface.finish_map,
            surface.finish,
            surface.shader,
        ]
        .into_iter()
        .any(|index| index >= 0)
        {
            return false;
        }
        surface.kind == Surface::UNLIT
            || (surface.kind == 1
                && self.sun_clouds().is_none()
                && self.points.is_empty()
                && self.contacts.is_none()
                && (self.shadow.is_none() || !surface.receives))
    }

    pub fn color(
        &self,
        surface: &Surface,
        base: Vector4,
        occlusion: f32,
        world: Vector4,
        normal: Vector4,
    ) -> Vector4 {
        if surface.kind == Surface::UNLIT {
            return base;
        }
        let pixels = Pixels {
            base: [rgb(base); 4],
            occlusion: [occlusion; 4],
            world: [rgb(world); 4],
            normal: [rgb(normal); 4],
            seen: [true, false, false, false],
        };
        with_zero_w(self.color_quad(surface, pixels)[0])
    }

    pub fn color_quad(&self, surface: &Surface, pixels: Pixels) -> Quad {
        self.color_polished_quad(surface, [Polish::uniform(surface); 4], pixels)
    }

    pub fn color_polished_quad(
        &self,
        surface: &Surface,
        polish: [Polish; 4],
        pixels: Pixels,
    ) -> Quad {
        if surface.kind == Surface::UNLIT {
            return pixels.base;
        }
        let normal = pixels.normal.map(unit);
        let facing = normal.map(|normal| positive(dot(normal, self.towards_sun)));
        let lit = std::array::from_fn(|lane| pixels.seen[lane] && facing[lane] > 0.0);
        let mut visibility = [1.0; 4];
        let mut ambient_keep = [1.0; 4];
        let mut sun_keep = [1.0; 4];
        if let Some(shadow) = self.shadow.filter(|_| surface.receives) {
            for lane in 0..4 {
                if lit[lane] {
                    visibility[lane] = shadow.visibility(pixels.world[lane], normal[lane]);
                }
                let steep = facing[lane] * 5.0;
                let t = if steep < 1.0 { steep } else { 1.0 };
                ambient_keep[lane] = self.shadow_ambient
                    + (1.0 - self.shadow_ambient) * visibility[lane] * t * t * (3.0 - 2.0 * t);
                sun_keep[lane] = 1.0 - self.shadow_strength * (1.0 - visibility[lane]);
            }
        }
        if let Some(clouds) = self.sun_clouds() {
            let quad_keep = if lit[1] && lit[2] && (lit[0] || lit[3]) {
                clouds.sunlight_quad(pixels.world, lit)
            } else {
                None
            };
            for lane in 0..4 {
                if lit[lane] {
                    let keep = quad_keep.map_or_else(
                        || clouds.sunlight(with_zero_w(pixels.world[lane])),
                        |keep| keep[lane],
                    );
                    sun_keep[lane] *= keep;
                }
            }
        }
        let mut contact = [1.0; 4];
        if let Some(contacts) = self.contacts {
            for lane in 0..4 {
                if pixels.seen[lane] {
                    contact[lane] = contacts.ambient(pixels.world[lane], normal[lane]);
                }
            }
        }
        let sun = rgb(self.sun);
        let mut light: Quad = std::array::from_fn(|lane| {
            let occlusion = pixels.occlusion[lane];
            let ambient = (SKY_SHARE + SLOPE_SHARE * normal[lane][1])
                * occlusion
                * ambient_keep[lane]
                * contact[lane];
            let direct = facing[lane]
                * (OCCLUDED_SUN_SHARE + (1.0 - OCCLUDED_SUN_SHARE) * occlusion)
                * sun_keep[lane];
            add(scale(self.ambient, ambient), scale(sun, direct))
        });
        for point in self.points {
            for lane in 0..4 {
                let offset = sub(point.position, pixels.world[lane]);
                let distance = dot(offset, offset).sqrt();
                let fade = share(1.0 - distance / point.range);
                let reach = if distance <= MIN_POINT_DISTANCE {
                    MIN_POINT_DISTANCE
                } else {
                    distance
                };
                let mut diffuse = positive(dot(normal[lane], offset) / reach) * fade * fade;
                if let Some(contacts) = self
                    .contacts
                    .filter(|_| surface.receives && pixels.seen[lane] && diffuse > 0.0)
                {
                    let direction = offset.map(|part| part / reach);
                    diffuse *= contacts.visibility(pixels.world[lane], direction, distance)
                        * contact[lane];
                }
                light[lane] = add(light[lane], scale(point.color, diffuse));
            }
        }
        std::array::from_fn(|lane| {
            let base = pixels.base[lane];
            let diffuse = multiply(base, light[lane]);
            if surface.kind != 2 {
                return diffuse;
            }
            let finish = polish[lane];
            let towards_eye = unit(sub(self.eye, pixels.world[lane]));
            let mirrored = dot(normal[lane], unit(add(towards_eye, self.towards_sun)));
            let highlight = if lit[lane] && mirrored > finish.highlight_edge {
                mirrored.powf(finish.shininess) * (finish.shininess + 8.0) / 25.0 * facing[lane]
            } else {
                0.0
            };
            let plastic = [PLASTIC_REFLECTANCE; 3];
            let mirror = add(plastic, scale(sub(base, plastic), finish.metalness));
            let graze = 1.0 - positive(dot(normal[lane], towards_eye));
            let squared = graze * graze;
            let rim = squared * squared * graze * finish.gloss * RIM_SHARE;
            let reflected = add(mirror, scale(sub([1.0; 3], mirror), rim));
            let reflected_light = add(
                scale(sun, highlight * visibility[lane]),
                scale(self.ambient, AMBIENT_REFLECTION * pixels.occlusion[lane]),
            );
            add(
                scale(diffuse, 1.0 - finish.metalness),
                multiply(reflected, reflected_light),
            )
        })
    }

    pub fn distance_fogged(&self, color: Vector4, world: Vector4) -> Vector4 {
        if self.fog_depth > 0.0 {
            with_zero_w(self.distance_fogged_rgb(rgb(color), rgb(world)))
        } else {
            color
        }
    }

    pub fn fogged(&self, color: Vector4, world: Vector4) -> Vector4 {
        if self.fogs() {
            with_zero_w(self.fogged_rgb(rgb(color), rgb(world)))
        } else {
            color
        }
    }

    pub fn distance_fogged_quad(&self, color: Quad, world: Quad) -> Quad {
        std::array::from_fn(|lane| self.distance_fogged_rgb(color[lane], world[lane]))
    }

    pub fn fogged_quad(&self, color: Quad, world: Quad) -> Quad {
        std::array::from_fn(|lane| self.fogged_rgb(color[lane], world[lane]))
    }

    fn distance_fogged_rgb(&self, color: Vector3, world: Vector3) -> Vector3 {
        if self.fog_depth <= 0.0 || self.fog_depth.is_nan() {
            return color;
        }
        let offset = sub(self.eye, world);
        let amount = share((dot(offset, offset).sqrt() - self.fog_start) / self.fog_depth);
        add(color, scale(sub(self.fog_color, color), amount))
    }

    fn fogged_rgb(&self, color: Vector3, world: Vector3) -> Vector3 {
        let color = self.distance_fogged_rgb(color, world);
        if self.mist > 0.0 {
            let height = if world[1] < 0.0 { 0.0 } else { world[1] };
            let amount = self.mist * 0.4 * (-height * 1.2).exp();
            add(color, scale(sub(self.fog_color, color), amount))
        } else {
            color
        }
    }
}

pub fn share(value: f32) -> f32 {
    let low = if value >= 0.0 { value } else { 0.0 };
    if low < 1.0 { low } else { 1.0 }
}

fn positive(value: f32) -> f32 {
    if value <= 0.0 { 0.0 } else { value }
}

pub fn dot(a: Vector3, b: Vector3) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

pub fn unit(value: Vector3) -> Vector3 {
    let squared = dot(value, value);
    if squared > 0.0 {
        let length = squared.sqrt();
        value.map(|part| part / length)
    } else {
        value
    }
}

fn cross(a: Vector3, b: Vector3) -> Vector3 {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

fn add<const N: usize>(a: [f32; N], b: [f32; N]) -> [f32; N] {
    std::array::from_fn(|i| a[i] + b[i])
}

fn sub<const N: usize>(a: [f32; N], b: [f32; N]) -> [f32; N] {
    std::array::from_fn(|i| a[i] - b[i])
}

fn multiply(a: Vector3, b: Vector3) -> Vector3 {
    std::array::from_fn(|i| a[i] * b[i])
}

fn scale<const N: usize>(value: [f32; N], factor: f32) -> [f32; N] {
    value.map(|part| part * factor)
}

fn rgb([r, g, b, _]: Vector4) -> Vector3 {
    [r, g, b]
}

fn with_zero_w([x, y, z]: Vector3) -> Vector4 {
    [x, y, z, 0.0]
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum WrapMode {
    #[default]
    Repeat,
    Clamp,
    Mirror,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct Wrap {
    pub u: WrapMode,
    pub v: WrapMode,
}

#[derive(Clone, Copy, Debug)]
pub struct Texture<'a> {
    width: usize,
    height: usize,
    bytes: &'a [u8],
    pub is_opaque: bool,
    pub has_opaque: bool,
}

impl<'a> Texture<'a> {
    pub fn new(width: usize, height: usize, bytes: &'a [u8]) -> Option<Self> {
        if width == 0 || height == 0 || width.checked_mul(height)?.checked_mul(4)? != bytes.len() {
            return None;
        }
        let mut is_opaque = true;
        let mut has_opaque = false;
        for &alpha in bytes[3..].iter().step_by(4) {
            is_opaque &= alpha == u8::MAX;
            has_opaque |= alpha == u8::MAX;
        }
        Some(Self {
            width,
            height,
            bytes,
            is_opaque,
            has_opaque,
        })
    }

    pub fn size(&self) -> [usize; 2] {
        [self.width, self.height]
    }

    pub fn color(&self, uv: [f32; 2], wrap: Wrap) -> Vector4 {
        let [r, g, b, alpha] = self.sample(uv, wrap);
        if alpha > 0.0 {
            [r / alpha, g / alpha, b / alpha, alpha]
        } else {
            [0.0; 4]
        }
    }

    pub fn sample(&self, [u, v]: [f32; 2], wrap: Wrap) -> Vector4 {
        if !u.is_finite() || !v.is_finite() {
            return [1.0; 4];
        }
        let (left, right, across) = place(u, self.width, wrap.u);
        let (top, bottom, down) = place(v, self.height, wrap.v);
        let upper = add(
            scale(self.texel(left, top), 1.0 - across),
            scale(self.texel(right, top), across),
        );
        let lower = add(
            scale(self.texel(left, bottom), 1.0 - across),
            scale(self.texel(right, bottom), across),
        );
        add(scale(upper, 1.0 - down), scale(lower, down)).map(|part| part / 255.0)
    }

    pub fn sample_quad(&self, u: Vector4, v: Vector4, seen: LaneMask, wrap: Wrap) -> Quad {
        std::array::from_fn(|lane| {
            if seen[lane] {
                rgb(self.sample([u[lane], v[lane]], wrap))
            } else {
                [1.0; 3]
            }
        })
    }

    fn texel(&self, x: usize, y: usize) -> Vector4 {
        let start = (y * self.width + x) * 4;
        std::array::from_fn(|channel| f32::from(self.bytes[start + channel]))
    }
}

fn place(part: f32, size: usize, mode: WrapMode) -> (usize, usize, f32) {
    let folded = match mode {
        WrapMode::Repeat => part - part.floor(),
        WrapMode::Clamp => part.clamp(0.0, 1.0),
        WrapMode::Mirror => {
            let period = part - 2.0 * (part / 2.0).floor();
            if period > 1.0 { 2.0 - period } else { period }
        }
    };
    let at = folded * size as f32 - 0.5;
    let left = at.floor();
    let first = left as usize;
    if mode == WrapMode::Repeat {
        let start = if left < 0.0 { size - 1 } else { first % size };
        (start, (start + 1) % size, at - left)
    } else {
        (
            first.min(size - 1),
            ((left + 1.0) as usize).min(size - 1),
            at - left,
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn близко<const N: usize>(actual: [f32; N], expected: [f32; N]) {
        for (actual, expected) in actual.into_iter().zip(expected) {
            assert!((actual - expected).abs() <= 1e-5, "{actual} != {expected}");
        }
    }

    #[test]
    fn карта_блеска_умножает_параметры_материала() {
        let surface = Surface::new(2, 255, 255, false);
        let finish = Polish::mapped(&surface, [0.0, 0.2, 0.6, 1.0], [0.0, 0.4, 0.8, 1.0]);
        for (lane, roughness) in [0, 51, 153, 255].into_iter().enumerate() {
            let plain = Surface::new(2, roughness, 0, false);
            близко(
                [finish[lane].gloss, finish[lane].highlight_edge],
                [plain.gloss, plain.highlight_edge],
            );
            близко([finish[lane].shininess / plain.shininess], [1.0]);
        }
        assert_eq!(finish.map(|finish| finish.metalness), [0.0, 0.4, 0.8, 1.0]);
        assert_eq!(Surface::new(4, 255, 0, false).kind, 1);
        assert_eq!(Surface::new(4, 255, 0, true).kind, Surface::UNLIT);
    }

    #[test]
    fn рельеф_сохраняет_ориентацию_и_обрабатывает_вырождение() {
        let world = [[0.0; 3], [2.0, 0.0, 0.0], [0.0, 3.0, 0.0]];
        let uv = [[0.0, 1.0], [1.0, 1.0], [0.0, 0.0]];
        let normal = [0.0, 0.0, 1.0];
        let vertices = std::array::from_fn(|i| ReliefVertex {
            world: world[i],
            uv: uv[i],
            normal,
        });
        let relief = Relief::new(vertices, false);
        близко(
            unit(relief.normal(normal, [1.0, 0.5, 0.5], 1.0)),
            [1.0, 0.0, 0.0],
        );
        близко(
            unit(relief.normal(normal, [0.5, 1.0, 0.5], 1.0)),
            [0.0, 1.0, 0.0],
        );
        близко(
            unit(Relief::new(vertices, true).normal(normal, [0.5, 1.0, 0.5], 1.0)),
            [0.0, -1.0, 0.0],
        );
        let reflected = vertices.map(|vertex| ReliefVertex {
            uv: [1.0 - vertex.uv[0], vertex.uv[1]],
            ..vertex
        });
        близко(
            unit(Relief::new(reflected, false).normal(normal, [1.0, 0.5, 0.5], 1.0)),
            [-1.0, 0.0, 0.0],
        );
        let plain = unit([0.2, -0.1, 1.0]);
        let texel = [0.8, 0.3, 0.9];
        let expected = relief.normal(plain, texel, 1.0);
        for order in [[1, 2, 0], [2, 0, 1], [0, 2, 1], [2, 1, 0]] {
            близко(
                Relief::new(order.map(|i| vertices[i]), false).normal(plain, texel, 1.0),
                expected,
            );
        }
        близко(unit(relief.normal(normal, texel, 0.0)), normal);
        let no_uv = vertices.map(|vertex| ReliefVertex {
            uv: [0.0; 2],
            ..vertex
        });
        близко(Relief::new(no_uv, false).normal(plain, texel, 1.0), plain);
    }

    #[test]
    fn выборка_текстуры_учитывает_границы_альфу_и_маску() {
        let bytes = [255, 0, 0, 255, 0, 255, 0, 255];
        let texture = Texture::new(2, 1, &bytes).unwrap();
        let wrap = Wrap::default();
        assert_eq!(texture.size(), [2, 1]);
        assert!(texture.is_opaque && texture.has_opaque);
        assert_eq!(texture.sample([0.25, 0.5], wrap), [1.0, 0.0, 0.0, 1.0]);
        assert_eq!(texture.sample([1.75, -3.0], wrap), [0.0, 1.0, 0.0, 1.0]);
        assert_eq!(texture.sample([0.5, 0.5], wrap), [0.5, 0.5, 0.0, 1.0]);
        assert_eq!(texture.sample([0.0, 0.5], wrap), [0.5, 0.5, 0.0, 1.0]);
        assert_eq!(texture.sample([f32::NAN, 0.0], wrap), [1.0; 4]);
        let clamp = Wrap {
            u: WrapMode::Clamp,
            v: WrapMode::Repeat,
        };
        let mirror = Wrap {
            u: WrapMode::Mirror,
            v: WrapMode::Repeat,
        };
        assert_eq!(texture.sample([-0.75, 0.5], clamp), [1.0, 0.0, 0.0, 1.0]);
        assert_eq!(texture.sample([-0.75, 0.5], mirror), [0.0, 1.0, 0.0, 1.0]);
        assert_eq!(texture.sample([1.75, 0.5], mirror), [1.0, 0.0, 0.0, 1.0]);
        assert_eq!(
            texture.sample_quad(
                [0.25, 0.75, 0.25, f32::NAN],
                [0.5; 4],
                [true, true, false, true],
                wrap
            ),
            [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [1.0; 3], [1.0; 3]]
        );
        let translucent = [64, 32, 16, 128, 0, 0, 0, 0];
        let texture = Texture::new(2, 1, &translucent).unwrap();
        assert!(!texture.is_opaque && !texture.has_opaque);
        близко(
            texture.color([0.25, 0.5], wrap),
            [0.5, 0.25, 0.125, 128.0 / 255.0],
        );
        assert_eq!(texture.color([0.75, 0.5], wrap), [0.0; 4]);
        assert!(Texture::new(usize::MAX, 2, &bytes).is_none());
        assert!(Texture::new(1, 2, &bytes[..7]).is_none());
        assert!(Texture::new(0, 1, &[]).is_none());
    }

    #[test]
    fn точечный_свет_затухает_и_учитывает_направление_нормали() {
        let light = Light {
            ambient: [0.25; 3],
            sun: [1.0, 1.0, 1.0, 0.0],
            points: &[PointLight {
                position: [0.0, 1.0, 0.0],
                range: 2.0,
                color: [1.0; 3],
            }],
            ..Light::default()
        };
        let world = [[0.0; 3], [0.0, -1.0, 0.0], [0.0; 3], [0.0, 1.0, 0.0]];
        let up = [0.0, 1.0, 0.0];
        let normals = [up, up, [0.0, -1.0, 0.0], up];
        let surface = Surface::new(1, 0, 0, false);
        let pixels = Pixels {
            base: [[1.0; 3]; 4],
            occlusion: [1.0; 4],
            world,
            normal: normals,
            seen: [true; 4],
        };
        let result = light.color_quad(&surface, pixels);
        for (lane, expected) in [1.5, 1.25, 0.15, 1.25].into_iter().enumerate() {
            близко(result[lane], [expected; 3]);
            близко(
                light.color(
                    &surface,
                    [1.0; 4],
                    1.0,
                    with_zero_w(world[lane]),
                    with_zero_w(normals[lane]),
                ),
                with_zero_w(result[lane]),
            );
        }
        близко([light.glyph_level([0.0; 4], with_zero_w(up))], [8.5]);
        assert!(!light.is_uniform(&surface));
        assert!(Light::default().is_uniform(&surface));
        let unlit = Surface::new(0, 0, 0, false);
        assert_eq!(
            light.color(&unlit, [0.1, 0.2, 0.3, 0.4], 0.0, [0.0; 4], [0.0; 4]),
            [0.1, 0.2, 0.3, 0.4]
        );
    }

    #[test]
    fn блик_и_туман_сохраняют_формулы_и_границы() {
        let light = Light {
            eye: [0.0, 3.0, 0.0],
            sun: [1.0, 1.0, 1.0, 0.0],
            ambient: [0.2; 3],
            fog_depth: 4.0,
            fog_start: 1.0,
            fog_color: [1.0; 3],
            mist: 0.5,
            ..Light::default()
        };
        let surface = Surface::new(2, 255, 0, false);
        let world = [0.0; 4];
        let base = [0.5, 0.4, 0.3, 1.0];
        близко(
            light.color(&surface, base, 1.0, world, [0.0, 1.0, 0.0, 0.0]),
            [0.62, 0.5, 0.38, 0.0],
        );
        близко(light.distance_fogged(base, world), [0.75, 0.7, 0.65, 0.0]);
        близко(light.fogged(base, world), [0.8, 0.76, 0.72, 0.0]);
        assert_eq!(
            light.distance_fogged(base, [0.0, -10.0, 0.0, 0.0]),
            [1.0, 1.0, 1.0, 0.0]
        );
        assert_eq!(Light::default().fogged(base, world), base);
        assert_eq!(share(f32::NAN), 0.0);
    }
}
