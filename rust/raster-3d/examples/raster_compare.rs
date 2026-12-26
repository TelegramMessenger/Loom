#![forbid(unsafe_code)]

use loom_raster_3d::{
    Clouds, Image, Instance, Mesh, PointLight, Renderer, Scene, ShadowProjection, Surface, Vertex, View,
};
use std::error::Error;
use std::io::{self, BufRead, Read};
use std::sync::Arc;
use std::time::Instant;

type Result<T> = std::result::Result<T, Box<dyn Error>>;

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn take(&mut self, n: usize) -> Result<&'a [u8]> {
        let (head, tail) = self.0.split_at_checked(n).ok_or("truncated picture")?;
        self.0 = tail;
        Ok(head)
    }

    fn byte(&mut self) -> Result<u8> {
        Ok(self.take(1)?[0])
    }

    fn word(&mut self) -> Result<u32> {
        Ok(u32::from_le_bytes(self.take(4)?.try_into()?))
    }

    fn count(&mut self) -> Result<usize> {
        Ok(self.word()? as usize)
    }

    fn float(&mut self) -> Result<f32> {
        Ok(f32::from_bits(self.word()?))
    }

    fn vector<const N: usize>(&mut self) -> Result<[f32; N]> {
        let mut v = [0.; N];
        for x in &mut v {
            *x = self.float()?;
        }
        Ok(v)
    }

    fn matrix(&mut self) -> Result<[[f32; 4]; 4]> {
        Ok([self.vector()?, self.vector()?, self.vector()?, self.vector()?])
    }

    fn mesh(&mut self) -> Result<Mesh> {
        let mut vertices = Vec::new();
        for _ in 0..self.count()? {
            vertices.push(Vertex {
                position: self.vector()?,
                normal: self.vector()?,
                color: self.word()?,
                uv: [0.; 2],
            });
        }
        let mut indices = Vec::new();
        for _ in 0..self.count()? {
            indices.push(self.word()?);
        }
        Ok(Mesh::new(vertices, indices)?)
    }

    fn lights(&mut self, view: &mut View) -> Result<()> {
        let light = &mut view.light;
        light.sun = self.vector()?;
        light.ambient = self.vector()?;
        light.towards_sun = self.vector()?;
        for _ in 0..self.count()? {
            light.points.push(PointLight { position: self.vector()?, range: self.float()?, color: self.vector()? });
        }
        if self.byte()? != 0 {
            light.fog = Some(self.vector()?);
        }
        light.fog_color = self.vector()?;
        light.mist = self.float()?;
        if self.byte()? != 0 {
            light.clouds = Some(Clouds::new(self.vector()?, self.vector()?));
        }
        if self.byte()? != 0 {
            light.projection =
                Some(ShadowProjection { matrix: self.matrix()?, texel: self.float()?, bias: self.float()? });
            light.strength = self.float()?;
            light.shadow_ambient = self.float()?;
        }
        view.vignette = self.float()?;
        Ok(())
    }

    fn scene(&mut self) -> Result<Scene> {
        let mut view = View {
            background: self.word()?,
            ascii: self.byte()? != 0,
            eye: self.vector()?,
            view_proj: self.matrix()?,
            ..View::default()
        };
        self.lights(&mut view)?;
        let mut scene = Scene { view, ..Scene::default() };
        for _ in 0..self.count()? {
            let transform = self.matrix()?;
            let color = self.word()?;
            let mut surface = Surface::new(self.byte()?, self.byte()?, self.byte()?);
            surface.culls = self.byte()? != 0;
            surface.flips_back = self.byte()? != 0;
            surface.ascii_style = self.byte()?;
            surface.ascii_set = self.byte()?;
            let mesh = if self.byte()? != 0 {
                scene.instances.last().ok_or("missing mesh")?.mesh.clone()
            } else {
                self.mesh()?
            };
            scene.instances.push(Instance { mesh, transform, color, surface });
        }
        mapped(self, &mut scene)?;
        model_maps(self, &mut scene)?;
        details(self, &mut scene)?;
        Ok(scene)
    }
}

