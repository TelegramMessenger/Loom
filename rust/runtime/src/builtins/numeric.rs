use super::Constants;
use crate::model::Value::{self, *};
use crate::number::{double_text, parse_int};
use crate::values::{Arena, Result, Values};

pub(super) fn exact_int(value: Value) -> Option<i64> {
    match value {
        Int(integer) => Some(integer),
        Double(number) => loom_numbers::exact(number),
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

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum FloatSyntax {
    Darwin,
    Linux,
    Windows,
}
fn nan_bits(unsigned: &str, sign: u64, syntax: FloatSyntax) -> Option<f64> {
    let (name, payload) = unsigned
        .split_once('(')
        .map_or((unsigned, None), |(name, body)| (name, Some(body)));
    let signaling = name.eq_ignore_ascii_case("snan");
    if !signaling && !name.eq_ignore_ascii_case("nan") {
        return None;
    }
    if syntax == FloatSyntax::Windows {
        if signaling && payload.is_some() {
            return None;
        }
        let tag = match payload {
            Some(body) => body.strip_suffix(')')?,
            None => "",
        };
        if !tag.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_') {
            return None;
        }
        let bits = if signaling || tag.eq_ignore_ascii_case("snan") {
            0x7ff0_0000_0000_0001
        } else if tag.eq_ignore_ascii_case("ind") {
            0xfff8_0000_0000_0000
        } else {
            0x7fff_ffff_ffff_ffff
        };
        return Some(f64::from_bits(sign | bits));
    }
    let marker = if signaling {
        0x7ff4_0000_0000_0000
    } else {
        0x7ff8_0000_0000_0000
    };
    let Some(payload) = payload else {
        return Some(f64::from_bits(sign | marker));
    };
    let payload = payload.strip_suffix(')')?;
    let portable = syntax == FloatSyntax::Linux;
    if portable
        && (signaling
            || !payload
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'_'))
    {
        return None;
    }
    let (digits, base) = if let Some(hex) = payload
        .strip_prefix("0x")
        .or_else(|| payload.strip_prefix("0X").filter(|_| portable))
    {
        (hex, 16)
    } else if payload.starts_with('0') {
        (payload, 8)
    } else {
        (payload, 10)
    };
    let mut bits = 0u64;
    for ch in digits.chars() {
        let Some(digit) = ch.to_digit(base) else {
            if portable {
                bits = 0;
                break;
            }
            return None;
        };
        bits = if portable {
            bits.saturating_mul(base as u64)
                .saturating_add(digit as u64)
        } else {
            bits.wrapping_mul(base as u64).wrapping_add(digit as u64)
        };
    }
    let mask = if portable {
        (1 << 51) - 1
    } else {
        (1 << 50) - 1
    };
    Some(f64::from_bits(sign | marker | (bits & mask)))
}

pub(crate) fn parse_double(text: &str) -> Option<f64> {
    let syntax = if cfg!(target_os = "windows") {
        FloatSyntax::Windows
    } else if cfg!(target_os = "linux") {
        FloatSyntax::Linux
    } else {
        FloatSyntax::Darwin
    };
    parse_with_syntax(text, syntax)
}

pub(super) fn parse_with_syntax(text: &str, syntax: FloatSyntax) -> Option<f64> {
    let unsigned = text.strip_prefix(['+', '-']).unwrap_or(text);
    let sign = u64::from(text.starts_with('-')) << 63;
    if unsigned.starts_with(['n', 'N', 's', 'S']) {
        return nan_bits(unsigned, sign, syntax);
    }
    let Some(hex) = unsigned.strip_prefix("0x").or_else(|| {
        unsigned
            .strip_prefix("0X")
            .filter(|_| syntax != FloatSyntax::Darwin)
    }) else {
        return text.parse().ok();
    };
    let (digits, power) = hex.split_once(['p', 'P']).unwrap_or((hex, "0"));
    let exponent_digits = power.strip_prefix(['+', '-']).unwrap_or(power);
    if exponent_digits.is_empty() || !exponent_digits.bytes().all(|c| c.is_ascii_digit()) {
        return None;
    }
    let magnitude = exponent_digits
        .bytes()
        .fold(0i32, |n, c| (10 * n + i32::from(c - b'0')).min(8_388_608));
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
    if significant == 0 {
        return Some(f64::from_bits(sign));
    }
    if syntax == FloatSyntax::Windows && magnitude > 5200 {
        return Some(f64::from_bits(
            sign | if power > 0 { 0x7ff0_0000_0000_0000 } else { 0 },
        ));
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
    if syntax == FloatSyntax::Windows && high == -1023 && mantissa == 1 << 52 {
        let extra = if significant <= 53 {
            0
        } else {
            1 + (significant - 54) % 4
        };
        return Some(f64::from_bits(sign | ((extra as u64) << 52)));
    }
    let biased = (high + 1022).max(0) as u64;
    Some(f64::from_bits(sign | ((biased << 52) + mantissa)))
}

fn decimal(negative: bool, mut value: u64, digits: usize) -> std::string::String {
    let mut bytes = [0u8; 32];
    let mut start = bytes.len();
    let point = start - digits;
    loop {
        if digits != 0 && start == point {
            start -= 1;
            bytes[start] = b'.';
        }
        start -= 1;
        bytes[start] = b'0' + (value % 10) as u8;
        value /= 10;
        if value == 0 && start < point {
            break;
        }
    }
    if negative {
        start -= 1;
        bytes[start] = b'-';
    }
    std::str::from_utf8(&bytes[start..]).unwrap().to_owned()
}

fn fixed(number: f64, digits: usize) -> std::string::String {
    if number.is_nan() {
        let bits = number.to_bits();
        if cfg!(target_os = "windows") {
            if bits == 0xfff8_0000_0000_0000 {
                return "-nan(ind)".into();
            }
            if bits & (1 << 51) == 0 {
                return if number.is_sign_negative() {
                    "-nan(snan)"
                } else {
                    "nan(snan)"
                }
                .into();
            }
        }
        return if !cfg!(target_vendor = "apple") && number.is_sign_negative() {
            "-nan"
        } else {
            "nan"
        }
        .into();
    }
    let bits = number.to_bits();
    let shift = 1075 - ((bits >> 52) & 2047) as i32;
    if digits <= 3 && shift > 0 {
        let mut rounded = 0;
        if shift < 64 {
            let product = ((bits & ((1 << 52) - 1)) | (1 << 52)) * [1, 10, 100, 1000][digits];
            let half = 1u64 << (shift - 1);
            let remainder = product & ((half << 1) - 1);
            rounded = product >> shift;
            rounded += u64::from(remainder > half || remainder == half && rounded & 1 != 0);
        }
        decimal(number.is_sign_negative(), rounded, digits)
    } else {
        format!("{number:.digits$}")
    }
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
