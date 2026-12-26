#![forbid(unsafe_code)]

use loom_raster_3d::scene::IDENTITY;
use loom_raster_3d::{Image, Instance, Mesh, MeshVertex, RenderError, SceneRaster, Surface, View};
use std::num::NonZeroUsize;

fn render(
    raster: &mut SceneRaster,
    size: [usize; 2],
    workers: usize,
    background: u32,
    color: Option<u32>,
) -> &Image {
    let view = View {
        background,
        ..View::default()
    };
    raster.begin(view, size[0], size[1]).unwrap();

    if let Some(color) = color {
        for (offset, depth, tint) in [(-0.1, 0.7, color), (0.22, 0.25, 0xffff_ffff)] {
            let vertices = [
                [-0.83 + offset, -0.95, depth],
                [0.79 + offset, -0.89, depth],
                [-0.16 + offset, 0.93, depth],
            ]
            .map(|position| MeshVertex {
                position,
                normal: 0x007f_0000,
                color: 0xffff_ffff,
            });
            assert!(
                raster
                    .add(Instance {
                        mesh: Mesh {
                            vertices: &vertices,
                            indices: &[0, 1, 2],
                        },
                        transform: IDENTITY,
                        color: tint,
                        surface: Surface::default(),
                    })
                    .unwrap()
            );
        }
    }

    raster.finish(NonZeroUsize::new(workers)).unwrap()
}

fn check_frame(
    reused: &mut SceneRaster,
    size: [usize; 2],
    workers: usize,
    background: u32,
    color: Option<u32>,
) {
    let mut fresh = SceneRaster::default();
    let expected = render(&mut fresh, size, 1, background, color);
    let actual = render(reused, size, workers, background, color);
    let label = format!("{size:?}, {workers}, {background:#010x}, {color:?}");

    assert_eq!([actual.width(), actual.height()], size, "{label}");
    assert_eq!(actual.rgba().len(), size[0] * size[1] * 4, "{label}");
    assert_eq!(actual.depth().len(), size[0] * size[1], "{label}");
    assert_eq!(
        actual
            .rgba()
            .iter()
            .zip(expected.rgba())
            .position(|(actual, expected)| actual != expected),
        None,
        "RGBA: {label}"
    );
    assert_eq!(
        actual
            .depth()
            .iter()
            .zip(expected.depth())
            .position(|(actual, expected)| actual.to_bits() != expected.to_bits()),
        None,
        "depth: {label}"
    );
    assert_eq!(
        actual.depth().iter().any(|&depth| depth < 1.0),
        color.is_some(),
        "{label}"
    );
    if color.is_none() {
        assert!(
            actual
                .rgba()
                .as_chunks::<4>()
                .0
                .iter()
                .all(|&pixel| pixel == [128, 0, 0, 128]),
            "{label}"
        );
    }
}

#[test]
fn reuse_across_sizes_worker_counts_empty_frame_and_release() {
    let mut reused = SceneRaster::default();
    let red = Some(0xff00_00ff);
    let green = Some(0xff00_ff00);

    for (size, workers, background, color) in [
        ([47, 48], 1, 0, red),
        ([83, 99], 6, 0xff40_2010, green),
        ([31, 35], 2, 0x8000_00ff, red),
        ([83, 99], 6, 0, green),
        ([83, 99], 6, 0x8000_00ff, None),
        ([83, 99], 1, 0, red),
    ] {
        check_frame(&mut reused, size, workers, background, color);
    }

    reused.release();
    assert_eq!(
        reused.finish(NonZeroUsize::new(6)).unwrap_err(),
        RenderError::FrameNotStarted
    );

    check_frame(&mut reused, [65, 97], 6, 0xff10_2040, green);
    check_frame(&mut reused, [33, 17], 2, 0, red);
    check_frame(&mut reused, [33, 17], 1, 0xff20_1000, green);
}