fn check(image: &Image<'_>, expected: &[u8], width: usize) -> Result<()> {
    let mut input = Input(expected);
    let pixels = input.take(image.pixels.len())?;
    if pixels != image.pixels {
        for (i, (a, b)) in pixels.as_chunks::<4>().0.iter().zip(image.pixels.as_chunks::<4>().0).enumerate() {
            if a != b {
                return Err(format!("pixel ({}, {}) Swift {a:?}, Rust {b:?}", i % width, i / width).into());
            }
        }
        return Err("pixel buffer length".into());
    }
    for (i, z) in image.depth.iter().enumerate() {
        let expected = input.float()?;
        if expected.to_bits() != z.to_bits() {
            return Err(format!("depth ({}, {}) Swift {expected:?}, Rust {z:?}", i % width, i / width).into());
        }
    }
    for (i, info) in image.info.iter().enumerate() {
        let expected = input.take(4)?;
        if expected != info {
            return Err(format!("info ({}, {}) Swift {expected:?}, Rust {info:?}", i % width, i / width).into());
        }
    }
    for v in image.sets.iter().chain(image.tints) {
        if v.map(f32::to_bits) != input.vector::<4>()?.map(f32::to_bits) {
            return Err("ASCII sets or tints".into());
        }
    }
    if !input.0.is_empty() {
        return Err("unexpected trailing bytes".into());
    }
    Ok(())
}

fn read_frame(stdin: &mut impl Read, data: &mut Vec<u8>) -> Result<()> {
    let mut length = [0; 4];
    stdin.read_exact(&mut length)?;
    let size = u32::from_le_bytes(length) as usize;
    if size > 64 << 20 {
        return Err("oversized picture".into());
    }
    data.resize(size, 0);
    stdin.read_exact(data)?;
    Ok(())
}

fn main() -> Result<()> {
    let mut args = std::env::args().skip(1);
    let bench = match args.next().as_deref() {
        Some(mode @ ("bench" | "pool")) => {
            let lanes = args.next().ok_or("lanes")?.parse::<usize>()?;
            let runs = args.next().ok_or("runs")?.parse::<usize>()?;
            if !(1..=1000).contains(&runs) || !(1..=6).contains(&lanes) {
                return Err("invalid benchmark".into());
            }
            Some((lanes, runs, mode == "pool", args.next().as_deref() == Some("turn")))
        }
        None => None,
        _ => return Err("expected bench or pool, LANES, RUNS".into()),
    };
    let mut stdin = io::stdin().lock();
    let mut renderer = Renderer::default();
    let mut pool = Renderer::default();
    pool.set_lanes(6);
    let mut cases = 0;
    let mut data = Vec::new();
    while !stdin.fill_buf()?.is_empty() {
        read_frame(&mut stdin, &mut data)?;
        let mut input = Input(&data);
        let (width, height) = (input.count()?, input.count()?);
        let scene = Arc::new(input.scene()?);
        cases += 1;
        if let Some((lanes, runs, pooled, moving)) = bench {
            renderer.set_lanes(lanes);
            let mut other = Vec::new();
            let turned = if moving {
                read_frame(&mut stdin, &mut other)?;
                let mut reader = Input(&other);
                if (reader.count()?, reader.count()?) != (width, height) {
                    return Err("changed viewport".into());
                }
                let next = reader.scene()?;
                let turned = Arc::new(Scene { view: next.view, ..(*scene).clone() });
                let image = if pooled {
                    renderer.draw_shared(&turned, width, height)?
                } else {
                    renderer.draw(&turned, width, height)?
                };
                check(&image, reader.0, width)?;
                turned
            } else {
                Arc::clone(&scene)
            };
            let mut alternate = false;
            let mut draw = || {
                let scene = if alternate { &turned } else { &scene };
                alternate = !alternate;
                if pooled {
                    renderer.draw_shared(scene, width, height).map(drop)
                } else {
                    renderer.draw(scene, width, height).map(drop)
                }
            };
            for _ in 0..3 {
                draw()?;
            }
            let mut times = Vec::with_capacity(runs);
            for _ in 0..runs {
                let start = Instant::now();
                draw()?;
                times.push(start.elapsed().as_nanos());
            }
            times.sort_unstable();
            println!("{} {}", times[runs / 2], renderer.bytes());
            let image = if pooled {
                renderer.draw_shared(&scene, width, height)?
            } else {
                renderer.draw(&scene, width, height)?
            };
            check(&image, input.0, width)?;
        } else {
            let image = pool.draw_shared(&scene, width, height)?;
            check(&image, input.0, width).map_err(|e| format!("picture {cases} ({width}x{height}, pool), {e}"))?;
            for lanes in [1, 6] {
                renderer.set_lanes(lanes);
                let image = renderer.draw(&scene, width, height)?;
                check(&image, input.0, width)
                    .map_err(|e| format!("picture {cases} ({width}x{height}, {lanes} lanes), {e}"))?;
            }
        }
    }
    if cases == 0 {
        return Err("no pictures".into());
    }
    if bench.is_none() {
        println!("{cases} pictures match Swift with 1 and 6 lanes, including the worker pool");
    }
    Ok(())
}

