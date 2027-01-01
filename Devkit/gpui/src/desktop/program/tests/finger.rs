use super::{super::super::touch::{LoomHostFingerTarget, loom_host_send_finger}, *};

const DOWN: u32 = 0;
const HELD: u32 = 1;
const MOVED: u32 = 2;
const UP: u32 = 3;
const CANCELLED: u32 = 4;

thread_local! { static UNDER: std::cell::Cell<u64> = const { std::cell::Cell::new(0) }; }

extern "C" fn under(_: u32, x: f32, y: f32) -> LoomHostFingerTarget {
    LoomHostFingerTarget { page: UNDER.get(), x: x.into(), y: y.into(), in_scroll: false }
}

extern "C" fn pointer(kind: u32, x: f32, y: f32, button: u32, clicks: u32, modifiers: u32) {
    window::input(|host| (host.mouse)(kind, x, y, button, clicks, modifiers));
}

fn finger(page: &Page, kind: u32, x: f32, y: f32) -> bool {
    UNDER.set(page.0.id);
    loom_host_send_finger(kind, x, y, under, pointer)
}

type Step<'a> = &'a dyn Fn(&Page);

fn touched(source: &str, steps: &[Step<'_>]) -> Vec<String> {
    film(source, [200., 200.], |index, page| {
        steps.get(index as usize).inspect(|step| step(page)).is_some()
    }).0
}

fn scrolling(rows: &str) -> String {
    format!(r#"ScrollView {{ VStack(spacing: 0) {{ {rows}; Rect().frame(width: 200, height: 400).id("rest") }} }}.frame(width: 200, height: 200)"#)
}

const ROWS: &str = r#"for row in ["a", "b", "c"] key row { Rect().frame(width: 200, height: 40).id(row).onTap { emit("tap", row) }.onMenu { emit("menu", row) } }"#;

#[test]
fn a_held_finger_moves_a_row_and_a_held_still_one_opens_its_menu() {
    for hold in [false, true] {
        let source = scrolling(&format!(r#"{ROWS}.onMove(hold: {hold}) {{ emit("move", from, to) }}"#));
        let heard = touched(&source, &[
            &|page| {
                assert!(!finger(page, DOWN, 100., 10.));
                assert!(finger(page, HELD, 100., 10.));
                assert!(finger(page, MOVED, 100., 60.));
            },
            &|page| {
                page.wait(1.);
            },
            &|page| {
                assert!(finger(page, MOVED, 100., 95.));
                assert!(!finger(page, UP, 100., 95.));
            },
            &|page| page.wait(1.),
            &|page| page.wait(1.),
            &|page| {
                assert!(finger(page, HELD, 100., 10.));
                assert!(finger(page, MOVED, 103., 10.));
                assert!(!finger(page, UP, 103., 10.));
            },
            &|page| page.wait(1.),
        ]);
        assert_eq!(heard.len(), 2, "{hold} {heard:?}");
        assert_eq!(heard[0], "move Int(0) Int(2)", "{hold}");
        assert!(heard[1].starts_with("menu "), "{hold} {heard:?}");
    }
}

#[test]
fn a_cancelled_finger_puts_the_row_back() {
    let source = scrolling(r#"for row in ["a", "b", "c"] key row { Rect().frame(width: 200, height: 40).id(row).onTap { emit("tap") } }.onMove { emit("move", from, to) }"#);
    let heard = touched(&source, &[
        &|page| {
            assert!(finger(page, HELD, 100., 10.));
            assert!(finger(page, MOVED, 100., 60.));
        },
        &|page| page.wait(1.),
        &|page| {
            assert_eq!(page.with(|page| page.is_reordering()), Some(true));
            assert!(!finger(page, CANCELLED, 100., 60.));
        },
        &|page| page.wait(1.),
        &|page| page.wait(1.),
        &|page| assert_eq!(page.with(|page| page.is_reordering()), Some(false)),
    ]);
    assert_eq!(heard, [""; 0]);
}

#[test]
fn a_dragged_view_waits_for_the_hold_only_where_the_finger_has_another_use() {
    let drag = r#"Rect().frame(width: 200, height: 40).onDrag { emit("drag", str(round(dx)), ended) }"#;
    let cases = [
        (drag.to_owned(), true),
        (format!(r#"{drag}.onMenu {{ emit("menu") }}"#), false),
        (format!(r#"{drag}.onMenu {{ emit("menu") }}.onLongPress {{ emit("hold") }}"#), true),
        (scrolling(drag), false),
    ];
    for (view, at_once) in cases {
        let source = format!("ZStack(alignment: .topLeading) {{ {view} }}.frame(width: 200, height: 200)");
        let heard = touched(&source, &[
            &|page| {
                assert_eq!(finger(page, DOWN, 50., 20.), at_once, "{view}");
                if !at_once {
                    assert!(finger(page, HELD, 50., 20.), "{view}");
                }
            },
            &|page| {
                assert!(finger(page, MOVED, 90., 20.), "{view}");
                assert!(!finger(page, UP, 90., 20.), "{view}");
            },
        ]);
        assert_eq!(heard, [r#"drag Text("40") Bool(false)"#, r#"drag Text("40") Bool(true)"#], "{view}");
    }
}

const HELD_VIEW: &str = r#"Rect().frame(width: 200, height: 40).onTap { emit("tap") }.onLongPress { emit("hold") }.onDrag { emit("drag", str(round(dx)), ended) }"#;

#[test]
fn a_held_finger_runs_the_long_press_of_a_dragged_view_and_not_its_menu() {
    let heard = touched(&format!(r#"ZStack(alignment: .topLeading) {{ {HELD_VIEW}.onMenu {{ emit("menu") }} }}.frame(width: 200, height: 200)"#), &[
        &|page| {
            assert!(finger(page, DOWN, 50., 20.));
            assert!(finger(page, HELD, 50., 20.));
        },
        &|page| page.wait(1.),
        &|page| assert!(!finger(page, UP, 50., 20.)),
        &|page| {
            assert!(finger(page, DOWN, 50., 20.));
            assert!(!finger(page, UP, 50., 20.));
        },
        &|page| page.wait(1.),
    ]);
    assert_eq!(heard, ["hold", "tap"]);
    let sources = [
        format!(r#"ZStack(alignment: .topLeading) {{ {HELD_VIEW}.onMenu {{ emit("menu") }} }}.frame(width: 200, height: 200)"#),
        format!(r#"ZStack(alignment: .topLeading) {{ {HELD_VIEW} }}.frame(width: 200, height: 200).onMenu {{ emit("menu") }}"#),
    ];
    let (start, end) = (r#"drag Text("40") Bool(false)"#, r#"drag Text("40") Bool(true)"#);
    for source in sources {
        for (holds, x, heard_here) in [(false, 56., vec!["tap"]), (true, 56., vec!["hold"]), (true, 90., vec!["hold", start, end])] {
            let heard = touched(&source, &[
                &|page| {
                    assert!(finger(page, DOWN, 50., 20.));
                    assert!(finger(page, MOVED, 56., 20.));
                    if holds {
                        assert!(finger(page, HELD, 56., 20.));
                    }
                },
                &|page| if holds { page.wait(1.) },
                &|page| {
                    assert!(finger(page, MOVED, x, 20.));
                    assert!(!finger(page, UP, x, 20.));
                },
                &|page| page.wait(1.),
            ]);
            assert_eq!(heard, heard_here, "{holds} {x} {source}");
        }
    }
}
