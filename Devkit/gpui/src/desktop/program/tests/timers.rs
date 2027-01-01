use super::*;

pub(super) const SIZE: [f32; 2] = [200., 100.];

pub(super) fn started(source: &str, heard: &Heard) -> (Shown, Page) {
    let options = Options { trust: loom_compiler::Trust::App, prelude: None, libraries: &Libraries::standard(), resolver: None, source_id: None, lints: false, pixels: false };
    let bytes = loom_compiler::compile(source, &options).unwrap().document.encoded().unwrap();
    let document = Document {
        bytes: &bytes, trust: Trust::App, is_dark: false, is_right_to_left: false, background: None, glass: None,
        state: &[], functions: &[], environment: Environment::new(&[], &[]).unwrap(), pictures: Rc::new(|_| None),
        models: Vec::new(), sounds: None, fonts: None, menu: None, is_fixture: false, checks_words: false,
    };
    let shown = Shown;
    let page = Page::start(document, SIZE, 1., false, Box::new(Told(heard.clone()))).unwrap();
    show(&page);
    page.frame(SIZE, 1., 0.);
    (shown, page)
}

pub(super) fn drawn(page: &Page, time: f64) -> bool {
    window::swap(&mut window::Kept::default());
    page.frame(SIZE, 1., time);
    window::wake_is_asked()
}

#[test]
fn a_timer_asks_for_a_frame_and_changes_the_page_only_when_it_should() {
    let _guard = exclusive();
    let heard = Heard::default();
    let (_shown, page) = started(r#"on run { every(0.1) { emit("a") } } Rect().fillWidth().fillHeight()"#, &heard);
    assert!(page.handle("run", &[]));
    drawn(&page, 0.);
    for (time, ticks) in [(0.05, 0), (0.11, 1), (0.22, 2), (0.33, 3)] {
        assert!(drawn(&page, time), "{time}");
        assert_eq!(heard.borrow().len(), ticks, "{time}");
        assert!(!page.0.is_changed.get(), "{time}");
    }
    assert!(drawn(&page, 5.));
    assert_eq!(heard.borrow().len(), 4);
    drawn(&page, 5.11);
    assert_eq!(heard.borrow().len(), 5);
    drop(_shown);

    let heard = Heard::default();
    let (_shown, page) = started(r#"state done = "no" on run { after(0.02) { done = "yes" } } Rect().fill(done == "yes" ? .green : .blue).fillWidth().fillHeight()"#, &heard);
    assert!(page.handle("run", &[]));
    assert!(drawn(&page, 0.));
    assert!(!drawn(&page, 0.03));
    let done = page.read(|page| page.session.values().text(page.session.state()[0]).unwrap());
    assert_eq!(done.as_deref(), Some("yes"));
}

#[test]
fn no_timer_of_an_inner_page_fires_after_its_window_closes() {
    let _guard = exclusive();
    let heard = Heard::default();
    let (shown, page) = started(r#"Media("child").frame(width: 100, height: 50)"#, &heard);
    let child = put_inside(&page, "child", r#"on run { after(0.5) { emit("fired") } } Rect().fillWidth().fillHeight()"#, &heard, "child");
    drawn(&page, 0.);
    assert!(child.handle("run", &[]));
    drawn(&page, 0.1);
    drop(shown);
    super::super::frame(SIZE[0], SIZE[1], 1., 2.);
    assert_eq!(*heard.borrow(), [""; 0]);
}