fn mapped(input: &mut Input<'_>, scene: &mut Scene) -> Result<()> {
    use loom_raster_3d::{Filter, Gloss, GlossMap, PointLight, Texture, WrapMode};
    if input.count()? == 0 {
        return Ok(());
    }
    scene.view.linear = true;
    let light = &mut scene.view.light;
    light.ambient = input.vector()?;
    light.sun = input.vector()?;
    light.towards_sun = input.vector()?;
    light.points.clear();
    for _ in 0..input.count()? {
        light.points.push(PointLight { position: input.vector()?, range: input.float()?, color: input.vector()? });
    }
    fn map(input: &mut Input<'_>) -> Result<Option<GlossMap>> {
        if input.count()? == 0 {
            return Ok(None);
        }
        let width = input.count()?;
        let height = input.count()?;
        let count = width.checked_mul(height).and_then(|n| n.checked_mul(4)).ok_or("large texture")?;
        let texture = Texture::sprite(width, height, input.take(count)?.to_vec())?;
        let wrap = match input.count()? {
            0 => WrapMode::Repeat,
            1 => WrapMode::Mirror,
            2 => WrapMode::Clamp,
            3 => WrapMode::Zero,
            _ => return Err("wrap".into()),
        };
        let filter = match input.count()? {
            0 => Filter::Linear,
            1 => Filter::Nearest,
            2 => Filter::Trilinear,
            _ => return Err("filter".into()),
        };
        Ok(Some(GlossMap { texture, transform: input.vector()?, wrap, filter }))
    }
    let instance = scene.instances.first_mut().ok_or("missing linear mesh")?;
    let vertices = instance
        .mesh
        .vertices()
        .iter()
        .copied()
        .map(|v| Vertex { uv: [v.position[0] + 0.5, 0.5 - v.position[2]], ..v })
        .collect();
    instance.mesh = Mesh::new(vertices, instance.mesh.indices().to_vec())?;
    let gloss = Gloss {
        texture: map(input)?,
        glow: map(input)?,
        emission: input.float()?,
        metalness: input.float()?,
        roughness: input.float()?,
        clearcoat: input.float()?,
        coat_roughness: input.float()?,
        fill: input.float()?,
        lit: input.count()? != 0,
    };
    instance.surface.kind = if !gloss.lit && gloss.texture.is_none() && gloss.glow.is_none() { 0 } else { 2 };
    instance.surface.linear = Some(gloss);
    Ok(())
}

