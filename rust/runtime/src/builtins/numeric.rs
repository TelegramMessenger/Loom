use super::Constants;
use crate::model::Value::{self, *};
use crate::number::{double_text, parse_int};
use crate::values::{Arena, Result, Values};

pub(super) fn exact_int(value: Value) -> Option<i64> {
    match value {
        Int(integer) => Some(integer),
        Double(number)
            if number >= i64::MIN as f64
                && number < -(i64::MIN as f64)
                && number.trunc() == number =>
        {
            Some(number as i64)
        }
        _ => None,
    }
}

fn shift(value: i64, count: i64, left: bool) -> i64 {
    let magnitude = count.unsigned_abs();
    if left == (count >= 0) {
        if magnitude >= 64 {
            0
        } else {
            value << magnitude
        }
    } else {
        value >> magnitude.min(63)
    }
}

fn bits(op: u8, args: &[Value]) -> Value {
    let [first, second] = args else { return Null };
    let (Some(a), Some(b)) = (exact_int(*first), exact_int(*second)) else {
        return Null;
    };
    Int(match op {
        89 => a & b,
        90 => a | b,
        91 => a ^ b,
        92 | 93 => shift(a, b, op == 92),
        94 => a.wrapping_mul(b),
        95 => {
            let mut x = (a as u32).wrapping_mul(73_856_093) ^ (b as u32).wrapping_mul(19_349_663);
            x = (x ^ (x >> 13)).wrapping_mul(0x5bd1_e995);
            (x ^ (x >> 15)) as i64
        }
        _ => return Null,
    })
}

pub(crate) fn parse_double(text: &str) -> Option<f64> {
    let unsigned = text.strip_prefix(['+', '-']).unwrap_or(text);
    let Some(hex) = unsigned
        .strip_prefix("0x")
        .or_else(|| unsigned.strip_prefix("0X"))
    else {
        return crate::number::parse_double(text);
    };
    let (digits, power) = hex.split_once(['p', 'P']).unwrap_or((hex, "0"));
    let exponent_digits = power.strip_prefix(['+', '-']).unwrap_or(power);
    if exponent_digits.is_empty() || !exponent_digits.bytes().all(|c| c.is_ascii_digit()) {
        return None;
    }
    let magnitude = exponent_digits
        .bytes()
        .fold(0i32, |n, c| (10 * n + i32::from(c - b'0')).min(10000));
    let power = if power.starts_with('-') {
        -magnitude
    } else {
        magnitude
    };
    let (whole, fraction) = digits.split_once('.').unwrap_or((digits, ""));
    if whole.is_empty() && fraction.is_empty() {
        return None;
    }
    let mut significant = 0i32;
    let mut top = 0u64;
    let mut sticky = false;
    for digit in whole.chars().chain(fraction.chars()) {
        let nibble = digit.to_digit(16)?;
        for bit in (0..4).rev() {
            let one = (nibble >> bit) & 1;
            if significant == 0 && one == 0 {
                continue;
            }
            significant += 1;
            if significant <= 54 {
                top = top << 1 | u64::from(one);
            } else {
                sticky |= one != 0;
            }
        }
    }
    let sign = u64::from(text.starts_with('-')) << 63;
    if significant == 0 {
        return Some(f64::from_bits(sign));
    }
    let high = power - 4 * i32::try_from(fraction.len()).ok()? + significant - 1;
    if high < -1075 {
        return Some(f64::from_bits(sign));
    }
    if high > 1023 {
        return Some(f64::from_bits(sign | (0x7ff << 52)));
    }
    let places = 53.min(high + 1075);
    let available = significant.min(54);
    let mantissa = if places >= available {
        top << (places - available)
    } else {
        let discard = available - places;
        let retained = top >> discard;
        let round = 1u64 << (discard - 1);
        retained
            + u64::from(top & round != 0 && (top & (round - 1) != 0 || sticky || retained & 1 != 0))
    };
    let biased = (high + 1022).max(0) as u64;
    Some(f64::from_bits(sign | ((biased << 52) + mantissa)))
}

fn fixed(number: f64, digits: usize) -> std::string::String {
    if number.is_nan() {
        return if number.is_sign_negative() {
            "-nan"
        } else {
            "nan"
        }
        .into();
    }
    format!("{number:.digits$}")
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
    Ok(match op {
        10 => {
            let digits = v.integer(b).unwrap_or(0).clamp(0, 10) as usize;
            let text = match a {
                Int(i) if digits == 0 => i.to_string(),
                Int(i) => format!("{i}.{:0digits$}", 0),
                _ => fixed(v.double(a).unwrap_or(0.0), digits),
            };
            arena.string(text)?
        }
        27 => {
            let value = v.double(a).unwrap_or(0.0);
            let text = if value.abs() >= 999_950_000.0 {
                fixed(value / 1e9, 1) + "B"
            } else if value.abs() >= 999_950.0 {
                fixed(value / 1e6, 1) + "M"
            } else if value.abs() >= 10_000.0 {
                fixed(value / 1e3, 1) + "K"
            } else {
                double_text(value)
            };
            arena.string(text)?
        }
        49 => {
            let [value, low, high] = args else {
                return Ok(Null);
            };
            match (
                v.compare(*value, *low)?,
                v.compare(*value, *high)?,
                v.compare(*low, *high)?,
            ) {
                (Some(below), Some(above), Some(bounds)) if !bounds.is_gt() => {
                    if below.is_lt() {
                        *low
                    } else if above.is_gt() {
                        *high
                    } else {
                        *value
                    }
                }
                _ => Null,
            }
        }
        71 | 72 => match a {
            Int(i) if op == 72 => Double(i as f64),
            Int(_) => a,
            Double(d) if op == 71 => exact_int(Double(d.trunc())).map_or(Null, Int),
            Double(d) if d.is_finite() => a,
            String(id) => {
                let text = v
                    .string(id)?
                    .trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}');
                if op == 71 && text.len() <= 32 {
                    parse_int(text).map_or(Null, Int)
                } else if op == 72 && text.len() <= 64 {
                    parse_double(text)
                        .filter(|d| d.is_finite())
                        .map_or(Null, Double)
                } else {
                    Null
                }
            }
            _ => Null,
        },
        77 => {
            let Some(n) = v.double(a).filter(|n| *n > 0.0) else {
                return Ok(Null);
            };
            if args.len() == 1 {
                Double(n.ln())
            } else {
                let Some(base) = v.double(b).filter(|n| *n > 0.0 && *n != 1.0) else {
                    return Ok(Null);
                };
                let value = if base == 2.0 {
                    n.log2()
                } else if base == 10.0 {
                    n.log10()
                } else {
                    n.ln() / base.ln()
                };
                if value.is_finite() {
                    Double(value)
                } else {
                    Null
                }
            }
        }
        _ => bits(op, args),
    })
}

pub(super) fn random(seed: i64) -> f64 {
    let mut z = (seed as u64).wrapping_add(0x9e37_79b9_7f4a_7c15);
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    ((z ^ (z >> 31)) >> 11) as f64 / (1u64 << 53) as f64
}
