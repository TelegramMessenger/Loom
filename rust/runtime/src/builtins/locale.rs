use crate::binary::Constants;
use crate::model::Value::{self, *};
use crate::values::{Arena, Error, Result, Values};
use std::borrow::Cow;

pub(super) fn record(
    constants: &Constants<'_>,
    arena: &mut Arena,
    fields: &[(&str, Value)],
) -> Result<Value> {
    let mut keys = Vec::with_capacity(fields.len());
    let mut values = Vec::with_capacity(fields.len());
    for &(name, value) in fields {
        let String(id) = arena.string(name.into())? else {
            return Err(Error::InvalidReference);
        };
        keys.push(id);
        values.push(value)
    }
    arena.record(constants, &keys, &values)
}
const EPOCH: f64 = 978_307_200.0;
const FIRST: f64 = -62_135_596_800.0;
const LAST: f64 = 253_402_300_799.999;
const OFFSETS: [i64; 13] = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365];

fn days(year: i64) -> i64 {
    let y = year - 1;
    (year - 1970) * 365 + y / 4 - y / 100 + y / 400 - 477
}
fn month_days(year: i64, month: usize) -> i64 {
    OFFSETS[month - 1]
        + i64::from(month > 2 && year % 4 == 0 && (year % 100 != 0 || year % 400 == 0))
}
fn parse(s: &str) -> Result<Option<f64>> {
    let b = s.as_bytes();
    if !(20..=29).contains(&b.len()) || [b[4], b[7], b[10], b[13], b[16]] != *b"--T::" {
        return Ok(None);
    }
    fn digits(b: &[u8]) -> Option<i64> {
        b.iter().try_fold(0i64, |n, &d| {
            d.is_ascii_digit().then(|| n * 10 + i64::from(d - b'0'))
        })
    }
    let (Some(y), Some(m), Some(day), Some(h), Some(min), Some(sec)) = (
        digits(&b[0..4]),
        digits(&b[5..7]),
        digits(&b[8..10]),
        digits(&b[11..13]),
        digits(&b[14..16]),
        digits(&b[17..19]),
    ) else {
        return Ok(None);
    };
    if y < 1
        || !(1..=12).contains(&m)
        || !(1..=31).contains(&day)
        || h >= 24
        || min >= 60
        || sec >= 60
    {
        return Ok(None);
    }
    let mut zone = &b[19..];
    let mut fraction = 0.0;
    if zone[0] == b'.' {
        let count = zone[1..].iter().take_while(|c| c.is_ascii_digit()).count();
        if !(1..=3).contains(&count) {
            return Ok(None);
        }
        fraction =
            digits(&zone[1..=count]).unwrap_or_default() as f64 / [10.0, 100.0, 1000.0][count - 1];
        zone = &zone[count + 1..];
    }
    let offset = if zone == b"Z" {
        0
    } else {
        if zone.len() != 6 || !matches!(zone[0], b'+' | b'-') || zone[3] != b':' {
            return Ok(None);
        }
        let (Some(h), Some(m)) = (digits(&zone[1..3]), digits(&zone[4..6])) else {
            return Ok(None);
        };
        if h >= 24 || m >= 60 {
            return Ok(None);
        }
        (h * 3600 + m * 60) * if zone[0] == b'-' { -1 } else { 1 }
    };
    if y <= 1582 {
        return Err(Error::Unsupported("Foundation historical calendar"));
    }
    let m = m as usize;
    if day > month_days(y, m + 1) - month_days(y, m) {
        return Ok(None);
    }
    let seconds =
        ((days(y) + month_days(y, m) + day - 1) * 86400 + h * 3600 + min * 60 + sec) as f64;
    let value = ((seconds - EPOCH) + (fraction - offset as f64)) + EPOCH;
    Ok((FIRST..=LAST).contains(&value).then_some(value))
}

