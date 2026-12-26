use crate::binary::Constants;
use crate::model::Value::{self, *};
use crate::operations::{binary, character_count};
use crate::values::{Arena, COLLECTION_LIMIT, Error, Result, STRING_BYTES, Values};
use std::cmp::Ordering::{Greater, Less};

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
        11 => match a {
            String(id) => Bool(v.string(id)?.contains(&v.text(b)?)),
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
        20 if matches!(a, String(_)) => return Err(Error::Unsupported("grapheme reversal")),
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
            } else {
                text.ends_with(part)
            })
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
