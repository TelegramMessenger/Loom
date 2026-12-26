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

#[test]
fn borrowed_partial_pass_between_pooled_frames_preserves_neighboring_bands() {
    use loom_raster_3d::Fragment;
    use loom_raster_3d::scene::BAND_HEIGHT;

    let (width, height) = (79, 7 * BAND_HEIGHT + 1);
    let bands = height.div_ceil(BAND_HEIGHT);
    let drawn = 1..bands - 1;
    let rows = drawn.start * BAND_HEIGHT..drawn.end * BAND_HEIGHT;
    let bytes = rows.start * width * 4..rows.end * width * 4;
    let pixels = rows.start * width..rows.end * width;
    let submit = |raster: &mut SceneRaster, background, depth: [f32; 3], color: [u32; 3]| {
        let view = View {
            background,
            ..View::default()
        };
        raster.begin(view, width, height).unwrap();
        let vertices = [
            [-0.92, -1.4, depth[0]],
            [0.82, -1.2, depth[1]],
            [-0.28, 1.3, depth[2]],
        ];
        let vertices = std::array::from_fn::<_, 3, _>(|i| MeshVertex {
            position: vertices[i],
            normal: 0x007f_0000,
            color: color[i],
        });
        assert!(
            raster
                .add(Instance {
                    mesh: Mesh {
                        vertices: &vertices,
                        indices: &[0, 1, 2],
                    },
                    transform: IDENTITY,
                    color: 0xffff_ffff,
                    surface: Surface::default(),
                })
                .unwrap()
        );
    };
    let bits = |depth: &[f32]| {
        depth
            .iter()
            .map(|value| value.to_bits())
            .collect::<Vec<_>>()
    };
    let mut reused = SceneRaster::default();
    let mut fresh = SceneRaster::default();
    let pooled = NonZeroUsize::new(6);
    let single = NonZeroUsize::new(1);

    for raster in [&mut reused, &mut fresh] {
        submit(raster, 0xff40_2010, [0.7; 3], [0xff00_00ff; 3]);
    }
    let initial = reused.finish(pooled).unwrap();
    let reference = fresh.finish(single).unwrap();
    assert_eq!(initial.rgba(), reference.rgba());
    assert_eq!(bits(initial.depth()), bits(reference.depth()));
    let mut expected_rgba = reference.rgba().to_vec();
    let mut expected_depth = bits(reference.depth());

    let colors = [[10, 90, 200, 255], [130, 25, 81, 255]];
    let palette = &colors;
    let shade = |fragment: Fragment| palette[fragment.pixel[0] % palette.len()];
    fresh = SceneRaster::default();
    for raster in [&mut reused, &mut fresh] {
        submit(raster, 0xff10_4030, [0.2; 3], [0xffff_ffff; 3]);
    }
    let full = fresh.finish_bands(0..bands, single, shade).unwrap();
    assert_ne!(&expected_rgba[bytes.clone()], &full.rgba()[bytes.clone()]);
    assert_ne!(
        &expected_depth[pixels.clone()],
        &bits(&full.depth()[pixels.clone()])
    );
    expected_rgba[bytes.clone()].copy_from_slice(&full.rgba()[bytes]);
    expected_depth[pixels.clone()].copy_from_slice(&bits(&full.depth()[pixels]));

    let partial = reused.finish_bands(drawn, pooled, shade).unwrap();
    assert_eq!(partial.rgba(), expected_rgba);
    assert_eq!(bits(partial.depth()), expected_depth);

    let gradient = [0xff00_00ff, 0xff00_ff00, 0xffff_0000];
    fresh = SceneRaster::default();
    for raster in [&mut reused, &mut fresh] {
        submit(raster, 0x8000_00ff, [0.55, 0.35, -0.25], gradient);
    }
    let final_frame = reused.finish(pooled).unwrap();
    let reference = fresh.finish(single).unwrap();
    assert!(
        reference.depth()[(height - 1) * width..]
            .iter()
            .any(|&depth| depth < 1.0)
    );
    assert_eq!(final_frame.rgba(), reference.rgba());
    assert_eq!(bits(final_frame.depth()), bits(reference.depth()));
}
