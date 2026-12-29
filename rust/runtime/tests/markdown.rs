use loom_runtime::model::Value;
use loom_runtime::session::Input;
use loom_runtime::span_storage::{RichMarkdown, composed, inline_style, rich_markdown as rich};
use loom_text_tools::{Markdown, each_run, parse};
use std::ops::Range;

fn basic_links<'a>(parsed: &'a Markdown<'_>) -> Vec<(Range<usize>, &'a str)> {
    parsed
        .links
        .iter()
        .map(|link| (link.range.clone(), link.target.as_ref()))
        .collect()
}

fn link_ranges(parsed: &Markdown<'_>) -> Vec<Range<usize>> {
    parsed.links.iter().map(|link| link.range.clone()).collect()
}

fn styled_ranges(parsed: &RichMarkdown, selected: impl Fn(u8) -> bool) -> Vec<Range<u32>> {
    parsed
        .runs()
        .filter_map(|(range, style, _)| selected(style).then_some(range))
        .collect()
}

fn linked_runs(parsed: &RichMarkdown) -> Vec<(Range<u32>, &str)> {
    parsed
        .runs()
        .filter_map(|(range, _, index)| Some((range, parsed.links[index? as usize].as_str())))
        .collect()
}

fn rich_targets(parsed: &RichMarkdown) -> Vec<&str> {
    linked_runs(parsed)
        .into_iter()
        .map(|(_, target)| target)
        .collect()
}

fn shown(source: &str) -> String {
    let parsed = rich(source).unwrap();
    let units: Vec<_> = parsed.text.encode_utf16().collect();
    let mut out = String::new();
    for (range, style, link) in parsed.runs() {
        let text = String::from_utf16_lossy(&units[range.start as usize..range.end as usize]);
        let (bold, italic, strike, spoiler, code) = inline_style(style);
        let styles: String = [
            (bold, 'b'),
            (italic, 'i'),
            (strike, 's'),
            (spoiler, 'h'),
            (code, 'c'),
        ]
        .into_iter()
        .filter_map(|(on, c)| on.then_some(c))
        .collect();
        let target = link
            .map(|i| format!("->{}", parsed.links[i as usize]))
            .unwrap_or_default();
        if styles.is_empty() && target.is_empty() {
            out.push_str(&text);
        } else {
            out.push_str(&format!("{{{styles}{target}|{text}}}"));
        }
    }
    out
}

#[test]
fn marks_with_nothing_inside_stay_visible() {
    for (source, expected) in [
        ("Card ****1234", "Card ****1234"),
        ("Card **** 1234", "Card **** 1234"),
        ("Rating: *****", "Rating: *****"),
        ("****", "****"),
        ("a ~~~~ b", "a ~~~~ b"),
        ("not ~~~struck~~~ out", "not ~~~struck~~~ out"),
        ("a |||| b", "a |||| b"),
        ("~~~~ then ~~old~~", "~~~~ then {s|old}"),
        ("|||| then ||secret||", "|||| then {h|secret}"),
    ] {
        assert_eq!(shown(source), expected, "{source}");
    }
}

#[test]
fn stars_close_the_nearest_fitting_mark() {
    for (source, expected) in [
        (
            "*one **two *three* four** five*",
            "{i|one }{bi|two three four}{i| five}",
        ),
        ("***both***", "{bi|both}"),
        ("***bold** italic*", "{bi|bold}{i| italic}"),
        ("***italic* bold**", "{bi|italic}{b| bold}"),
        ("****twice****", "{b|twice}"),
        ("*one**", "{i|one}*"),
        ("**one*", "*{i|one}"),
        ("*open **bold**", "*open {b|bold}"),
        ("2 * 3 * 5", "2 * 3 * 5"),
        ("**a** b **c", "{b|a} b **c"),
    ] {
        assert_eq!(shown(source), expected, "{source}");
    }
}

