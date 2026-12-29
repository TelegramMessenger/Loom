use loom_svg::{Content, Limits, compile, vector::Gradient};

const STOPS: &str = "<stop stop-color='red'/><stop offset='1' stop-color='blue'/>";

fn gradient(definitions: &str, limits: &Limits) -> Content {
    let source = format!(
        "<svg viewBox='0 0 100 50'>{definitions}<rect width='9' height='9' fill='url(#g)'/></svg>"
    );
    let result = compile(&source, limits).unwrap();
    assert!(result.warnings.is_empty(), "{:?}", result.warnings);
    assert!(!result.vector.gradients.is_empty());
    result.vector
}

fn transform(vector: &Content) -> [f32; 6] {
    let first = &vector.gradients[0];
    let start = usize::try_from(first.transform).unwrap() * 6;
    vector.transforms[start..start + 6].try_into().unwrap()
}

#[test]
fn geometry_only_comes_from_a_gradient_of_the_same_kind() {
    let line = gradient(
        &format!(
            "<radialGradient id='a' y2='1' spreadMethod='reflect'>{STOPS}</radialGradient><linearGradient id='g' href='#a' x2='.7'/>"
        ),
        &Limits::APP,
    );
    assert_eq!(line.gradients[0].coords, [0.0, 0.0, 0.7, 0.0]);
    assert_eq!(line.gradients[0].spread, 1);

    let circle = gradient(
        &format!(
            "<linearGradient id='a' cx='1'>{STOPS}</linearGradient><radialGradient id='g' href='#a'/>"
        ),
        &Limits::APP,
    );
    assert_eq!(circle.gradients[0].coords, [0.5, 0.5, 0.5, 0.5, 0.5, 0.0]);

    let through = gradient(
        &format!(
            "<linearGradient id='a' x2='.25'>{STOPS}</linearGradient><radialGradient id='b' href='#a' x2='.5'/><linearGradient id='g' href='#b'/>"
        ),
        &Limits::APP,
    );
    assert_eq!(through.gradients[0].coords, [0.0, 0.0, 0.25, 0.0]);
}

#[test]
fn an_invalid_value_leaves_the_linked_one() {
    let upright = format!(
        "<linearGradient id='a' x2='0' y2='1' gradientTransform='rotate(90)'>{STOPS}</linearGradient>"
    );
    for value in ["none", "invalid", "rotate(", "scale(1 2 3)"] {
        let vector = gradient(
            &format!(
                "{upright}<linearGradient id='g' href='#a' x2='wide' y2='nan' gradientTransform='{value}'/>"
            ),
            &Limits::APP,
        );
        assert_eq!(vector.gradients[0].coords, [0.0, 0.0, 0.0, 1.0], "{value}");
        assert!((transform(&vector)[1] - 1.0).abs() <= 1e-6, "{value}");
    }
    let empty = gradient(
        &format!("{upright}<linearGradient id='g' href='#a' gradientTransform=''/>"),
        &Limits::APP,
    );
    assert_eq!(empty.gradients[0].transform, -1);
}

#[test]
fn transform_origin_moves_the_gradient_transform() {
    for (units, origin, x, y) in [
        ("objectBoundingBox", ".5 .5", -0.5, -0.5),
        ("objectBoundingBox", "center", -0.5, -0.5),
        ("userSpaceOnUse", "center", -50.0, -25.0),
        ("userSpaceOnUse", "10% 10px", -10.0, -10.0),
    ] {
        let vector = gradient(
            &format!(
                "<linearGradient id='g' gradientUnits='{units}' gradientTransform='scale(2)' transform-origin='{origin}'>{STOPS}</linearGradient>"
            ),
            &Limits::APP,
        );
        assert_eq!(
            transform(&vector),
            [2.0, 0.0, 0.0, 2.0, x, y],
            "{units} {origin}"
        );
    }
    let linked = gradient(
        &format!(
            "<linearGradient id='a' gradientTransform='scale(2)'>{STOPS}</linearGradient><linearGradient id='g' href='#a' transform-origin='center'/>"
        ),
        &Limits::APP,
    );
    assert_eq!(transform(&linked), [2.0, 0.0, 0.0, 2.0, 0.0, 0.0]);
}

