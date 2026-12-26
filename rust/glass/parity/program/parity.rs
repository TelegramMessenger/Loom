#![allow(dead_code)]

#[path = "../../src/program.rs"]
mod program;

use program::*;
use std::io::{self, Write};

fn main() -> io::Result<()> {
    let mut out = io::BufWriter::new(io::stdout().lock());
    for entry in Entry::ALL {
        writeln!(out, "{} {}", entry as u32, entry.name())?;
    }
    let mut seed = 7_u32;
    for index in 0..512 {
        let variant = index % 32;
        let mut next = || {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            seed
        };
        let values = [
            f32::from_bits(next()),
            f32::from_bits(next()),
            f32::from_bits(next()),
            f32::from_bits(0x8000_0000),
            f32::from_bits(0x7fc0_1234),
        ];
        let bytes = [next() as u8, next() as u8, next() as u8];
        let id = u64::from(next()) | (u64::from(next()) << 32);
        let mut textures = Format::ALL.map(|format| Texture {
            size: [32, 16],
            format,
            mips: 6,
        });
        let pixel_texture = Texture {
            size: [3, 1],
            format: Format::R8,
            mips: 1,
        };
        let mut image_input = [Binding::Image(if variant == 14 { 1 } else { 0 })];
        if variant == 15 {
            image_input[0] = Binding::Frame;
        }
        let image_step = [Step {
            shader: Shader::Sdf,
            entry: Entry::Path,
            target: if variant == 16 {
                Target::Frame
            } else {
                Target::Image
            },
            action: Action::Compute([3, 1]),
            bindings: image_input.into(),
        }];
        let images = [
            Image {
                id,
                texture: pixel_texture,
                content: ImageContent::Pixels(
                    if variant == 17 { &bytes[..1] } else { &bytes }.to_vec(),
                ),
            },
            Image {
                id: !id,
                texture: pixel_texture,
                content: ImageContent::Steps {
                    textures: vec![],
                    steps: image_step.into(),
                },
            },
        ];
        textures = match variant {
            1 => textures.map(|t| Texture {
                size: [16_385, 1],
                ..t
            }),
            2 => textures.map(|t| Texture { size: [32, 0], ..t }),
            3 => textures.map(|t| Texture { mips: 16, ..t }),
            4 => textures.map(|t| Texture { mips: 7, ..t }),
            20 => textures.map(|t| Texture {
                size: [16_384, 1],
                mips: 15,
                ..t
            }),
            _ => textures,
        };

        let mut bindings = [
            Binding::Frame,
            Binding::Texture(0),
            Binding::Mip(1, 5),
            Binding::Image(1),
            Binding::LinearSampler,
            Binding::Uniform(values.to_vec()),
            Binding::Storage(values.to_vec()),
            Binding::Target,
        ];
        match variant {
            5 => bindings[1] = Binding::Texture(usize::MAX),
            6 => bindings[2] = Binding::Mip(1, 6),
            7 => bindings[3] = Binding::Image(2),
            8 => bindings[5] = Binding::Uniform(Vec::new()),
            21 => bindings[1] = Binding::Texture(i64::MAX as usize),
            _ => {}
        }
        let area = match variant {
            11 | 26 => None,
            12 => Some([f32::INFINITY, 0.0, 1.0, 1.0]),
            13 => Some([-1.0, 0.0, 1.0, 1.0]),
            20 => Some([0.0, -0.0, 16_384.0, 16_384.0]),
            _ => Some([0.0, -0.0, 1.0, 2.0]),
        };
        let action = if matches!(variant, 9 | 10 | 20 | 24 | 25) {
            Action::Compute([
                match variant {
                    10 => 0,
                    20 => 16_384,
                    25 => 16_385,
                    _ => 16,
                },
                1,
            ])
        } else {
            Action::Draw {
                blend: if index % 2 == 0 {
                    Blend::Replace
                } else {
                    Blend::SourceOver
                },
                first: if variant == 18 { 1025 } else { 1024 },
                count: if variant == 19 { 0 } else { 1024 },
                area,
            }
        };
        let target = match variant {
            9 | 10 | 20 | 24 | 25 | 26 => Target::Texture(if variant == 24 { 3 } else { 1 }, 0),
            22 => Target::Image,
            23 => Target::Texture(0, u32::MAX),
            _ => Target::Frame,
        };
        let step = Step {
            shader: Shader::ALL[index % Shader::ALL.len()],
            entry: Entry::ALL[index % Entry::ALL.len()],
            target,
            action,
            bindings: bindings.into(),
        };
        let bounds = match variant {
            27 => [f32::NAN, 0.0, 0.0, 0.0],
            28 => [1_000_000.0625, 0.0, 0.0, 0.0],
            29 => [f32::NEG_INFINITY, 0.0, 0.0, 0.0],
            _ => [-1_000_000.0, -0.0, (index as f32) / 16.0, 1_000_000.0],
        };
        let list = [step];
        let p = Program {
            bounds,
            textures: textures.into(),
            images: images.into(),
            steps: list.into(),
        };
        let mut writer = Writer::default();
        writer
            .step(&p.steps[0], Some(&|index| Some(id ^ index as u64)))
            .expect("идентификатор изображения");
        let encoded = p.encoded().unwrap_or_default();
        writeln!(
            out,
            "{} {} {} {}",
            u8::from(p.is_valid()),
            p.byte_count(),
            encoded.len(),
            writer.0.len()
        )?;
        out.write_all(&encoded)?;
        out.write_all(&writer.0)?;
    }

    let texture = Texture {
        size: [1, 1],
        format: Format::R32,
        mips: 1,
    };
    let textures = [texture];
    let empty = Program {
        bounds: [0.0; 4],
        textures: textures.into(),
        images: vec![],
        steps: vec![],
    };
    let values = vec![0.0; 65_536];
    let large = vec![Binding::Storage(values); 16];
    let base = Step {
        shader: Shader::Body,
        entry: Entry::Blur,
        target: Target::Texture(0, 0),
        action: Action::Compute([1, 1]),
        bindings: large,
    };
    let mut limit = Program {
        steps: vec![base; 16],
        ..empty.clone()
    };
    for count in [64_867, 64_868, 64_869, 65_536, 65_537] {
        limit.steps[15].bindings[15] = Binding::Storage(vec![0.0; count]);
        writeln!(out, "{} {}", u8::from(limit.is_valid()), limit.byte_count())?;
    }
    let mut base = limit.steps.remove(0);
    base.bindings.clear();
    drop(limit);
    for count in [64, 65] {
        let textures = vec![texture; count];
        let p = Program {
            textures: textures.into(),
            ..empty.clone()
        };
        let images = vec![
            Image {
                id: 0,
                texture,
                content: ImageContent::Pixels(vec![0; 4])
            };
            count
        ];
        let q = Program {
            images: images.into(),
            ..empty.clone()
        };
        writeln!(
            out,
            "{} {} {} {}",
            u8::from(p.is_valid()),
            p.byte_count(),
            u8::from(q.is_valid()),
            q.byte_count()
        )?;
    }
    for count in [256, 257] {
        let steps = vec![
            Step {
                bindings: vec![],
                ..base.clone()
            };
            count
        ];
        let p = Program {
            steps: steps.into(),
            ..empty.clone()
        };
        writeln!(out, "{} {}", u8::from(p.is_valid()), p.byte_count())?;
    }
    out.flush()
}
