use super::*;
use super::timers::{drawn, started};

#[test]
fn a_scroll_that_rests_ends_once_by_itself() {
    let _guard = exclusive();
    let heard = Heard::default();
    let (_shown, page) = started(r#"
        on liveScroll(phase) { if phase != "changed" { emit(phase) } }
        ScrollView { Rect().frame(width: 200, height: 1000) }.fillWidth().fillHeight()
    "#, &heard);
    page.wheel_by([100., 50.], [0., -20.]);
    assert!(drawn(&page, 0.), "no frame is asked for the end");
    drawn(&page, 0.1);
    page.wheel_by([100., 50.], [0., -20.]);
    drawn(&page, 0.1);
    drawn(&page, 0.3);
    assert_eq!(*heard.borrow(), ["began"]);
    drawn(&page, 0.6);
    drawn(&page, 1.);
    assert_eq!(*heard.borrow(), ["began", "ended"]);
}
