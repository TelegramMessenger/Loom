use super::{super::super::touch::{LoomHostFingerTarget, loom_host_send_finger}, *};

const HELD: u32 = 1;
const MOVED: u32 = 2;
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
