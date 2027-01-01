use crate::{
    desktop_input::{Host, Screen},
    pointer::surface,
};
use loom_compiler::{Options, libraries::{Libraries, Library}};
use loom_runtime::{
    controls::{
        keyboard::{CONTROL, SHIFT},
        typing::Typed,
    },
    model::Trust,
    page::Page,
};

const TAB: u16 = 48;
const RETURN: u16 = 36;

const FIELDS: &str = r#"
import ui
state draft = ""
state phrase = ""
on fieldKey(name, id, send, modifiers) {
    emit("field", id, name)
    if name != "delete" { ui.pass() }
}
on key(name, modifiers, repeated) {
    emit("key", name)
    if name == "search" || name == "cmd7" { ui.pass() }
}
on paste(id, text) {
    emit("paste", id, text)
    if text == "take" { } else { ui.pass() }
}
VStack {
    TextField("Draft", text: $draft).id("draft")
    TextField("Password", text: $phrase).secure(true).id("password")
}
"#;

fn show() -> Screen {
    let mut libraries = Libraries::standard();
    libraries.declare(Library::from_json(r#"{"name":"ui","functions":[{"name":"ui.pass","kind":"action","access":"user"}]}"#).unwrap());
    let options = Options { trust: loom_compiler::Trust::App, prelude: None, libraries: &libraries, resolver: None, source_id: None, lints: false, pixels: false };
    let bytes = loom_compiler::compile(FIELDS, &options).unwrap().document.encoded().unwrap();
    let surface = surface(300., 200.);
    let page = Page::open_owned(&bytes, Trust::App, &[], &[], surface, &mut Host).unwrap();
    let mut screen = Screen { page, surface, now: 0., events: Vec::new(), calls: Vec::new(), hears_wheel: false, rolls: false, moves: false, glide_from: None, touched: None };
    screen.frame();
    screen
}

impl Screen {
    fn said(&self, name: &str) -> String {
        self.page.session().values().text(self.value(name)).unwrap()
    }

    fn focused(&mut self, id: &str) {
        let field = ["draft", "password"].iter().position(|&name| name == id);
        self.typed(Typed::Focus(field, None));
        self.take();
    }

    fn shortcut(&mut self, name: &str) -> (bool, Vec<String>) {
        let taken = self.page.takes_shortcut(name, CONTROL, self.surface, &mut Host).unwrap();
        self.hear();
        (taken, self.take())
    }

    fn pressed(&mut self, code: u16, flags: u32) -> Vec<String> {
        self.typed(Typed::Key { code, letter: None, flags });
        self.take()
    }
}

#[test]
fn a_passed_shortcut_arrives_as_its_letter() {
    let mut screen = show();
    assert_eq!(screen.shortcut("f").1, ["key search", "key f"]);
    assert_eq!(screen.shortcut("7").1, ["key cmd7", "key 7"]);
    assert_eq!(screen.shortcut("l"), (true, vec!["key l".to_owned()]));
}

#[test]
fn a_focused_field_keeps_its_editing_shortcuts_from_the_document() {
    let mut screen = show();
    screen.focused("draft");
    for name in ["a", "c", "x", "z"] {
        assert_eq!(screen.shortcut(name), (false, Vec::new()), "{name}");
    }
    assert_eq!(screen.shortcut("l").1, ["field draft l", "key l"]);
}

#[test]
fn a_field_key_handler_is_asked_first_and_a_passed_key_goes_on() {
    let mut screen = show();
    screen.focused("draft");
    assert_eq!(screen.pressed(TAB, 0), ["field draft tab", "key tab"]);
    assert_eq!(screen.pressed(51, 0), ["field draft delete"]);
    assert_eq!(screen.pressed(RETURN, SHIFT)[..2], ["field draft return", "key return"]);
}

#[test]
fn a_paste_reaches_the_document_first_and_never_carries_text_into_a_secret_field() {
    let mut screen = show();
    screen.focused("draft");
    screen.typed(Typed::Paste("take"));
    assert_eq!(screen.take(), ["paste draft take"]);
    assert_eq!(screen.said("draft"), "");
    screen.typed(Typed::Paste("abc"));
    assert_eq!(screen.take(), ["paste draft abc"]);
    assert_eq!(screen.said("draft"), "abc");
    screen.focused("password");
    screen.typed(Typed::Paste("take"));
    assert_eq!(screen.take(), ["paste password "]);
    assert_eq!(screen.said("phrase"), "take");
}
