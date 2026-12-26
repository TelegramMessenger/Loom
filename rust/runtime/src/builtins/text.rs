use super::numeric::exact_int;
use crate::binary::Constants;
use crate::model::Value::{self, *};
use crate::values::{Arena, COLLECTION_LIMIT, Error, Result, STRING_BYTES, Values};
use std::borrow::Cow;

pub(super) fn text(v: Values<'_>, value: Value) -> Result<Cow<'_, str>> {
    if let String(id) = value {
        Ok(Cow::Borrowed(v.string(id)?))
    } else {
        Ok(Cow::Owned(v.text(value)?))
    }
}

fn plain(text: &str) -> Result<()> {
    if text.is_ascii() {
        Ok(())
    } else {
        Err(Error::Unsupported("Swift grapheme boundaries"))
    }
}

fn boundaries(text: &str) -> impl Iterator<Item = usize> + '_ {
    (0..=text.len())
        .filter(|&i| i == 0 || i == text.len() || &text.as_bytes()[i - 1..=i] != b"\r\n")
}

fn offset(text: &str, count: usize) -> usize {
    if text.as_bytes().contains(&b'\r') {
        boundaries(text).nth(count).unwrap_or(text.len())
    } else {
        count.min(text.len())
    }
}

fn cluster_boundary(bytes: &[u8], i: usize) -> bool {
    i == 0 || i == bytes.len() || &bytes[i - 1..=i] != b"\r\n"
}

pub(super) fn find(text: &str, needle: &str, start: usize) -> Result<i64> {
    if needle.is_empty() && start == 0 {
        return Ok(0);
    }
    plain(text)?;
    plain(needle)?;
    let count = text.len() - text.matches("\r\n").count();
    if start > count {
        return Ok(-1);
    }
    if needle.is_empty() {
        return Ok(start as i64);
    }
    let byte = offset(text, start);
    if !text.as_bytes().contains(&b'\r') {
        return Ok(text[byte..].find(needle).map_or(-1, |i| (byte + i) as i64));
    }
    let haystack = text.as_bytes();
    let pat = needle.as_bytes();
    let mut failure = vec![0; pat.len()];
    let mut matched = 0;
    for i in 1..pat.len() {
        while matched > 0 && pat[i] != pat[matched] {
            matched = failure[matched - 1]
        }
        if pat[i] == pat[matched] {
            matched += 1
        }
        failure[i] = matched;
    }
    matched = 0;
    for (i, &b) in haystack.iter().enumerate().skip(byte) {
        while matched > 0 && b != pat[matched] {
            matched = failure[matched - 1]
        }
        if b == pat[matched] {
            matched += 1
        }
        if matched == pat.len() {
            let begin = i + 1 - matched;
            if cluster_boundary(haystack, begin) && cluster_boundary(haystack, i + 1) {
                return Ok((begin - text[..begin].matches("\r\n").count()) as i64);
            }
            matched = failure[matched - 1];
        }
    }
    Ok(-1)
}

