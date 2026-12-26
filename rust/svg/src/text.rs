use crate::tables::{EXTENDING, PREPENDING};

fn within(table: &[(u32, u32)], c: char) -> bool {
    let value = u32::from(c);
    let after = table.partition_point(|&(low, _)| low <= value);
    after > 0 && value <= table[after - 1].1
}

#[derive(Clone, Copy, PartialEq)]
enum Jamo {
    Leading,
    Vowel,
    Trailing,
    Open,
    Closed,
}

fn jamo(c: char) -> Option<Jamo> {
    match u32::from(c) {
        0x1100..=0x115f | 0xa960..=0xa97c => Some(Jamo::Leading),
        0x1160..=0x11a7 | 0xd7b0..=0xd7c6 => Some(Jamo::Vowel),
        0x11a8..=0x11ff | 0xd7cb..=0xd7fb => Some(Jamo::Trailing),
        v @ 0xac00..=0xd7a3 => Some(if (v - 0xac00).is_multiple_of(28) {
            Jamo::Open
        } else {
            Jamo::Closed
        }),
        _ => None,
    }
}

fn is_pictograph(c: char) -> bool {
    matches!(u32::from(c), 0xa9 | 0xae | 0x203c | 0x2049 | 0x2122 | 0x2139 | 0x2194..=0x21aa | 0x231a..=0x23fa | 0x24c2 | 0x25aa..=0x27bf | 0x2934..=0x2b55 | 0x3030 | 0x303d | 0x3297 | 0x3299 | 0x1f000..=0x1faff)
}

fn is_linker(c: char) -> bool {
    matches!(u32::from(c), 0x94d | 0x9cd | 0xacd | 0xb4d | 0xc4d | 0xd4d)
}

fn is_consonant(c: char) -> bool {
    matches!(u32::from(c), 0x915..=0x939 | 0x958..=0x95f | 0x995..=0x9b9 | 0xa95..=0xab9 | 0xb15..=0xb39 | 0xc15..=0xc39 | 0xd15..=0xd3a)
}

fn is_control(c: char) -> bool {
    c.is_control() || matches!(c, '\u{2028}' | '\u{2029}' | '\u{200b}' | '\u{feff}')
}

#[inline]
pub(crate) fn cluster_length(s: &str) -> usize {
    match s.as_bytes() {
        [first, second, ..] if first.is_ascii() && second.is_ascii() => {
            if *first == b'\r' && *second == b'\n' {
                2
            } else {
                1
            }
        }
        _ => long_cluster_length(s),
    }
}

fn long_cluster_length(s: &str) -> usize {
    let mut rest = s.char_indices();
    let Some((_, first)) = rest.next() else {
        return 0;
    };
    let mut previous = first;
    let mut pictograph = is_pictograph(first);
    let mut linked = false;
    let mut flags = usize::from(('\u{1f1e6}'..='\u{1f1ff}').contains(&first));
    for (at, c) in rest {
        let joined = if previous == '\r' {
            c == '\n'
        } else if is_control(previous) || (is_control(c) && c != '\u{200c}' && c != '\u{200d}') {
            false
        } else if within(EXTENDING, c)
            || within(PREPENDING, previous)
            || (previous == '\u{200d}' && pictograph && is_pictograph(c))
        {
            true
        } else if ('\u{1f1e6}'..='\u{1f1ff}').contains(&c) && flags == 1 {
            flags = 2;
            true
        } else if linked && is_consonant(c) {
            true
        } else {
            matches!(
                (jamo(previous), jamo(c)),
                (
                    Some(Jamo::Leading),
                    Some(Jamo::Leading | Jamo::Vowel | Jamo::Open | Jamo::Closed)
                ) | (
                    Some(Jamo::Open | Jamo::Vowel),
                    Some(Jamo::Vowel | Jamo::Trailing)
                ) | (Some(Jamo::Closed | Jamo::Trailing), Some(Jamo::Trailing))
            )
        };
        if !joined {
            return at;
        }
        linked = is_linker(c) || (linked && within(EXTENDING, c));
        pictograph |= is_pictograph(c);
        previous = c;
    }
    s.len()
}

pub(crate) struct Clusters<'a>(&'a str);

