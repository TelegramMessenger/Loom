use crate::Result;
use loom_wire_bytes::json::{Number, NumberMode, Scanner, ValueStart};
use std::borrow::Cow;
use std::collections::HashMap;

pub type Object<'a> = HashMap<Cow<'a, str>, Value<'a>>;
pub enum Value<'a> {
    Null,
    Bool(bool),
    Number(f64),
    Text(Cow<'a, str>),
    Array(Vec<Value<'a>>),
    Object(Object<'a>),
    Cells(usize, std::cell::Cell<Vec<u32>>),
}

fn cells(reader: &mut Scanner<'_>, bytes: &[u8]) -> Option<Vec<u32>> {
    let tail = bytes.get(reader.cursor()..)?;
    let mut values = Vec::new();
    let mut i = 0;
    if let Some(end) = tail.iter().take(4096).position(|b| *b == b']') {
        values.reserve((end + 1) / 2);
    } else {
        values.reserve(2048);
    }
    let mut short = true;
    loop {
        while short && let Some(chunk) = tail.get(i..)?.first_chunk::<16>() {
            let mut batch = [0u32; 8];
            let mut invalid = false;
            for (v, pair) in batch.iter_mut().zip(chunk.as_chunks::<2>().0) {
                let digit = pair[0].wrapping_sub(b'0');
                invalid |= digit > 9 || pair[1] != b',';
                *v = u32::from(digit)
            }
            if invalid {
                break;
            }
            values.extend_from_slice(&batch);
            i += 16;
        }
        let first = tail.get(i)?.wrapping_sub(b'0');
        if first > 9 {
            return None;
        }
        let mut n = u32::from(first);
        let begin = i;
        if let Some(word) = tail.get(i..)?.first_chunk::<8>() {
            let word = u64::from_le_bytes(*word);
            let marked = (word ^ 0x3030_3030_3030_3030).wrapping_add(0x7676_7676_7676_7676)
                | (word ^ 0x3030_3030_3030_3030);
            let stop = (marked & 0x8080_8080_8080_8080).trailing_zeros() / 8;
            if first == 0 && stop > 1 {
                return None;
            }
            if stop > 0 && stop < 8 {
                let padded = (word & 0x0f0f_0f0f_0f0f_0f0f) << (8 * (8 - stop));
                let pairs = padded.wrapping_mul(2561) >> 8;
                let quads = (pairs & 0x00ff_00ff_00ff_00ff).wrapping_mul(6553601) >> 16;
                n = ((quads & 0x0000_ffff_0000_ffff).wrapping_mul(42949672960001) >> 32) as u32;
                i += stop as usize;
            } else {
                i += 1;
                if first != 0 {
                    while let Some(d @ b'0'..=b'9') = tail.get(i) {
                        n = n.checked_mul(10)?.checked_add(u32::from(*d - b'0'))?;
                        i += 1;
                    }
                }
            }
        } else {
            i += 1;
            if first != 0 {
                while let Some(d @ b'0'..=b'9') = tail.get(i) {
                    n = n.checked_mul(10)?.checked_add(u32::from(*d - b'0'))?;
                    i += 1;
                }
            }
        }
        values.push(n);
        short = i - begin == 1;
        if tail.get(i) == Some(&b',') && tail.get(i + 1).is_some_and(u8::is_ascii_digit) {
            i += 1;
            continue;
        }
        while matches!(tail.get(i), Some(b' ' | b'\t' | b'\r' | b'\n')) {
            i += 1
        }
        match tail.get(i)? {
            b']' => break,
            b',' => i += 1,
            _ => return None,
        }
        while matches!(tail.get(i), Some(b' ' | b'\t' | b'\r' | b'\n')) {
            i += 1
        }
        if tail.get(i) == Some(&b']') {
            break;
        }
    }
    reader.take_all(&tail[..=i]).then_some(values)
}

enum Container<'a> {
    Array(Vec<Value<'a>>),
    Object(Object<'a>, Cow<'a, str>),
}
fn key<'a>(reader: &mut Scanner<'a>) -> Option<Cow<'a, str>> {
    let name = reader.read_string(false)?;
    reader.take_member_separator().then_some(name)
}
fn parse_json(bytes: &[u8]) -> Option<Value<'_>> {
    let mut reader = Scanner::new(bytes, true);
    reader.skip_whitespace();
    let mut stack = Vec::new();
    loop {
        let start = reader.cursor();
        let token = reader.read_value_start(stack.len() < 512, NumberMode::Exact, false);
        let token = if cfg!(target_vendor = "apple")
            && matches!(bytes.get(start), Some(b'-' | b'0'..=b'9'))
        {
            let raw = bytes.get(start..reader.cursor())?;
            if raw == b"-" && reader.take_all(b"NaN") {
                Some(ValueStart::Number(Number::Double(f64::NAN)))
            } else if raw.len() >= 6
                && let Some(i) = raw.iter().position(|b| matches!(b, b'e' | b'E'))
            {
                let short = raw[..i].iter().filter(|b| b.is_ascii_digit()).count() <= 17;
                if raw.len() - i > 5
                    || (!short
                        && std::str::from_utf8(&raw[i + 1..])
                            .ok()?
                            .parse::<i8>()
                            .is_err())
                {
                    return None;
                }
                token.or_else(|| {
                    if short
                        && raw.starts_with(b"-")
                        && std::str::from_utf8(raw).ok()?.parse::<f64>().ok()? == f64::NEG_INFINITY
                    {
                        Some(ValueStart::Number(Number::Double(f64::NEG_INFINITY)))
                    } else {
                        None
                    }
                })
            } else {
                token
            }
        } else {
            token
        }?;
        let mut value = match token {
            ValueStart::Null => Value::Null,
            ValueStart::Bool(b) => Value::Bool(b),
            ValueStart::Number(n) => Value::Number(match n {
                Number::Int(v) => v as f64,
                Number::Double(v) => v,
            }),
            ValueStart::String(t) => Value::Text(t),
            ValueStart::Array if reader.take(b']') => Value::Array(Vec::new()),
            ValueStart::Array => {
                if matches!(stack.last(),Some(Container::Object(_,k)) if k=="data")
                    && let Some(values) = cells(&mut reader, bytes)
                {
                    Value::Cells(values.len(), std::cell::Cell::new(values))
                } else {
                    stack.push(Container::Array(Vec::new()));
                    continue;
                }
            }
            ValueStart::Object if reader.take(b'}') => Value::Object(Object::new()),
            ValueStart::Object => {
                stack.push(Container::Object(Object::new(), key(&mut reader)?));
                continue;
            }
        };
        loop {
            match stack.pop() {
                Some(Container::Array(mut list)) => {
                    list.push(value);
                    if reader.take_container_end(b']', true)? {
                        value = Value::Array(list)
                    } else {
                        stack.push(Container::Array(list));
                        break;
                    }
                }
                Some(Container::Object(mut object, k)) => {
                    object.insert(k, value);
                    if reader.take_container_end(b'}', true)? {
                        value = Value::Object(object)
                    } else {
                        stack.push(Container::Object(object, key(&mut reader)?));
                        break;
                    }
                }
                None => {
                    reader.skip_whitespace();
                    return reader.is_at_end().then_some(value);
                }
            }
        }
    }
}