#[test]
fn brackets_keep_python_arguments_apart() {
    for (source, expected) in [
        ("f(*args) and g(*rest)", "f(*args) and g(*rest)"),
        ("f(**kw) and g(**rest)", "f(**kw) and g(**rest)"),
        ("(*really*) and [**now**]", "({i|really}) and [{b|now}]"),
        ("**Sorry :(**", "{b|Sorry :(}"),
        ("**Sorry :(** *[* {*{*", "{b|Sorry :(} {i|[} {{i|{}"),
        ("**) or** *]*", "{b|) or} {i|]}"),
    ] {
        assert_eq!(shown(source), expected, "{source}");
    }
}

#[test]
fn bold_text_may_touch_letters_and_quotes() {
    for (source, expected) in [
        ("これは**「重要」**です", "これは{b|「重要」}です"),
        ("**Note:**text", "{b|Note:}text"),
        ("слово**«Важно»**слово", "слово{b|«Важно»}слово"),
    ] {
        assert_eq!(shown(source), expected, "{source}");
    }
}

#[test]
fn code_ends_at_as_many_backticks_as_it_starts_with() {
    for (source, expected) in [
        ("Use ``a`b`` here", "Use {c|a`b} here"),
        ("`` `x` ``", "{c|`x`}"),
        ("```\nlet a = 1\n```", "{c|let a = 1}"),
        ("` a `", "{c|a}"),
        ("`  `", "{c|  }"),
        ("`a``b` c", "{c|a``b} c"),
        ("``a` b", "``a` b"),
        (r#"\``a`"#, "`{c|a}"),
        ("``**a** [b](c)``", "{c|**a** [b](c)}"),
    ] {
        assert_eq!(shown(source), expected, "{source}");
    }
}

#[test]
fn code_in_several_backticks_hides_brackets_from_links() {
    for (source, expected) in [
        ("[``]`(`` x](u)", "{c->u|]`(}{->u| x}"),
        ("``[a](`b`)`` [c](d)", "{c|[a](`b`)} {->d|c}"),
    ] {
        assert_eq!(shown(source), expected, "{source}");
    }
}

#[test]
fn a_link_leaves_its_title_out() {
    for (source, expected) in [
        (r#"[a](https://example.com "Title")"#, "https://example.com"),
        (
            r#"[a](https://example.com 'It is "it"')"#,
            "https://example.com",
        ),
        ("[a](https://example.com (Title))", "https://example.com"),
        (
            r#"[a](https://example.com/b_(c) "Title (d)")"#,
            "https://example.com/b_(c)",
        ),
        (
            r#"[a](https://example.com "say \"hi\"")"#,
            "https://example.com",
        ),
        (
            "[a](\n  https://example.com\n  \"Title\"\n)",
            "https://example.com",
        ),
        ("[a](<https://example.com/b c>)", "https://example.com/b c"),
        (
            r#"[a](<https://example.com/b)c> "Title")"#,
            "https://example.com/b)c",
        ),
        ("[a](<>)", ""),
        ("[a]()", ""),
    ] {
        let input = format!("{source}!");
        let basic = parse(&input, true);
        let parsed = rich(&input).unwrap();
        assert_eq!(basic_links(&basic), [(0..1, expected)], "{source}");
        assert_eq!(linked_runs(&parsed), [(0..1, expected)], "{source}");
        assert_eq!(parsed.text, "a!", "{source}");
    }
}

#[test]
fn a_target_that_only_looks_like_a_title_is_kept() {
    for (source, expected) in [
        ("[a](two words)", "two words"),
        (r#"[a](say "one" two)"#, r#"say "one" two"#),
        (r#"[a](b"c")"#, r#"b"c""#),
        ("[a](<b)", "<b"),
    ] {
        let basic = parse(source, true);
        let parsed = rich(source).unwrap();
        assert_eq!(
            basic
                .links
                .iter()
                .map(|l| l.target.as_ref())
                .collect::<Vec<_>>(),
            [expected],
            "{source}"
        );
        assert_eq!(rich_targets(&parsed), [expected], "{source}");
    }
}

#[test]
fn long_texts_of_open_marks_are_read_to_the_end() {
    for unit in [
        "*a ", "**a ", "***a** ", "*(", "`", "` ``", "[a](b \"", "[a](b '", "[a]((", "[a](()",
        "[a](<b ",
    ] {
        let source = unit.repeat(20_000) + " **end**";
        let parsed = rich(&source).unwrap();
        assert!(parsed.text.ends_with("end"), "{unit}");
        assert!(inline_style(parsed.runs().last().unwrap().1).0, "{unit}");
    }
}

#[test]
fn escaped_stars_match_the_rich_parser() {
    let source = r"[\*\*kwargs](python)";
    let basic = parse(source, true);
    let parsed = rich(source).unwrap();
    assert_eq!(basic.text, "**kwargs");
    assert_eq!(basic.text, parsed.text);
    assert_eq!(
        link_ranges(&basic),
        linked_runs(&parsed)
            .into_iter()
            .map(|(r, _)| r.start as usize..r.end as usize)
            .collect::<Vec<_>>()
    );
    assert!(basic.bold.is_empty());
}

#[test]
fn markers_next_to_escaped_stars_still_open_and_close_bold() {
    let parsed = parse(r"**[é\] \*](x)** and **y**", true);
    assert_eq!(parsed.text, "é] * and y");
    assert_eq!(parsed.bold, [0..4, 9..10]);
    assert_eq!(parsed.links.len(), 1);
    assert_eq!(parsed.links[0].range, 0..4);
}

#[test]
fn balanced_label_and_target_use_rendered_utf16_ranges() {
    let source = "📌 **[See [e\u{301} [🐾]] now](wiki(a(b)))**[!](wiki(a(b))) [次](next)";
    let parsed = parse(source, true);
    assert_eq!(
        parsed.text.as_bytes(),
        "📌 See [e\u{301} [🐾]] now! 次".as_bytes()
    );
    assert_eq!(parsed.bold.len(), 1);
    assert_eq!(parsed.bold[0], 3..20);
    assert_eq!(
        basic_links(&parsed),
        [(3..21, "wiki(a(b))"), (22..23, "next")]
    );
}

#[test]
fn escaped_brackets_do_not_change_label_depth() {
    let source = r"[a \[b [c\]d] **e**](p\)q)";
    let plain = parse(source, true);
    assert_eq!(plain.text, "a [b [c]d] e");
    assert_eq!(plain.bold, [11..12]);
    assert_eq!(basic_links(&plain), [(0..12, "p)q")]);
    let only = parse(source, false);
    assert_eq!(only.text, "a [b [c]d] **e**");
    assert!(only.bold.is_empty());
    assert_eq!(only.links.len(), 1);
    assert_eq!(only.links[0].range, 0..16);
}

#[test]
fn an_escaped_backtick_does_not_hide_a_later_rich_link() {
    let later = rich(r"Close it with \` first, see [docs](https://example.com) or `help`").unwrap();
    assert_eq!(later.text, "Close it with ` first, see docs or help");
    assert_eq!(linked_runs(&later), [(27..31, "https://example.com")]);
    assert_eq!(
        styled_ranges(&later, |style| inline_style(style).4)
            .iter()
            .map(Range::len)
            .collect::<Vec<_>>(),
        [4]
    );
    let label = rich(r"[a \` b](u) `y`").unwrap();
    assert_eq!(label.text, "a ` b y");
    assert_eq!(linked_runs(&label), [(0..5, "u")]);
    let escaped = rich(r"\\`[a](u)` [b](v)").unwrap();
    assert_eq!(escaped.text, r"\[a](u) b");
    assert_eq!(rich_targets(&escaped), ["v"]);
}

#[test]
fn escaped_opening_brackets_do_not_start_links() {
    for source in [r"\[x](y)", r"a\[x](y)"] {
        let escaped = parse(source, true);
        assert_eq!(escaped.text, source);
        assert!(escaped.links.is_empty());
    }
    let unescaped = parse(r"\\[x](y)", true);
    assert_eq!(unescaped.text, r"\\x");
    assert_eq!(basic_links(&unescaped), [(2..3, "y")]);
}

#[test]
fn escaped_backslashes_can_precede_escaped_terminators() {
    let slashes = "\\".repeat(3);
    let source = format!("[\u{301}x{slashes}]y](地{slashes})図)");
    let parsed = parse(&source, true);
    assert_eq!(parsed.text, "\u{301}x\\]y");
    assert_eq!(basic_links(&parsed), [(0..5, r"地\)図")]);
}

#[test]
fn even_backslashes_do_not_escape_brackets_or_target_ends() {
    let linked = parse(r"[a\\](x)", true);
    assert_eq!(linked.text, r"a\");
    assert_eq!(basic_links(&linked), [(0..2, "x")]);
    assert_eq!(parse(r"[a\\\](x)", true).text, r"[a\\\](x)");
    let target = parse(r"[x](a\\))", true);
    assert_eq!(target.text, "x)");
    assert_eq!(
        target
            .links
            .iter()
            .map(|l| l.target.as_ref())
            .collect::<Vec<_>>(),
        [r"a\"]
    );
}

#[test]
fn inner_link_wins_without_capturing_surrounding_text() {
    let source = "[broken [outer [ok](a[b]) tail](b) [end](c)";
    for keep in [true, false] {
        let mut labels = Vec::new();
        let mut targets = Vec::new();
        each_run(source, keep, |label, target| {
            labels.push(label.to_owned());
            targets.push(target.map(str::to_owned));
        });
        let mut expected = if keep {
            vec!["[broken [outer "]
        } else {
            vec!["broken ", "outer "]
        };
        let mut destinations = vec![None; expected.len()];
        expected.extend(["ok", " tail](b) ", "end"]);
        destinations.extend([Some("a[b]"), None, Some("c")]);
        assert_eq!(labels, expected);
        assert_eq!(
            targets.iter().map(Option::as_deref).collect::<Vec<_>>(),
            destinations
        );
    }
}

#[test]
fn bold_markers_straddling_both_label_edges() {
    let parsed = parse("🧭*[*[地図]*](map)*!", true);
    assert_eq!(parsed.text, "🧭[地図]!");
    assert_eq!(parsed.bold.len(), 1);
    assert_eq!(parsed.bold[0], 2..6);
    assert_eq!(basic_links(&parsed), [(2..6, "map")]);
}

#[test]
fn deep_labels_and_unmatched_openers_do_not_hide_later_links() {
    let opens = "[".repeat(20_000);
    let label = format!("{opens}x{}", "]".repeat(20_000));
    let source = format!("{opens}[{label}](one)[y](two)");
    let parsed = parse(&source, true);
    assert_eq!(parsed.text, format!("{opens}{label}y"));
    assert_eq!(
        basic_links(&parsed),
        [(20_000..60_001, "one"), (60_001..60_002, "two")]
    );
}

#[test]
fn escaped_leading_bracket_does_not_start_link_or_swallow_later_links() {
    let plain = parse(r"\[foo](bar)", true);
    assert_eq!(plain.text, r"\[foo](bar)");
    assert!(plain.links.is_empty());
    let even = parse(r"\\[foo](bar)", true);
    assert_eq!(even.text, r"\\foo");
    assert_eq!(
        even.links
            .iter()
            .map(|l| l.target.as_ref())
            .collect::<Vec<_>>(),
        ["bar"]
    );
    let parsed = rich(r"\[a](x [b](c))").unwrap();
    assert_eq!(parsed.text, "[a](x b)");
    assert_eq!(rich_targets(&parsed), ["c"]);
}

fn has_outer_style(style: u8) -> bool {
    let (bold, italic, strike, spoiler, _) = inline_style(style);
    bold || italic || strike || spoiler
}

#[test]
fn markers_inside_code_and_links_do_not_close_outer_formatting() {
    for marker in ["*", "**", "~~", "||"] {
        let width = marker.len() as u32;
        let code = rich(&format!("a {marker}b `{marker}` c")).unwrap();
        assert_eq!(code.text, format!("a {marker}b {marker} c"));
        let start = 4 + width;
        assert_eq!(
            styled_ranges(&code, |style| inline_style(style).4),
            [start..start + width]
        );
        assert!(
            code.runs().all(|(_, style, _)| !has_outer_style(style)),
            "{marker}"
        );
        let link = rich(&format!("a {marker}b [c](u/{marker}) d")).unwrap();
        assert_eq!(link.text, format!("a {marker}b c d"));
        assert_eq!(rich_targets(&link), [format!("u/{marker}")]);
        assert!(
            link.runs().all(|(_, style, _)| !has_outer_style(style)),
            "{marker}"
        );
        let closed = rich(&format!("{marker}b `{marker}` [c](u/{marker}) d{marker} e")).unwrap();
        assert_eq!(closed.text, format!("b {marker} c d e"));
        let ranges = styled_ranges(&closed, has_outer_style);
        assert_eq!(
            ranges.iter().map(|r| r.len()).sum::<usize>(),
            6 + marker.len()
        );
        assert_eq!(ranges.first().unwrap().start, 0);
    }
}

#[test]
fn keycap_asterisks_are_not_formatting_markers() {
    let keycap = "*\u{FE0F}\u{20E3}";
    for source in [
        format!("{keycap}100{keycap}"),
        format!("dial {keycap}{keycap}21#"),
        "*\u{20E3} or *\u{20E3}".into(),
        format!("*{keycap} x"),
    ] {
        let parsed = rich(&source).unwrap();
        assert!(
            parsed.text.encode_utf16().eq(source.encode_utf16()),
            "{source}"
        );
        assert!(
            parsed
                .runs()
                .all(|r| !inline_style(r.1).1 && !inline_style(r.1).0),
            "{source}"
        );
    }
    let italic = rich(&format!("*press {keycap} now* please")).unwrap();
    assert!(
        italic
            .text
            .encode_utf16()
            .eq(format!("press {keycap} now please").encode_utf16())
    );
    assert_eq!(
        styled_ranges(&italic, |style| inline_style(style).1),
        [0..13]
    );
    let bold = rich(&format!("**{keycap}** and *{keycap}*")).unwrap();
    assert!(
        bold.text
            .encode_utf16()
            .eq(format!("{keycap} and {keycap}").encode_utf16())
    );
    assert_eq!(styled_ranges(&bold, |style| inline_style(style).0), [0..3]);
    assert_eq!(styled_ranges(&bold, |style| inline_style(style).1), [8..11]);
}

#[test]
fn unmatched_brackets_keep_later_spoilers_hidden() {
    for marker in ["[", "[a](", "`", "]", ")"] {
        for count in [1, 9, 2_000] {
            let source = marker.repeat(count) + " nobody saw this ending coming at all: ||secret||";
            let parsed = rich(&source).unwrap();
            let units = parsed.text.encode_utf16().collect::<Vec<_>>();
            let hidden = parsed
                .runs()
                .filter(|r| inline_style(r.1).3)
                .map(|(r, _, _)| String::from_utf16_lossy(&units[r.start as usize..r.end as usize]))
                .collect::<Vec<_>>();
            assert_eq!(hidden, ["secret"], "{count} of {marker}");
        }
    }
}

#[test]
fn bold_and_links_keep_their_places_in_mixed_scripts() {
    let words = [
        "bold",
        "привет",
        "你好",
        "🔥 x",
        "👍🏽",
        "e\u{301}",
        "שלום",
        "“q”",
        "€ 5",
        "a\u{0}b",
        " ",
    ];
    let mut state = 5u64;
    let mut next = |limit: usize| {
        state = state
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        (state >> 33) as usize % limit
    };
    for _ in 0..2_000 {
        let mut source = String::new();
        let mut text = String::new();
        let mut bold = Vec::new();
        let mut links = Vec::new();
        for _ in 0..1 + next(8) {
            let word = words[next(words.len())];
            let start = text.encode_utf16().count();
            let range = start..start + word.encode_utf16().count();
            match next(4) {
                0 => {
                    source += &format!("**{word}**");
                    bold.push(range);
                }
                1 => {
                    source += &format!("[{word}](u)");
                    links.push(range);
                }
                2 => {
                    source += &format!("[**{word}**](u)");
                    bold.push(range.clone());
                    links.push(range);
                }
                _ => source += word,
            }
            source.push('.');
            text += word;
            text.push('.');
        }
        let parsed = parse(&source, true);
        assert_eq!(parsed.text.as_bytes(), text.as_bytes(), "{source}");
        assert_eq!(parsed.bold, bold, "{source}");
        assert_eq!(link_ranges(&parsed), links, "{source}");
    }
}

#[test]
fn stars_joined_with_a_combining_mark_stay_text() {
    for mark in ["\u{301}", "\u{FE0F}\u{20E3}"] {
        let source = format!("**a** **{mark}b [c](u) **d**");
        let parsed = parse(&source, true);
        assert!(
            parsed
                .text
                .encode_utf16()
                .eq(format!("a **{mark}b c d").encode_utf16())
        );
        assert_eq!(
            parsed.bold.iter().map(Range::len).collect::<Vec<_>>(),
            [1, 1]
        );
        assert_eq!(
            parsed
                .links
                .iter()
                .map(|l| l.range.len())
                .collect::<Vec<_>>(),
            [1]
        );
    }
}

#[test]
fn spans_without_markers_keep_their_runs_and_marked_ones_are_parsed() {
    fn read<T, const N: usize>(
        texts: [&str; N],
        mode: &str,
        check: impl FnOnce(
            loom_runtime::values::Values<'_>,
            loom_runtime::span_storage::Spans<'_>,
        ) -> Option<T>,
    ) -> T {
        let fields = texts.map(|text| {
            [
                ("text", Input::Text(text)),
                ("weight", Input::Text("medium")),
            ]
        });
        let items = fields.each_ref().map(|item| Input::Record(item));
        composed(Input::List(&items), mode, Input::Null, "", check).unwrap()
    }
    let plain = |mode: &str| {
        read(
            ["One ~ two | three ", "привет ⭐ e\u{301}"],
            mode,
            |values, spans| {
                let mut runs = Vec::new();
                for run in spans.runs {
                    let Value::Record(id) = run.attributes else {
                        panic!("missing span attributes")
                    };
                    let (keys, items) = values.record(id).unwrap();
                    let mut fields = Vec::new();
                    for (&key, &item) in keys.iter().zip(items) {
                        let Value::String(id) = item else {
                            panic!("non-string plain attribute")
                        };
                        fields.push((
                            values.string(key).unwrap().to_owned(),
                            values.string(id).unwrap().to_owned(),
                        ));
                    }
                    fields.sort();
                    runs.push((run.location, run.length, fields));
                }
                Some((values.string(spans.text).unwrap().to_owned(), runs))
            },
        )
    };
    assert_eq!(plain("rich"), plain(""));
    read(
        ["Plain ", "a **bold** word", " and `code`"],
        "rich",
        |values, spans| {
            assert_eq!(
                values.string(spans.text).unwrap(),
                "Plain a bold word and code"
            );
            assert!(
                spans
                    .runs
                    .iter()
                    .any(|run| values.lookup(run.attributes, "code").unwrap() == Value::Bool(true))
            );
            Some(())
        },
    );
    read(["a **b** ", "[c](d)"], "links", |values, spans| {
        assert_eq!(values.string(spans.text).unwrap(), "a **b** c");
        Some(())
    });
}
