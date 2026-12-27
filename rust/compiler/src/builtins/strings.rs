use crate::{
    Builtin, Record, Shape, Value,
    vm::{COLLECTION_LIMIT, STRING_LIMIT, string},
};

pub(super) fn entries(value: &Value) -> Value {
    let Value::Record(record) = value else { return value.clone() };
    let shape = Shape::of_sorted(vec!["key".into(), "value".into()]);
    Value::list(
        record
            .iter()
            .map(|(k, v)| Value::Record(Record::new(shape.clone(), vec![Value::String(k.clone()), v.clone()])))
            .collect(),
    )
}

pub(super) fn percent(text: &str, mode: &Value) -> Value {
    let allowed: &[u8] = match mode.as_str() {
        None if mode.is_null() => b"!$&'()*+,;=@/",
        Some("path") => b"!$&'()*+,;=@/",
        Some("segment") => b"!$&'()*+,;=:@",
        Some("query" | "fragment") => b"!$&'()*+,;=:@/?",
        Some("host") if text.starts_with('[') && text.ends_with(']') => b"!$&'()*+,;=:[]",
        Some("host") => b"!$&'()*+,;=",
        Some("unreserved") => b"",
        _ => return Value::Null,
    };
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    let path = mode.is_null() || mode.as_str() == Some("path");
    let mut after_slash = false;
    let mut out = String::with_capacity(text.len().min(STRING_LIMIT));
    for b in text.bytes() {
        if b.is_ascii_alphanumeric()
            || b"-._~".contains(&b)
            || allowed.contains(&b)
            || (path && after_slash && b == b':')
        {
            out.push(b as char);
        } else {
            out.push('%');
            out.push(HEX[(b >> 4) as usize] as char);
            out.push(HEX[(b & 15) as usize] as char);
        }
        after_slash |= b == b'/';
        if out.len() > STRING_LIMIT {
            return Value::Null;
        }
    }
    string(out)
}

pub(super) fn capitalize(text: &str) -> Value {
    let mut start = true;
    let mut output = String::with_capacity(text.len().min(STRING_LIMIT));
    for c in text.chars() {
        if is_cased(c) {
            if !start {
                output.extend(c.to_lowercase());
            } else if c.is_lowercase() {
                push_title(c, &mut output);
            } else {
                output.push(c);
            }
            start = false;
        } else {
            output.push(c);
            if !joins_words(c) {
                start = true;
            }
        }
        if output.len() > STRING_LIMIT {
            return Value::Null;
        }
    }
    string(output)
}

fn is_cased(c: char) -> bool {
    if c.is_ascii() {
        return c.is_ascii_alphabetic();
    }
    (c.is_lowercase() || c.is_uppercase() || !c.to_lowercase().eq([c]))
        && !matches!(c, 'ª' | 'º' | 'Ⅰ'..='ⅿ' | 'Ⓐ'..='ⓩ' | '\u{1f130}'..='\u{1f189}')
}

fn joins_words(c: char) -> bool {
    matches!(c, '\'' | '^' | '`' | '\u{a8}' | '\u{ad}' | '\u{af}' | '\u{b4}' | '\u{b8}')
        || matches!(c, '\u{2bc}' | '\u{2019}' | '\u{200b}'..='\u{200f}')
        || crate::text::is_mark(c)
}

fn push_title(c: char, output: &mut String) {
    let single = match c {
        'ǆ' => 'ǅ',
        'ǉ' => 'ǈ',
        'ǌ' => 'ǋ',
        'ǳ' => 'ǲ',
        'ა'..='ჿ' => c,
        'ᾳ' => 'ᾼ',
        'ῃ' => 'ῌ',
        'ῳ' => 'ῼ',
        '\u{1f80}'..='\u{1faf}' => char::from_u32(c as u32 | 8).unwrap_or(c),
        'ŉ' => {
            output.push_str("ʼN");
            return;
        }
        _ => {
            let mut upper = c.to_uppercase();
            output.extend(upper.next());
            for rest in upper {
                match rest {
                    'Ι' => output.push('\u{345}'),
                    _ => output.extend(rest.to_lowercase()),
                }
            }
            return;
        }
    };
    output.push(single);
}

fn split(text: &str) -> Value {
    let mut words = Vec::new();
    for word in text.split(char::is_whitespace).filter(|w| !w.is_empty()) {
        if words.len() == COLLECTION_LIMIT {
            return Value::Null;
        }
        words.push(Value::string(word));
    }
    Value::list(words)
}