pub fn object<'a>(bytes: &'a [u8], name: &str) -> Result<Object<'a>> {
    match parse_json(bytes) {
        Some(Value::Object(map)) => Ok(map),
        Some(Value::Array(_)) => Err(format!("{name} root must be an object")),
        _ => Err(format!("{name} is not valid JSON")),
    }
}
impl<'a> Value<'a> {
    pub fn as_object(&self, message: &str) -> Result<&Object<'a>> {
        match self {
            Self::Object(v) => Ok(v),
            _ => Err(message.into()),
        }
    }
    pub fn as_str(&self) -> Option<&str> {
        if let Self::Text(t) = self {
            Some(t)
        } else {
            None
        }
    }
    pub fn number(&self) -> Option<f64> {
        if let Self::Number(n) = self {
            Some(*n)
        } else {
            None
        }
    }
    pub fn boolean(&self, k: &str) -> Result<bool> {
        match self {
            Self::Bool(b) => Ok(*b),
            Self::Number(n) => Ok(*n != 0.0),
            Self::Text(t) if t == "true" => Ok(true),
            Self::Text(t) if t == "false" => Ok(false),
            _ => Err(format!("{k} must be a bool")),
        }
    }
}
pub trait Fields<'a> {
    fn field(&self, k: &str) -> Option<&Value<'a>>;
    fn text(&self, k: &str) -> Result<Option<&str>>;
    fn list(&self, k: &str) -> Result<&[Value<'a>]> {
        match self.field(k) {
            None => Ok(&[]),
            Some(Value::Array(v)) => Ok(v),
            _ => Err(format!("{k} must be an array")),
        }
    }
    fn boolean(&self, k: &str) -> Result<Option<bool>> {
        self.field(k).map(|v| v.boolean(k)).transpose()
    }
    fn float(&self, k: &str, default: f32) -> Result<f32> {
        let Some(value) = self.field(k) else {
            return Ok(default);
        };
        value
            .number()
            .filter(|n| n.abs() <= 1e7)
            .map(|n| n as f32)
            .ok_or_else(|| format!("{k} must be a finite number within ±10000000"))
    }
    fn int(&self, k: &str, min: usize, max: usize, strict: bool) -> Result<Option<usize>>;
    fn required(&self, k: &str, min: usize, max: usize, strict: bool) -> Result<usize> {
        self.int(k, min, max, strict)?
            .ok_or_else(|| format!("{k} is missing"))
    }
    fn kind(&self) -> Result<Option<&str>> {
        if let Some(t) = self.text("type")?.filter(|s| !s.is_empty()) {
            Ok(Some(t))
        } else {
            self.text("class")
        }
    }
}
impl<'a> Fields<'a> for Object<'a> {
    fn text(&self, k: &str) -> Result<Option<&str>> {
        let Some(value) = self.field(k) else {
            return Ok(None);
        };
        let text = value
            .as_str()
            .ok_or_else(|| format!("{k} must be a string"))?;
        if text.len() > 256 {
            return Err(format!("{k} is longer than 256 bytes"));
        }
        Ok(Some(text))
    }
    fn field(&self, k: &str) -> Option<&Value<'a>> {
        self.get(k).filter(|v| !matches!(v, Value::Null))
    }
    fn int(&self, k: &str, min: usize, max: usize, strict: bool) -> Result<Option<usize>> {
        let Some(value) = (if strict { self.get(k) } else { self.field(k) }) else {
            return Ok(None);
        };
        let n = value
            .number()
            .filter(|n| *n >= min as f64 && *n <= max as f64)
            .ok_or_else(|| format!("{k} must be a number in {min}...{max}"))?;
        if strict && n.fract() != 0.0 {
            return Err(format!("{k} must be an integer"));
        }
        Ok(Some(n as usize))
    }
}

