use crate::{
    Coverage, Frame, Projected, Relief, ShadowMap, Surface, Triangle, Wrap, ascii_info,
    gloss::{self, GlossInput},
    math::*,
};

pub(crate) fn opacity(v: [&Projected; 3], surface: &Surface, weight: [f32; 3]) -> f32 {
    let w = shares(weight);
    let own = dot(v.map(|p| p.color[3]), w).min(1.);
    if let Some(texture) = &surface.texture {
        own * texture.sample(interpolate(v.map(|p| p.uv), w), surface.wrap)[3]
    } else {
        own
    }
}

impl Frame {
    pub fn shadow_map(&self) -> Option<&ShadowMap> {
        self.light.projection.map(|_| &self.shadow)
    }

    pub fn uniform(&self, surface: &Surface, corners: [&Projected; 3], turned: bool) -> Option<[f32; 3]> {
        let [a, b, c] = corners;
        if self.ascii
            || surface.shader.is_some()
            || surface.glyph.is_some()
            || surface.texture.is_some()
            || surface.normal_map.is_some()
            || surface.finish_map.is_some()
            || surface.emission != [0.; 3]
            || surface.coverage != Coverage::Opaque
            || a.color != b.color
            || a.color != c.color
        {
            return None;
        }
        let base = xyz(a.color);
        if self.linear {
            let plain = surface
                .linear
                .as_ref()
                .map_or(surface.kind == 0, |g| !g.lit && g.texture.is_none() && g.glow.is_none());
            return plain.then_some(base);
        }
        if surface.wrap != Wrap::default()
            || surface.emission_wrap != Wrap::default()
            || surface.emission_texture.is_some()
        {
            return None;
        }
        if surface.kind == 0 {
            return Some(base);
        }
        if a.normal != b.normal || a.normal != c.normal || !self.light.is_uniform(surface, self.shadow_map()) {
            return None;
        }
        let normal = if turned { scale(a.normal, -1.) } else { a.normal };
        Some(self.light.color(self.eye, surface, base, a.color[3], a.world, normal, self.shadow_map()))
    }
}
impl crate::Pass<'_> {
    #[inline]
    pub fn diffuse_quad(&self, t: &Triangle, first: usize, y: usize) -> [u32; 4] {
        let corners = if self.diffuse.is_empty() {
            t.corners(self).map(crate::geometry::DiffuseVertex::from)
        } else {
            t.vertices.map(|i| self.diffuse[i as usize])
        };
        let lit = self.surfaces[t.surface as usize].kind != 0;
        let dy = (y - t.min_y) as f32;
        let light = &self.light;
        let x = (first - t.min_x) as f32;
        let weight = |k: usize| {
            let offset = [x, x + 1., x + 2., x + 3.];
            add(add([t.weight[k]; 4], scale(offset, t.weight_x[k])), [t.weight_y[k] * dy; 4])
        };
        let (a, b, c) = (weight(0), weight(1), weight(2));
        let sum = add(add(a, b), c);
        let share =
            |v: [f32; 4]| -> [f32; 4] { std::array::from_fn(|j| if sum[j] > 0. { v[j] / sum[j] } else { 1. / 3. }) };
        let (a, b, c) = (share(a), share(b), share(c));
        let mix = |[x, y, z]: [f32; 3]| add(add(scale(a, x), scale(b, y)), scale(c, z));
        let base = |k: usize| mix([corners[0].color[k], corners[1].color[k], corners[2].color[k]]);
        let mut sky = [1.; 4];
        let mut sun = [0.; 4];
        if lit {
            let normal = |k: usize| {
                let n = mix([corners[0].normal[k], corners[1].normal[k], corners[2].normal[k]]);
                if t.turned { scale(n, -1.) } else { n }
            };
            let (nx, ny, nz) = (normal(0), normal(1), normal(2));
            let len = add(add(mul(nx, nx), mul(ny, ny)), mul(nz, nz)).map(|l| if l > 0. { l.sqrt() } else { 1. });
            let unit = |v: [f32; 4]| -> [f32; 4] { std::array::from_fn(|j| v[j] / len[j]) };
            let [x, y, z] = light.towards_sun;
            let up = unit(ny);
            let facing = add(add(scale(unit(nx), x), scale(up, y)), scale(unit(nz), z)).map(|v| v.max(0.));
            let ao = base(3);
            sky = mul(add([0.8; 4], scale(up, 0.2)), ao);
            sun = mul(facing, add([0.75; 4], scale(ao, 0.25)));
        }
        let channel = |k: usize| {
            let mut v = base(k);
            if lit {
                v = mul(v, add(scale(sky, light.ambient[k]), scale(sun, light.sun[k])));
            }
            v.map(|v| (v.clamp(0., 1.) * 255. + 0.5) as i32 as u32)
        };
        let (r, g, b) = (channel(0), channel(1), channel(2));
        std::array::from_fn(|j| r[j] | g[j] << 8 | b[j] << 16 | 0xff00_0000)
    }

    pub fn shade(&self, index: usize, t: &Triangle, x: usize, y: usize, info: Option<&mut [u8; 4]>) -> u32 {
        if let Some(color) = self.shader_color(index, t, x, y) {
            return color;
        }
        let v = t.corners(self);
        let weight = t.weight_at(x, y);
        let w = shares(weight);
        let world = interpolate(v.map(|p| p.world), w);
        if let Some(flat) = t.fog_base {
            return pack(self.light.fogged(self.eye, flat, world));
        }
        let surface = &self.surfaces[t.surface as usize];
        let albedo = interpolate(v.map(|p| p.color), w);
        let mut base = xyz(albedo);
        let mut normal = interpolate(v.map(|p| p.normal), w);
        let coords = v.map(|p| p.uv);
        let uv = interpolate(coords, w);
        let relief = surface
            .normal_map
            .as_ref()
            .map(|_| Relief::new(v.map(|p| p.world), v.map(|p| p.normal), coords, self.linear));
        if self.linear {
            let slope = |step: [f32; 3]| {
                let sum = weight[0] + weight[1] + weight[2];
                if sum > 0. {
                    sub(interpolate(coords, step), scale(uv, step[0] + step[1] + step[2])).map(|x| x / sum)
                } else {
                    [0.; 2]
                }
            };
            return gloss::shade(
                &self.light,
                self.eye,
                surface,
                GlossInput {
                    albedo: base,
                    world,
                    normal,
                    turned: t.turned,
                    uv,
                    across: slope(t.weight_x),
                    down: slope(t.weight_y),
                    relief,
                },
            );
        }
        if let Some(info) = info {
            *info = ascii_info(surface.ascii_style, surface.ascii_set, self.eye, world, normal);
        }
        let alpha = surface.coverage != Coverage::Opaque;
        let mut occlusion = if alpha { 1. } else { albedo[3] };
        if let Some(map) = &surface.texture {
            let texel = if alpha { map.color(uv, surface.wrap) } else { map.sample(uv, surface.wrap) };
            base = mul(base, xyz(texel));
        }
        if !self.ascii
            && let Some(glyph) = crate::glyph::GlyphTriangle::new(&self.scene.detail, v, surface)
        {
            let point = crate::glyph::GlyphPoint {
                shares: w,
                sum: weight[0] + weight[1] + weight[2],
                wx: t.weight_x,
                wy: t.weight_y,
                base,
                occlusion,
                world,
                normal,
                turned: t.turned,
            };
            return pack(glyph.color(&self.scene.view, self.shadow_map(), point));
        }
        if let (Some(relief), Some(map)) = (relief, &surface.normal_map) {
            normal = relief.normal(normal, xyz(map.sample(uv, surface.wrap)), surface.normal_scale);
        }
        if t.turned {
            normal = scale(normal, -1.)
        }
        let finish = surface.finish_map.as_ref().map(|map| {
            let [ao, rough, metal, _] = map.sample(uv, surface.wrap);
            occlusion *= ao;
            [rough, metal]
        });
        let mut lit =
            self.light.mapped_color(self.eye, surface, base, occlusion, world, normal, self.shadow_map(), finish);
        if surface.emission != [0.; 3] {
            let mut glow = surface.emission;
            if let Some(map) = &surface.emission_texture {
                glow = mul(glow, xyz(map.sample(uv, surface.emission_wrap)));
            }
            lit = add(lit, glow);
        }
        pack(self.light.fogged(self.eye, lit, world))
    }
}
