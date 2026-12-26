use crate::binary::Constants;
use crate::model::{StringId, TableRange, Value};
use crate::number;

pub const STRING_BYTES: usize = 1 << 20;
pub const STATE_BYTES: usize = 16 << 20;
pub const COLLECTION_LIMIT: usize = 100_000;
pub(crate) const DYNAMIC: u32 = 1 << 31;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Error {
    InvalidReference,
    Limit(&'static str),
    Unsupported(&'static str),
    Builtin(u8),
    UnboundFunction(u32),
    MissingReply(u32),
    AccessDenied,
}

pub type Result<T> = std::result::Result<T, Error>;

#[derive(Default)]
pub(crate) struct Arena {
    pub(crate) spans: crate::span_storage::SpanStorage,
    strings: Vec<String>,
    items: Vec<Value>,
    keys: Vec<StringId>,
    records: Vec<(TableRange, TableRange)>,
    bytes: usize,
}

impl Arena {
    pub(crate) fn charge(&mut self, size: usize) -> Result<()> {
        if size > STATE_BYTES - self.bytes {
            return Err(Error::Limit("value arena"));
        }
        self.bytes += size;
        Ok(())
    }

    pub(crate) fn string(&mut self, text: String) -> Result<Value> {
        if text.len() > STRING_BYTES {
            return Ok(Value::Null);
        }
        self.charge(text.capacity() + size_of::<String>())?;
        let id = StringId(DYNAMIC | self.strings.len() as u32);
        self.strings.push(text);
        Ok(Value::String(id))
    }

    pub(crate) fn list(&mut self, items: &[Value]) -> Result<Value> {
        if items.len() > COLLECTION_LIMIT {
            return Ok(Value::Null);
        }
        self.charge(size_of_val(items))?;
        let start = DYNAMIC | self.items.len() as u32;
        self.items.extend_from_slice(items);
        Ok(Value::List(TableRange {
            start,
            count: items.len() as u32,
        }))
    }

    pub(crate) fn record(
        &mut self,
        constants: &Constants<'_>,
        keys: &[StringId],
        values: &[Value],
    ) -> Result<Value> {
        if keys.len() != values.len() || keys.len() > COLLECTION_LIMIT {
            return Err(Error::InvalidReference);
        }
        let mut fields = std::collections::BTreeMap::new();
        for (&key, &value) in keys.iter().zip(values) {
            let name = Values {
                constants,
                arena: self,
            }
            .string(key)?;
            if !name.is_ascii() {
                return Err(Error::Unsupported("Unicode record ordering"));
            }
            fields.insert(name, (key, value));
        }
        let fields: Vec<_> = fields.into_values().collect();
        let count = fields.len() as u32;
        self.charge(16 + fields.len() * (size_of::<Value>() + size_of::<StringId>()))?;
        let keys = TableRange {
            start: self.keys.len() as u32,
            count,
        };
        let values = TableRange {
            start: self.items.len() as u32,
            count,
        };
        for (key, value) in fields {
            self.keys.push(key);
            self.items.push(value);
        }
        let id = DYNAMIC | self.records.len() as u32;
        self.records.push((keys, values));
        Ok(Value::Record(id))
    }
}

#[derive(Clone, Copy)]
pub struct Values<'a> {
    pub(crate) constants: &'a Constants<'a>,
    pub(crate) arena: &'a Arena,
}

impl<'a> Values<'a> {
    pub fn string(self, id: StringId) -> Result<&'a str> {
        if id.0 < DYNAMIC {
            return self.constants.string(id).ok_or(Error::InvalidReference);
        }
        self.arena
            .strings
            .get((id.0 - DYNAMIC) as usize)
            .map(String::as_str)
            .ok_or(Error::InvalidReference)
    }

    pub fn list(self, range: TableRange) -> Result<&'a [Value]> {
        if range.start < DYNAMIC {
            return self.constants.list(range).ok_or(Error::InvalidReference);
        }
        TableRange {
            start: range.start - DYNAMIC,
            ..range
        }
        .slice(&self.arena.items)
        .ok_or(Error::InvalidReference)
    }

    pub fn record(self, id: u32) -> Result<(&'a [StringId], &'a [Value])> {
        if id < DYNAMIC {
            return self.constants.record(id).ok_or(Error::InvalidReference);
        }
        let (keys, values) = self
            .arena
            .records
            .get((id - DYNAMIC) as usize)
            .ok_or(Error::InvalidReference)?;
        Ok((
            keys.slice(&self.arena.keys)
                .ok_or(Error::InvalidReference)?,
            values
                .slice(&self.arena.items)
                .ok_or(Error::InvalidReference)?,
        ))
    }

    pub fn truth(self, v: Value) -> Result<bool> {
        Ok(match v {
            Value::Null => false,
            Value::Bool(b) => b,
            Value::Int(i) => i != 0,
            Value::Double(d) => d != 0.0,
            Value::String(id) => !self.string(id)?.is_empty(),
            Value::List(range) => !self.list(range)?.is_empty(),
            Value::Record(id) => !self.record(id)?.0.is_empty(),
            Value::Spans(id) => {
                let spans = self.spans(id)?;
                !spans.plain || !self.string(spans.text)?.is_empty()
            }
        })
    }

    pub fn double(self, v: Value) -> Option<f64> {
        match v {
            Value::Int(i) => Some(i as f64),
            Value::Double(d) => Some(d),
            Value::Bool(b) => Some(u8::from(b) as f64),
            Value::String(id) => number::parse_double(self.string(id).ok()?),
            _ => None,
        }
    }

    pub fn integer(self, v: Value) -> Option<i64> {
        match v {
            Value::Int(i) => Some(i),
            Value::Double(d) if d.abs() < 9.2e18 => Some(d as i64),
            Value::Bool(b) => Some(i64::from(b)),
            Value::String(id) => number::parse_int(self.string(id).ok()?),
            _ => None,
        }
    }

    pub fn text(self, value: Value) -> Result<String> {
        let mut out = String::new();
        self.append(value, &mut out, 0)?;
        Ok(out)
    }

    fn append(self, value: Value, out: &mut String, depth: usize) -> Result<()> {
        if depth > 128 {
            return Err(Error::Limit("value depth"));
        }
        if out.len() >= STRING_BYTES {
            return Ok(());
        }
        match value {
            Value::Null => (),
            Value::Bool(b) => emit(out, if b { "true" } else { "false" }),
            Value::Int(i) => emit(out, &i.to_string()),
            Value::Double(d) if d.trunc() == d && d.abs() < 9.2e18 => {
                emit(out, &(d as i64).to_string())
            }
            Value::Double(d) => emit(out, &number::double_text(d)),
            Value::String(id) => emit(out, self.string(id)?),
            Value::List(range) => {
                emit(out, "[");
                for (i, &item) in self.list(range)?.iter().enumerate() {
                    if out.len() >= STRING_BYTES {
                        break;
                    }
                    if i != 0 {
                        emit(out, ", ");
                    }
                    self.append(item, out, depth + 1)?;
                }
                emit(out, "]");
            }
            Value::Record(id) => {
                emit(out, "{");
                let (keys, values) = self.record(id)?;
                for (i, (&key, &item)) in keys.iter().zip(values).enumerate() {
                    if out.len() >= STRING_BYTES {
                        break;
                    }
                    if i != 0 {
                        emit(out, ", ");
                    }
                    emit(out, self.string(key)?);
                    emit(out, ": ");
                    self.append(item, out, depth + 1)?;
                }
                emit(out, "}");
            }
            Value::Spans(id) => emit(out, self.string(self.spans(id)?.text)?),
        }
        Ok(())
    }

    pub(crate) fn charge_state(self, v: Value, remaining: &mut usize, depth: usize) -> Result<()> {
        let limit = Error::Limit("state memory limit");
        if depth > 32 {
            return Err(limit);
        }
        *remaining = remaining.checked_sub(16).ok_or(limit.clone())?;
        let items = match v {
            Value::String(id) => {
                *remaining = remaining.checked_sub(self.string(id)?.len()).ok_or(limit)?;
                return Ok(());
            }
            Value::List(range) => self.list(range)?,
            Value::Record(id) => {
                let (keys, values) = self.record(id)?;
                for &key in keys {
                    *remaining = remaining
                        .checked_sub(self.string(key)?.len())
                        .ok_or(limit.clone())?;
                }
                values
            }
            Value::Spans(id) => {
                let spans = self.spans(id)?;
                *remaining = remaining
                    .checked_sub(self.string(spans.text)?.len())
                    .ok_or(limit.clone())?;
                for run in spans.runs {
                    *remaining = remaining
                        .checked_sub(32 + run.attribute_bytes as usize)
                        .ok_or(limit.clone())?;
                }
                return Ok(());
            }
            _ => return Ok(()),
        };
        if items.len() > COLLECTION_LIMIT {
            return Err(limit);
        }
        for &item in items {
            self.charge_state(item, remaining, depth + 1)?;
        }
        Ok(())
    }
}

