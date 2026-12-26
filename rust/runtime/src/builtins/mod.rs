pub(crate) mod batch;
pub(crate) mod collection;
mod color;
mod disc;
pub(crate) mod graphemes;
mod json;
mod locale;
mod numeric;
#[path = "../spans/mod.rs"]
pub(crate) mod spans;
mod text;

use crate::binary::Constants;
use crate::model::Value::{self, *};
use crate::operations::{binary, character_count};
use crate::values::{Arena, COLLECTION_LIMIT, Error, Result, STRING_BYTES, Values};
use std::cmp::Ordering::{Greater, Less};

pub(crate) fn cost(v: Values<'_>, op: u8, args: &[Value]) -> Result<usize> {
    let first = args.first().copied().unwrap_or(Null);
    let size = |value| -> Result<usize> {
        Ok(match value {
            String(id) => v.string(id)?.len() >> 5,
            List(range) => v.list(range)?.len() >> 4,
            Record(id) => v.record(id)?.0.len() >> 4,
            Spans(id) => v.spans(id)?.runs.len() >> 4,
            _ => 0,
        })
    };
    Ok(match op {
        65..=67 => 256,
        6..=10 | 16 | 17 | 25..=27 => 0,
        0 => {
            if let String(id) = first {
                v.string(id)?.len() >> 5
            } else {
                0
            }
        }
        15 => {
            let a = v.integer(first).unwrap_or(0);
            let (lo, hi) = args
                .get(1)
                .map_or((0, a), |&b| (a, v.integer(b).unwrap_or(0)));
            (hi.saturating_sub(lo).clamp(0, COLLECTION_LIMIT as i64) as usize) >> 4
        }
        19 | 23 => {
            let n = size(first)?;
            n * (usize::BITS - (n << 4).leading_zeros()).max(1) as usize
        }
        111 => {
            if let Record(id) = first {
                v.record(id)?.0.len()
            } else {
                0
            }
        }
        50 | 69 | 70 => {
            let [String(input), String(pattern), ..] = args else {
                return Ok(0);
            };
            let input = v.string(*input)?;
            let pattern = v.string(*pattern)?;
            if input.len() > 4096 || pattern.len() > 128 {
                return Ok(0);
            }
            if pattern.contains('{') {
                return Err(Error::Unsupported("LoomRegex expanded cost"));
            }
            let work = (input.len() + 1) * (pattern.len() + 1);
            if work <= 65536 { work } else { 0 }
        }
        _ => args
            .iter()
            .try_fold(0usize, |sum, &item| -> Result<usize> {
                sum.checked_add(size(item)?)
                    .ok_or(Error::Limit("builtin work"))
            })?,
    })
}
pub(crate) fn join(
    v: Values<'_>,
    args: &[Value],
    separator: &str,
) -> Result<Option<std::string::String>> {
    let mut text = std::string::String::new();
    for (i, &arg) in args.iter().enumerate() {
        let item = v.text(arg)?;
        let sep = if i == 0 { "" } else { separator };
        if text.len() + sep.len() + item.len() > STRING_BYTES {
            return Ok(None);
        }
        text.push_str(sep);
        text.push_str(&item);
    }
    Ok(Some(text))
}

