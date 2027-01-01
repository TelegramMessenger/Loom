#![forbid(unsafe_code)]
use loom_runtime::{
    controls::{
        characters::AsciiCharacters,
        input_keys::System,
        typing::{Rows, Typed, Typing},
    },
    identity::InstanceId,
};

const fn command(name: &'static str) -> Typed<'static> {
    Typed::Key { code: u16::MAX, letter: Some(name), flags: 0 }
}

const UPPER: Typed<'static> = command("uppercaseWord:");
const UNDO: Typed<'static> = command("undo:");
const REDO: Typed<'static> = command("redo:");

fn run(text: &str, events: &[Typed<'_>]) -> (String, usize, usize) {
    let mut typing = Typing::new(InstanceId(1), text, false, 0, System::Mac);
    for event in events {
        typing.apply(&AsciiCharacters, &Rows::default(), System::Mac, *event).unwrap();
    }
    let edit = &typing.editor.edit;
    (edit.text().to_owned(), edit.anchor(), edit.caret())
}

#[test]
fn upper_case_of_an_upper_case_word_leaves_the_caret() {
    let caret = Typed::Select([2, 2]);
    assert_eq!(run("ANNA", &[caret, UPPER, Typed::Text("X")]), ("ANXNA".into(), 3, 3));
    assert_eq!(run("ANNA", &[caret, UPPER, UPPER]), ("ANNA".into(), 2, 2));
    assert_eq!(run("anna", &[caret, command("lowercaseWord:")]), ("anna".into(), 2, 2));
}

#[test]
fn a_change_of_case_from_a_caret_still_selects_the_word() {
    assert_eq!(run("anna", &[Typed::Select([2, 2]), UPPER]), ("ANNA".into(), 0, 4));
}

#[test]
fn an_unchanged_word_adds_no_undo_step() {
    let events = [Typed::Text("A"), UPPER, UNDO];
    assert_eq!(run("", &events), ("".into(), 0, 0));
}

#[test]
fn redo_keeps_the_changed_word_selected() {
    for selected in [[3, 0], [0, 3]] {
        let select = Typed::Select(selected);
        let direct = run("bob", &[select, UPPER]);
        assert_eq!(run("bob", &[select, UPPER, UNDO, REDO]), direct);
        assert_eq!(run("bob", &[select, UPPER, UNDO, REDO, UNDO, REDO]), direct);
        assert_eq!(run("bob", &[select, UPPER, UNDO]), ("bob".into(), selected[0], selected[1]));
        assert_eq!(run("bob", &[select, UPPER, UNDO, REDO, Typed::Text("al")]).0, "al");
    }
}

#[test]
fn redo_of_ordinary_typing_still_ends_at_a_caret() {
    assert_eq!(run("", &[Typed::Text("al"), UNDO, REDO]), ("al".into(), 2, 2));
}