#[test]
fn inherited_stop_color_comes_from_the_gradient() {
    for (definition, last) in [
        (
            "<linearGradient id='g' stop-color='green'><stop stop-color='red'/><stop offset='1' stop-color='inherit'/></linearGradient>",
            0x0080_00ff,
        ),
        (
            "<g stop-color='green'><linearGradient id='g' stop-color='inherit'><stop stop-color='red'/><stop offset='1' style='stop-color:inherit'/></linearGradient></g>",
            0x0080_00ff,
        ),
        (
            "<g stop-color='green'><linearGradient id='g'><stop stop-color='red'/><stop offset='1' stop-color='inherit'/></linearGradient></g>",
            0x0000_00ff,
        ),
    ] {
        assert_eq!(
            gradient(definition, &Limits::APP).gradients[0].colors,
            [0xff00_00ff, last],
        );
    }
}

#[test]
fn current_color_of_a_stop_is_the_color_of_the_drawing() {
    let stops = "<stop stop-color='currentColor'/><stop offset='1' color='lime' stop-color='currentColor'/>";
    let colored = gradient(
        &format!("<g color='red'><linearGradient id='g'>{stops}</linearGradient></g>"),
        &Limits::APP,
    );
    assert_eq!(colored.gradients[0].colors, [0xff00_00ff, 0x00ff_00ff]);

    let plain = compile(
        &format!("<svg viewBox='0 0 9 9'><linearGradient id='g'>{stops}</linearGradient><rect width='9' height='9' fill='url(#g)'/></svg>"),
        &Limits::APP,
    )
    .unwrap();
    assert_eq!(plain.vector.gradients[0].colors, [0x0000_00ff, 0x00ff_00ff]);
    assert_eq!(
        plain.warnings,
        ["currentColor in gradient stops draws black without a color in the drawing"],
    );
}

fn sampled_color(gradient: &Gradient, offset: f32) -> [f32; 4] {
    let next = gradient
        .offsets
        .iter()
        .position(|&stop| stop >= offset)
        .unwrap();
    let previous = next.saturating_sub(1);
    let span = gradient.offsets[next] - gradient.offsets[previous];
    let t = if span > 0.0 {
        (offset - gradient.offsets[previous]) / span
    } else {
        0.0
    };
    [24, 16, 8, 0].map(|shift| {
        let first = ((gradient.colors[previous] >> shift) & 0xff) as f32;
        let second = ((gradient.colors[next] >> shift) & 0xff) as f32;
        first * (1.0 - t) + second * t
    })
}

fn encode_srgb(value: f64) -> f32 {
    let encoded = if value <= 0.0031308 {
        value * 12.92
    } else {
        1.055 * value.powf(1.0 / 2.4) - 0.055
    };
    (encoded * 255.0) as f32
}

#[test]
fn linear_rgb_adds_stops_along_the_curve() {
    let wide = "<stop stop-color='red' stop-opacity='.5'/><stop offset='1' stop-color='lime'/>";
    let vector = gradient(
        &format!(
            "<defs color-interpolation='linearRGB'><linearGradient id='g'>{wide}</linearGradient></defs>"
        ),
        &Limits::APP,
    );
    assert_eq!(vector.validate(&Limits::APP), Ok(()));
    let ramp = &vector.gradients[0];
    assert!(ramp.offsets.is_sorted());
    for step in 0..=100 {
        let t = f64::from(step) / 100.0;
        let exact = [
            encode_srgb(1.0 - t),
            encode_srgb(t),
            0.0,
            (128.0 + 127.0 * t) as f32,
        ];
        for (drawn, exact) in sampled_color(ramp, t as f32).into_iter().zip(exact) {
            assert!(
                (drawn - exact).abs() <= 4.0,
                "step {step}: {drawn} vs {exact}"
            );
        }
    }

    for (definition, limits, count) in [
        (format!("<linearGradient id='g' color-interpolation='linearRGB'>{wide}</linearGradient>"), &Limits::SKIN_ICON, 16),
        (format!("<g color-interpolation='linearRGB'><linearGradient id='g' color-interpolation='sRGB'>{wide}</linearGradient></g>"), &Limits::APP, 2),
        ("<linearGradient id='g' color-interpolation='linearRGB'><stop stop-color='red'/><stop offset='.5' stop-color='red'/><stop offset='.5' stop-color='lime'/><stop offset='1' stop-color='lime'/></linearGradient>".to_owned(), &Limits::APP, 4),
    ] {
        assert_eq!(gradient(&definition, limits).gradients[0].offsets.len(), count);
    }
}