pub(super) fn call(
    constants: &Constants<'_>,
    arena: &mut Arena,
    op: u8,
    args: &[Value],
) -> Result<Value> {
    let v = Values { constants, arena };
    let a = |i: usize| args.get(i).copied().unwrap_or(Null);
    let num = |i| v.double(a(i));
    let integer = |i| v.integer(a(i));
    let string = |i| -> Result<Option<&str>> {
        Ok(if let String(id) = a(i) {
            Some(v.string(id)?)
        } else {
            None
        })
    };
    let locale = |i| -> Result<bool> {
        if a(i) == Null {
            return Ok(true);
        }
        Ok(string(i)?.is_some_and(|s| {
            !s.is_empty()
                && s.len() <= 40
                && s.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"-._@=".contains(&b))
        }))
    };
    let zone = |i| -> Result<bool> {
        if a(i) == Null {
            return Ok(true);
        }
        Ok(string(i)?.is_some_and(|s| {
            !s.is_empty()
                && s.len() <= 64
                && s.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"+-/_".contains(&b))
        }))
    };
    let date = |i| num(i).is_some_and(|n| n.abs() <= 253_402_300_799.0);
    let currency = |i, upper| -> Result<bool> {
        Ok(string(i)?.is_some_and(|s| {
            s.len() == 3
                && s.bytes().all(|b| {
                    if upper {
                        b.is_ascii_uppercase()
                    } else {
                        b.is_ascii_alphabetic()
                    }
                })
        }))
    };
    let system = match op {
        55 => num(0).is_some_and(f64::is_finite),
        56 => num(0).is_some_and(f64::is_finite) && currency(1, true)?,
        57 => date(0) && locale(2)? && zone(3)?,
        58 => date(0) && date(1),
        59 => num(0).is_some_and(|n| n.is_finite() && n >= 0.0),
        60 => num(0).is_some_and(|n| (0.0..=253_402_300_799.0).contains(&n)),
        65 => {
            let Some(source) = string(0)? else {
                return Ok(Null);
            };
            return match parse(source)? {
                Some(seconds) => record(constants, arena, &[("seconds", Double(seconds))]),
                None => Ok(Null),
            };
        }
        66 | 67 => {
            let Record(id) = a(0) else { return Ok(Null) };
            v.record(id)?.0.len() == 1
                && matches!(v.lookup(a(0), "seconds")?, Int(_) | Double(_))
                && v.double(v.lookup(a(0), "seconds")?)
                    .is_some_and(|n| (FIRST..=LAST).contains(&n))
                && zone(1)?
        }
        81 => date(0) && zone(1)?,
        82 => {
            integer(0).is_some_and(|h| (0..24).contains(&h))
                && integer(1).is_some_and(|m| (0..60).contains(&m))
                && locale(2)?
        }
        83 => locale(0)?,
        84 => {
            string(0)?.is_some_and(|s| {
                !s.is_empty()
                    && s.len() <= 48
                    && s.bytes()
                        .all(|b| b"GyYuUQqMLwWdDFgEecabBhHKkjJmsSAzZOvVXx ',-./:".contains(&b))
            }) && locale(1)?
        }
        85 => {
            num(0).is_some_and(f64::is_finite)
                && (a(1) == Null || integer(1).is_some())
                && locale(2)?
        }
        86 => currency(0, false)? && locale(1)?,
        87 => {
            let raw = match a(0) {
                Int(i) => Cow::Owned(i.to_string()),
                Double(d) if d.fract() == 0.0 && d.abs() < 9_007_199_254_740_992.0 => {
                    Cow::Owned((d as i64).to_string())
                }
                String(id) => Cow::Borrowed(v.string(id)?),
                _ => return Ok(Null),
            };
            let digits = raw.strip_prefix(['+', '-']).unwrap_or(&raw);
            if digits.is_empty() || digits.len() > 80 || !digits.bytes().all(|b| b.is_ascii_digit())
            {
                return Ok(Null);
            }
            let Some(dec) = integer(1).filter(|n| (0..=30).contains(n)) else {
                return Ok(Null);
            };
            let max = if a(2) == Null {
                dec
            } else {
                let Some(n) = integer(2) else { return Ok(Null) };
                n.clamp(0, dec)
            };
            let min = if a(3) == Null {
                0
            } else {
                let Some(n) = integer(3) else { return Ok(Null) };
                n.clamp(0, max)
            };
            let dec_sep = string(4)?;
            let group = string(5)?;
            if (a(4) != Null && dec_sep.is_none_or(|s| s.len() > 8))
                || (a(5) != Null && group.is_none_or(|s| s.len() > 8))
            {
                return Ok(Null);
            }
            let digits = digits.trim_start_matches('0');
            let negative = raw.starts_with('-') && !digits.is_empty();
            let digits = if digits.is_empty() { "0" } else { digits };
            let cut = digits.len().saturating_sub(dec as usize);
            let whole = if cut == 0 { "0" } else { &digits[..cut] };
            let mut fraction = "0".repeat((dec as usize).saturating_sub(digits.len()));
            fraction.push_str(&digits[cut..]);
            fraction.truncate(max as usize);
            while fraction.len() > min as usize && fraction.ends_with('0') {
                fraction.pop();
            }
            if (dec_sep.is_none() && !fraction.is_empty()) || (group.is_none() && whole.len() > 3) {
                true
            } else {
                let mut made = std::string::String::new();
                if negative {
                    made.push('-')
                }
                for (i, b) in whole.bytes().enumerate() {
                    if i != 0 && (whole.len() - i) % 3 == 0 {
                        made.push_str(group.unwrap_or_default())
                    }
                    made.push(b as char)
                }
                if !fraction.is_empty() {
                    made.push_str(dec_sep.unwrap_or_default());
                    made.push_str(&fraction)
                }
                return arena.string(made);
            }
        }
        102 => {
            let n = match a(0) {
                Int(i) => i,
                Double(d) if d.fract() == 0.0 && d.abs() < 9.2e18 => d as i64,
                _ => return Ok(Null),
            };
            if !locale(1)? {
                return Ok(Null);
            }
            if n.unsigned_abs() < 1000 {
                return arena.string(n.to_string());
            }
            let mut n = n;
            for suffix in ["K", "M", "B", "T"] {
                let scaled = (n / 100) as f64 / 10.0;
                if scaled.abs() >= 1000.0 {
                    n = scaled as i64;
                    continue;
                }
                if scaled.fract() != 0.0 {
                    return Err(Error::Unsupported("locale formatter"));
                }
                return arena.string(format!("{}{suffix}", scaled as i64));
            }
            return Ok(Null);
        }
        103 => {
            date(0)
                && string(1)?.is_some_and(|s| !s.is_empty() && s.len() <= 64)
                && locale(2)?
                && zone(3)?
                && (a(4) == Null || matches!(string(4)?, Some("current" | "locale")))
        }
        _ => return Err(Error::Builtin(op)),
    };
    if system {
        Err(Error::Unsupported("locale formatter"))
    } else {
        Ok(Null)
    }
}