pub(crate) fn call(
    constants: &Constants<'_>,
    arena: &mut Arena,
    op: u8,
    args: &[Value],
) -> Result<Value> {
    let v = Values { constants, arena };
    let a = args.first().copied().unwrap_or(Null);
    let b = args.get(1).copied().unwrap_or(Null);
    let c = args.get(2).copied().unwrap_or(Null);
    let list = if let List(range) = a {
        v.list(range)?
    } else {
        &[]
    };
    Ok(match op {
        0 => Int(match a {
            Record(id) => v.record(id)?.0.len() as i64,
            Spans(id) => {
                let p = v.spans(id)?;
                if p.plain {
                    i64::from(!v.string(p.text)?.is_empty())
                } else {
                    p.runs.len() as i64
                }
            }
            String(id) => character_count(v.string(id)?)?,
            _ => list.len() as i64,
        }),
        1 if matches!(a, String(_)) => a,
        1 => arena.string(v.text(a)?)?,
        4 | 5 => {
            let mut found = Null;
            for &item in if args.len() == 1 { list } else { args } {
                if item != Null
                    && (found == Null
                        || v.compare(item, found)? == Some(if op == 4 { Less } else { Greater }))
                {
                    found = item;
                }
            }
            found
        }
        6..=9 | 34..=39 => number(v, op, a, b),
        2 | 3 | 24 | 31..=33 | 44 | 45 | 96..=100 | 105 | 108 => {
            return text::call(constants, arena, op, args);
        }
        10 | 27 | 49 | 71 | 72 | 77 | 89..=95 => return numeric::call(constants, arena, op, args),
        29 | 30 | 75 | 76 | 78..=80 | 88 | 110 => return color::call(constants, arena, op, args),
        74 if matches!(a, String(_)) => return text::call(constants, arena, op, args),
        19 | 41..=43 | 68 | 73 | 74 => return collection::call(constants, arena, op, args),
        109 => return disc::call(constants, arena, a),
        104 => return spans::text_runs(constants, arena, args),
        55..=60 | 65..=67 | 81..=87 | 102 | 103 => return locale::call(constants, arena, op, args),
        11 => match a {
            String(id) => Bool(text::find(v.string(id)?, &text::text(v, b)?, 0)? >= 0),
            Record(id) => {
                let key = v.text(b)?;
                let mut found = false;
                for &id in v.record(id)?.0 {
                    if v.string(id)? == key {
                        found = true;
                        break;
                    }
                }
                Bool(found)
            }
            _ => {
                let mut found = false;
                for &item in list {
                    if v.equal(item, b)? {
                        found = true;
                        break;
                    }
                }
                Bool(found)
            }
        },
        12 => {
            let sep = if args.len() > 1 {
                v.text(b)?
            } else {
                ", ".into()
            };
            match join(v, list, &sep)? {
                Some(text) => arena.string(text)?,
                None => Null,
            }
        }
        13 if args.len() == 1 && matches!(a, String(_)) => a,
        13 | 48 => {
            if op == 48 && !matches!(a, String(_)) {
                return Ok(Null);
            }
            let template = v.text(a)?;
            let mut strings = Vec::new();
            let mut bytes = 0;
            for &arg in args.iter().skip(1) {
                let text = v.text(arg)?;
                bytes += text.len();
                if bytes > crate::values::STATE_BYTES {
                    return Err(Error::Limit("format arguments"));
                }
                strings.push(text);
            }
            match crate::format::fill(&template, &strings) {
                Some(text) => arena.string(text)?,
                None => Null,
            }
        }
        14 => {
            let n = v.integer(a).unwrap_or(0);
            let forms = args.get(1..).unwrap_or_default();
            if forms.is_empty() {
                return Ok(Null);
            }
            let x = n.unsigned_abs();
            let index = if forms.len() >= 3 {
                if x % 10 == 1 && x % 100 != 11 {
                    0
                } else if (2..=4).contains(&(x % 10)) && !(12..=14).contains(&(x % 100)) {
                    1
                } else {
                    2
                }
            } else if x == 1 {
                0
            } else {
                forms.len() - 1
            };
            let text = v.text(forms[index])?;
            let value = n.to_string();
            if text.len() + text.matches('#').count() * (value.len() - 1) > STRING_BYTES {
                return Ok(Null);
            }
            arena.string(text.replace('#', &value))?
        }
        61 => {
            let (String(id), Some(n)) = (a, v.integer(b)) else {
                return Ok(Null);
            };
            let key = v.string(id)?;
            let other = if key.ends_with("_other") {
                key.to_owned()
            } else {
                format!("{key}_other")
            };
            let mut values = vec![n.to_string()];
            for &arg in args.iter().skip(2) {
                values.push(v.text(arg)?)
            }
            match crate::format::fill(&other, &values) {
                Some(s) => arena.string(s)?,
                None => Null,
            }
        }
        40 => {
            let unit = numeric::random(v.integer(a).unwrap_or(0));
            if let Some(n) = v.integer(b).filter(|n| *n > 0) {
                Int((unit * n as f64) as i64)
            } else {
                Double(unit)
            }
        }
        106 if !matches!(a, String(id) if (1..=128).contains(&v.string(id)?.len())) => Bool(false),
        106 => return Err(Error::Unsupported("symbol availability")),
        107 if !matches!(a,String(id) if !v.string(id)?.is_empty()) => Null,
        107 => return Err(Error::Unsupported("image dimensions")),
        111 => {
            let Record(id) = a else { return Ok(a) };
            let (keys, values) = v.record(id)?;
            let fields: Vec<_> = keys.iter().zip(values).map(|(&k, &v)| (k, v)).collect();
            let String(key) = arena.string("key".into())? else {
                return Err(Error::InvalidReference);
            };
            let String(value) = arena.string("value".into())? else {
                return Err(Error::InvalidReference);
            };
            let mut entries = Vec::with_capacity(fields.len());
            for (name, item) in fields {
                entries.push(arena.record(constants, &[key, value], &[String(name), item])?)
            }
            arena.list(&entries)?
        }
        112 if cfg!(any(target_os = "macos", target_os = "ios")) => {
            if matches!(a, String(_)) {
                a
            } else {
                Null
            }
        }
        15 => {
            let first = v.integer(a).unwrap_or(0);
            let (lo, hi) = if args.len() > 1 {
                (first, v.integer(b).unwrap_or(0))
            } else {
                (0, first)
            };
            let count = hi.saturating_sub(lo).clamp(0, COLLECTION_LIMIT as i64);
            let items: Vec<_> = (0..count).map(|i| Int(lo + i)).collect();
            arena.list(&items)?
        }
        16 => list.first().copied().unwrap_or(Null),
        17 => list.last().copied().unwrap_or(Null),
        18 => {
            let field = if args.len() > 1 {
                Some(v.text(b)?)
            } else {
                None
            };
            let mut sum = Int(0);
            for item in list.to_vec() {
                let term = if let Some(key) = &field {
                    Values { constants, arena }.lookup(item, key)?
                } else {
                    item
                };
                sum = binary(constants, arena, 0, sum, term)?;
            }
            sum
        }
        20 if matches!(a, String(_)) => return text::call(constants, arena, op, args),
        20 => arena.list(&list.iter().rev().copied().collect::<Vec<_>>())?,
        21 => {
            let List(mut range) = a else { return Ok(Null) };
            let len = i64::from(range.count);
            let start = v.integer(b).unwrap_or(0).clamp(0, len);
            let end = v.integer(c).unwrap_or(len).clamp(start, len);
            range.start += start as u32;
            range.count = (end - start) as u32;
            List(range)
        }
        22 if args.len() < 3 || !matches!(a, List(_)) => a,
        22 => {
            let field = v.text(b)?;
            let mut filtered = Vec::new();
            for &item in list {
                if v.equal(v.lookup(item, &field)?, c)? {
                    filtered.push(item);
                }
            }
            arena.list(&filtered)?
        }
        23 => {
            let keys = if let Record(id) = a {
                v.record(id)?.0
            } else {
                &[]
            };
            arena.list(&keys.iter().copied().map(String).collect::<Vec<_>>())?
        }
        25 => Bool(!v.truth(a)?),
        26 => {
            let i = v.integer(a).unwrap_or(0);
            let text = if i < 0 {
                format!("-{:x}", i.unsigned_abs())
            } else {
                format!("{i:x}")
            };
            arena.string(text)?
        }
        28 => Int(v.text(a)?.encode_utf16().count() as i64),
        46 | 47 => {
            let (String(text), String(part)) = (a, b) else {
                return Ok(Null);
            };
            let (text, part) = (v.string(text)?, v.string(part)?);
            if !text.is_ascii() || !part.is_ascii() {
                return Err(Error::Unsupported("Unicode prefix or suffix"));
            }
            Bool(if op == 46 {
                text.starts_with(part)
                    && !(part.ends_with('\r') && text[part.len()..].starts_with('\n'))
            } else {
                text.ends_with(part)
                    && !(part.starts_with('\n') && text[..text.len() - part.len()].ends_with('\r'))
            })
        }
        101 if !matches!(a, String(_)) => Null,
        101 => return Err(Error::Unsupported("Unicode emoji properties")),
        112 if !matches!(a, String(_)) => Null,
        112 => return Err(Error::Unsupported("platform key labels")),
        50 | 69 | 70 => {
            let (String(input), String(pattern)) = (a, b) else {
                return Ok(Null);
            };
            if v.string(input)?.len() > 4096 || v.string(pattern)?.len() > 128 {
                return Ok(Null);
            }
            return Err(Error::Unsupported("LoomRegex provider"));
        }
        63 => return json::encode(constants, arena, a),
        51..=54 | 62 | 64 => {
            let String(id) = a else { return Ok(Null) };
            let limit = match op {
                53 => STRING_BYTES / 4 * 3,
                62 | 64 => 65_536,
                _ => STRING_BYTES,
            };
            if v.string(id)?.len() > limit {
                return Ok(Null);
            }
            return Err(Error::Unsupported("LoomWireBytes provider"));
        }
        _ => return Err(Error::Builtin(op)),
    })
}

fn number(v: Values<'_>, op: u8, a: Value, b: Value) -> Value {
    if let Int(i) = a {
        match op {
            6 if i != i64::MIN => return Int(i.abs()),
            7..=9 => return a,
            38 => {
                if let Int(e) = b {
                    if let Ok(power) = u32::try_from(e) {
                        if let Some(result) = i.checked_pow(power) {
                            return Int(result);
                        }
                    }
                }
            }
            _ => (),
        }
    }
    let Some(x) = v.double(a) else { return Null };
    let d = match op {
        6 => x.abs(),
        7 => x.round(),
        8 => x.floor(),
        9 => x.ceil(),
        34 => x.sin(),
        35 => x.cos(),
        36 => x.tan(),
        37 => return v.double(b).map_or(Null, |y| Double(x.atan2(y))),
        38 => {
            return v
                .double(b)
                .map(|y| x.powf(y))
                .filter(|d| d.is_finite())
                .map_or(Null, Double);
        }
        39 if x >= 0.0 => x.sqrt(),
        _ => return Null,
    };
    if (7..=9).contains(&op) && d.abs() < 9.2e18 {
        Int(d as i64)
    } else {
        Double(d)
    }
}

#[cfg(test)]
mod proof;
