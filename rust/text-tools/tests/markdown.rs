#![allow(clippy::single_range_in_vec_init)]

use loom_text_tools::{Mark, Template, each_run, marks, needs_parsing, parse};
use std::borrow::Cow;
use std::ops::Range;

type Shown = (String, Vec<Range<usize>>, Vec<(Range<usize>, String)>);

fn parsed(text: &str) -> Shown {
    let found = parse(text, true);
    let links = found.links.into_iter().map(|link| (link.range, link.target.into_owned())).collect();
    (found.text.into_owned(), found.bold, links)
}

fn shown(text: &str, bold: &[Range<usize>], links: &[(Range<usize>, &str)]) -> Shown {
    (text.into(), bold.into(), links.iter().map(|(range, target)| (range.clone(), (*target).into())).collect())
}

#[test]
fn bold_and_links_keep_utf16_places() {
    let cases = [
        (
            "📌 **[See [e\u{301} [🐾]] now](wiki(a(b)))**[!](wiki(a(b))) [次](next)",
            shown("📌 See [e\u{301} [🐾]] now! 次", &[3..20], &[(3..21, "wiki(a(b))"), (22..23, "next")]),
        ),
        ("**a****b** **c", shown("ab c", &[0..2], &[])),
        ("*[*a](x)*[*](y)", shown("a", &[0..1], &[(0..1, "x")])),
        ("[a](<b c> 'title') [d]( e \"t\" )", shown("a d", &[], &[(0..1, "b c"), (2..3, "e")])),
        ("[a](b(c d) [e] [f(g)", shown("a [e] [f(g)", &[], &[(0..1, "b(c d")])),
    ];
    for (text, expected) in cases {
        assert_eq!(parsed(text), expected, "{text}");
    }
}

#[test]
fn escaped_and_joined_stars_stay_text() {
    let cases = [
        (r"🧮 [2\*\*3](power) is 8", shown("🧮 2**3 is 8", &[], &[(3..7, "power")])),
        (r"[a\*](x)* b", shown("a** b", &[], &[(0..2, "x")])),
        (r"[a\\**b**](x)", shown(r"a\b", &[2..3], &[(0..3, "x")])),
        (r"[C:\Users\me](file:\\server\share\)x)", shown(r"C:\Users\me", &[], &[(0..11, r"file:\server\share)x")])),
        ("**a** **\u{301}b", shown("a **\u{301}b", &[0..1], &[])),
        ("***\u{301}", shown("*\u{301}", &[], &[])),
    ];
    for (text, expected) in cases {
        assert_eq!(parsed(text), expected, "{text}");
    }
}

#[test]
fn text_without_marks_is_not_copied() {
    for text in ["", "plain", "2 * 3 * 4", "a [b] (c)", "**\u{301}"] {
        let found = parse(text, true);
        assert!(matches!(found.text, Cow::Borrowed(same) if same == text) && found.bold.is_empty(), "{text}");
    }
    assert!(needs_parsing("[", false) && needs_parsing("**", true) && !needs_parsing("**", false));
    assert_eq!(parse("**a** [b](c)", false).text, "**a** b");
}

#[test]
fn stars_inside_a_letter_do_not_need_parsing() {
    let needs = ["**", "***\u{903}", "**a\u{903}", "\u{600}***", "**\u{102B}"].map(|text| needs_parsing(text, true));
    assert_eq!(needs, [true; 5]);
    let needs = ["**\u{903}", "**\u{200D}", "**\u{E33}", "\u{600}**", "* *"].map(|text| needs_parsing(text, true));
    assert_eq!(needs, [false; 5]);
    assert_eq!(parse("**\u{903}", true).text, "**\u{903}");
    assert_eq!(parse("**\u{903}**", true).text, "\u{903}");
}

#[test]
fn runs_can_leave_unmatched_brackets_out() {
    let runs = |keep| {
        let mut runs = Vec::new();
        each_run("[a [b](c) d[", keep, |run, target| runs.push((run.to_owned(), target.map(str::to_owned))));
        runs
    };
    let run = |text: &str, target: Option<&str>| (text.to_owned(), target.map(str::to_owned));
    assert_eq!(runs(true), [run("[a ", None), run("b", Some("c")), run(" d[", None)]);
    assert_eq!(runs(false), [run("a ", None), run("b", Some("c")), run(" d", None)]);
}

#[test]
fn brackets_inside_code_do_not_make_links() {
    let text: Vec<u16> = "`[a](` [b](c)".encode_utf16().collect();
    let mark = Mark { open: 7, close: 9, target: 11..12, end: 12 };
    assert_eq!(marks(&text, &[0..6]), [mark]);
}

#[test]
fn templates_put_values_in_as_plain_text() {
    let mut template = Template::new("7F");
    let (name, count) = (template.insert("**Маша**"), template.insert("[3](x)"));
    let text = format!("**{name}** sent [{count} photos](open)");
    assert_eq!(template.substituted(&text), "****Маша**** sent [[3](x) photos](open)");
    let run = |text: &str, bold| (text.to_owned(), bold);
    assert_eq!(template.plain_runs(&text, false), [run("**Маша**", true), run(" sent [3](x) photos", false)]);
    assert_eq!(
        template.plain_runs(&text, true),
        [run("**Маша**", true), run(" sent ", false), run("[3](x) photos", true)]
    );
}

#[test]
fn a_template_holds_a_limited_amount() {
    let mut template = Template::new("7F");
    let first = template.insert(&"👍".repeat(199_999));
    let second = template.insert("a👍👍");
    assert_eq!(template.substituted(&second), "a\u{FFFD}");
    assert_eq!(template.insert("b"), "");
    assert_eq!(template.substituted(&(first.clone() + &first)).encode_utf16().count(), 400_000);
    let mut template = Template::new("7F");
    assert_eq!((0..300).filter(|_| !template.insert("a").is_empty()).count(), 256);
}

#[test]
fn hostile_texts_end() {
    for part in ["[", "**", "***\u{301}", "\\", "[](a(b)", "[](a\\(", "[](a \"", "[](<a", "*[*a](b)", "](", "[](a(b"] {
        let text = part.repeat(100_000);
        let found = parse(&text, true);
        assert!(found.text.len() <= text.len(), "{part}");
        assert_eq!(parse(&(text + ")"), false).bold, [], "{part}");
    }
}