#[cfg(test)]
mod tests {
    use super::{Value, parse_json};

    fn cells(text: &str) -> Option<Vec<u32>> {
        match parse_json(format!("{{\"data\":[{text}]}}").as_bytes())? {
            Value::Object(mut map) => match map.remove("data")? {
                Value::Cells(_, values) => Some(values.take()),
                Value::Array(list) => list.iter().map(|v| v.number().map(|n| n as u32)).collect(),
                _ => None,
            },
            _ => None,
        }
    }

    #[test]
    fn digit_runs_of_every_length_read_exactly() {
        let mut state = 0x9e37_79b9_7f4a_7c15_u64;
        let mut values = Vec::new();
        for length in 1..=10u32 {
            for _ in 0..300 {
                state = state
                    .wrapping_mul(6364136223846793005)
                    .wrapping_add(1442695040888963407);
                let top = 10u64.pow(length);
                let bottom = if length == 1 { 0 } else { top / 10 };
                values.push((bottom + (state >> 20) % (top - bottom)).min(u32::MAX.into()) as u32);
            }
        }
        values.extend([0, 7, 0, 99_999_999, 100_000_000, u32::MAX, 10, 1]);
        for tail in ["", " ", ",\n"] {
            let text = values
                .iter()
                .map(u32::to_string)
                .collect::<Vec<_>>()
                .join(",");
            assert_eq!(cells(&format!("{text}{tail}")), Some(values.clone()));
        }
        assert_eq!(cells("1,2,3 , 4"), Some(vec![1, 2, 3, 4]));
        assert_eq!(cells("12345678,9"), Some(vec![12_345_678, 9]));
        assert_eq!(cells("00,1"), None);
        assert_eq!(cells("01,1"), None);
        assert_eq!(cells("0,00000000"), None);
    }
}
