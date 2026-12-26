use super::*;
use crate::desktop::window::loom_host_capture;
use loom_render::{TableRange, geometry::Affine};
use safer_ffi::prelude::char_p;
use std::{cell::RefCell, path::PathBuf};

#[path = "presenter_tests.rs"]
mod presenter_tests;

#[derive(Default)]
struct Fixture {
    commands: Vec<Command>,
    quads: Vec<Quad>,
    shadows: Vec<Shadow>,
    layers: Vec<Layer>,
    stops: Vec<ColorStop>,
    glass: Vec<Glass>,
    gradients: Vec<GradientPicture>,
    text: Vec<TextLine>,
    text_sources: Vec<(String, f32, String, u32, String, u32)>,
    text_blocks: Vec<resources::ShapedText>,
    pictures: Vec<Picture>,
    pixels: Vec<Vec<u8>>,
    images: Vec<resources::DecodedPicture>,
}

impl Fixture {
    fn list(&self) -> DisplayList<'_> {
        DisplayList {
            commands: &self.commands,
            quads: &self.quads,
            shadows: &self.shadows,
            glass: &self.glass,
            gradients: &self.gradients,
            text: &self.text,
            pictures: &self.pictures,
            layers: &self.layers,
            stops: &self.stops,
            ..Default::default()
        }
    }

    fn prepare_resources(&mut self) -> Result<(), Error> {
        for (line, (family, size, first, left, second, right)) in self
            .text
            .iter_mut()
            .zip(&self.text_sources)
            .skip(self.text_blocks.len())
        {
            let source = format!("{first}{second}");
            let base = resources::Face {
                family,
                size: *size,
                weight: 400.,
                flags: 0,
                color: *left,
            };
            let span = |start, count, face| resources::Span {
                bytes: TableRange { start, count },
                face,
                gap: 0.,
                kern: 0.,
            };
            let spans = [
                span(0, first.len() as u32, base),
                span(
                    first.len() as u32,
                    second.len() as u32,
                    resources::Face {
                        color: *right,
                        weight: 700.,
                        ..base
                    },
                ),
            ];
            let rows = [resources::Row {
                bytes: TableRange {
                    start: 0,
                    count: source.len() as u32,
                },
                cut: None,
            }];
            let shaped = resources::ShapedText::prepare(&source, base, &spans, &rows)?;
            line.block = shaped.handle();
            self.text_blocks.push(shaped);
        }
        for (draw, pixels) in self
            .pictures
            .iter_mut()
            .zip(&self.pixels)
            .skip(self.images.len())
        {
            let image = resources::DecodedPicture::rgba(2, 2, pixels)?;
            draw.handle = image.handle()?;
            self.images.push(image);
        }
        Ok(())
    }

    fn read(source: &str) -> Self {
        Self::read_at(source, 1.)
    }

    fn read_at(source: &str, scale: f64) -> Self {
        let mut fixture = Fixture::default();
        for row in source.lines() {
            let values: Vec<_> = row.split_whitespace().collect();
            let n = |i: usize| values[i].parse::<f64>().unwrap();
            let f = |i: usize| n(i) as f32;
            let color = |i: usize| u32::from_str_radix(values[i], 16).unwrap();
            let frame = || Frame {
                x: n(1),
                y: n(2),
                width: n(3),
                height: n(4),
            };
            let shape = || BoxShape {
                frame: frame(),
                radii: [f(5); 4],
                smooth: false,
            };
            let cmd = match values[0] {
                "quad" | "gradient" | "glass" => {
                    let gradient = (values[0] == "gradient").then(|| {
                        let start = fixture.stops.len() as u32;
                        for i in (10..values.len()).step_by(2) {
                            fixture.stops.push(ColorStop {
                                at: f(i),
                                color: color(i + 1),
                            });
                        }
                        Gradient {
                            angle: f(9),
                            stops: TableRange {
                                start,
                                count: fixture.stops.len() as u32 - start,
                            },
                        }
                    });
                    let q = Quad {
                        shape: shape(),
                        color: color(6),
                        border: f(7),
                        border_color: color(8),
                        gradient,
                    };
                    if values[0] == "glass" {
                        fixture.glass.push(Glass {
                            panel: q,
                            program: Default::default(),
                        });
                        Command::Glass(fixture.glass.len() as u32 - 1)
                    } else {
                        fixture.quads.push(q);
                        Command::Quad(fixture.quads.len() as u32 - 1)
                    }
                }
                "radial" | "conic" => {
                    let start = fixture.stops.len() as u32;
                    for i in (11..values.len()).step_by(2) {
                        fixture.stops.push(ColorStop {
                            at: f(i),
                            color: color(i + 1),
                        });
                    }
                    let gradient = Gradient {
                        angle: f(10),
                        stops: TableRange {
                            start,
                            count: fixture.stops.len() as u32 - start,
                        },
                    };
                    fixture.gradients.push(GradientPicture {
                        shape: shape(),
                        gradient,
                        center: [n(6), n(7)],
                        radius: (values[0] == "radial").then(|| [n(8), n(9)]),
                    });
                    Command::GradientPicture(fixture.gradients.len() as u32 - 1)
                }
                "edge" => {
                    let left = (8.5 + n(2) / 2048.) / scale;
                    let right = (20.5 + n(2) / 2048.) / scale;
                    let frame = Frame {
                        x: left,
                        y: 2. * n(1),
                        width: right - left,
                        height: 2.,
                    };
                    fixture.quads.push(Quad {
                        shape: BoxShape {
                            frame,
                            ..Default::default()
                        },
                        color: 0xffffffff,
                        ..Default::default()
                    });
                    Command::Quad(fixture.quads.len() as u32 - 1)
                }
                "text" => {
                    fixture.text_sources.push((
                        values[4].into(),
                        f(3),
                        values[5].into(),
                        color(6),
                        values[7].into(),
                        color(8),
                    ));
                    fixture.text.push(TextLine {
                        block: 0,
                        line: 0,
                        x: f(1),
                        baseline: f(2),
                        scale: 1.,
                        opacity: 1.,
                        tint: None,
                    });
                    Command::Text(fixture.text.len() as u32 - 1)
                }
                "picture" => {
                    fixture
                        .pixels
                        .push((6..10).flat_map(|i| color(i).to_be_bytes()).collect());
                    fixture.pictures.push(Picture {
                        handle: 0,
                        time: 0.,
                        shape: shape(),
                        image: frame(),
                        tint: 0,
                        opacity: 1.,
                        grows: 1.,
                    });
                    Command::Picture(fixture.pictures.len() as u32 - 1)
                }
                "shadow" => {
                    fixture.shadows.push(Shadow {
                        shape: shape(),
                        offset: [f(6), f(7)],
                        blur: f(8),
                        spread: 0.,
                        inset: false,
                        color: color(9),
                    });
                    Command::Shadow(fixture.shadows.len() as u32 - 1)
                }
                layer => {
                    fixture.layers.push(match layer {
                        "clip" => Layer::Clip(frame()),
                        "rounded" => Layer::RoundedClip(shape()),
                        "opacity" => Layer::Opacity(f(1)),
                        "blur" => Layer::Blur(f(1)),
                        "transform" => Layer::Transform(Affine {
                            a: n(1),
                            b: n(2),
                            c: n(3),
                            d: n(4),
                            tx: n(5),
                            ty: n(6),
                        }),
                        _ => panic!("unknown fixture command {layer}"),
                    });
                    Command::Group {
                        layer: fixture.layers.len() as u32 - 1,
                        children: values.last().unwrap().parse().unwrap(),
                    }
                }
            };
            fixture.commands.push(cmd);
        }
        fixture
    }
}

