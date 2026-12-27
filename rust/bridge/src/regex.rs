#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes, find, keep};
use loom_regex::{Filter, Program};
use std::str::from_utf8;

const LINE_ENDS: [char; 5] = ['\n', '\r', '\u{85}', '\u{2028}', '\u{2029}'];

fn place(text: &str, part: &str) -> Option<u32> {
    let start = part.as_ptr().addr() - text.as_ptr().addr();
    let (start, end) = (
        u16::try_from(start).ok()?,
        u16::try_from(start + part.len() + 1).ok()?,
    );
    Some(u32::from(start) << 16 | u32::from(end))
}

pub(crate) fn program(pattern: Option<&[u8]>, group: i64) -> LoomBridgeAnswer {
    let group = (group != -1).then_some(group);
    keep(|_| 0, || Program::new(from_utf8(pattern?).ok()?, group))
}

pub(crate) fn matches(program: u64, text: Option<&[u8]>) -> Option<bool> {
    find::<Program>(program)?.matches(from_utf8(text?).ok()?)
}

pub(crate) fn extract(program: u64, text: Option<&[u8]>) -> Option<u32> {
    let text = from_utf8(text?).ok()?;
    place(text, find::<Program>(program)?.extract(text)?)
}

pub(crate) fn find_all(program: u64, text: &[u8], places: &mut [u32]) -> Option<()> {
    let text = from_utf8(text).ok()?;
    let parts = find::<Program>(program)?.find_all(text, places.len() as i64)?;
    for (to, part) in places.iter_mut().zip(parts) {
        *to = place(text, part)?;
    }
    Some(())
}

pub(crate) fn filter(pattern: Option<&[u8]>) -> LoomBridgeAnswer {
    keep(|_| 0, || Filter::new(from_utf8(pattern?).ok()?))
}

pub(crate) fn allows(filter: u64, text: Option<&[u8]>) -> Option<bool> {
    let (filter, text) = (find::<Filter>(filter)?, from_utf8(text?).ok()?);
    let line = text
        .strip_suffix("\r\n")
        .or_else(|| text.strip_suffix(LINE_ENDS));
    Some(
        filter.admits(text.len())
            && (filter.matches(text) || line.is_some_and(|line| filter.matches(line))),
    )
}

pub(crate) fn cost(input: usize, pattern: Option<&[u8]>) -> usize {
    let pattern = pattern.and_then(|pattern| from_utf8(pattern).ok());
    pattern.map_or(0, |pattern| loom_regex::evaluation_cost(input, pattern))
}

pub(crate) fn problem(pattern: Option<&[u8]>) -> LoomBridgeAnswer {
    bytes(|| loom_regex::problem(from_utf8(pattern?).ok()?).map(String::into_bytes))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{DONE, REFUSED, free};

    fn kept(pattern: &str, group: i64) -> u64 {
        let answer = program(Some(pattern.as_bytes()), group);
        assert_eq!(answer.state, DONE, "{pattern}");
        answer.id
    }

    #[test]
    fn parts_are_places_in_the_bytes_of_the_text() {
        let (text, program) = ("Жé 12, 345 6".as_bytes(), kept("([0-9])[0-9]+", 0));
        let mut places = [0; 3];
        assert_eq!(find_all(program, text, &mut places), Some(()));
        assert_eq!(places, [5 << 16 | 8, 9 << 16 | 13, 0]);
        assert_eq!(find_all(program, text, &mut places[..1]), Some(()));
        assert_eq!(extract(program, Some(text)), Some(5 << 16 | 8));
        assert_eq!(extract(program, Some(b"1 2")), None);
        assert_eq!(extract(kept("", 0), Some(b"")), Some(1));
        let whole = "a".repeat(loom_regex::INPUT_LIMIT);
        let end = whole.len() as u32 + 1;
        assert_eq!(extract(kept("a*", 0), Some(whole.as_bytes())), Some(end));
        assert!(free(program));
    }

    #[test]
    fn what_cannot_be_read_is_refused() {
        let long = "a".repeat(129);
        for (pattern, group) in [("(", 0), (&long, 0), ("a", 9), ("a", -2)] {
            assert_eq!(program(Some(pattern.as_bytes()), group).state, REFUSED);
        }
        assert_eq!(program(Some(b"\xFF"), 0).state, REFUSED);
        assert_eq!(program(None, 0).state, REFUSED);
        assert_eq!(filter(Some(b"[")).state, REFUSED);
        let (program, filter) = (kept("a", -1), filter(Some(b"a")).id);
        assert_eq!(matches(program, Some(b"ba")), Some(true));
        assert_eq!(matches(program, Some(b"a\xFF")), None);
        assert_eq!(matches(program, Some(&[b'a'; 4097])), None);
        assert_eq!(matches(filter, Some(b"a")), None);
        assert_eq!(allows(program, Some(b"a")), None);
        assert!(free(program) && free(filter));
        assert_eq!(matches(program, Some(b"a")), None);
    }

    #[test]
    fn a_filter_lets_one_line_end_through() {
        let filter = filter(Some(b"[a-z]")).id;
        let ask = |text: &str| allows(filter, Some(text.as_bytes()));
        for end in ["", "\n", "\r", "\r\n", "\u{85}", "\u{2028}", "\u{2029}"] {
            assert_eq!(ask(&format!("abc{end}")), Some(true), "{end:?}");
            assert_eq!(ask(&format!("ab1{end}")), Some(false), "{end:?}");
        }
        assert_eq!(ask("abc\n\n"), Some(false));
        assert_eq!(ask("abc\n\r"), Some(false));
        assert_eq!(ask(&"a".repeat(4096)), Some(true));
        assert_eq!(ask(&format!("{}\n", "a".repeat(4096))), Some(false));
        assert!(free(filter));
    }

    #[test]
    fn a_pattern_has_a_cost_and_a_problem() {
        assert_eq!(cost(7, Some(b"a{3}")), 40);
        assert_eq!(cost(7, Some(b"\xFF")), 0);
        let answer = problem(Some(b"(?=a)"));
        assert_eq!(answer.state, DONE);
        assert!(free(answer.id));
        assert_eq!(problem(Some(b"a")).state, REFUSED);
    }
}
