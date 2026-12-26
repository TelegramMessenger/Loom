#![allow(dead_code)]

#[path = "../../src/builder.rs"]
mod builder;
#[path = "../../src/program.rs"]
mod program;

use builder::*;
use std::fmt::Debug;
use std::str::{FromStr, SplitWhitespace};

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

    fn frame(&mut self) -> Frame {
        Frame {
            origin: self.array(),
            size: self.array(),
        }
    }
}

enum Pass {
    Exact(Vec<f32>),
    Fixed(FieldPass<'static>),
}

struct Path {
    images: Vec<FieldImage>,
    passes: Vec<Pass>,
    coverage: Option<Vec<u8>>,
}

impl Path {
    fn read(input: &mut Input<'_>) -> Self {
        fn image(index: usize) -> FieldImage {
            [
                FieldImage::Distance,
                FieldImage::Seeds,
                FieldImage::SpareSeeds,
                FieldImage::Across,
                FieldImage::Blurred,
            ][index]
        }
        let images = input.vec().into_iter().map(image).collect();
        let passes = (0..input.read::<usize>())
            .map(|_| match input.read::<u8>() {
                0 => Pass::Exact(input.floats()),
                tag => Pass::Fixed(match tag {
                    1 => FieldPass::Edges(image(input.read())),
                    2 => FieldPass::Jump(input.read(), image(input.read()), image(input.read())),
                    3 => FieldPass::Nearest(image(input.read())),
                    4 => FieldPass::Blur(
                        input.floats().try_into().unwrap(),
                        image(input.read()),
                        image(input.read()),
                    ),
                    5 => FieldPass::Gradients,
                    _ => panic!("Неизвестный проход"),
                }),
            })
            .collect();
        Self {
            images,
            passes,
            coverage: input.option(Input::vec),
        }
    }

    fn passes(&self) -> Vec<FieldPass<'_>> {
        self.passes
            .iter()
            .map(|pass| match pass {
                Pass::Exact(values) => FieldPass::Exact(values),
                Pass::Fixed(FieldPass::Edges(value)) => FieldPass::Edges(*value),
                Pass::Fixed(FieldPass::Jump(jump, from, to)) => FieldPass::Jump(*jump, *from, *to),
                Pass::Fixed(FieldPass::Nearest(from)) => FieldPass::Nearest(*from),
                Pass::Fixed(FieldPass::Blur(params, from, to)) => {
                    FieldPass::Blur(*params, *from, *to)
                }
                Pass::Fixed(FieldPass::Gradients) => FieldPass::Gradients,
                Pass::Fixed(FieldPass::Exact(_)) => unreachable!(),
            })
            .collect()
    }

    fn plan<'a>(&'a self, passes: &'a [FieldPass<'a>]) -> PathPlan<'a> {
        PathPlan {
            images: &self.images,
            passes,
            coverage: self.coverage.as_deref(),
        }
    }
}

enum Member {
    Path(Path),
    Rounded(Vec<f32>),
}

fn glass(input: &mut Input<'_>, side: u32, noise: &[u8]) -> Option<Vec<u8>> {
    let mut builder = Builder::new(input.frame(), side, noise);
    let crop = input.frame();
    let root_size = input.array();
    let canvas_origin = input.doubles();
    let enabled = input.condition();
    let has_elements = input.condition();
    let has_content = input.condition();
    let pyramid = Pyramid {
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
    };
    let scene = input.floats();
    let tint = input.option(Input::floats);
    let fill = input.option(Input::floats);
    let visibility = input.read::<u8>();
    let mut content_size = [0; 2];
    let mut rgba = Vec::new();
    if visibility == 2 {
        content_size = input.array();
        rgba = input.vec();
    }
    let foreground_values = (visibility != 0).then(|| input.floats());
    let foreground = foreground_values.as_ref().map(|values| match visibility {
        1 => Foreground::Frame(values),
        2 => Foreground::Content(Content {
            rgba: &rgba,
            size: content_size,
            values,
        }),
        _ => unreachable!(),
    });
    let rim = input.option(Input::floats);
    let faded_rim = input.option(Input::floats);
    let opacity = input.option(|input| input.doubles::<1>()[0]);
    let parts = Parts(input.read());
    let build = |shape| {
        let glass = Glass {
            crop,
            root_size,
            canvas_origin,
            enabled,
            has_elements,
            has_content,
            pyramid: &pyramid,
            uniforms: &scene,
            lit_uniforms: None,
            shape,
            lit_field: None,
            tint: tint.as_deref(),
            fill: fill.as_deref(),
            foreground,
            rim: rim.as_deref(),
            rim_with_opacity: faded_rim.as_deref(),
            opacity,
            parts,
            press: &[],
        };
        let _ = builder.glass(&glass, |_| Ok(()));
        builder.finish().and_then(|program| program.encoded())
    };
    match input.read::<u8>() {
        0 => build(Shape::Analytic),
        1 => {
            let rect = input.doubles();
            let scale = input.doubles::<1>()[0];
            let distances = input.doubles();
            let path = Path::read(input);
            let passes = path.passes();
            build(Shape::Path(PathField {
                rect,
                scale,
                distances,
                plan: path.plan(&passes),
            }))
        }
        2 => {
            let rect = input.doubles();
            let size = input.array();
            let [scale, zero, one] = input.doubles();
            let members: Vec<_> = (0..input.read::<usize>())
                .map(|_| {
                    let size = input.array();
                    let parameters: [f32; 4] = input.floats().try_into().unwrap();
                    let member = if input.condition() {
                        Member::Path(Path::read(input))
                    } else {
                        Member::Rounded(input.floats())
                    };
                    (size, parameters, member)
                })
                .collect();
            let passes: Vec<_> = members
                .iter()
                .map(|(_, _, member)| match member {
                    Member::Path(path) => path.passes(),
                    Member::Rounded(_) => Vec::new(),
                })
                .collect();
            let parts: Vec<_> = members
                .iter()
                .zip(&passes)
                .map(|((size, parameters, member), passes)| UnionPart {
                    size: *size,
                    parameters: *parameters,
                    member: match member {
                        Member::Path(path) => FieldMember::Path(path.plan(passes)),
                        Member::Rounded(values) => FieldMember::Rounded(values),
                    },
                })
                .collect();
            build(Shape::Group(UnionField {
                rect,
                size,
                scale,
                distances: [zero, one],
                parts: &parts,
            }))
        }
        _ => panic!("Неизвестная фигура"),
    }
}

