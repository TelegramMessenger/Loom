use crate::{
    Coverage, Frame, Projected, Relief, ShadowMap, Surface, Triangle, ascii_info,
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
