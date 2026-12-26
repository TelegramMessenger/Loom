#![forbid(unsafe_code)]

use loom_compiler::libraries::Libraries;
use loom_compiler::{CompileError, Compiled, Options, compile};

fn compiled(source: &str) -> Result<Compiled, CompileError> {
    let libraries = Libraries::standard();
    compile(
        source,
        &Options {
            trust: loom_compiler::Trust::App,
            prelude: None,
            libraries: &libraries,
            resolver: None,
            source_id: None,
            lints: false,
            pixels: false,
        },
    )
}

#[test]
fn a_block_in_a_color_is_an_error_at_its_modifier() {
    for (name, arguments) in [
        ("background", ".accent, opacity: {}"),
        ("color", ".text, alpha: {}"),
        ("tint", "light: {}, dark: .accent"),
        ("border", "light: .text, dark: {}, width: 1"),
    ] {
        let error = compiled(&format!("VStack {{\n    Rect().{name}({arguments})\n}}")).err().unwrap();
        assert!(error.message.starts_with(&format!("unknown action modifier .{name}")), "{}", error.message);
        assert_eq!((error.line, error.column), (2, 12));
    }
    assert!(compiled("VStack {\n    Rect().background(.accent, opacity: 0.5)\n}").is_ok());
}

#[test]
fn either_branch_can_be_nil_for_an_optional_type() {
    let page = |value: &str| {
        format!(
            "type Row {{ title: string, footer: string? }}\n\
             component Cell(row: Row) {{ Text(row.footer ?? row.title) }}\n\
             state on = true\n\
             VStack {{\n    let a: string? = {value}\n    Text(a ?? \"\")\n    Cell(row: [\"title\": \"a\", \"footer\": {value}])\n}}"
        )
    };
    for value in ["on ? \"x\" : nil", "on ? nil : \"x\"", "on ? nil : on ? \"x\" : nil", "on ? \"x\" : \"y\"", "nil"] {
        assert!(compiled(&page(value)).is_ok(), "{value}");
    }
    let error = compiled(&page("on ? 3 : nil")).err().unwrap();
    assert_eq!(error.message, "expected string, got int");
}

#[test]
fn a_reorderable_loop_needs_a_key_that_follows_its_item() {
    let page = |items: &str, key: &str| {
        format!(
            "state xs = {items}\nVStack {{\n    for x in xs{key} {{ Text(\"a\") }}.onMove {{ xs.move(from: from, to: to) }}\n}}"
        )
    };
    for (items, key) in [("[1, 2]", ""), ("[[n: 1], [n: 2]]", ""), ("[]", "")] {
        let error = compiled(&page(items, key)).err().unwrap();
        assert!(
            error.message.starts_with("a for loop with .onMove needs a key that follows its item"),
            "{}",
            error.message
        );
        assert_eq!(error.line, 3);
    }
    for (items, key) in
        [("[1, 2]", " key x"), ("[[id: 1], [id: 2]]", ""), ("[[key: 1], [key: 2]]", ""), ("[[n: 1]]", " key x.n")]
    {
        assert!(compiled(&page(items, key)).is_ok(), "{items}{key}");
    }
}

#[test]
fn a_hold_to_move_is_not_yet_supported() {
    let error = compiled("state xs = [1]\nVStack {\n    for x in xs key x { Text(\"a\") }.onMove(hold: true) { }\n}")
        .err()
        .unwrap();
    assert!(error.message.contains("hold"), "{}", error.message);
    assert!(error.message.contains("supported yet"), "{}", error.message);
}

#[test]
fn a_move_takes_from_and_to() {
    for change in ["xs.move(0, 1)", "xs.move(to: 1, from: 0)", "xs.move(from: 0)", "xs.move(from: 0, to: 1, by: 2)"] {
        let error = compiled(&format!("state xs = [1, 2]\non go() {{ {change} }}\nText(\"a\")")).err().unwrap();
        assert!(!error.message.is_empty(), "{change}");
    }
    assert!(compiled("state xs = [[tags: [1, 2]]]\non go(i) { xs[i].tags.move(from: 0, to: 1) }\nText(\"a\")").is_ok());
}

