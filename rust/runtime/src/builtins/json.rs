use crate::binary::Constants;
use crate::model::Value;
use crate::values::{Arena, Error, Result, Values};
use std::fmt::Write;

const LIMIT: usize = 65_536;
struct Writer {
    output: String,
    remaining: usize,
    nodes: usize,
    slack: usize,
    system: bool,
}
impl Writer {
    fn push(&mut self, text: &str) -> bool {
        if self.output.len() + text.len() > LIMIT {
            return false;
        }
        self.output.push_str(text);
        true
    }
    fn quoted(&mut self, text: &str) -> bool {
        if !self.push("\"") {
            return false;
        }
        let mut from = 0;
        for (i, ch) in text.char_indices() {
            let escaped = match ch {
                '"' => "\\\"",
                '\\' => "\\\\",
                '/' => "\\/",
                '\u{8}' => "\\b",
                '\t' => "\\t",
                '\n' => "\\n",
                '\u{c}' => "\\f",
                '\r' => "\\r",
                '\0'..='\u{1f}' => "",
                _ => {
                    if cfg!(target_vendor = "apple")
                        && matches!(
                            ch,
                            '\u{7f}'..='\u{9f}' | '\u{2028}' | '\u{2029}' | '\u{fffd}'
                        )
                    {
                        self.system = true
                    }
                    continue;
                }
            };
            if !self.push(&text[from..i]) {
                return false;
            }
            if escaped.is_empty() {
                if cfg!(target_vendor = "apple") {
                    self.system = true
                }
                if self.output.len() + 6 > LIMIT {
                    return false;
                }
                let _ = write!(self.output, "\\u{:04x}", ch as u32);
            } else {
                if ch == '\u{c}' && cfg!(target_vendor = "apple") {
                    self.system = true
                }
                if !self.push(escaped) {
                    return false;
                }
            }
            from = i + ch.len_utf8();
        }
        self.push(&text[from..]) && self.push("\"")
    }
    fn value(&mut self, v: Values<'_>, value: Value, depth: usize) -> Result<bool> {
        use Value::*;
        if self.remaining == 0 || self.nodes == 0 {
            return Ok(false);
        }
        self.remaining -= 1;
        self.nodes -= 1;
        Ok(match value {
            Null => self.push("null"),
            Bool(b) => self.push(if b { "true" } else { "false" }),
            Int(i) => self.push(&i.to_string()),
            Double(d) => {
                if !d.is_finite() {
                    return Ok(false);
                }
                if cfg!(target_vendor = "apple") {
                    if d.abs() >= 9_007_199_254_740_992.0 {
                        self.system = true
                    }
                    if d.trunc() != d {
                        self.slack += 24
                    }
                }
                let number = crate::number::description(d);
                self.push(number.strip_suffix(".0").unwrap_or(&number))
            }
            String(id) => {
                let s = v.string(id)?;
                let Some(n) = self.remaining.checked_sub(s.len()) else {
                    return Ok(false);
                };
                self.remaining = n;
                self.quoted(s)
            }
            List(range) => {
                let items = v.list(range)?;
                if depth == 0 || items.len() > self.nodes || !self.push("[") {
                    return Ok(false);
                }
                for (i, &item) in items.iter().enumerate() {
                    if (i != 0 && !self.push(",")) || !self.value(v, item, depth - 1)? {
                        return Ok(false);
                    }
                }
                self.push("]")
            }
            Record(id) => {
                let (keys, items) = v.record(id)?;
                if depth == 0 || keys.len() > self.nodes || !self.push("{") {
                    return Ok(false);
                }
                if keys.len() > 1
                    && keys.iter().any(|&id| {
                        v.string(id)
                            .is_ok_and(|s| !s.bytes().all(|b| b.is_ascii_lowercase()))
                    })
                {
                    self.system = true
                }
                for (i, (&key, &item)) in keys.iter().zip(items).enumerate() {
                    let s = v.string(key)?;
                    let Some(n) = self.remaining.checked_sub(s.len()) else {
                        return Ok(false);
                    };
                    self.remaining = n;
                    if (i != 0 && !self.push(","))
                        || !self.quoted(s)
                        || !self.push(":")
                        || !self.value(v, item, depth - 1)?
                    {
                        return Ok(false);
                    }
                }
                self.push("}")
            }
            Spans(_) => false,
        })
    }
}
pub(super) fn encode(c: &Constants<'_>, a: &mut Arena, value: Value) -> Result<Value> {
    let mut w = Writer {
        output: String::new(),
        remaining: LIMIT,
        nodes: 8192,
        slack: 0,
        system: false,
    };
    if !w.value(
        Values {
            constants: c,
            arena: a,
        },
        value,
        24,
    )? {
        if w.slack > 0 && w.output.len() + 24 >= LIMIT {
            return Err(Error::Unsupported("Foundation JSON representation"));
        }
        return Ok(Value::Null);
    }
    if w.system || w.output.len() + w.slack > LIMIT {
        return Err(Error::Unsupported("Foundation JSON representation"));
    }
    a.string(w.output)
}