const PAINT: &str = include_str!("proof/pixels/paint.tsv");
const LAYERS: &str = include_str!("proof/pixels/layers.tsv");

thread_local! {
    static CAPTURE: RefCell<Fixture> = RefCell::new(Fixture::default());
    static ERROR: RefCell<Option<Error>> = const { RefCell::new(None) };
}

extern "C" fn frame(_: f32, _: f32, _: f32, _: f64) {
    CAPTURE.with_borrow_mut(|fixture| {
        if let Err(e) = fixture.prepare_resources() {
            ERROR.replace(Some(e));
            return;
        }
        let list = fixture.list();
        if let Err(e) = list
            .validate()
            .and_then(|()| Batch::new(list, false).draw(list.commands, 1.))
        {
            ERROR.replace(Some(e));
        }
    });
}

extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
extern "C" fn key(_: u32, _: u32, _: u32) {}
extern "C" fn step(_: u32) -> bool {
    false
}

#[test]
#[ignore = "requires the Swift oracle images from proof/pixels on the same graphics backend"]
fn swift_canvas_and_rust_batch_have_equal_rgba() {
    let directory =
        PathBuf::from(std::env::var_os("LOOM_SWIFT_RENDER_SHOTS").expect("Swift oracle directory"));
    let out = PathBuf::from(std::env::var_os("LOOM_RENDER_OUT").expect("Rust capture directory"));
    std::fs::create_dir_all(&out).unwrap();
    for (name, source) in [
        ("gradients", include_str!("proof/pixels/gradients.tsv")),
        ("edges", include_str!("proof/pixels/edges.tsv")),
        ("paint", PAINT),
        ("layers", LAYERS),
        ("resources", include_str!("proof/pixels/resources.tsv")),
    ] {
        for scale in [1., 1.5, 2.] {
            CAPTURE.replace(Fixture::read_at(source, scale as f64));
            let file = format!("{name}-{scale}.png");
            let path = out.join(&file);
            let cpath = char_p::new(path.to_str().unwrap());
            assert!(loom_host_capture(
                cpath.as_ref(),
                96.,
                72.,
                scale,
                frame,
                mouse,
                scroll,
                key,
                step
            ));
            assert_eq!(ERROR.take(), None);
            let reference = image::open(directory.join(file)).unwrap().into_rgba8();
            let candidate = image::open(&path).unwrap().into_rgba8();
            assert_eq!(reference.dimensions(), candidate.dimensions());
            let presented = presenter_tests::capture(source, scale);
            assert_eq!(presented.dimensions(), candidate.dimensions());
            let presentation_errors = presented
                .pixels()
                .zip(candidate.pixels())
                .filter(|(a, b)| a != b)
                .count();
            assert_eq!(presentation_errors, 0, "{name} at {scale}x after exposure");
            if name == "edges" {
                for row in source.lines().skip(1) {
                    let values: Vec<_> = row.split_whitespace().collect();
                    let top = 2. * values[1].parse::<f64>().unwrap();
                    let step = values[2].parse::<f64>().unwrap() / 2048.;
                    let scale = f64::from(scale);
                    let bounds = loom_render::geometry::Edges {
                        left: (8.5 + step) / scale,
                        right: (20.5 + step) / scale,
                        top,
                        bottom: top + 2.,
                    }
                    .device(scale, false);
                    let y = ((top + 1.) * scale) as u32;
                    let white: Vec<_> = (0..candidate.width())
                        .filter(|&x| candidate.get_pixel(x, y)[0] == 255)
                        .collect();
                    assert_eq!(white.first().copied(), Some(bounds.left as u32));
                    assert_eq!(white.last().map(|x| x + 1), Some(bounds.right as u32));
                }
            }
            let unequal = reference
                .pixels()
                .zip(candidate.pixels())
                .filter(|(a, b)| a != b)
                .count();
            assert_eq!(
                unequal,
                0,
                "{name} at {scale}x, {} pixels",
                reference.pixels().len()
            );
        }
    }
}