fn emit(out: &mut String, s: &str) {
    let remaining = STRING_BYTES.saturating_sub(out.len());
    if s.len() <= remaining {
        out.push_str(s);
    } else if remaining > 0 {
        out.push_str(&String::from_utf8_lossy(&s.as_bytes()[..remaining]));
    }
}

impl Values<'_> {
    pub(crate) fn transfer(self, value: Value, into: &mut Arena, depth: usize) -> Result<Value> {
        if depth > 128 {
            return Err(Error::Limit("value depth"));
        }
        match value {
            Value::String(id) if id.0 >= DYNAMIC => into.string(self.string(id)?.to_owned()),
            Value::List(range) if range.start >= DYNAMIC => {
                let items = self
                    .list(range)?
                    .iter()
                    .map(|&v| self.transfer(v, into, depth + 1))
                    .collect::<Result<Vec<_>>>()?;
                into.list(&items)
            }
            Value::Record(id) if id >= DYNAMIC => {
                let (keys, items) = self.record(id)?;
                let items = items
                    .iter()
                    .map(|&v| self.transfer(v, into, depth + 1))
                    .collect::<Result<Vec<_>>>()?;
                let keys = keys
                    .iter()
                    .map(|&key| {
                        let Value::String(key) =
                            self.transfer(Value::String(key), into, depth + 1)?
                        else {
                            return Err(Error::InvalidReference);
                        };
                        Ok(key)
                    })
                    .collect::<Result<Vec<_>>>()?;
                into.record(self.constants, &keys, &items)
            }
            Value::Spans(id) => self.transfer_spans(id, into, depth),
            v => Ok(v),
        }
    }
}

pub(crate) struct ArenaMark {
    strings: usize,
    items: usize,
    keys: usize,
    records: usize,
    spans: (usize, usize),
    bytes: usize,
}

impl Arena {
    pub(crate) fn used_bytes(&self) -> usize {
        self.bytes
    }
    pub(crate) fn mark(&self) -> ArenaMark {
        ArenaMark {
            strings: self.strings.len(),
            items: self.items.len(),
            keys: self.keys.len(),
            records: self.records.len(),
            spans: self.spans.mark(),
            bytes: self.bytes,
        }
    }
    pub(crate) fn rewind(&mut self, m: ArenaMark) {
        self.strings.truncate(m.strings);
        self.items.truncate(m.items);
        self.keys.truncate(m.keys);
        self.records.truncate(m.records);
        self.spans.rewind(m.spans);
        self.bytes = m.bytes;
    }
}