pub(super) fn call(
    constants: &Constants<'_>,
    arena: &mut Arena,
    op: u8,
    args: &[Value],
) -> Result<Value> {
    let v = Values { constants, arena };
    let a = args.first().copied().unwrap_or(Null);
    let b = args.get(1).copied().unwrap_or(Null);
    let c = args.get(2).copied().unwrap_or(Null);
    if op == 98 {
        let List(range) = a else { return Ok(Null) };
        let items = v.list(range)?;
        if items.len() > COLLECTION_LIMIT {
            return Ok(Null);
        }
        let mut out = std::string::String::with_capacity(items.len());
        for &item in items {
            let Some(scalar) = exact_int(item)
                .and_then(|i| u32::try_from(i).ok())
                .and_then(char::from_u32)
            else {
                return Ok(Null);
            };
            out.push(scalar);
        }
        return arena.string(out);
    }
    if (44..=47).contains(&op) || (96..=101).contains(&op) {
        if !matches!(a, String(_)) {
            return Ok(Null);
        }
    }
    let source = text(v, a)?;
    if source.len() > STRING_BYTES {
        return Ok(Null);
    }
    let result = match op {
        2 | 3 => {
            if op == 2 {
                if matches!(a, String(_))
                    && source.is_ascii()
                    && !source.bytes().any(|b| b.is_ascii_lowercase())
                {
                    return Ok(a);
                }
                source.to_uppercase()
            } else {
                if matches!(a, String(_))
                    && source.is_ascii()
                    && !source.bytes().any(|b| b.is_ascii_uppercase())
                {
                    return Ok(a);
                }
                source.chars().flat_map(char::to_lowercase).collect()
            }
        }
        20 => {
            plain(&source)?;
            let mut out = std::string::String::with_capacity(source.len());
            let mut end = source.len();
            while end > 0 {
                let start = if source[..end].ends_with("\r\n") {
                    end - 2
                } else {
                    end - 1
                };
                out.push_str(&source[start..end]);
                end = start;
            }
            out
        }
        24 => {
            plain(&source)?;
            let trimmed = source.trim_matches(|c| matches!(c, ' ' | '\t'..='\r'));
            if trimmed.len() == source.len() && matches!(a, String(_)) {
                return Ok(a);
            }
            trimmed.to_owned()
        }
        31 => {
            plain(&source)?;
            let start = offset(&source, v.integer(b).unwrap_or(0).max(0) as usize);
            let end = v
                .integer(c)
                .map_or(source.len(), |n| offset(&source, n.max(0) as usize))
                .max(start);
            if start == 0 && end == source.len() && matches!(a, String(_)) {
                return Ok(a);
            }
            source[start..end].to_owned()
        }
        32 | 33 => {
            let pad = if args.len() > 2 {
                text(v, c)?
            } else {
                Cow::Borrowed(" ")
            };
            plain(&source)?;
            plain(&pad)?;
            let width = v.integer(b).unwrap_or(0).clamp(0, STRING_BYTES as i64) as usize;
            let count = source.len() - source.matches("\r\n").count();
            if width <= count || pad.is_empty() {
                if matches!(a, String(_)) {
                    return Ok(a);
                }
                source.into_owned()
            } else {
                let period = pad.len() - pad.matches("\r\n").count();
                let repeats = (width - count) / period;
                let tail = offset(&pad, (width - count) % period);
                let size = source.len() + tail + repeats * pad.len();
                if size > STRING_BYTES {
                    return Ok(Null);
                }
                let mut out = std::string::String::with_capacity(size);
                if op == 33 {
                    out.push_str(&source)
                }
                for _ in 0..repeats {
                    out.push_str(&pad)
                }
                out.push_str(&pad[..tail]);
                if op == 32 {
                    out.push_str(&source)
                }
                out
            }
        }
        44 | 96 => {
            let parts: Vec<_> = if op == 44 {
                let String(id) = b else { return Ok(Null) };
                let separator = v.string(id)?;
                if separator.is_empty() || separator.len() > STRING_BYTES {
                    return Ok(Null);
                }
                source.split(separator).take(COLLECTION_LIMIT + 1).collect()
            } else {
                plain(&source)?;
                source
                    .split(|c| matches!(c, ' ' | '\t'..='\r'))
                    .filter(|s| !s.is_empty())
                    .take(COLLECTION_LIMIT + 1)
                    .collect()
            };
            if parts.len() > COLLECTION_LIMIT {
                return Ok(Null);
            }
            if parts.len() == 1 && parts[0].len() == source.len() {
                return arena.list(&[a]);
            }
            let strings: Vec<_> = parts.into_iter().map(str::to_owned).collect();
            let items = strings
                .into_iter()
                .map(|s| arena.string(s))
                .collect::<Result<Vec<_>>>()?;
            return arena.list(&items);
        }
        45 => {
            let (String(n), String(r)) = (b, c) else {
                return Ok(Null);
            };
            if args.len() != 3 {
                return Ok(Null);
            }
            let needle = v.string(n)?;
            let replacement = v.string(r)?;
            if needle.len() > STRING_BYTES || replacement.len() > STRING_BYTES {
                return Ok(Null);
            }
            if needle.is_empty() || replacement == needle {
                return Ok(a);
            }
            let count = source.matches(needle).count();
            if count == 0 {
                return Ok(a);
            }
            if source.len() - count * needle.len() + count * replacement.len() > STRING_BYTES {
                return Ok(Null);
            }
            source.replace(needle, replacement)
        }
        74 => {
            let String(id) = b else { return Ok(Null) };
            return Ok(Int(find(
                &source,
                v.string(id)?,
                v.integer(c).unwrap_or(0).max(0) as usize,
            )?));
        }
        105 => {
            let mut start = true;
            let mut out = std::string::String::with_capacity(source.len());
            let bytes = source.as_bytes();
            for (i, &b) in bytes.iter().enumerate() {
                let ch = match b {
                    b' ' | b'\t'..=b'\r' | b'0'..=b'9' | b'_' => {
                        start = true;
                        b
                    }
                    b'A'..=b'Z' | b'a'..=b'z' => {
                        let c = if start {
                            b.to_ascii_uppercase()
                        } else {
                            b.to_ascii_lowercase()
                        };
                        start = false;
                        c
                    }
                    b'!' | b',' | b'.' | b':' | b';' | b'?'
                        if bytes.get(i + 1).is_none_or(|c| matches!(c, b' ' | b'\n')) =>
                    {
                        b
                    }
                    _ => return Err(Error::Unsupported("Foundation capitalization")),
                };
                out.push(ch as char);
            }
            out
        }
        108 => {
            let mode = match b {
                Null => "path",
                String(id) => v.string(id)?,
                _ => return Ok(Null),
            };
            if !matches!(
                mode,
                "path" | "segment" | "query" | "fragment" | "host" | "unreserved"
            ) {
                return Ok(Null);
            }
            if mode == "host" || mode == "path" && source.contains(':') {
                return Err(Error::Unsupported("Foundation URL component encoding"));
            }
            let allowed = |b: u8| {
                b.is_ascii_alphanumeric()
                    || b"-._~".contains(&b)
                    || mode != "unreserved"
                        && (b"!$&'()*+,;=:@".contains(&b)
                            || b == b'/' && mode != "segment"
                            || b == b'?' && matches!(mode, "query" | "fragment"))
            };
            let count = source.bytes().filter(|&b| !allowed(b)).count();
            if count == 0 && matches!(a, String(_)) {
                return Ok(a);
            }
            if source.len() + 2 * count > STRING_BYTES {
                return Ok(Null);
            }
            let mut out = std::string::String::with_capacity(source.len() + 2 * count);
            let hex = b"0123456789ABCDEF";
            for b in source.bytes() {
                if allowed(b) {
                    out.push(b as char)
                } else {
                    out.push('%');
                    out.push(hex[(b >> 4) as usize] as char);
                    out.push(hex[(b & 15) as usize] as char)
                }
            }
            out
        }
        97 => {
            let items: Vec<_> = source
                .chars()
                .take(COLLECTION_LIMIT + 1)
                .map(|c| Int(c as i64))
                .collect();
            return arena.list(&items);
        }
        99 => {
            let removed = |c: char| matches!(c, '\u{fe0f}' | '\u{1f3fb}'..='\u{1f3ff}');
            if !source.contains(removed) {
                return Ok(a);
            }
            source.chars().filter(|&c| !removed(c)).collect()
        }
        100 => {
            let String(id) = b else { return Ok(Null) };
            let modifier = v.string(id)?;
            if modifier.is_empty() {
                return Ok(a);
            }
            let count = source.matches('\u{200d}').count();
            let added = count.max(1) * modifier.len();
            if added > STRING_BYTES - source.len() {
                return Ok(Null);
            }
            let mut out = std::string::String::with_capacity(source.len() + added);
            for c in source.chars() {
                if c == '\u{200d}' {
                    out.push_str(modifier)
                }
                out.push(c);
            }
            if count == 0 {
                out.push_str(modifier)
            }
            out
        }
        _ => return Err(Error::Builtin(op)),
    };
    arena.string(result)
}
