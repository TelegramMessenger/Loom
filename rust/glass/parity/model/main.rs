#![forbid(unsafe_code)]

use model::{
    Capture, CaptureFormat, Foreground, NUMBER_NAMES, Number, PyramidPlan, Recipe, Snap, Style,
    flags, half_round, pack, pack_foreground, pack_rim, pack_tint, sdf_args, ycc_composite,
};
use std::fmt::Display;

fn emit(name: &str, values: impl IntoIterator<Item = impl Display>) {
    let line = values
        .into_iter()
        .map(|x| x.to_string())
        .collect::<Vec<_>>()
        .join(" ");
    println!("{name} {line}");
}

fn floats(name: &str, values: impl IntoIterator<Item = f32>) {
    emit(name, values.into_iter().map(f32::to_bits));
}

fn doubles(name: &str, values: impl IntoIterator<Item = f64>) {
    emit(name, values.into_iter().map(f64::to_bits));
}

fn capture(name: &str, value: Capture) {
    doubles(
        name,
        value
            .origin_points
            .into_iter()
            .chain([value.texels_per_point]),
    );
    emit(name, [value.width, value.height]);
}

fn next(rng: &mut u32) -> u32 {
    *rng = rng.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
    *rng
}

fn random(rng: &mut u32) -> f64 {
    f64::from(next(rng) >> 8) / 16_777_216.0
}