impl<'a> Iterator for Clusters<'a> {
    type Item = (usize, &'a str);

    fn next(&mut self) -> Option<Self::Item> {
        if self.0.is_empty() {
            return None;
        }
        let length = cluster_length(self.0);
        let (first, rest) = self.0.split_at(length);
        self.0 = rest;
        Some((length, first))
    }
}

pub(crate) fn clusters(s: &str) -> Clusters<'_> {
    Clusters(s)
}

fn boundaries(s: &str) -> impl Iterator<Item = (usize, &str)> {
    clusters(s).scan(0, |at, (length, cluster)| {
        let start = *at;
        *at += length;
        Some((start, cluster))
    })
}

fn is_boundary(s: &str, at: usize) -> bool {
    if at == 0 || at == s.len() {
        return true;
    }
    let bytes = s.as_bytes();
    if bytes[at - 1].is_ascii() && bytes[at].is_ascii() {
        return !(bytes[at - 1] == b'\r' && bytes[at] == b'\n');
    }
    boundaries(s).any(|(start, _)| start == at)
}

pub(crate) fn count(s: &str) -> usize {
    if s.is_ascii() && !s.contains('\r') {
        return s.len();
    }
    clusters(s).count()
}

pub(crate) fn offset(s: &str, characters: usize) -> usize {
    clusters(s).take(characters).map(|(length, _)| length).sum()
}

pub(crate) fn prefix(s: &str, characters: usize) -> &str {
    &s[..offset(s, characters)]
}

pub(crate) fn drop_first(s: &str, characters: usize) -> &str {
    &s[offset(s, characters)..]
}

pub(crate) fn drop_last(s: &str, characters: usize) -> &str {
    prefix(s, count(s).saturating_sub(characters))
}

pub(crate) fn drop_ends(s: &str) -> &str {
    drop_last(drop_first(s, 1), 1)
}

pub(crate) fn find_char(s: &str, wanted: char) -> Option<usize> {
    let first = s.find(wanted)?;
    if s.as_bytes()[..first].is_ascii()
        && is_char(&s[first..][..cluster_length(&s[first..])], wanted)
    {
        let before_return = first > 0 && s.as_bytes()[first - 1] == b'\r' && wanted == '\n';
        if !before_return {
            return Some(first);
        }
    }
    boundaries(s)
        .find(|(_, cluster)| is_char(cluster, wanted))
        .map(|(at, _)| at)
}

pub(crate) fn rfind_char(s: &str, wanted: char) -> Option<usize> {
    let last = s.rfind(wanted)?;
    if s.is_ascii() && !s.contains('\r') {
        return Some(last);
    }
    boundaries(s)
        .filter(|(_, cluster)| is_char(cluster, wanted))
        .last()
        .map(|(at, _)| at)
}

pub(crate) fn contains_char(s: &str, wanted: char) -> bool {
    find_char(s, wanted).is_some()
}

pub(crate) fn is_char(cluster: &str, wanted: char) -> bool {
    let mut chars = cluster.chars();
    chars.next() == Some(wanted) && chars.next().is_none()
}

pub(crate) fn starts_with(s: &str, start: &str) -> bool {
    s.starts_with(start) && is_boundary(s, start.len())
}

pub(crate) fn ends_with(s: &str, end: &str) -> bool {
    s.ends_with(end) && is_boundary(s, s.len() - end.len())
}

pub(crate) fn is_space_character(cluster: &str) -> bool {
    cluster.chars().next().is_some_and(char::is_whitespace)
}

pub(crate) fn split(s: &str, separates: impl Fn(&str) -> bool) -> Vec<&str> {
    let mut parts = Vec::new();
    let mut start = 0;
    for (at, cluster) in boundaries(s) {
        if separates(cluster) {
            if at > start {
                parts.push(&s[start..at]);
            }
            start = at + cluster.len();
        }
    }
    if s.len() > start {
        parts.push(&s[start..]);
    }
    parts
}

pub(crate) fn split_on(s: &str, separator: char) -> Vec<&str> {
    split(s, |cluster| is_char(cluster, separator))
}

pub(crate) fn words(s: &str) -> Vec<&str> {
    split(s, is_space_character)
}

pub(crate) fn lowercased(s: &str) -> String {
    if s.is_ascii() {
        return s.to_ascii_lowercase();
    }
    s.chars().flat_map(char::to_lowercase).collect()
}