#[test]
fn idle_skips_validation_and_failed_builds_preserve_the_last_frame() {
    let mut presenter = Presenter::default();
    let fixture = Fixture::read(PAINT);
    let surface = Surface {
        width: 96.,
        height: 72.,
        scale: 2.,
        effects: false,
    };
    let revision = Revision {
        session: 1,
        display: 1,
        resources: 0,
    };
    assert_eq!(
        presenter.update(surface, revision, fixture.list()),
        Ok(Damage::Full)
    );
    let invalid = DisplayList {
        commands: &[Command::Quad(u32::MAX)],
        ..Default::default()
    };
    assert_eq!(
        presenter.update(surface, revision, invalid),
        Ok(Damage::None)
    );
    let changed = Revision {
        display: 2,
        ..revision
    };
    assert_eq!(
        presenter.update(surface, changed, invalid),
        Err(Error::Index)
    );
    assert_eq!(
        presenter.update(surface, changed, fixture.list()),
        Ok(Damage::None)
    );
    let missing = [TextLine {
        block: u32::MAX,
        line: 0,
        x: 0.,
        baseline: 10.,
        scale: 1.,
        opacity: 1.,
        tint: None,
    }];
    let list = DisplayList {
        commands: &[Command::Text(0)],
        text: &missing,
        ..Default::default()
    };
    assert_eq!(
        presenter.update(
            surface,
            Revision {
                display: 3,
                ..revision
            },
            list
        ),
        Err(Error::Resource)
    );
    presenter.invalidate();
    assert_eq!(
        presenter.update(surface, changed, fixture.list()),
        Ok(Damage::Full)
    );
}

