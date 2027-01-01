use super::{*, hovered_submenu::{Real, part}};
use loom_tools::{json, runner::menus::{self, Menu}};

fn opened(page: &Page, items: &str) {
    let rows = Rc::new(Real(Menu::read(json::parse(items).unwrap().as_list().unwrap(), &|_| false)));
    assert_eq!(page.open_menu(rows, None, true), Ok(true));
}

fn chosen(source: &str, size: [f32; 2], step: impl FnMut(u32, &Page) -> bool) -> (Vec<String>, image::RgbaImage) {
    let menu = MenuPage { bytes: menus::chrome().unwrap().into(), environment: Rc::new(|_| menus::environment(&[])) };
    film_with(source, size, Some(menu), step)
}

fn middle(page: &Page, row: usize) -> [f32; 2] {
    let [x, y, width, height] = part(page, 0, row).unwrap();
    [(x + width / 2.) as f32, (y + height / 2.) as f32]
}

fn choose(page: &Page, row: usize) {
    let [x, y] = middle(page, row);
    click(page, x, y);
}

const ACTIONS: &str = r#"["Reply",{"title":"Info","header":true},{"title":"Pin","id":"pin","enabled":false},{"title":"Mute","id":"mute"},{"title":"Delete","id":"delete"}]"#;

#[test]
fn a_header_and_a_disabled_row_keep_the_menu_and_a_pick_closes_it() {
    let (heard, _) = chosen("Rect().fill(.blue).fillWidth().fillHeight()", [480., 400.], |index, page| {
        match index {
            0 | 5 => {
                page.mouse(Mouse::Moved, [40., 30.], false, 1);
                opened(page, ACTIONS);
            }
            1 | 2 => {
                choose(page, index as usize);
                assert!(page.has_popup(), "{index}");
            }
            3 => choose(page, 4),
            4 => assert!(!page.has_popup()),
            6 => choose(page, 0),
            _ => return false,
        }
        true
    });
    assert_eq!(heard, ["picked 0 4", "picked 0 0"]);
}

#[test]
fn an_open_menu_takes_the_text_and_the_keys_from_the_field_under_it() {
    let source = r#"
        state text = ""
        VStack(spacing: 0) {
            TextField("Name", text: $text).id("name").frame(width: 200, height: 40).onChange { emit("typed", newValue) }
            Rect().fill(.blue).fillWidth().fillHeight()
        }
    "#;
    let (heard, _) = chosen(source, [300., 300.], |index, page| {
        match index {
            0 => page.focus_field("name", false),
            1 => page.type_character("a"),
            2 => {
                page.mouse(Mouse::Moved, [200., 200.], false, 1);
                opened(page, r#"["One","Two"]"#);
            }
            3 => page.type_character("t"),
            4 => ["backspace", "delete", "escape"].into_iter().for_each(|key| press(page, key)),
            5 => {
                assert!(!page.has_popup());
                page.type_character("b");
            }
            _ => return false,
        }
        true
    });
    assert_eq!(heard, [r#"typed Text("a")"#, "closed", r#"typed Text("ab")"#]);
}

#[test]
fn a_menu_closes_when_its_window_stops_being_key() {
    let _guard = exclusive();
    let libraries = Libraries::standard();
    let options = Options { trust: loom_compiler::Trust::App, prelude: None, libraries: &libraries, resolver: None, source_id: None, lints: false, pixels: false };
    let bytes = loom_compiler::compile("Rect().fillWidth().fillHeight()", &options).unwrap().document.encoded().unwrap();
    let menu = MenuPage { bytes: menus::chrome().unwrap().into(), environment: Rc::new(|_| menus::environment(&[])) };
    let document = Document {
        bytes: &bytes, trust: Trust::App, is_dark: false, is_right_to_left: false, background: None, glass: None,
        state: &[], functions: &[], environment: Environment::new(&[], &[]).unwrap(), pictures: Rc::new(|_| None),
        models: Vec::new(), sounds: None, fonts: None, menu: Some(menu), is_fixture: false, checks_words: false,
    };
    let heard = Heard::default();
    let _shown = Shown;
    let page = Page::start(document, [300., 300.], 1., false, Box::new(Told(heard.clone()))).unwrap();
    show(&page);
    let active = window::ACTIVE.replace(true);
    page.frame([300., 300.], 1., 1.);
    opened(&page, r#"["One"]"#);
    page.frame([300., 300.], 1., 2.);
    assert!(page.has_popup());
    window::ACTIVE.set(false);
    page.frame([300., 300.], 1., 3.);
    window::ACTIVE.set(active);
    assert!(!page.has_popup());
    assert_eq!(heard.take(), ["closed"]);
}
