use super::MAX_RUNS;
use crate::binary::Constants;
use crate::builtins::{color, locale};
use crate::model::Value;
use crate::values::{Arena, Error, Result, STRING_BYTES, Values};

use crate::span_storage::SpanRun;
fn string_value(
    c: &Constants<'_>,
    a: &mut Arena,
    v: Value,
    max: usize,
    empty: bool,
) -> Result<Value> {
    if v == Value::Null {
        return Ok(v);
    }
    let values = Values {
        constants: c,
        arena: a,
    };
    if let Value::String(id) = v {
        let s = values.string(id)?;
        return Ok(if s.len() <= max && (empty || !s.is_empty()) {
            v
        } else {
            Value::Null
        });
    }
    let s = values.text(v)?;
    if s.len() > max || !empty && s.is_empty() {
        return Ok(Value::Null);
    }
    a.string(s)
}

fn quote(c: &Constants<'_>, a: &mut Arena, value: Value) -> Result<Value> {
    use Value::*;
    let Record(_) = value else { return Ok(Null) };
    let get = |a: &Arena, k| {
        Values {
            constants: c,
            arena: a,
        }
        .lookup(value, k)
    };
    let id = get(a, "id")?;
    let id = if id == Null {
        a.string(std::string::String::new())?
    } else {
        string_value(c, a, id, STRING_BYTES, true)?
    };
    let color = color::canonical(c, a, get(a, "color")?, false)?;
    let color = if color == Null {
        a.string("accent".into())?
    } else {
        color
    };
    let space = Values {
        constants: c,
        arena: a,
    }
    .double(get(a, "space")?)
    .filter(|x| x.is_finite())
    .unwrap_or(4.0)
    .clamp(0.0, 40.0);
    let mut fields = vec![("id", id), ("color", color), ("space", Double(space))];
    for key in [
        "secondary",
        "tertiary",
        "icon",
        "header",
        "link",
        "code",
        "collapsible",
    ] {
        let item = get(a, key)?;
        let v = Values {
            constants: c,
            arena: a,
        };
        let made = match key {
            "secondary" | "tertiary" => color::canonical(c, a, item, false)?,
            "code" | "collapsible" => {
                if v.truth(item)? {
                    Bool(true)
                } else {
                    Null
                }
            }
            "header" if item != Null => {
                let text = v.text(item)?;
                if text.encode_utf16().count() <= 256 {
                    string_value(c, a, item, STRING_BYTES, true)?
                } else if text.is_ascii() {
                    let end = (0..text.len())
                        .filter(|&i| i == 0 || &text.as_bytes()[i - 1..=i] != b"\r\n")
                        .nth(256)
                        .unwrap_or(text.len());
                    a.string(text[..end].to_owned())?
                } else {
                    return Err(Error::Unsupported("quote header grapheme boundaries"));
                }
            }
            _ => string_value(c, a, item, STRING_BYTES, false)?,
        };
        if made != Null {
            fields.push((key, made))
        }
    }
    locale::record(c, a, &fields)
}
fn style(c: &Constants<'_>, a: &mut Arena, item: Value) -> Result<Value> {
    use Value::*;
    let Record(id) = item else { return Ok(Null) };
    let (keys, values) = Values {
        constants: c,
        arena: a,
    }
    .record(id)?;
    let fields = keys
        .iter()
        .copied()
        .zip(values.iter().copied())
        .collect::<Vec<_>>();
    let mut keys = Vec::new();
    let mut values = Vec::new();
    for (key, item) in fields {
        let v = Values {
            constants: c,
            arena: a,
        };
        let name = v.string(key)?;
        let made = match name {
            "weight" | "name" | "link" | "emoji" | "image" | "style" => {
                let max = match name {
                    "name" => 128,
                    "style" => 64,
                    _ => STRING_BYTES,
                };
                string_value(c, a, item, max, name == "weight")?
            }
            "italic" | "mono" | "rounded" | "badge" | "block" | "pill" | "strike" | "underline"
            | "code" | "spoiler" => {
                if v.truth(item)? {
                    Bool(true)
                } else {
                    Null
                }
            }
            "size" | "kern" | "backgroundPadding" => {
                let lower = if name == "kern" {
                    -100.0
                } else if name == "size" {
                    1.0
                } else {
                    0.0
                };
                let upper = if name == "kern" {
                    100.0
                } else if name == "size" {
                    200.0
                } else {
                    16.0
                };
                v.double(item)
                    .filter(|n| n.is_finite() && (name != "kern" || *n != 0.0))
                    .map_or(Null, |n| Double(n.clamp(lower, upper)))
            }
            "color" | "background" => color::canonical(c, a, item, name == "color")?,
            "quote" => quote(c, a, item)?,
            _ => Null,
        };
        if made != Null {
            keys.push(key);
            values.push(made)
        }
    }
    if keys.is_empty() {
        Ok(Null)
    } else {
        a.record(c, &keys, &values)
    }
}
fn attribute_bytes(v: Values<'_>, style: Value) -> Result<u32> {
    let mut bytes = 0usize;
    for key in ["link", "emoji", "image", "style", "name", "weight"] {
        if let Value::String(id) = v.lookup(style, key)? {
            let text = v.string(id)?;
            if key != "weight"
                || !matches!(
                    text,
                    "regular"
                        | "medium"
                        | "semibold"
                        | "bold"
                        | "heavy"
                        | "black"
                        | "light"
                        | "thin"
                        | "ultralight"
                )
            {
                bytes += text.len()
            }
        }
    }
    let quote = v.lookup(style, "quote")?;
    for key in ["id", "icon", "header", "link"] {
        if let Value::String(id) = v.lookup(quote, key)? {
            bytes += v.string(id)?.len()
        }
    }
    u32::try_from(bytes).map_err(|_| Error::Limit("span attributes"))
}
pub(crate) fn flags(v: Values<'_>, value: Value) -> Result<[bool; 3]> {
    let mut flags = [false; 3];
    let mut add = |style: Value| -> Result<()> {
        flags[0] |= v.lookup(style, "emoji")? != Value::Null;
        flags[1] |= v.truth(v.lookup(style, "spoiler")?)?;
        flags[2] |= v.truth(v.lookup(style, "underline")?)?;
        Ok(())
    };
    match value {
        Value::Spans(id) => {
            for run in v.spans(id)?.runs {
                add(run.attributes)?
            }
        }
        Value::List(range) => {
            for &item in v.list(range)?.iter().take(MAX_RUNS) {
                if matches!(item, Value::Record(_)) {
                    add(item)?
                }
            }
        }
        _ => (),
    }
    Ok(flags)
}
pub(crate) fn parse(c: &Constants<'_>, a: &mut Arena, value: Value) -> Result<Value> {
    use Value::*;
    if let Spans(id) = value {
        Values {
            constants: c,
            arena: a,
        }
        .spans(id)?;
        return Ok(value);
    }
    let count = if let List(r) = value {
        Values {
            constants: c,
            arena: a,
        }
        .list(r)?
        .len()
        .min(MAX_RUNS)
    } else {
        0
    };
    let mut combined = std::string::String::new();
    let mut runs = Vec::with_capacity(count);
    let mut single = None;
    let mut length = 0;

    for i in 0..count {
        let v = Values {
            constants: c,
            arena: a,
        };
        let List(range) = value else {
            return Err(Error::InvalidReference);
        };
        let item = v.list(range)?[i];
        let content = if matches!(item, Record(_)) {
            v.lookup(item, "text")?
        } else {
            item
        };
        let text = crate::builtins::text::text(v, content)?;
        if text.is_empty() {
            continue;
        }
        if combined.len() + text.len() > STRING_BYTES {
            return Err(Error::Limit("combined span text"));
        }
        let units = text.encode_utf16().count() as u32;
        if runs.is_empty() {
            single = if let String(id) = content {
                Some(id)
            } else {
                None
            }
        } else {
            single = None
        }
        combined.push_str(&text);
        let style = style(c, a, item)?;
        let v = Values {
            constants: c,
            arena: a,
        };
        runs.push(SpanRun {
            location: length,
            length: units,
            attributes: style,
            attribute_bytes: attribute_bytes(v, style)?,
        });
        length += units;
    }
    if runs.len() == 1 && runs[0].attributes == Null {
        runs.clear()
    }
    let text = if let Some(id) = single {
        id
    } else {
        let String(id) = a.string(combined)? else {
            return Err(Error::InvalidReference);
        };
        id
    };
    a.store_spans(c, text, &runs, runs.is_empty())
}
pub(crate) fn as_list(c: &Constants<'_>, a: &mut Arena, id: u32) -> Result<Value> {
    use Value::*;
    let v = Values {
        constants: c,
        arena: a,
    };
    let parsed = v.spans(id)?;
    if v.string(parsed.text)?.is_empty() {
        return a.list(&[]);
    }
    if parsed.plain {
        let value = locale::record(c, a, &[("text", String(parsed.text))])?;
        return a.list(&[value]);
    }
    let runs = parsed.runs.to_vec();
    let units: Vec<_> = Values {
        constants: c,
        arena: a,
    }
    .string(parsed.text)?
    .encode_utf16()
    .collect();
    let String(text_key) = a.string("text".into())? else {
        return Err(Error::InvalidReference);
    };
    let mut parts = Vec::with_capacity(runs.len());
    for run in runs {
        let start = run.location as usize;
        let end = start + run.length as usize;
        let text =
            std::string::String::from_utf16(units.get(start..end).ok_or(Error::InvalidReference)?)
                .map_err(|_| Error::InvalidReference)?;
        let (mut keys, mut values) = if let Record(id) = run.attributes {
            let (k, v) = Values {
                constants: c,
                arena: a,
            }
            .record(id)?;
            (k.to_vec(), v.to_vec())
        } else {
            (vec![], vec![])
        };
        keys.push(text_key);
        values.push(a.string(text)?);
        parts.push(a.record(c, &keys, &values)?);
    }
    a.list(&parts)
}