fn vibrant(input: &mut Input<'_>, side: u32, noise: &[u8]) -> Option<Vec<u8>> {
    let mut builder = Builder::new(input.frame(), side, noise);
    let values = input.floats();
    let shape = input.option(Input::doubles);
    let clip = input.option(Input::doubles);
    let existing_mask = input.condition();
    let mask = input.option(|input| {
        let size = input.array();
        let rect = input.option(Input::doubles).unwrap();
        (size, rect, input.vec::<u8>())
    });
    let table = input.option(|input| {
        (
            input.read(),
            input.floats().try_into().unwrap(),
            input.vec::<u8>(),
        )
    });
    let vibrant = Vibrant {
        values: &values,
        shape,
        clip,
        existing_mask,
        mask: mask.as_ref().map(|(size, rect, bytes)| Mask {
            coverage: bytes,
            size: *size,
            rect: *rect,
        }),
        shadow_table: table.as_ref().map(|(side, offset, bytes)| ShadowTable {
            side: *side,
            offset: *offset,
            texels: bytes,
        }),
        scale: input.doubles::<1>()[0],
        glow: input.condition(),
        direct: input.condition(),
    };
    let _ = builder.vibrant(&vibrant);
    builder.finish().and_then(|program| program.encoded())
}

fn main() {
    let mut arguments = std::env::args_os().skip(1);
    let source = std::fs::read_to_string(arguments.next().unwrap()).unwrap();
    let expected = std::fs::read(arguments.next().unwrap()).unwrap();
    let mut input = Input(source.split_whitespace());
    let noise = input.vec();
    let side = input.read();
    let mut cursor = 0;
    let mut cases = 0;
    let mut programs = 0;
    while let Some(case) = input.0.next() {
        let actual = match case {
            "glass" => glass(&mut input, side, &noise),
            "vibrant" => vibrant(&mut input, side, &noise),
            "box" => {
                let frame = input.frame();
                let rect = input.doubles();
                let scale = input.doubles::<1>()[0];
                let outset = input.read();
                let even = input.condition();
                frame.pixel_box(rect, scale, outset, even).map(|area| {
                    area.area()
                        .into_iter()
                        .flat_map(|word| word.to_bits().to_le_bytes())
                        .collect()
                })
            }
            "padded" => Some(
                padded::<27>(&input.floats())
                    .into_iter()
                    .flat_map(|word| word.to_bits().to_le_bytes())
                    .collect(),
            ),
            _ => panic!("Неизвестный сценарий"),
        };
        let length = u32::from_le_bytes(expected[cursor..cursor + 4].try_into().unwrap());
        cursor += 4;
        let reference = if length == u32::MAX {
            None
        } else {
            let end = cursor + length as usize;
            let bytes = &expected[cursor..end];
            cursor = end;
            Some(bytes)
        };
        if let (Some(bytes), Some(reference)) = (&actual, reference) {
            let difference = bytes.iter().zip(reference).position(|(a, b)| a != b);
            assert!(
                difference.is_none() && bytes.len() == reference.len(),
                "Сценарий {cases} ({case}), длина Rust {}, Swift {}, первое различие {difference:?}",
                bytes.len(),
                reference.len()
            );
            if matches!(case, "glass" | "vibrant") {
                programs += 1;
            }
        } else {
            assert_eq!(
                actual.is_some(),
                reference.is_some(),
                "Сценарий {cases} ({case})"
            );
        }
        cases += 1;
    }
    assert_eq!(cursor, expected.len());
    println!("Побитно совпали {cases} сценариев, включая {programs} полных программ.");
}
