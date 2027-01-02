use super::*;

fn run(source: &str, size: [f32; 2], steps: &[&dyn Fn(&Page)]) -> Vec<String> {
    let mut next = 0;
    let (heard, _) = film(source, size, |_, page| {
        let Some(step) = steps.get(next) else { return false };
        next += 1;
        page.wait(1. / 60.);
        step(page);
        true
    });
    heard.iter().map(|event| event.replace("Double(", "").replace("Bool(", "").replace("Text(\"", "").replace("Int(", "").replace(['"', ')'], "")).collect()
}

fn middle(page: &Page, row: usize) -> [f32; 2] {
    let (menu, [x, y]) = page.levels().swap_remove(0);
    let frame = menu.element_frame(&format!("menu.{row}")).expect("no row");
    [(x + frame.x + frame.width / 2.) as f32, (y + frame.y + frame.height / 2.) as f32]
}

fn right_click(page: &Page, x: f32, y: f32) {
    let (button, position, modifiers) = (MouseButton::Right, at(x, y), Modifiers::default());
    page.input(PlatformInput::MouseDown(MouseDownEvent { button, position, modifiers, click_count: 1, first_mouse: false }));
    page.input(PlatformInput::MouseUp(MouseUpEvent { button, position, modifiers, click_count: 1 }));
}

const PRESSED: &str = r#"Rect().fillWidth().fillHeight().tapOnPress().onTap { emit("menu") }"#;

#[test]
fn a_press_that_opened_the_menu_picks_the_row_it_was_dragged_to_at_once() {
    let heard = run(PRESSED, [300., 300.], &[
        &|page| hold(page, 20., 20.),
        &|page| {
            let [x, y] = middle(page, 0);
            mouse_at(page, x, y, true);
            let_go(page, x, y);
        },
        &|page| assert!(!page.has_popup()),
    ]);
    assert_eq!(heard, ["menu", "picked 0 0"]);
}

#[test]
fn a_quick_click_that_opened_the_menu_leaves_it_open() {
    let heard = run(PRESSED, [300., 300.], &[
        &|page| hold(page, 20., 20.),
        &|page| let_go(page, 21., 21.),
        &|page| assert!(page.has_popup()),
    ]);
    assert_eq!(heard, ["menu"]);
}

#[test]
fn a_row_that_covers_the_press_is_picked_only_after_the_pointer_left_it() {
    let source = r#"ZStack(alignment: .topLeading) { Rect().frame(width: 300, height: 300).id("end").tapOnPress().onTap { emit("anchored") } }"#;
    let covered = |page: &Page| {
        let [x, y] = middle(page, 0);
        mouse_at(page, x + 6., y, true);
        let_go(page, x + 6., y);
    };
    let pressed = Cell::new([0.; 2]);
    let heard = run(source, [300., 300.], &[
        &|page| hold(page, 20., 20.),
        &|page| {
            pressed.set(middle(page, 0));
            let_go(page, 20., 20.);
        },
        &|page| {
            page.close_menu();
        },
        &|page| {
            let [x, y] = pressed.get();
            hold(page, x, y);
        },
        &covered,
        &|page| assert!(page.has_popup()),
    ]);
    assert_eq!(heard, ["anchored", "closed", "anchored"]);
}

#[test]
fn what_lies_under_the_pointer_is_hovered_when_the_menu_closes() {
    let source = r#"
        VStack(spacing: 0) {
            for row in range(3) key row {
                Rect().frame(width: 300, height: 100).onHover { emit("row", row, hovering) }.tapOnPress().onMenu { emit("menu") }
            }
        }
    "#;
    let heard = run(source, [300., 300.], &[
        &|page| mouse_at(page, 250., 20., false),
        &|page| right_click(page, 250., 20.),
        &|page| mouse_at(page, 20., 250., false),
        &|page| press(page, "escape"),
        &|_| (),
        &|_| (),
    ]);
    assert_eq!(heard, ["row 0 true", "menu", "closed", "row 0 false", "row 2 true"]);
}

#[test]
fn a_screen_reader_hears_the_selected_row_of_the_menu_as_focused() {
    let source = r#"Rect().frame(width: 40, height: 40).tapOnPress().onTap { emit("menu") }"#;
    let focused = || screen_access::told_for_test().into_iter().filter(|node| node.3 & screen_access::FOCUSED != 0).map(|node| (node.2[1], node.2[3])).collect::<Vec<_>>();
    run(source, [300., 300.], &[
        &|page| click(page, 20., 20.),
        &|page| {
            screen_access::set_active_for_test(true);
            page.describe();
            assert_eq!(focused(), []);
            press(page, "down");
        },
        &|page| {
            screen_access::set_active_for_test(true);
            page.describe();
            let (menu, corner) = page.levels().swap_remove(0);
            let frame = menu.element_frame("menu.0").unwrap();
            assert_eq!(focused(), [((corner[1] + frame.y) as f32, frame.height as f32)]);
            screen_access::set_active_for_test(false);
        },
    ]);
}
