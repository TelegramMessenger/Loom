use super::*;

#[test]
fn return_and_escape_in_a_field_of_a_page() {
    let source = r#"
        meta returnKey = "submit"
        state note = ""
        state draft = ""
        on submit() { emit("returned") }
        VStack(spacing: 10) {
            TextField("Note", text: $note).fillWidth().id("note")
            TextField("Draft", text: $draft).lineLimit(4).fillWidth().id("draft")
        }
    "#;
    let mut written = Vec::new();
    let (heard, _) = film(source, [300., 160.], |index, page| {
        match index {
            0 => {
                page.focus_field("note", false);
                page.type_character("one");
                press(page, "enter");
                page.focus_field("draft", false);
                page.type_character("two");
                press(page, "enter");
                written.push(text(page, 1));
                ["shift-enter", "escape", "backspace"].into_iter().for_each(|key| press(page, key));
            }
            _ => {
                written.extend([text(page, 0), text(page, 1)]);
                return false;
            }
        }
        true
    });
    assert_eq!(heard, ["returned"]);
    assert_eq!(written, ["two", "one", "two\n"]);
}

fn text(page: &Page, slot: usize) -> String {
    page.read(|page| page.session.values().text(page.session.state()[slot]).unwrap().into_owned()).unwrap()
}
