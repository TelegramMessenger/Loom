use crate::{desktop_input::Screen, picture::Picture, pointer::surface};

const PLATE: &str = r#"Rect().fill("red").frame(width: 80, height: 20).shadow(radius: 6, y: 8)"#;
const DEEP: &str = r##"ZStack { Rect().fill("#0000ff").frame(width: 120, height: 100) ZStack { Rect().fill("#ff0000").frame(width: 80, height: 60).blend("multiply") }.rotation3D(30, axis: "y") }"##;
const TURN: &str = r#".rotation3D(30, axis: "y")"#;

fn page(source: &str, width: f64, height: f64, scale: f32) -> Picture {
    Screen::open(source, surface(width, height)).picture_at(scale)
}

fn scaled(body: &str, scale: f32) -> Picture {
    page(&format!("ZStack {{ {body} }}.fillWidth().fillHeight()"), 160., 120., scale)
}

fn shot(body: &str) -> Picture {
    scaled(body, 2.)
}

fn rgb(picture: &Picture, x: usize, y: usize) -> [u8; 3] {
    let [b, g, r, _] = picture.pixels[y * picture.width + x];
    [r, g, b]
}

fn color(body: &str, x: f64, y: f64) -> [u8; 3] {
    let picture = shot(body);
    let scale = picture.width as f64 / 160.;
    rgb(&picture, (x * scale) as usize, (y * scale) as usize)
}

fn sides(picture: &Picture) -> (usize, usize) {
    let height = picture.pixels.len() / picture.width;
    let is_red = |x: usize, y: usize| {
        let [r, g, b] = rgb(picture, x, y).map(i32::from);
        r > g + 40 && r > b + 40
    };
    let heights: Vec<usize> =
        (0..picture.width).map(|x| (0..height).filter(|&y| is_red(x, y)).count()).filter(|&count| count > 0).collect();
    assert!(heights.len() > 10, "nothing red: {heights:?}");
    (heights[2], heights[heights.len() - 3])
}