fn needs_selector(c: char) -> bool {
    matches!(
            c as u32,
    0x23 | 0x2a | 0x30..=0x39 | 0xa9 | 0xae | 0x203c
                | 0x2049 | 0x2122 | 0x2139 | 0x2194..=0x2199 | 0x21a9..=0x21aa | 0x2328
                | 0x23cf | 0x23ed..=0x23ef | 0x23f1..=0x23f2 | 0x23f8..=0x23fa | 0x24c2 | 0x25aa..=0x25ab
                | 0x25b6 | 0x25c0 | 0x25fb..=0x25fc | 0x2600..=0x2604 | 0x260e | 0x2611
                | 0x2618 | 0x261d | 0x2620 | 0x2622..=0x2623 | 0x2626 | 0x262a
                | 0x262e..=0x262f | 0x2638..=0x263a | 0x2640 | 0x2642 | 0x265f..=0x2660 | 0x2663
                | 0x2665..=0x2666 | 0x2668 | 0x267b | 0x267e | 0x2692 | 0x2694..=0x2697
                | 0x2699 | 0x269b..=0x269c | 0x26a0 | 0x26a7 | 0x26b0..=0x26b1 | 0x26c8
                | 0x26cf | 0x26d1 | 0x26d3 | 0x26e9 | 0x26f0..=0x26f1 | 0x26f4
                | 0x26f7..=0x26f9 | 0x2702 | 0x2708..=0x2709 | 0x270c..=0x270d | 0x270f | 0x2712
                | 0x2714 | 0x2716 | 0x271d | 0x2721 | 0x2733..=0x2734 | 0x2744
                | 0x2747 | 0x2763..=0x2764 | 0x27a1 | 0x2934..=0x2935 | 0x2b05..=0x2b07 | 0x3030
                | 0x303d | 0x3297 | 0x3299 | 0x1f170..=0x1f171 | 0x1f17e..=0x1f17f | 0x1f202
                | 0x1f237 | 0x1f321 | 0x1f324..=0x1f32c | 0x1f336 | 0x1f37d | 0x1f396..=0x1f397
                | 0x1f399..=0x1f39b | 0x1f39e..=0x1f39f | 0x1f3cb..=0x1f3ce | 0x1f3d4..=0x1f3df | 0x1f3f3 | 0x1f3f5
                | 0x1f3f7 | 0x1f43f | 0x1f441 | 0x1f4fd | 0x1f549..=0x1f54a | 0x1f56f..=0x1f570
                | 0x1f573..=0x1f579 | 0x1f587 | 0x1f58a..=0x1f58d | 0x1f590 | 0x1f5a5 | 0x1f5a8
                | 0x1f5b1..=0x1f5b2 | 0x1f5bc | 0x1f5c2..=0x1f5c4 | 0x1f5d1..=0x1f5d3 | 0x1f5dc..=0x1f5de | 0x1f5e1
                | 0x1f5e3 | 0x1f5e8 | 0x1f5ef | 0x1f5f3 | 0x1f5fa | 0x1f6cb
                | 0x1f6cd..=0x1f6cf | 0x1f6e0..=0x1f6e5 | 0x1f6e9 | 0x1f6f0 | 0x1f6f3
        )
}

fn tone(c: char) -> bool {
    matches!(c, '\u{1f3fb}'..='\u{1f3ff}')
}

pub(super) fn unicode(op: Builtin, first: &Value, second: &Value) -> Value {
    let Some(text) = first.as_str().filter(|s| s.len() <= STRING_LIMIT) else { return Value::Null };
    let mut result = String::new();
    match op {
        Builtin::SplitWhitespace => return split(text),
        Builtin::EmojiStripSkinTone => {
            if !text.chars().any(|c| c == '\u{fe0f}' || tone(c)) {
                return first.clone();
            }
            result.extend(text.chars().filter(|&c| c != '\u{fe0f}' && !tone(c)));
        }
        Builtin::EmojiWithSkinTone => {
            let Some(modifier) = second.as_str() else { return Value::Null };
            let joins = text.matches('\u{200d}').count();
            if modifier.len() > (STRING_LIMIT - text.len()) / joins.max(1) {
                return Value::Null;
            }
            result.reserve(text.len() + joins.max(1) * modifier.len());
            for ch in text.chars() {
                if ch == '\u{200d}' {
                    result.push_str(modifier)
                }
                result.push(ch);
            }
            if joins == 0 {
                result.push_str(modifier)
            }
        }
        Builtin::EmojiNormalize => {
            let mut insert = false;
            for ch in text.chars() {
                if insert
                    && !tone(ch)
                    && !matches!(ch as u32,0x180b..=0x180d | 0x180f | 0xfe00..=0xfe0f | 0xe0100..=0xe01ef)
                {
                    result.push('\u{fe0f}');
                }
                result.push(ch);
                if result.len() > STRING_LIMIT {
                    return Value::Null;
                }
                insert = needs_selector(ch);
            }
            if insert {
                result.push('\u{fe0f}')
            }
        }
        _ => return Value::Null,
    }
    string(result)
}