#[test]
fn lifted_is_known_only_in_the_rows_of_a_reorderable_loop() {
    let error =
        compiled("state xs = [1]\nVStack {\n    for x in xs key x { Text(lifted ? \"a\" : \"b\") }\n}").err().unwrap();
    assert!(error.message.contains("lifted"), "{}", error.message);
    let error = compiled(
        "state xs = [1]\nVStack {\n    for x in xs key x { Text(\"a\") }.onMove { }\n    Text(lifted ? \"a\" : \"b\")\n}",
    )
    .err()
    .unwrap();
    assert!(error.message.contains("lifted"), "{}", error.message);
    let page = "state xs = [1]\nstate ys = [[id: 1, zs: [1]]]\nVStack {\n    for y in ys {\n        \
                for z in y.zs key z { Text(lifted ? \"a\" : \"b\") }.onMove { }\n        Text(lifted ? \"c\" : \"d\")\n    \
                }.onMove { }\n}";
    assert!(compiled(page).is_ok());
    let shadowed = "state xs = [1]\nVStack {\n    for x in xs key x {\n        let lifted = 3\n        \
                    Text(\"\\(lifted + 1)\")\n    }.onMove { }\n}";
    assert!(compiled(shadowed).is_ok());
}

#[test]
fn modifier_failures_point_at_the_invalid_argument() {
    for (modifier, expected) in [
        ("crossfade(host: true)", "1:21: crossfade takes seconds and hosted:"),
        ("counter(mode: \"b\")", "1:11: counter() has one behaviour; it takes count:, kerned: and reversed:"),
        ("glassGroup(4, 5)", "1:11: glassGroup takes one value, spacing:"),
        ("aboveNatives(bad: true)", "1:24: aboveNatives takes a condition and inScroll:"),
    ] {
        let diagnostic = compiled(&format!("Text(\"a\").{modifier}")).err().unwrap();
        assert_eq!(diagnostic.to_string(), expected);
    }
}

#[test]
fn inline_loops_require_a_bounded_literal() {
    let message = "inline for repeats a list literal when compiling: write the list in place or pass it through component parameters and record fields, with at most 256 items; use for to repeat a list that is known only at run time";
    let source = "state rows = []\ninline for row in rows { Text(row) }";
    assert_eq!(compiled(source).err().unwrap().to_string(), format!("2:1: {message}"));
    let source = "inline for x in [] { Text(x) }.id(\"x\")";
    assert_eq!(compiled(source).err().unwrap().to_string(), "1:31: an inline for takes no modifiers");
    let page = |n| format!("inline for x in [{}] {{ Text(str(x)) }}", vec!["0"; n].join(","));
    assert!(compiled(&page(256)).is_ok());
    assert_eq!(compiled(&page(257)).err().unwrap().to_string(), format!("1:1: {message}"));
}

#[test]
fn host_growing_lists_make_expensive_loop_warning_opt_in() {
    let libraries = Libraries::standard();
    let options = Options {
        trust: loom_compiler::Trust::App,
        prelude: None,
        libraries: &libraries,
        resolver: None,
        source_id: None,
        lints: true,
        pixels: false,
    };
    let page = "state items = []\non update(rows) { items = rows }\nVStack { for item in items { Text(str(item)) } }";
    let standalone = compile(page, &options).unwrap();
    assert!(standalone.warnings.iter().any(|w| w.message.contains("builds every row")));
    let prelude = loom_compiler::Prelude::parse("let growingLists = [\"items\"]").unwrap();
    let options = Options { prelude: Some(&prelude), ..options };
    let regular = compile(page, &options).unwrap();
    let checked = loom_compiler::compile_with_performance_checks(page, &options).unwrap();
    assert_eq!(regular.document.encoded().unwrap(), checked.document.encoded().unwrap());
    assert!(!regular.warnings.iter().any(|w| w.message.contains("builds every row")));
    assert!(checked.warnings.iter().any(|w| w.message.contains("builds every row")));
}
