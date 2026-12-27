#![forbid(unsafe_code)]

use loom_render::{Frame, scene_lens::program};
use loom_runtime::display::GlassStyle;

#[test]
fn window_glass_uses_the_device_scale_and_rejects_invalid_panels() {
    let viewport = Frame {
        width: 380.,
        height: 440.,
        ..Frame::default()
    };
    let frame = Frame {
        x: 16.,
        y: 16.,
        width: 36.,
        height: 36.,
    };
    let style = GlassStyle {
        lens: true,
        baked: false,
        dark: true,
        follows_system: true,
        radius: Some(18.),
        tint: None,
        strength: 0.3,
        border: true,
        shadow: true,
        force_blur: false,
        custom_tint: false,
        clip: true,
        clear: false,
    };
    let encode = |style, frame, scale| program(style, None, frame, 18., viewport, scale, false, 1.);
    let first = encode(style, frame, 1.).unwrap();
    assert!(!first.is_empty());
    assert_ne!(first, encode(style, frame, 2.).unwrap());
    assert!(
        encode(
            GlassStyle {
                lens: false,
                ..style
            },
            frame,
            2.
        )
        .is_none()
    );
    for bad in [0., -1., f64::NAN, f64::INFINITY, f64::MAX] {
        assert!(encode(style, frame, bad).is_none());
        assert!(
            encode(
                style,
                Frame {
                    width: bad,
                    ..frame
                },
                1.
            )
            .is_none()
        );
    }
}
