#![forbid(unsafe_code)]

use std::{fs, path::Path};

const LATER: &str = include_str!("../../unsafe-later.txt");
const BORDER: &str = include_str!("../src/border.rs");

fn code(source: &str) -> String {
    let (mut code, mut rest) = (String::new(), source);
    while let Some(first) = rest.chars().next() {
        let in_name = code.ends_with(|last: char| last.is_alphanumeric() || last == '_');
        let raw = rest.trim_start_matches(['b', 'c']).strip_prefix('r');
        let marks = raw.map_or(0, |raw| raw.len() - raw.trim_start_matches('#').len());
        let raw = raw.and_then(|raw| raw[marks..].strip_prefix('"'));
        let length = if rest.starts_with("//") {
            rest.find('\n').unwrap_or(rest.len())
        } else if rest.starts_with("/*") {
            comment(rest)
        } else if let Some(raw) = raw.filter(|_| !in_name) {
            let end = format!("\"{}", "#".repeat(marks));
            let length = raw.find(&end).map_or(raw.len(), |at| at + end.len());
            rest.len() - raw.len() + length
        } else if first == '"' {
            1 + quoted(&rest[1..], '"')
        } else if first == '\'' && is_letter_literal(&rest[1..]) {
            1 + quoted(&rest[1..], '\'')
        } else {
            code.push(first);
            rest = &rest[first.len_utf8()..];
            continue;
        };
        code.extend(rest[..length].chars().filter(|&letter| letter == '\n'));
        code.push(' ');
        rest = &rest[length..];
    }
    code
}

fn comment(text: &str) -> usize {
    let (mut depth, mut at) = (0, 0);
    while at < text.len() {
        let step = match text.as_bytes()[at..] {
            [b'/', b'*', ..] => 1,
            [b'*', b'/', ..] => -1,
            _ => 0,
        };
        depth += step;
        at += if step == 0 { 1 } else { 2 };
        if depth == 0 {
            break;
        }
    }
    at
}

fn quoted(text: &str, end: char) -> usize {
    let mut is_escaped = false;
    for (at, letter) in text.char_indices() {
        if !is_escaped && letter == end {
            return at + 1;
        }
        is_escaped = !is_escaped && letter == '\\';
    }
    text.len()
}

fn is_letter_literal(text: &str) -> bool {
    text.starts_with('\\') || text.chars().nth(1) == Some('\'')
}

fn unsafe_lines(source: &str) -> Vec<usize> {
    if !source.contains("unsafe") {
        return Vec::new();
    }
    let is_part = |letter: char| letter.is_alphanumeric() || letter == '_';
    let code = code(source);
    let lines = code.lines().enumerate();
    lines
        .filter(|(_, line)| {
            line.split(|letter| !is_part(letter))
                .any(|word| word == "unsafe")
        })
        .map(|(at, _)| at + 1)
        .collect()
}

fn gather(root: &Path, folder: &Path, found: &mut Vec<String>, seen: &mut usize) {
    for entry in fs::read_dir(folder).unwrap().map(Result::unwrap) {
        let (path, kind) = (entry.path(), entry.file_type().unwrap());
        if kind.is_dir() && entry.file_name() != "target" {
            gather(root, &path, found, seen);
        } else if kind.is_file() && path.extension().is_some_and(|end| end == "rs") {
            *seen += 1;
            let lines = unsafe_lines(&fs::read_to_string(&path).unwrap());
            if !path.ends_with("bridge/src/border.rs") && !lines.is_empty() {
                let name = path
                    .strip_prefix(root)
                    .unwrap()
                    .display()
                    .to_string()
                    .replace('\\', "/");
                let recorded =
                    LATER
                        .lines()
                        .filter_map(|line| line.split_once(" | "))
                        .any(|(count, rest)| {
                            rest.split(" | ").next() == Some(name.as_str())
                                && count.parse() == Ok(lines.len())
                        });
                if recorded {
                    continue;
                }
                found.extend(
                    lines
                        .iter()
                        .map(|line| format!("{}:{line}", path.display())),
                );
            }
        }
    }
}

#[test]
fn only_the_border_is_unsafe() {
    let (mut found, mut seen) = (Vec::new(), 0);
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).parent().unwrap();
    gather(root, root, &mut found, &mut seen);
    assert!(seen > 5 && !unsafe_lines(BORDER).is_empty());
    assert_eq!(
        found,
        Vec::<String>::new(),
        "only bridge/src/border.rs may be unsafe, anything else is recorded in unsafe-later.txt"
    );
}

#[test]
fn every_exported_function_catches_a_panic() {
    let border = BORDER.replace("\r\n", "\n");
    let bodies: Vec<_> = border.split("extern \"C\" fn ").skip(1).collect();
    assert_eq!(bodies.len(), border.matches("no_mangle").count());
    for body in bodies {
        let start = body.split_once("{\n").unwrap().1.trim_start();
        assert!(
            [
                "change(",
                "guard(",
                "fill(",
                "fill_from_two(",
                "unsafe { $crate::answer(",
                "unsafe { $crate::answer_into("
            ]
            .iter()
            .any(|first| start.starts_with(first)),
            "{}",
            body.lines().next().unwrap()
        );
    }
    for (name, first) in [("answer", "guard("), ("answer_into", "fill(")] {
        let body = border
            .split_once(&format!("unsafe fn {name}(\n"))
            .unwrap()
            .1;
        let start = body.split_once(" {\n").unwrap().1.trim_start();
        assert!(start.starts_with(first), "{name}");
    }
}

#[test]
fn the_word_counts_only_in_code() {
    let quiet = r##"
        #![forbid(unsafe_code)]
        // unsafe
        /* unsafe /* unsafe */ unsafe */
        let a = ("unsafe", "\" unsafe", b"unsafe", r"unsafe\", r#"" unsafe "#, '"', '\'', '\\');
        fn unsafe_lines<'a>(not_unsafe: &'a str) {}
    "##;
    assert_eq!(unsafe_lines(quiet), []);
    assert_eq!(unsafe_lines("let a = '\"';\nunsafe { b() }"), [2]);
    assert_eq!(unsafe_lines("let a = \"\n\";\n#[unsafe(no_mangle)]"), [3]);
    assert_eq!(unsafe_lines("/* */ unsafe fn a<'a>() {}"), [1]);
}
