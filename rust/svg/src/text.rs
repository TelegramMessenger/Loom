pub(crate) use loom_strings::character_length as cluster_length;

pub(crate) fn clusters(s: &str) -> impl Iterator<Item = (usize, &str)> {
    loom_strings::characters(s).map(|cluster| (cluster.len(), cluster))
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
