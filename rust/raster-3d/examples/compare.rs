#![forbid(unsafe_code)]

use loom_raster_3d::{Image, Instance, Mesh, Renderer, Scene, Surface, Vertex, View};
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

    fn scene(&mut self) -> Result<Scene> {
        let view = View {
            background: self.word()?,
            ascii: self.byte()? != 0,
            eye: self.vector()?,
            view_proj: self.matrix()?,
            ..View::default()
        };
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
