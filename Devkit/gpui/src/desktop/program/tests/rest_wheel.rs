use super::*;

const PAGER: &str = "state page = 0\nPager(selection: $page) { Rect(); Rect(); Rect() }.frame(width: 200, height: 200).onChange { emit(\"page\", newValue) }";
const ROOM: &str = r#"
    on windowInput(kind, phase) { emit(kind, phase) }
    ScrollView { Rect().frame(width: 200, height: 1000) }.fillWidth().fillHeight()
"#;

fn swept(ends: bool, source: &str, size: [f32; 2], by: [f64; 2]) -> Vec<String> {
    let heard = watched(source, size, |index, page, _| {
        window::end_scroll_at_rest(ends);
        page.wait(1. / 60.);
        match index {
            0 | 1 => {}
            2..=5 => page.wheel_by([100., 50.], by),
            6..=8 => page.wait(0.5),
            _ => return false,
        }
        true
    });
    heard.iter().map(|event| event.replace("Double(", "").replace("Text(\"", "").replace("Int(", "").replace(['"', ')'], "").trim().to_string()).collect()
}

#[test]
fn a_swipe_without_a_lift_turns_the_pager_where_a_rest_ends_a_scroll() {
    assert_eq!(swept(true, PAGER, [200., 200.], [-30., 0.]), ["page 1"]);
    assert_eq!(swept(false, PAGER, [200., 200.], [-30., 0.]), [""; 0]);
}

#[test]
fn the_window_hears_the_end_of_a_scroll_once_where_a_rest_ends_it() {
    assert_eq!(swept(true, ROOM, [200., 100.], [0., -20.]).iter().filter(|event| event.ends_with("ended")).count(), 1);
    assert_eq!(swept(false, ROOM, [200., 100.], [0., -20.]).iter().filter(|event| event.ends_with("ended")).count(), 0);
}