fn in_spaces(c: char) -> bool {
    matches!(
        c,
        '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'
            ..='\u{200b}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

fn in_newlines(c: char) -> bool {
    matches!(c, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}')
}

pub(crate) fn trim_set(s: &str, newlines: bool) -> &str {
    s.trim_matches(|c| in_spaces(c) || (newlines && in_newlines(c)))
}

fn trim_lines(s: &str, newlines: bool) -> &str {
    let (Some(&first), Some(&last)) = (s.as_bytes().first(), s.as_bytes().last()) else {
        return s;
    };
    let plain = |byte: u8| byte > 0x20 && byte < 0x80;
    if plain(first) && plain(last) {
        return s;
    }
    let is_space =
        |byte: u8| byte == 0x20 || byte == 0x09 || (newlines && (0x0a..=0x0d).contains(&byte));
    let bytes = s.as_bytes();
    let Some(start) = bytes.iter().position(|&b| !is_space(b)) else {
        return "";
    };
    let end = bytes
        .iter()
        .rposition(|&b| !is_space(b))
        .map_or(start, |at| at + 1);
    if bytes[start] < 0x80 && bytes[end - 1] < 0x80 {
        &s[start..end]
    } else {
        trim_set(s, newlines)
    }
}

pub(crate) fn trimmed(s: &str) -> &str {
    trim_lines(s, false)
}

pub(crate) fn trimmed_lines(s: &str) -> &str {
    trim_lines(s, true)
}

fn hexadecimal(digits: &str) -> Option<f64> {
    let (mantissa, exponent) = match digits.find(['p', 'P']) {
        Some(at) => (&digits[..at], Some(&digits[at + 1..])),
        None => (digits, None),
    };
    let (whole, fraction) = mantissa.split_once('.').unwrap_or((mantissa, ""));
    if whole.is_empty() && fraction.is_empty() {
        return None;
    }
    let mut value = 0.0;
    for c in whole.chars() {
        value = value * 16.0 + f64::from(c.to_digit(16)?);
    }
    let mut scale = 1.0;
    for c in fraction.chars() {
        scale /= 16.0;
        value += f64::from(c.to_digit(16)?) * scale;
    }
    let power = match exponent {
        Some(text) => {
            let (negative, rest) = match text.as_bytes().first() {
                Some(b'-') => (true, &text[1..]),
                Some(b'+') => (false, &text[1..]),
                _ => (false, text),
            };
            if rest.is_empty() || !rest.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            let size = rest.parse::<i32>().unwrap_or(100_000).min(100_000);
            if negative { -size } else { size }
        }
        None => 0,
    };
    Some(value * 2f64.powi(power))
}

pub(crate) fn double(s: &str) -> Option<f64> {
    if let Ok(value) = s.parse() {
        return Some(value);
    }
    let (sign, body) = match s.as_bytes().first() {
        Some(b'-') => (-1.0, &s[1..]),
        Some(b'+') => (1.0, &s[1..]),
        _ => (1.0, s),
    };
    if let Some(digits) = body.strip_prefix("0x").or_else(|| body.strip_prefix("0X")) {
        return hexadecimal(digits).map(|value| sign * value);
    }
    let lower = body.to_ascii_lowercase();
    (lower == "snan" || (lower.starts_with("nan(") && lower.ends_with(')'))).then_some(f64::NAN)
}

pub(crate) fn finite(s: &str) -> Option<f64> {
    double(s).filter(|value| value.is_finite())
}

pub(crate) fn plain_number(s: &str) -> Option<f64> {
    let mut significand = 0u64;
    let mut scale = 1u64;
    let mut digits = 0;
    let mut negative = false;
    let mut fraction = false;
    for (index, byte) in s.bytes().enumerate() {
        match byte {
            b'0'..=b'9' => {
                significand = significand
                    .wrapping_mul(10)
                    .wrapping_add(u64::from(byte - b'0'));
                if fraction {
                    scale = scale.wrapping_mul(10);
                }
                digits += 1;
            }
            b'.' if !fraction => fraction = true,
            b'-' if index == 0 => negative = true,
            b'+' if index == 0 => {}
            _ => return None,
        }
    }
    if digits == 0 || digits > 18 || significand > 1 << 53 {
        return None;
    }
    let value = significand as f64 / scale as f64;
    Some(if negative { -value } else { value })
}
