use super::*;

struct Copies(Heard);

impl Program for Copies {
    fn note(&mut self, note: Note<'_>) {
        if let Note::Copied(text) = note {
            self.0.borrow_mut().push(format!("copied {text}"));
        }
    }

    fn event(&mut self, _: &Page, name: &str, _: &[Input<'_>]) {
        self.0.borrow_mut().push(name.to_owned());
    }

    fn call(&mut self, _: &Page, _: Call, _: &str, _: &[Input<'_>]) {}
}

fn selecting(source: &str, mut step: impl FnMut(u32, &Page, &Heard) -> bool) -> Vec<String> {
    let _guard = exclusive();
    let libraries = Libraries::standard();
    let options = Options { trust: loom_compiler::Trust::App, prelude: None, libraries: &libraries, resolver: None, source_id: None, lints: false, pixels: false };
    let bytes = loom_compiler::compile(source, &options).unwrap().document.encoded().unwrap();
    let document = Document {
        bytes: &bytes, trust: Trust::App, is_dark: false, is_right_to_left: false, background: None, glass: None,
        state: &[], functions: &[], environment: Environment::new(&[], &[]).unwrap(), pictures: Rc::new(|_| None),
        models: Vec::new(), sounds: None, fonts: None, menu: None, is_fixture: false, checks_words: false,
    };
    let heard = Heard::default();
    let told = heard.clone();
    picture(document, [400., 100.], 1., Copies(heard.clone()), |index, page| step(index, page, &told)).unwrap();
    heard.take()
}

fn twice(page: &Page, at: [f64; 2]) {
    page.mouse(Mouse::Moved, at, false, 1);
    page.mouse(Mouse::Pressed, at, false, 2);
    page.mouse(Mouse::Released, at, false, 2);
}

fn word(page: &Page, word: &str) -> [f64; 2] {
    let found = (1..100).map(|step| [f64::from(step) * 4., 50.]).filter(|&at| {
        page.click([2., 5.], false);
        twice(page, at);
        loom_bridge::selected_text(page.0.id).is_some_and(|text| text.trim() == word)
    }).collect::<Vec<_>>();
    page.click([2., 5.], false);
    *found.get(found.len() / 2).unwrap_or_else(|| panic!("no {word}"))
}

fn rows(page: &Page) -> Vec<String> {
    loom_bridge::with_page(page.0.id, |page| page.edit_menus().open().map_or_else(Vec::new, |menu| menu.rows.iter().map(|row| row.title.clone()).collect())).unwrap()
}

const HELLO: &str = r#"Text("Hello brave world").selectable().frame(width: 400, height: 100)"#;

#[test]
fn a_selection_is_copied_from_another_word_of_its_text() {
    let (mut brave, mut world) = ([0.; 2], [0.; 2]);
    let heard = selecting(HELLO, |index, page, _| {
        match index {
            0 => {
                (brave, world) = (word(page, "brave"), word(page, "world"));
                page.click(world, true);
                assert!(!page.shows_menu());
                twice(page, brave);
            }
            1 | 3 => {
                page.click(if index == 1 { brave } else { world }, true);
                assert_eq!(rows(page), ["Copy"]);
            }
            2 | 4 => {
                pick(page, "Copy");
                assert_eq!(loom_bridge::selected_text(page.0.id).as_deref(), Some("brave"));
            }
            _ => return false,
        }
        true
    });
    assert_eq!(heard, ["copied brave", "copied brave"]);
}

#[test]
fn a_click_that_closes_a_copy_menu_opens_no_link() {
    let source = r#"Text("Our [terms](https://example.com/terms) are long").markdown().selectable().frame(width: 400, height: 100).onLink { emit("link") }"#;
    let (mut terms, mut long) = ([0.; 2], [0.; 2]);
    let heard = selecting(source, |index, page, heard| {
        match index {
            0 => {
                (terms, long) = (word(page, "terms"), word(page, "long"));
                heard.borrow_mut().clear();
                twice(page, long);
                page.click(long, true);
                assert!(page.shows_menu());
            }
            1 => {
                page.click(terms, false);
                assert!(!page.shows_menu());
                assert!(heard.borrow().is_empty(), "{:?}", heard.borrow());
            }
            2 => page.wait(1.),
            3 => page.click(terms, false),
            _ => return index < 5,
        }
        true
    });
    assert_eq!(heard, ["link"]);
}

#[test]
fn a_row_keeps_its_menu_until_its_text_has_a_selection() {
    let source = r#"ZStack { Text("Hello world").selectable().frame(width: 400, height: 100) }.frame(width: 400, height: 100).onMenu { emit("row") }"#;
    let mut world = [0.; 2];
    let heard = selecting(source, |index, page, heard| {
        match index {
            0 => {
                world = word(page, "world");
                page.click(world, true);
                assert!(!page.shows_menu());
            }
            1 => {
                assert_eq!(*heard.borrow(), ["row"]);
                twice(page, world);
                page.click(world, true);
                assert!(page.shows_menu());
            }
            2 => pick(page, "Copy"),
            _ => return false,
        }
        true
    });
    assert_eq!(heard, ["row", "copied world"]);
}

#[test]
fn an_open_copy_menu_takes_the_keys_and_copies_with_them() {
    let source = format!("on key(name) {{ emit(\"key\") }}\n{HELLO}");
    let mut world = [0.; 2];
    let heard = selecting(&source, |index, page, heard| {
        match index {
            0 => {
                world = word(page, "world");
                twice(page, world);
                page.click(world, true);
                assert!(page.shows_menu());
            }
            1 => press(page, "escape"),
            2 => {
                assert!(!page.shows_menu());
                assert!(heard.borrow().is_empty(), "{:?}", heard.borrow());
                page.click(world, true);
                assert!(page.shows_menu());
            }
            3 => ["down", "enter"].into_iter().for_each(|key| press(page, key)),
            _ => return false,
        }
        true
    });
    assert_eq!(heard, ["copied world"]);
}