fn main() {
    let mut rng = 7;
    let half = [
        0.0,
        -0.0,
        0.1,
        -0.3,
        2049.0,
        2051.0,
        65504.0,
        65519.0,
        65520.0,
        1e-8,
        3e-8,
        1e-5,
        f32::MAX,
        -f32::MAX,
        f32::INFINITY,
        f32::NEG_INFINITY,
        f32::from_bits(0x7fc00020),
    ];
    floats("half", half.map(half_round));
    floats(
        "random-half",
        (0..4096).map(|_| half_round(f32::from_bits(next(&mut rng)))),
    );
    let widths = [
        0.0, 0.125, 40.0, 48.0, 60.0, 64.0, 96.0, 130.0, 131.0, 144.265, 144.282, 152.125, 152.141,
        153.484, 153.5, 156.734, 156.75, 160.0, 192.0, 600.0, 1600.0,
    ];
    for index in 0..240 {
        let width = widths
            .get(index)
            .copied()
            .unwrap_or_else(|| random(&mut rng) * 1800.0);
        let scale = [1.0, 2.0, 3.0, 4.0][index % 4];
        let dark = index & 1 != 0;
        let recipe = Recipe {
            dark,
            style: if index & 2 != 0 {
                Style::Clear
            } else {
                Style::Regular
            },
            key_window: index & 4 == 0,
            subdued: index & 8 != 0,
            interacting: index & 16 != 0,
            tint: Some(Recipe::system_blue_tint(
                dark,
                if index % 3 == 0 { 1.0 } else { 0.625 },
            )),
            ..Recipe::default()
        };
        let mut frames = vec![(
            [100.125, 75.625, width + 13.0, width],
            if index % 3 == 0 { 0.0 } else { 24.0 },
        )];
        if index % 5 == 0 {
            frames.extend((0..17).map(|k| {
                (
                    [120.0 + f64::from(k), 80.0, width + 32.0, width + 24.0],
                    12.0,
                )
            }));
        }
        let canvas = [2048.0, 1800.0];
        let mut scene = recipe.scene(
            canvas,
            scale,
            &frames,
            if index % 3 == 0 { 0.5 } else { 1.0 },
        );
        doubles("recipe", NUMBER_NAMES.map(|key| scene.inputs.named(key)));
        doubles(
            "scene",
            [scene.margin_width, scene.backdrop_scale, scene.smoothness]
                .into_iter()
                .chain(scene.union_frame()),
        );
        if index % 6 == 0 {
            scene = scene.offset([-0.75, 0.25], canvas);
        }
        scene.origin_px = [-13.5, 7.25];
        scene.shape_transform = Some([102.0, 75.0, 1.75, 0.625]);
        scene.elements[0].stretch = [1.5, 0.75];
        scene.elements[0].continuous = index % 3 != 0;
        scene.options.pyramid_covers_stretch = index % 2 == 0;
        scene.options.pyramid_y_up = index % 3 != 0;
        scene.options.pyramid_capture_format = [
            CaptureFormat::Auto,
            CaptureFormat::Byte,
            CaptureFormat::Half,
        ][index % 3];
        scene.options.pyramid_no_base_mip = (index % 3) as i32 - 1;
        scene.options.capture_snap =
            Snap::from_name(["down", "none", "nearest", "down8"][index % 4]);
        scene.options.target_gamma = if index % 2 == 0 { 2.2 } else { 1.0 };
        scene.options.headroom = 0.875 + random(&mut rng) * 3.0;
        use Number::*;
        if index % 3 == 0 {
            for key in [
                BlurRadius,
                BleedOpacity,
                ShadowOpacity,
                ShadowVibrancyContribution,
                BlurFillLightenOpacity,
                BlurFillDarkenOpacity,
                SdrShadowOpacity,
                AberrationAmount,
                AberrationAngle,
                MaxHeadroom,
                KeyFillHighlightSpread,
                KeyFillHighlightAngle,
                FaceColorMatrixWhite,
                RefractionOpacity,
            ] {
                scene.inputs.set(key, random(&mut rng) * 2.0 - 0.25);
            }
            scene.inputs.numbers[KeyFillHighlightSpreadSDR as usize] = None;
            scene.inputs.bleed_fill = Some([0.2, 0.3, 0.4, 0.5]);
        }
        if index % 11 == 0 {
            for key in [
                BlurRadius,
                BleedOpacity,
                ShadowOpacity,
                BlurFillLightenOpacity,
                BlurFillDarkenOpacity,
                BlurFillNormalOpacity,
            ] {
                scene.inputs.set(key, 0.0);
            }
        }
        let plan = PyramidPlan::new(&scene);
        doubles(
            "pyramid",
            [plan.c, plan.cpx, plan.radius_l0, plan.apron]
                .into_iter()
                .chain(plan.extent),
        );
        emit(
            "pyramid-bounds",
            [
                plan.window_texels,
                plan.cap_origin,
                plan.cap_size,
                plan.l0_origin,
                plan.dst0,
                plan.tex_coord_base(),
                plan.cap_origin_canvas(),
                plan.l0_origin_canvas(),
                plan.stored_size(),
                plan.pyramid_bounds(),
            ]
            .into_iter()
            .flatten(),
        );
        emit(
            "pyramid-choices",
            [plan.mips, plan.n_top, plan.grid].into_iter().chain(
                [
                    plan.downsample_capture,
                    plan.y_up,
                    plan.no_base_mip,
                    plan.capture_half,
                    plan.skips_pyramid(),
                    plan.capture_lossy_by_rule(),
                    plan.pyramid_lossy_by_rule(),
                ]
                .map(i64::from),
            ),
        );
        capture("capture", Capture::from_scene(&scene));
        capture("geometry", plan.geometry());
        let sdf = sdf_args(scene.elements[0]);
        floats("sdf", sdf.arg.into_iter().chain(sdf.tr).chain(sdf.arg2));
        floats(
            "uniforms",
            pack(&scene, plan.geometry()).expect("сцена содержит стекло"),
        );
        floats(
            "rim",
            pack_rim(
                scene.rim.expect("рецепт содержит контур"),
                -0.25,
                scene.options.target_gamma,
            ),
        );
        floats(
            "tint",
            pack_tint(
                scene.tint.expect("рецепт содержит оттенок"),
                scene.options.target_gamma,
                index % 2 == 0,
            ),
        );
        if let Some(fill) = scene.content_fill {
            floats("content", pack_tint(fill, 1.0, false));
        }
        let mut foreground = [
            Foreground::default(),
            Foreground::content_lensing(),
            Foreground::none(),
        ][index % 3];
        foreground.edge_opacity_start = random(&mut rng) * 2.0 - 0.5;
        foreground.edge_opacity_end = random(&mut rng) * 2.0 - 0.5;
        floats(
            "foreground",
            pack_foreground(
                foreground,
                scale,
                plan.geometry().width,
                plan.geometry().height,
            ),
        );
        emit("offscreen", Foreground::content_offscreen(frames[0].0));
        let matrix = ycc_composite(
            random(&mut rng),
            random(&mut rng),
            random(&mut rng) * 2.0,
            scene.inputs.face_fill,
        );
        doubles("matrix", matrix.into_iter().flatten());
        println!("variant {}", flags(&scene.inputs).name());
    }
}