fn model_maps(input: &mut Input<'_>, scene: &mut Scene) -> Result<()> {
    use loom_raster_3d::{Binding, Coverage, Gloss, IDENTITY, Light, Texture, Wrap, WrapMode};
    let mode = input.count()?;
    if mode == 0 {
        return Ok(());
    }
    let mut transform = IDENTITY;
    let mut style = 0;
    let mut set = 0;
    let mut bones = Vec::new();
    if mode == 2 {
        transform = input.matrix()?;
        scene.view.right = input.vector()?;
        scene.view.up = input.vector()?;
        style = input.byte()?;
        set = scene.ascii_sets.index(input.vector()?, input.vector()?);
        for _ in 0..input.count()? {
            bones.push(input.matrix()?);
        }
        for _ in 0..input.count()? {
            let a = input.vector()?;
            let radius = input.float()?;
            let b = input.vector()?;
            input.float()?;
            scene.view.light.contacts.push(loom_raster_3d::Contact::new(a, b, radius));
        }
    }
    let pose = Arc::from(bones);
    let linear = input.count()? != 0;
    if linear {
        scene.view.linear = true;
        scene.view.light = Light::linear_default();
    }
    let mut images = Vec::new();
    for _ in 0..input.count()? {
        let width = input.count()?;
        let height = input.count()?;
        let count = width.checked_mul(height).and_then(|n| n.checked_mul(4)).ok_or("large texture")?;
        images.push(Texture::new(width, height, input.take(count)?.to_vec())?);
    }
    let texture = |index: usize| match index {
        0 => Ok(None),
        id => images.get(id - 1).cloned().map(Some).ok_or("map index"),
    };
    fn wrap(input: &mut Input<'_>) -> Result<Wrap> {
        let mut mode = || -> Result<WrapMode> {
            Ok(match input.count()? {
                0 => WrapMode::Repeat,
                1 => WrapMode::Clamp,
                2 => WrapMode::Mirror,
                _ => return Err("wrap mode".into()),
            })
        };
        Ok(Wrap { u: mode()?, v: mode()? })
    }
    for _ in 0..input.count()? {
        let color = input.word()?;
        let (kind, rough, metal) = (input.byte()?, input.byte()?, input.byte()?);
        let mut surface = Surface::new(kind, rough, metal);
        surface.flips_back = input.byte()? != 0;
        surface.culls = !surface.flips_back;
        surface.texture = texture(input.count()?)?;
        surface.normal_map = texture(input.count()?)?;
        surface.normal_scale = input.float()?;
        surface.finish_map = texture(input.count()?)?;
        surface.wrap = wrap(input)?;
        surface.emission = input.vector()?;
        surface.emission_texture = texture(input.count()?)?;
        surface.emission_wrap = wrap(input)?;
        surface.coverage = match input.count()? {
            0 => Coverage::Opaque,
            1 => Coverage::Mask(input.float()?),
            2 => Coverage::Blend,
            _ => return Err("coverage".into()),
        };
        if linear {
            surface.coverage = Coverage::Opaque;
            surface.emission = [0.; 3];
            surface.linear = Some(Gloss {
                lit: kind != 0,
                roughness: rough as f32 / 255.,
                metalness: metal as f32 / 255.,
                ..Gloss::default()
            });
        }
        let mut skinned = false;
        if mode == 2 {
            surface.culls &= input.byte()? == 0;
            skinned = input.byte()? != 0;
            surface.ascii_style = style;
            surface.ascii_set = set;
        }
        let mut vertices = Vec::new();
        let mut bindings = Vec::new();
        for _ in 0..input.count()? {
            vertices.push(Vertex {
                position: input.vector()?,
                normal: input.vector()?,
                color: input.word()?,
                uv: input.vector()?,
            });
            if mode == 2 {
                let mut joints = [0; 4];
                for joint in &mut joints {
                    *joint = input.word()?.try_into()?;
                }
                let weights = input.vector()?;
                let packed = input.word()?;
                let card = [packed as i16, (packed >> 16) as i16];
                bindings.push(Binding { joints, weights, card });
            }
        }
        let mut indices = Vec::new();
        for _ in 0..input.count()? {
            indices.push(input.word()?);
        }
        let mesh = if linear {
            Mesh::new(vertices, indices)?
        } else {
            bindings.resize(vertices.len(), Binding::default());
            Mesh::model(vertices, indices, bindings)?
        };
        let mesh = if skinned { mesh.posed(Arc::clone(&pose))? } else { mesh };
        scene.instances.push(Instance { mesh, color, surface, transform });
    }
    Ok(())
}

