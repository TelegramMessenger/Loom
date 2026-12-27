#![forbid(unsafe_code)]

use loom_render::{Frame, geometry::Affine};

#[test]
fn swift_projected_bounds_agree_bit_for_bit() {
    for (index, row) in include_str!("affine.txt").lines().enumerate() {
        let v: Vec<_> = row
            .split_whitespace()
            .map(|s| f64::from_bits(u64::from_str_radix(s, 16).unwrap()))
            .collect();
        assert_eq!(v.len(), 14);
        let transform = Affine {
            a: v[0],
            b: v[1],
            c: v[2],
            d: v[3],
            tx: v[4],
            ty: v[5],
        };
        let bounds = transform.bounds(Frame {
            x: v[6],
            y: v[7],
            width: v[8],
            height: v[9],
        });
        assert_eq!(
            [bounds.x, bounds.y, bounds.width, bounds.height].map(f64::to_bits),
            [v[10], v[11], v[12], v[13]].map(f64::to_bits),
            "Swift fixture {index}"
        );
    }
    assert_eq!(include_str!("affine.txt").lines().count(), 206);
}

#[test]
fn moving_growing_or_fading_a_gradient_keeps_its_picture() {
    use loom_render::{
        TableRange,
        list::{BoxShape, Gradient, GradientPicture},
    };
    fn shape(width: f64, height: f64, t: Affine, alpha: f64) -> [f32; 10] {
        let p = GradientPicture {
            shape: BoxShape {
                frame: Frame {
                    x: 0.,
                    y: 0.,
                    width,
                    height,
                },
                ..Default::default()
            },
            gradient: Gradient {
                angle: 0.,
                stops: TableRange { start: 0, count: 0 },
            },
            center: [0.46 * width / width, 0.43],
            radius: Some([0.52 * width / width, 0.51]),
        }
        .placement(t, alpha)
        .unwrap();
        assert_eq!(p.opacity, alpha as f32);
        assert!(!p.transformed);
        let [a, b, c, d, x, y] = p.local;
        [
            p.center[0],
            p.center[1],
            p.radius[0],
            p.radius[1],
            a,
            b,
            c,
            d,
            x,
            y,
        ]
    }
    let still = shape(300., 200., Affine::IDENTITY, 1.);
    assert_eq!(
        still,
        [0.46_f64, 0.43, 0.52, 0.51, 1., 0., 0., 1., 0., 0.]
            .map(|v| ((v * 1_048_576.).round() / 1_048_576.) as f32)
    );
    for step in 1..=40 {
        let part = f64::from(step) / 7.;
        let translate = |tx, ty| Affine {
            tx,
            ty,
            ..Affine::IDENTITY
        };
        assert_eq!(
            shape(300., 200., translate(part * 13., -part * 31.), 1.),
            still
        );
        assert_eq!(
            shape(
                300. + part * 9.,
                200. - part * 3.,
                translate(part, part),
                1.
            ),
            still
        );
        assert_eq!(
            shape(
                300.,
                200.,
                Affine {
                    a: 1. + part / 10.,
                    d: 1. + part / 10.,
                    tx: part,
                    ..Affine::IDENTITY
                },
                1. / part
            ),
            still
        );
    }
    assert!(
        Affine {
            d: 0.,
            ..Affine::IDENTITY
        }
        .inverse()
        .is_none()
    );
}

#[test]
fn slice_edges_lie_on_whole_pixels_of_the_screen() {
    let t = Affine {
        tx: 0.25,
        ty: 0.5,
        ..Affine::IDENTITY
    };
    for (scale, x, y) in [(1., 3., 6.), (1.5, 5., 8.), (2., 7., 11.)] {
        assert_eq!(
            t.snapped(3., 5., scale),
            (x / scale - 0.25, y / scale - 0.5)
        );
    }
    let (sin, cos) = 0.3_f64.sin_cos();
    let turn = Affine {
        a: cos,
        b: sin,
        c: -sin,
        d: cos,
        ..Affine::IDENTITY
    };
    assert_eq!(turn.snapped(3., 5., 2.), (3., 5.));
}

#[test]
fn clipped_gradient_picture_intersects_rounded_clips_and_keeps_uv_mapping() {
    use loom_render::{
        TableRange,
        clip::RoundedRect,
        list::{BoxShape, Gradient, GradientPicture},
    };
    let picture = GradientPicture {
        shape: BoxShape {
            frame: Frame {
                x: 50.,
                y: -20.,
                width: 100.,
                height: 100.,
            },
            ..Default::default()
        },
        gradient: Gradient {
            angle: 0.,
            stops: TableRange { start: 0, count: 0 },
        },
        center: [0.5, 0.5],
        radius: Some([0.5, 0.5]),
    };
    let clip = RoundedRect::pixels(
        BoxShape {
            frame: Frame {
                x: 0.,
                y: 0.,
                width: 120.,
                height: 120.,
            },
            radii: [19.; 4],
            smooth: false,
        },
        2.,
    );
    let placed = picture
        .clipped_placement(Affine::IDENTITY, 1., &[clip], 2.)
        .unwrap();
    assert_eq!(
        placed.area,
        Frame {
            x: 50.,
            y: 0.,
            width: 70.,
            height: 80.,
        }
    );
    assert_eq!(placed.clip, [0., 19., 0., 0.]);
    assert_eq!(placed.corners, [0.; 4]);
    assert_eq!(placed.size, [100., 100.]);
    let [a, b, c, d, tx, ty] = placed.local;
    assert!((a - 0.7).abs() < 1e-5);
    assert_eq!(b, 0.);
    assert_eq!(c, 0.);
    assert!((d - 0.8).abs() < 1e-5);
    assert_eq!(tx, 0.);
    assert!((ty - 0.2).abs() < 1e-5);
    let outside = RoundedRect::pixels(
        BoxShape {
            frame: Frame {
                x: 200.,
                y: 0.,
                width: 40.,
                height: 40.,
            },
            radii: [8.; 4],
            smooth: false,
        },
        1.,
    );
    assert!(
        picture
            .clipped_placement(Affine::IDENTITY, 1., &[outside], 1.)
            .is_none()
    );
}
