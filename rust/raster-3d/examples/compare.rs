#![forbid(unsafe_code)]

use loom_raster_3d::{
    Clouds, Image, Instance, Mesh, PointLight, Renderer, Scene, ShadowProjection, Surface, Vertex, View,
};
use std::error::Error;
use std::io::{self, BufRead, Read};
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
        Ok(scene)
    }
}

fn check(image: &Image<'_>, expected: &[u8], width: usize) -> Result<()> {
    let mut input = Input(expected);
    let pixels = input.take(image.pixels.len())?;
    if pixels != image.pixels {
        for (i, (a, b)) in pixels.as_chunks::<4>().0.iter().zip(image.pixels.as_chunks::<4>().0.iter()).enumerate() {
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

fn main() -> Result<()> {
    let mut args = std::env::args().skip(1);
    let bench = match args.next().as_deref() {
        Some("bench") => {
            let lanes = args.next().ok_or("lanes")?.parse::<usize>()?;
            let runs = args.next().ok_or("runs")?.parse::<usize>()?;
            if !(1..=1000).contains(&runs) || !(1..=6).contains(&lanes) {
                return Err("invalid benchmark".into());
            }
            Some((lanes, runs))
        }
        None => None,
        _ => return Err("expected bench LANES RUNS".into()),
    };
    let mut stdin = io::stdin().lock();
    let mut renderer = Renderer::default();
    let mut cases = 0;
    let mut data = Vec::new();
    while !stdin.fill_buf()?.is_empty() {
        let mut length = [0; 4];
        stdin.read_exact(&mut length)?;
        let size = u32::from_le_bytes(length) as usize;
        if size > 64 << 20 {
            return Err("oversized picture".into());
        }
        data.resize(size, 0);
        stdin.read_exact(&mut data)?;
        let mut input = Input(&data);
        let (width, height) = (input.count()?, input.count()?);
        let scene = input.scene()?;
        cases += 1;
        if let Some((lanes, runs)) = bench {
            renderer.set_lanes(lanes);
            for _ in 0..3 {
                renderer.draw(&scene, width, height)?;
            }
            let mut times = Vec::with_capacity(runs);
            for _ in 0..runs {
                let start = Instant::now();
                std::hint::black_box(renderer.draw(&scene, width, height)?);
                times.push(start.elapsed().as_nanos());
            }
            times.sort_unstable();
            println!("{} {}", times[runs / 2], renderer.bytes());
            check(&renderer.draw(&scene, width, height)?, input.0, width)?;
        } else {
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
        println!("{cases} pictures match Swift with 1 and 6 lanes");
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
    use loom_raster_3d::{Coverage, IDENTITY, Texture, Wrap, WrapMode};
    if input.count()? == 0 {
        return Ok(());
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
        let mut surface = Surface::new(input.byte()?, input.byte()?, input.byte()?);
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
        let mut vertices = Vec::new();
        for _ in 0..input.count()? {
            vertices.push(Vertex {
                position: input.vector()?,
                normal: input.vector()?,
                color: input.word()?,
                uv: input.vector()?,
            });
        }
        let mut indices = Vec::new();
        for _ in 0..input.count()? {
            indices.push(input.word()?);
        }
        let mesh = Mesh::new(vertices, indices)?;
        scene.instances.push(Instance { mesh, color, surface, transform: IDENTITY });
    }
    Ok(())
}
