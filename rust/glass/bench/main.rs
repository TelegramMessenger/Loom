use loom_glass::builder::*;
use std::fmt::Debug;
use std::str::{FromStr, SplitWhitespace};
use std::time::Instant;

struct Input<'a>(SplitWhitespace<'a>);

impl Input<'_> {
    fn read<T: FromStr>(&mut self) -> T
    where
        T::Err: Debug,
    {
        self.0.next().unwrap().parse().unwrap()
    }

    fn array<T: FromStr, const N: usize>(&mut self) -> [T; N]
    where
        T::Err: Debug,
    {
        std::array::from_fn(|_| self.read())
    }

    fn vec<T: FromStr>(&mut self) -> Vec<T>
    where
        T::Err: Debug,
    {
        (0..self.read::<usize>()).map(|_| self.read()).collect()
    }

    fn condition(&mut self) -> bool {
        self.read::<u8>() != 0
    }

    fn option<T>(&mut self, read: impl FnOnce(&mut Self) -> T) -> Option<T> {
        self.condition().then(|| read(self))
    }

    fn doubles<const N: usize>(&mut self) -> [f64; N] {
        self.array().map(f64::from_bits)
    }

    fn floats(&mut self) -> Vec<f32> {
        self.vec().into_iter().map(f32::from_bits).collect()
    }
}

struct Glow {
    values: Vec<f32>,
    shape: [f64; 4],
    scale: f64,
}

struct SceneFrame {
    frame: Frame,
    crop: Frame,
    canvas_origin: [f64; 2],
    pyramid: Pyramid,
    uniforms: Vec<f32>,
    tint: Option<Vec<f32>>,
    foreground: Option<Vec<f32>>,
    rim: Option<Vec<f32>>,
    faded_rim: Option<Vec<f32>>,
    opacity: Option<f64>,
    glow: Option<Glow>,
}

impl SceneFrame {
    fn read(input: &mut Input<'_>) -> Self {
        Self {
            frame: Frame::window(input.array()),
            crop: Frame {
                origin: input.array(),
                size: input.array(),
            },
            canvas_origin: input.doubles(),
            pyramid: Pyramid {
                capture_size: input.array(),
                capture_origin: input.array(),
                capture_pixel: input.doubles::<1>()[0],
                capture_half: input.condition(),
                downsample_capture: input.condition(),
                y_up: input.condition(),
                source_offset: input.array(),
                edge_mode: input.read(),
                levels: input.option(|input| PyramidLevels {
                    stored: Texture {
                        size: input.array(),
                        format: Format::Rgba8,
                        mips: input.read(),
                    },
                    base: input.option(Input::array),
                    blur: input.option(|input| (input.read(), input.array())),
                    downsample: (0..input.read::<usize>())
                        .map(|_| (input.read(), input.array()))
                        .collect(),
                }),
            },
            uniforms: input.floats(),
            tint: input.option(Input::floats),
            foreground: input.option(Input::floats),
            rim: input.option(Input::floats),
            faded_rim: input.option(Input::floats),
            opacity: input.option(|input| input.doubles::<1>()[0]),
            glow: input.option(|input| Glow {
                values: input.floats(),
                shape: input.doubles(),
                scale: input.doubles::<1>()[0],
            }),
        }
    }

    fn build(&self, noise_side: u32, noise: &[u8]) -> Vec<u8> {
        let mut builder = Builder::new(self.frame, noise_side, noise);
        let glass = Glass {
            crop: self.crop,
            root_size: self.frame.size,
            canvas_origin: self.canvas_origin,
            enabled: true,
            has_elements: true,
            has_content: false,
            pyramid: &self.pyramid,
            uniforms: &self.uniforms,
            lit_uniforms: None,
            shape: Shape::Analytic,
            lit_field: None,
            tint: self.tint.as_deref(),
            fill: None,
            foreground: self.foreground.as_deref().map(Foreground::Frame),
            rim: self.rim.as_deref(),
            rim_with_opacity: self.faded_rim.as_deref(),
            opacity: self.opacity,
            parts: Parts::WHOLE,
            press: &[],
        };
        builder
            .glass(&glass, |builder| {
                if let Some(glow) = &self.glow {
                    builder.vibrant(&Vibrant {
                        values: &glow.values,
                        shape: Some(glow.shape),
                        clip: None,
                        existing_mask: false,
                        mask: None,
                        shadow_table: None,
                        scale: glow.scale,
                        glow: true,
                        direct: false,
                    })?;
                }
                Ok(())
            })
            .unwrap();
        builder.finish().unwrap().encoded().unwrap()
    }
}

fn consume(bytes: &[u8], signature: &mut u64) {
    *signature = signature.wrapping_mul(16777619) ^ bytes.len() as u64;
    *signature ^= u64::from(bytes[bytes.len() / 2]);
}

fn main() {
    let args: Vec<_> = std::env::args_os().collect();
    let fixture = std::fs::read_to_string(&args[2]).unwrap();
    let mut input = Input(fixture.split_whitespace());
    let noise_side = input.read();
    let noise = input.vec::<u8>();
    let frames: Vec<_> = (0..input.read::<usize>())
        .map(|_| SceneFrame::read(&mut input))
        .collect();
    assert!(input.0.next().is_none());
    drop(fixture);
    match args[1].to_str().unwrap() {
        "export" => {
            let mut output = Vec::new();
            for frame in &frames {
                let bytes = frame.build(noise_side, &noise);
                output.extend(u32::try_from(bytes.len()).unwrap().to_le_bytes());
                output.extend(bytes);
            }
            std::fs::write(&args[3], output).unwrap();
        }
        "measure" => {
            let warmups = args[3].to_str().unwrap().parse::<usize>().unwrap();
            let count = args[4].to_str().unwrap().parse::<usize>().unwrap();
            let mut signature = 0;
            for index in 0..warmups {
                consume(
                    &frames[index % frames.len()].build(noise_side, &noise),
                    &mut signature,
                );
            }
            let mut samples = vec![0; count];
            for (index, sample) in samples.iter_mut().enumerate() {
                let frame = &frames[index % frames.len()];
                let start = Instant::now();
                let bytes = frame.build(noise_side, &noise);
                *sample = start.elapsed().as_nanos();
                consume(&bytes, &mut signature);
            }
            let status = std::fs::read_to_string("/proc/self/status").unwrap();
            let peak = status
                .lines()
                .find(|line| line.starts_with("VmHWM:"))
                .unwrap()
                .split_whitespace()
                .nth(1)
                .unwrap();
            println!("{signature}");
            println!("{peak}");
            for sample in samples {
                println!("{sample}");
            }
        }
        _ => panic!("Неизвестный режим"),
    }
}