fn details(input: &mut Input<'_>, scene: &mut Scene) -> Result<()> {
    use loom_raster_3d::{
        Emitter, Glyph, GlyphMaterial, GrassBlade, GrassField, LiveGlyphs, Panel, ParticleCard, Texture,
    };
    if input.count()? == 0 {
        return Ok(());
    }
    let d = &mut scene.detail;
    d.time = f64::from(input.float()?);
    d.frost = input.float()?;
    d.wetness = input.float()?;
    scene.view.linear = input.count()? != 0;
    for _ in 0..input.count()? {
        let key = usize::from(input.byte()?);
        let mask = Glyph::new(input.take(Glyph::WIDTH * Glyph::HEIGHT)?)?;
        if d.letters.len() <= key {
            d.letters.resize(key + 1, None)
        }
        d.letters[key] = Some(mask);
    }
    d.masks.clone_from(&d.letters);
    let terrain = input.count()?;
    if terrain != 0 {
        let offset = input.count()?;
        let count = input.count()?;
        let mut words = Vec::new();
        for _ in 0..count {
            words.push(input.word()?);
        }
        let mesh = match terrain {
            1 => Mesh::block_tile(&words)?,
            2 => Mesh::smooth_tile(&words, offset)?,
            _ => return Err("terrain encoding".into()),
        };
        let surface = Surface { ascii_style: 2, ..Surface::new(1, 128, 0) };
        scene.instances.push(Instance { mesh, transform: loom_raster_3d::IDENTITY, color: u32::MAX, surface });
    }
    if input.count()? != 0 {
        let mesh = input.mesh()?;
        let transform = input.matrix()?;
        let color = input.word()?;
        let motion = input.float()?;
        let [u, v, fill, grain] = input.vector()?;
        let [count, sparse, ink, mode] = input.vector()?;
        let codes = input.take(count as usize)?.to_vec();
        let [cutout, ink_floor, light, _] = input.vector()?;
        let [rate, speed, wind, _] = input.vector()?;
        let live = LiveGlyphs { rate, motion: speed, wind, light };
        d.glyphs.push(GlyphMaterial {
            codes,
            cell: [u, v],
            fill,
            grain,
            sparse,
            ink,
            water: mode >= 4.,
            weight: mode as u8 & 3,
            ink_floor,
            cutout,
            live,
        });
        let surface = Surface { glyph: Some(0), motion, ..Surface::new(3, 128, 0) };
        scene.instances.push(Instance { mesh, transform, color, surface });
    }
    for _ in 0..input.count()? {
        let transform = input.matrix()?;
        let color = input.word()?;
        let ascii_style = input.byte()?;
        let sway = input.float()?;
        let [rate, motion, wind, _] = input.vector()?;
        let live = LiveGlyphs { rate, motion, wind, light: 0. };
        let mut field = GrassField { transform, color, ascii_style, sway, live, ..GrassField::default() };
        for _ in 0..input.count()? {
            field.blades.push(GrassBlade {
                root: input.vector()?,
                height: input.float()?,
                color: input.word()?,
                glyph: input.word()?,
            });
        }
        d.grass.push(field);
    }
    for _ in 0..input.count()? {
        d.particles.push(ParticleCard {
            centre: input.vector()?,
            across: input.vector()?,
            along: input.vector()?,
            color: input.vector()?,
            code: input.byte()?,
            lit: input.byte()? != 0,
            narrow: input.byte()? != 0,
        });
    }
    fn image(input: &mut Input<'_>, sprite: bool) -> Result<Texture> {
        let width = input.count()?;
        let height = input.count()?;
        let size = width.checked_mul(height).and_then(|n| n.checked_mul(4)).ok_or("detail texture length")?;
        let pixels = input.take(size)?.to_vec();
        let make = if sprite { Texture::sprite } else { Texture::new };
        Ok(make(width, height, pixels)?)
    }
    for _ in 0..input.count()? {
        let world = input.matrix()?;
        let color = input.word()?;
        let bevel = input.float()?;
        let shade = input.float()?;
        let lit = input.byte()? != 0;
        let ascii_style = input.byte()?;
        d.panels.push(Panel {
            world,
            color,
            bevel,
            shade,
            lit,
            ascii_style,
            casts: true,
            ..Panel::new(image(input, false)?)
        });
    }
    if input.count()? != 0 {
        let sprite = image(input, true)?;
        let additive = input.count()? != 0;
        let facing = if input.count()? != 0 { Some(input.vector()?) } else { None };
        for _ in 0..input.count()? {
            d.emitters.push(Emitter {
                sprite: sprite.clone(),
                place: input.vector()?,
                motion: input.vector()?,
                color: input.vector()?,
                extra: input.vector()?,
                additive,
                facing,
            });
        }
    }
    Ok(())
}
