use crate::{desktop_input::{Host, Screen}, pointer::surface};
use loom_runtime::{model::Frame, page::{Scroll, Surface}, session::Input};

fn open(views: &str, right_to_left: bool) -> Screen {
    let source = format!(r#"
        state y = 0
        state turned = false
        on turn() {{ withAnimation(1) {{ turned = !turned }} }}
        ZStack(alignment: .topLeading) {{
            ScrollView(offset: $y) {{ Rect().frame(height: 2000).fillWidth().onTap {{ emit("page") }} }}.fillWidth().fillHeight().id("scroll")
            {views}
        }}.fillWidth().fillHeight()
    "#);
    Screen::open(&source, Surface { right_to_left, ..surface(200., 300.) })
}

fn scroll(screen: &mut Screen, offset: f64) {
    let instance = screen.page.named_instance("scroll").unwrap();
    let distance = offset - screen.offset("scroll").y;
    screen.now += 0.001;
    screen.surface.now = screen.now;
    screen.page.step(&[], &[Scroll { instance, distance }], screen.surface, &mut Host).unwrap();
    screen.hear();
    assert_eq!(screen.offset("scroll").y, offset);
}

fn place(screen: &mut Screen, id: &str) -> Frame {
    let instance = screen.page.named_instance(id).unwrap();
    screen.page.scroll_frame(instance, None).unwrap().unwrap()
}

fn click(screen: &mut Screen, x: f64, y: f64) -> Vec<String> {
    screen.click(x, y);
    screen.take()
}

#[test]
fn a_view_with_a_fixed_offset_stands_where_the_path_puts_it_at_every_scroll() {
    let mut page = open(r#"
        Rect().frame(width: 40, height: 20).offset(x: 10, y: 100).scrollPath(offset: 0, at: [0, 200], x: [10, 50], y: [100, 0], scale: [1, 0.5]).onTap { emit("view") }.id("view")
    "#, false);
    for (offset, x, y, width, height) in [(0., 10., 100., 40., 20.), (100., 30., 50., 30., 15.), (200., 50., 0., 20., 10.), (900., 50., 0., 20., 10.), (0., 10., 100., 40., 20.)] {
        scroll(&mut page, offset);
        assert_eq!(place(&mut page, "view"), Frame { x, y, width, height }, "{offset}");
        assert_eq!(click(&mut page, x + width - 1., y + height - 1.), ["view"], "{offset}");
        assert_eq!(click(&mut page, x + width + 1., y + height + 1.), ["page"], "{offset}");
    }
}

#[test]
fn a_view_that_a_path_shrinks_to_nothing_takes_no_click() {
    let mut page = open(r#"Rect().frame(width: 40, height: 40).scrollPath(offset: 0, at: [0, 100], scale: [1, 0]).onTap { emit("view") }"#, false);
    for (offset, heard) in [(0., "view"), (50., "view"), (100., "page")] {
        scroll(&mut page, offset);
        assert_eq!(click(&mut page, 1., 1.), [heard], "{offset}");
    }
}

#[test]
fn a_view_placed_from_the_offset_is_not_moved_twice() {
    let mut page = open(r#"
        Rect().frame(width: 40, height: 20).anchor(.topLeading).scale(1 - clamp(y / 200, 0, 1) * 0.5).opacity(1 - clamp(y / 200, 0, 1) * 0.5).offset(x: 10, y: max(8, 108 - y))
            .scrollPath(offset: y, at: [-1000, 0, 100, 200], x: [10, 10, 10, 10], y: [1108, 108, 8, 8], scale: [1, 1, 0.75, 0.5], opacity: [1, 1, 0.75, 0.5]).id("view")
    "#, false);
    for (offset, y, scale) in [(50., 58., 0.875), (100., 8., 0.75), (200., 8., 0.5), (0., 108., 1.)] {
        page.set("y", Input::Double(offset));
        scroll(&mut page, offset);
        assert_eq!(place(&mut page, "view"), Frame { x: 10., y, width: 40. * scale, height: 20. * scale }, "{offset}");
    }
}

#[test]
fn a_view_that_the_path_brings_out_of_its_parent_is_clicked() {
    let mut page = open(r#"
        ZStack(alignment: .topLeading) { Rect().frame(width: 20, height: 20).scrollPath(offset: 0, at: [0, 100], x: [0, 60], y: [0, 40]).onTap { emit("view") } }.frame(width: 30, height: 30).offset(x: 10, y: 100)
    "#, false);
    assert_eq!(click(&mut page, 80., 150.), ["page"]);
    scroll(&mut page, 100.);
    assert_eq!(click(&mut page, 80., 150.), ["view"]);
    assert_eq!(click(&mut page, 20., 110.), ["page"]);
}

#[test]
fn a_path_turns_with_the_direction_of_the_page_around_it() {
    let mut page = open(r#"
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 40, height: 20).offset(x: 10, y: 100).scrollPath(offset: 0, at: [0, 200], x: [10, 50], y: [100, 0], scale: [1, 0.5]).id("view")
        }.fillWidth().fillHeight().layoutDirection(turned ? .rightToLeft : .leftToRight)
    "#, true);
    for (turned, x) in [(false, 30.), (true, 140.), (false, 30.)] {
        page.set("turned", Input::Bool(turned));
        scroll(&mut page, 100.);
        assert_eq!(place(&mut page, "view"), Frame { x, y: 50., width: 30., height: 15. }, "{turned}");
    }
}

#[test]
fn a_turned_view_is_clicked_where_it_is_drawn() {
    let mut page = open(r#"
        Rect().frame(width: 100, height: 100).rotation3D(40, axis: "y", perspective: 300).offset(x: 10, y: 150).scrollPath(offset: 0, at: [0, 100], x: [10, 90], y: [150, 20], scale: [1, 0.5]).onTap { emit("view") }.id("view")
    "#, false);
    let mut twin = open(r#"
        ZStack(alignment: .topLeading) { Rect().frame(width: 50, height: 50).onTap { emit("view") } }.frame(width: 100, height: 100).rotation3D(40, axis: "y", perspective: 300).offset(x: 90, y: 20)
    "#, false);
    scroll(&mut page, 100.);
    for x in (81..160).step_by(3) {
        for y in (10..90).step_by(7) {
            assert_eq!(click(&mut page, f64::from(x), f64::from(y)), click(&mut twin, f64::from(x), f64::from(y)), "{x} {y}");
        }
    }
    assert_eq!(click(&mut page, 120., 45.), ["view"]);
}

#[test]
fn a_view_tilts_towards_the_pointer_where_it_is_drawn() {
    let mut page = open(r#"
        VStack { ZStack { Rect().frame(width: 100, height: 80).pointerTransform(reference: "card", parallaxX: 40, raw: true).id("layer") }.frame(width: 100, height: 80).id("card") }
            .offset(y: 200).scrollPath(offset: 0, at: [0, 200], y: [200, 0])
    "#, false);
    scroll(&mut page, 200.);
    let mut aim = |y| {
        page.move_to(90., y);
        for step in 1..=5 { page.frame_at(page.now + f64::from(step)); }
        page.page.snapshot().unwrap().layout.pointer_target(page.element("layer")).unwrap()[0]
    };
    assert_ne!(aim(40.), 0.);
    assert_eq!(aim(240.), 0.);
}
