use super::*;

#[test]
fn a_filter_in_an_inner_page_leaves_the_keys_with_the_field() {
    let source = r#"
        state query = ""
        VStack(spacing: 0) {
            TextField("Search", text: $query).fillWidth().frame(height: 40).id("search").onChange { emit("typed", newValue) }
            Media("filters").fillWidth().frame(height: 40)
        }
    "#;
    let mut inner = None;
    let told = Heard::default();
    let (heard, _) = film(source, [200., 80.], |index, page| {
        match index {
            0 => inner = Some(put_inside(page, "filters", r#"Rect().fillWidth().fillHeight().takesFocus(false).onTap { emit("filter") }"#, &told, "filters")),
            1 => {
                click(page, 100., 20.);
                click(page, 100., 60.);
            }
            2 => press(page, "a"),
            _ => return false,
        }
        true
    });
    assert_eq!(*told.borrow(), ["filters filter"]);
    assert_eq!(heard, [r#"typed Text("a")"#]);
}

#[test]
fn a_control_in_an_inner_page_that_takes_no_focus_leaves_the_keys_with_the_field() {
    let picker = r#"TimePicker(time: ["hours": 9, "minutes": 5]).fillWidth().fillHeight().onChange { emit("time", newValue.hours) }"#;
    let tokens = r#"
        state people = [["id": 1, "title": "Ann"]]
        state query = ""
        VStack(spacing: 0, alignment: .leading) {
            TokenField("Find", text: $query, tokens: people).fillWidth()
                .onRemove { emit("removed", id) }.onChange { emit("queried", newValue) }
            Spacer()
        }.fillWidth().fillHeight()
    "#;
    for (control, spot, keys, kept, own) in [
        (picker, 125., &["7"][..], &[][..], &["inner time Int(7)"][..]),
        (tokens, 20., &["backspace", "7"], &[], &["inner removed Int(1)", r#"inner queried Text("7")"#]),
        (tokens, 45., &["7"], &["inner removed Int(1)"], &["inner removed Int(1)"]),
    ] {
        for (modifier, is_kept) in [(".takesFocus(false)", true), ("", false)] {
            let source = format!(r#"
                state query = ""
                VStack(spacing: 0) {{
                    TextField("Search", text: $query).fillWidth().frame(height: 40).onChange {{ emit("typed", newValue) }}
                    Media("inner").fillWidth().frame(height: 40){modifier}
                }}
            "#);
            let told = Heard::default();
            let (heard, _) = film(&source, [200., 80.], |index, page| {
                match index {
                    0 => _ = put_inside(page, "inner", control, &told, "inner"),
                    1 => click(page, 100., 20.),
                    2 => click(page, spot, 60.),
                    3 => keys.iter().for_each(|key| press(page, key)),
                    _ => return false,
                }
                true
            });
            let (outer, inner): (&[&str], &[&str]) = if is_kept { (&[r#"typed Text("7")"#], kept) } else { (&[], own) };
            assert_eq!((heard, told.take()), (outer.iter().map(|line| line.to_string()).collect(), inner.iter().map(|line| line.to_string()).collect()), "{spot} {modifier} {control}");
        }
    }
}