thread_local! {
    static TIMES: RefCell<Vec<u128>> = const { RefCell::new(Vec::new()) };
}

extern "C" fn bench_frame(_: f32, _: f32, _: f32, _: f64) {
    CAPTURE.with_borrow(|fixture| {
        let started = std::time::Instant::now();
        let list = fixture.list();
        let result = list
            .validate()
            .and_then(|()| Batch::new(list, false).draw(list.commands, 1.));
        TIMES.with_borrow_mut(|times| times.push(started.elapsed().as_nanos()));
        if let Err(e) = result {
            ERROR.replace(Some(e));
        }
    });
}

extern "C" fn bench_step(index: u32) -> bool {
    index < 30
}

#[test]
#[ignore = "matched Release measurement with the Swift Canvas benchmark"]
fn release_quad_submission() {
    let out = PathBuf::from(std::env::var_os("LOOM_RENDER_OUT").expect("Rust capture directory"));
    let mut fixture = Fixture::default();
    for i in 0u32..4096 {
        let frame = Frame {
            x: f64::from(i % 92) + 0.25,
            y: f64::from((i / 92) % 68) + 0.5,
            width: 3.5,
            height: 2.25,
        };
        fixture.quads.push(Quad {
            shape: BoxShape {
                frame,
                ..Default::default()
            },
            color: i.wrapping_mul(2654435761) | 255,
            ..Default::default()
        });
        fixture.commands.push(Command::Quad(i));
    }
    CAPTURE.replace(fixture);
    std::fs::create_dir_all(&out).unwrap();
    let dest = out.join("bench.png");
    let path = char_p::new(dest.to_str().unwrap());
    assert!(loom_host_capture(
        path.as_ref(),
        96.,
        72.,
        1.,
        bench_frame,
        mouse,
        scroll,
        key,
        bench_step
    ));
    assert_eq!(ERROR.take(), None);
    let times = TIMES.take();
    assert!(times.len() >= 31);
    std::fs::write(
        out.join("ns.txt"),
        times
            .iter()
            .map(u128::to_string)
            .collect::<Vec<_>>()
            .join(" "),
    )
    .unwrap();
}

#[test]
fn moving_a_box_damages_old_and_new_device_pixels() {
    let mut fixture = Fixture::read("quad 10 11 4 3 0 ff0000ff 0 00000000");
    let surface = Surface {
        width: 40.,
        height: 40.,
        scale: 2.,
        effects: false,
    };
    let rev = Revision {
        session: 3,
        display: 0,
        resources: 0,
    };
    let mut p = Presenter::default();
    assert_eq!(p.update(surface, rev, fixture.list()), Ok(Damage::Full));
    fixture.quads[0].shape.frame.x = 20.;
    assert_eq!(
        p.update(surface, Revision { display: 1, ..rev }, fixture.list()),
        Ok(Damage::Pixels {
            left: 19,
            top: 21,
            right: 49,
            bottom: 29
        })
    );
    fixture.commands.clear();
    assert_eq!(
        p.update(surface, Revision { display: 2, ..rev }, fixture.list()),
        Ok(Damage::Pixels {
            left: 39,
            top: 21,
            right: 49,
            bottom: 29
        })
    );
}

#[test]
fn replaced_media_sessions_do_not_reuse_an_owned_picture() {
    crate::desktop::media::reset();
    let pixel = [12, 34, 56, 255];
    let prior = resources::DecodedPicture::rgba(1, 1, &pixel).unwrap();
    let slot = prior.handle().unwrap();
    crate::desktop::media::reset();
    let current = resources::DecodedPicture::rgba(1, 1, &pixel).unwrap();
    assert_eq!(current.handle(), Ok(slot));
    assert_eq!(prior.handle(), Err(Error::Resource));
    assert_eq!(prior.replace(1, 1, &pixel), Err(Error::Resource));
    drop(prior);
    assert_eq!(current.replace(1, 1, &pixel), Ok(()));
}