fn halves(stack: &str, colors: [&str; 2]) -> Picture {
    let rects: Vec<String> = colors.iter().map(|color| format!(r#"Rect().fill("{color}").frame(width: 40, height: 40)"#)).collect();
    shot(&format!("{stack}(spacing: 0) {{ {} }}", rects.join(" ")))
}

#[test]
fn a_gradient_turns_with_its_view() {
    let gradient = r##"Rect().gradient(colors: ["#ff0000", "#ff0000", "#0000ff", "#0000ff"], stops: [0, 0.5, 0.5, 1], angle: 0).frame(width: 80, height: 40)"##;
    let reversed = halves("HStack", ["#0000ff", "#ff0000"]);
    for half in [".rotation(180)", ".scale(x: -1, y: 1)", ".transform(matrix: [-1, 0, 0, -1, 0, 0])"] {
        assert_eq!(shot(&format!("{gradient}{half}")), reversed, "{half}");
    }
    assert_eq!(shot(&format!("{gradient}.rotation(90)")), halves("VStack", ["#ff0000", "#0000ff"]));
}

#[test]
fn a_view_with_depth_is_a_trapezoid() {
    let turn = 45f64.to_radians();
    for (axis, blend) in [("x", ""), ("y", ""), ("y", r#".blend("multiply")"#)] {
        let picture = shot(&format!(
            r##"Rect().fill("#ffffff") Rect().fill("#ff0000").frame(width: 80, height: 60){blend}.rotation3D(45, axis: "{axis}", perspective: 120)"##
        ));
        let scale = picture.width as f64 / 160.;
        for (x, y) in [(-40., -30.), (40., -30.), (40., 30.), (-40., 30.)] {
            for (inside, reach) in [(true, 0.94), (false, 1.06)] {
                let (x, y): (f64, f64) = (x * reach, y * reach);
                let place = if axis == "x" {
                    let depth = 1. - y * turn.sin() / 120.;
                    (x / depth, y * turn.cos() / depth)
                } else {
                    let depth = 1. + x * turn.sin() / 120.;
                    (x * turn.cos() / depth, y / depth)
                };
                let [r, g, _] = rgb(&picture, ((place.0 + 80.) * scale) as usize, ((place.1 + 60.) * scale) as usize);
                assert_eq!(r > 200 && g < 60, inside, "{axis}{blend} {x} {y} {inside}");
            }
        }
    }
}

#[test]
fn a_deep_view_is_drawn_where_it_reaches_the_window() {
    let view = r##"Rect().fill("#ff0000").frame(width: 200, height: 100).offset(x: 230).rotation3D(60, axis: "y", perspective: 120)"##;
    assert_eq!(color(view, 156., 60.), [255, 0, 0]);
}

#[test]
fn a_view_behind_the_eye_is_not_drawn() {
    for slope in ["0.0000001", "0"] {
        let behind = format!("[1, 0, 0, {slope}, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, -1]");
        assert_eq!(
            shot(&format!(r##"Rect().fill("#ff0000").frame(width: 80, height: 60).transform(matrix: {behind})"##)),
            shot("Rect().frame(width: 80, height: 60)"),
            "{slope}"
        );
    }
}

#[test]
fn a_blend_stays_in_a_view_with_depth() {
    let views = r##"ZStack { Rect().fill("#0000ff").frame(width: 120, height: 100) Rect().fill("#ff0000").frame(width: 80, height: 60).blend("multiply").rotation3D(30, axis: "y") }"##;
    assert_eq!(color(views, 80., 60.), [0, 0, 0]);
    assert_eq!(color(DEEP, 80., 60.), [0, 0, 0]);
    let nested = DEEP
        .replace(" ZStack { Rect()", " ZStack { ZStack { Rect()")
        .replace(TURN, r#".rotation3D(20, axis: "y") }.rotation3D(10, axis: "y")"#);
    assert_eq!(color(&nested, 80., 60.), [0, 0, 0]);
    let stretched = DEEP.replace(TURN, ".transform(matrix: [0.8, 0, 0, 0.002, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])");
    assert_eq!(color(&stretched, 80., 60.), [0, 0, 0]);
}

#[test]
fn a_cube_face_is_a_trapezoid() {
    let faces = ["#ff0000", "#0000ff"].map(|color| format!(r#"Rect().fill("{color}").frame(width: 130, height: 90)"#)).join(" ");
    let cube = format!(r#"ZStack {{ {faces} }}.frame(width: 130, height: 90).cube(progress: 0.5, direction: "right", settle: false)"#);
    let (left, right) = sides(&scaled(&cube, 4.));
    assert!(left.abs_diff(right) > 6, "{left} {right}");
}

#[test]
fn a_view_without_width_or_height_shows_its_children_as_a_trapezoid() {
    for size in ["width: 80, height: 60", "width: 0, height: 60", "width: 80, height: 0", "width: 0, height: 0"] {
        let view = format!(
            r##"ZStack {{ Rect().fill("#ff0000").frame(width: 80, height: 60) }}.frame({size}).rotation3D(45, axis: "y", perspective: 120)"##
        );
        let (left, right) = sides(&shot(&view));
        assert!(left.abs_diff(right) > 4, "{size}: {left} {right}");
    }
}

#[test]
fn a_child_near_the_eye_leaves_its_parent_a_trapezoid() {
    let child = r##"Rect().fill("#0000ff").frame(width: 80, height: 10).rotation3D(80, axis: "y", perspective: 30)"##;
    let parent = format!(
        r##"ZStack {{ Rect().fill("#ff0000").frame(width: 80, height: 60) {child} }}.frame(width: 80, height: 60).rotation3D(45, axis: "y", perspective: 120)"##
    );
    assert_eq!(color(&parent, 100., 60.), [255, 0, 0]);
    assert!(color(&parent, 106., 60.)[1] > 200);
}

#[test]
fn a_shadow_turns_with_its_view() {
    assert_ne!(shot(&format!("{PLATE}.rotation(180)")), shot(PLATE));
    assert_ne!(
        shot(&format!("ZStack {{ {PLATE} }}.rotation(30)")),
        shot(r#"Rect().fill("red").frame(width: 80, height: 20).rotation(30)"#)
    );
}

#[test]
fn a_shadow_follows_each_corner() {
    let shadow = |corners: &str, x: i32, y: i32| {
        let source = format!(
            "ZStack(alignment: .topLeading) {{ Rect().fill(.white).frame(width: 200, height: 200){corners}.shadow(color: .black, radius: 6, opacity: 0.8).offset(x: {x}, y: {y}) }}.frame(width: 60, height: 60)"
        );
        page(&source, 60., 60., 2.)
    };
    for (corner, x, y) in [("topLeading", 20, 20), ("topTrailing", -160, 20), ("bottomLeading", 20, -160), ("bottomTrailing", -160, -160)] {
        let round = shadow(&format!(".cornerRadius({corner}: 24)"), x, y);
        assert_eq!(round, shadow(".cornerRadius(24)", x, y), "{corner}");
        assert_ne!(round, shadow("", x, y), "{corner}");
    }
    assert_eq!(shadow(".cornerRadius(topTrailing: 24).scaleX(-1)", 20, 20), shadow(".cornerRadius(24).scaleX(-1)", 20, 20));
    assert_eq!(shadow(".cornerRadius(bottomLeading: 24).scaleY(-1)", 20, 20), shadow(".cornerRadius(24).scaleY(-1)", 20, 20));
}

#[test]
fn shifted_rows_keep_the_round_corners_of_their_container() {
    let list = |rows: &str, place: f64, scale: f32| {
        let source = format!(
            "ZStack {{ ZStack(alignment: .top) {{ {rows} }}.frame(width: 80, height: 100).cornerRadius(20).clip().offset(x: {place:?}, y: {place:?}) }}"
        );
        page(&source, 120., 140., scale)
    };
    for scale in [1., 1.5, 2.] {
        for place in [0., 0.3, 0.5] {
            let whole = list(r##"Rect().fill("#cc222280").fillWidth().fillHeight()"##, place, scale);
            for y in [0., 8., 17., 20.5, 25.3, 28., 32.] {
                let rows = format!(
                    r##"VStack(spacing: 0) {{ for i in range(5) {{ Rect().fill("#cc222280").frame(height: 33) }} }}.offset(y: {:?})"##,
                    -y
                );
                assert_eq!(list(&rows, place, scale), whole, "{y} in a list at {place}, scale {scale}");
                let card = format!(
                    r##"ZStack {{ Rect().fill("#cc222280").fillWidth().frame(height: 220) }}.cornerRadius(8).clip().offset(y: {:?})"##,
                    -y - 40.
                );
                assert_eq!(list(&card, place, scale), whole, "card at {y} in a list at {place}, scale {scale}");
            }
        }
    }
}

#[test]
fn one_and_two_colors_are_a_fill_and_a_linear_gradient() {
    let rect = |gradient: &str| page(&format!("ZStack {{ Rect().{gradient}.frame(width: 80, height: 60) }}.fillWidth().fillHeight()"), 100., 100., 2.);
    assert_eq!(rect(r##"gradient(colors: ["#336F55"], type: "wallpaper")"##), rect(r##"fill("#336F55")"##));
    let two = rect(r##"gradient(colors: ["#ff0000", "#0000ff"], type: "wallpaper")"##);
    assert_eq!(two, rect(r##"gradient(colors: ["#0000ff", "#ff0000"], start: [0.5, 1], end: [0.5, 0])"##));
    assert_ne!(two, rect(r##"gradient(colors: ["#ff0000", "#0000ff"], type: "wallpaper", rotation: 90)"##));
}

#[test]
fn a_child_with_a_blend_fades_with_its_part() {
    let shot = |body: &str| page(&format!(r##"ZStack {{ {body} }}.fillWidth().fillHeight().background("#ffffff")"##), 120., 80., 2.);
    let square = |color: &str, side: u32| format!(r#"Rect().fill("{color}").frame(width: {side}, height: {side})"#);
    let mixed = format!(r#"ZStack {{ {} {}.blend("multiply") }}"#, square("#ff8000", 40), square("#808080", 20));
    assert_ne!(shot(&format!("{mixed}.opacity(0.5)")), shot(&format!("{}.opacity(0.5)", square("#ff8000", 40))));
    assert_ne!(shot(&format!("{mixed}.opacity(0.5)")), shot(&mixed));
}

#[test]
fn mask_keyframes_stay_masked_in_a_shot_after_ending() {
    let shot = |source: &str, wait: Option<f64>| {
        let mut screen = Screen::open(source, surface(120., 120.));
        if let Some(wait) = wait {
            screen.frame_at(wait);
        }
        screen.picture_at(1.)
    };
    let animated = shot(
        r##"ZStack { Rect().fill("#ee3333").frame(width: 100, height: 100).keyframes(maskWidth: [100, 40], maskHeight: [100, 40], duration: 0.4, curve: "linear") }.fillWidth().fillHeight().background("#ffffff")"##,
        Some(0.5),
    );
    let expected = shot(r##"ZStack { Rect().fill("#ee3333").frame(width: 40, height: 40) }.fillWidth().fillHeight().background("#ffffff")"##, None);
    let full = shot(r##"ZStack { Rect().fill("#ee3333").frame(width: 100, height: 100) }.fillWidth().fillHeight().background("#ffffff")"##, None);
    assert_eq!(animated, expected);
    assert_ne!(animated, full);
}

#[test]
fn a_picture_shows_the_old_state_until_the_animation_starts() {
    let shot = |modifiers: &str, clicks: bool, wait: Option<f64>| {
        let source = format!(
            "state on = false\nRect().fill(on ? \"#0000ff\" : \"#ff0000\").frame(width: on ? 80 : 40, height: 40).opacity(on ? 0.5 : 1){modifiers}.onTap {{ on = true }}"
        );
        let mut screen = Screen::open(&source, surface(100., 100.));
        if clicks {
            screen.click(50., 50.);
        }
        if let Some(wait) = wait {
            screen.frame_at(wait);
        }
        screen.picture_at(2.)
    };
    let animation = r#".animation(duration: 1, curve: "linear", delay: 60)"#;
    let old = shot("", false, None);
    let new = shot("", true, None);
    assert_ne!(old, new);
    assert_eq!(shot(animation, true, None), old);
    assert_eq!(shot(animation, true, Some(62.)), new);
}
