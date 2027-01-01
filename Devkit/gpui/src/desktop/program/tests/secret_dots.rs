use super::*;

fn field(text: &str, modifiers: &str, binding: &str, is_right_to_left: bool, mut step: impl FnMut(&Page) + 'static) -> Vec<String> {
    let _guard = exclusive();
    let libraries = Libraries::standard();
    let options = Options { trust: loom_compiler::Trust::App, prelude: None, libraries: &libraries, resolver: None, source_id: None, lints: false, pixels: false };
    let source = format!("state text = \"{text}\"\nVStack {{ TextField(\"Password\"{binding}).secure(){modifiers}.id(\"password\").frame(width: 200) }}");
    let bytes = loom_compiler::compile(&source, &options).unwrap().document.encoded().unwrap();
    let document = Document {
        bytes: &bytes, trust: Trust::App, is_dark: false, is_right_to_left, background: None, glass: None,
        state: &[], functions: &[], environment: Environment::new(&[], &[]).unwrap(), pictures: Rc::new(|_| None),
        models: Vec::new(), sounds: None, fonts: None, menu: None, is_fixture: false, checks_words: false,
    };
    let heard = Heard::default();
    picture(document, [240., 100.], 1., Told(heard.clone()), |index, page| {
        match index {
            0 => page.focus_field("password", false),
            1 => step(page),
            _ => return false,
        }
        true
    }).unwrap();
    heard.take()
}

fn caret(page: &Page) -> usize {
    loom_bridge::with_page(page.0.id, |page| page.field_edit().unwrap().caret()).unwrap()
}

fn content(page: &Page) -> String {
    loom_bridge::with_page(page.0.id, |page| page.field_edit().unwrap().text().to_owned()).unwrap()
}

fn key(page: &Page, name: &str) -> [f64; 4] {
    page.press_key(name, false);
    page.0.hands.caret.get()
}

#[test]
fn a_click_beside_a_dot_puts_the_caret_between_whole_characters() {
    for is_right_to_left in [false, true] {
        field("a👩‍👧b", "", ", text: $text", is_right_to_left, move |page| {
            let mut carets = vec![key(page, "home")];
            carets.extend((0..3).map(|_| key(page, "right")));
            let offsets = [0, 1, 6, 7];
            assert_eq!(caret(page), 7, "{is_right_to_left}");
            for index in 0..3 {
                let [left, right] = [carets[index][0], carets[index + 1][0]];
                let (middle, step) = ((left + right) / 2., right - left);
                assert!(step > 4., "{carets:?}");
                for (part, offset) in [(-0.25, offsets[index]), (0.25, offsets[index + 1])] {
                    page.click([middle + step * part, carets[index][1] + carets[index][3] / 2.], false);
                    assert_eq!(caret(page), offset, "{is_right_to_left} {index} {part}");
                }
            }
        });
    }
}

#[test]
fn a_backspace_takes_a_whole_dot_and_is_told_as_deleted() {
    for (is_hidden, presses) in [(true, 4), (false, 7)] {
        let modifiers = format!(r#".secure({is_hidden}).secretField("password").onChange {{ emit("kind", newValue.kind) }}"#);
        let heard = field("", &modifiers, "", false, move |page| {
            page.type_character("รหัสที่");
            for left in (0..presses).rev() {
                page.press_key("backspace", false);
                let text = content(page);
                let count = if is_hidden { loom_strings::characters(&text).count() } else { text.encode_utf16().count() };
                assert_eq!(count, left, "{is_hidden}");
            }
            page.press_key("backspace", false);
        });
        let mut expected = vec![r#"kind Text("type")"#];
        expected.extend(std::iter::repeat_n(r#"kind Text("delete")"#, presses));
        assert_eq!(heard, expected, "{is_hidden}");
    }
}

#[test]
fn a_long_password_works_at_both_ends() {
    const COUNT: usize = 10_000;
    for is_right_to_left in [false, true] {
        field(&"a".repeat(COUNT), "", ", text: $text", is_right_to_left, move |page| {
            for (name, end, away, part) in [("home", 0, "right", -0.25), ("end", COUNT, "left", 0.25)] {
                let at = key(page, name);
                assert_eq!(caret(page), end, "{is_right_to_left} {name}");
                let shown = page.element_frame("password").unwrap();
                assert!(at[0] >= shown.x && at[0] + at[2] <= shown.x + shown.width, "{at:?} {shown:?}");
                let beside = key(page, away);
                (0..4).for_each(|_| _ = key(page, away));
                let (middle, step) = ((at[0] + beside[0]) / 2., (beside[0] - at[0]).abs());
                page.click([middle + step * part, at[1] + at[3] / 2.], false);
                assert_eq!(caret(page), end, "{is_right_to_left} {name}");
            }
        });
    }
}
