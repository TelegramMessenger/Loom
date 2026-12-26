use crate::{Program, Result, Value};

const MAX_BYTES: usize = 16 << 20;
const MAX_STRINGS: usize = 200_000;
const MAX_COLLECTION: usize = 100_000;
const MAX_SHAPES: usize = 16_384;
const MAX_VALUES: usize = 1 << 20;
const MAX_STRING_BYTES: usize = 1 << 20;

impl Program {
    pub fn decode(bytes: &[u8]) -> Result<Self> {
        Self::read(bytes, 64)
    }
    pub fn decode_bundled(bytes: &[u8]) -> Result<Self> {
        Self::read(bytes, 128)
    }
    fn read(bytes: &[u8], max_depth: usize) -> Result<Self> {
        let mut r = Reader { bytes, pos: 0, strings: vec![], shapes: vec![], remaining: MAX_VALUES, max_depth };
        if bytes.len() > MAX_BYTES {
            return Err(r.error("too large"));
        }
        r.tables()?;
        let v = r.value(0)?;
        if r.pos != bytes.len() {
            return Err(r.error("trailing bytes"));
        }
        Self::from_value(&v)
    }

    pub fn encode(&self) -> Result<Vec<u8>> {
        let mut writer = Writer::default();
        writer.value(&self.value()?);
        Ok(writer.finish())
    }
}

fn put(bytes: &mut Vec<u8>, mut x: u64) {
    while x >= 128 {
        bytes.push(x as u8 | 128);
        x >>= 7
    }
    bytes.push(x as u8)
}

#[derive(Default)]
struct Writer {
    bytes: Vec<u8>,
    strings: Vec<&'static str>,
    shapes: Vec<Vec<usize>>,
}

impl Writer {
    fn intern(&mut self, s: &'static str) -> usize {
        if let Some(i) = self.strings.iter().position(|&v| v == s) {
            return i;
        }
        self.strings.push(s);
        self.strings.len() - 1
    }

    fn value(&mut self, v: &Value<'static>) {
        match v {
            Value::Null => self.bytes.push(0),
            Value::Bool(b) => self.bytes.push(1 + *b as u8),
            Value::Int(i) => {
                self.bytes.push(3);
                put(&mut self.bytes, ((i << 1) ^ (i >> 63)) as u64)
            }
            Value::Double(d) => {
                self.bytes.push(4);
                self.bytes.extend_from_slice(&d.to_le_bytes())
            }
            Value::String(s) => {
                self.bytes.push(5);
                let id = self.intern(s);
                put(&mut self.bytes, id as u64)
            }
            Value::List(l) => {
                self.bytes.push(6);
                put(&mut self.bytes, l.len() as u64);
                for x in l {
                    self.value(x)
                }
            }
            Value::Record(fields) => {
                self.bytes.push(8);
                let keys: Vec<_> = fields.iter().map(|(k, _)| self.intern(k)).collect();
                let id = self.shapes.iter().position(|v| v == &keys).unwrap_or_else(|| {
                    self.shapes.push(keys);
                    self.shapes.len() - 1
                });
                put(&mut self.bytes, id as u64);
                for (_, v) in fields {
                    self.value(v)
                }
            }
        }
    }

    fn finish(self) -> Vec<u8> {
        let mut out = Vec::with_capacity(self.bytes.len() + 64);
        put(&mut out, self.strings.len() as u64);
        for s in self.strings {
            put(&mut out, s.len() as u64);
            out.extend_from_slice(s.as_bytes());
        }
        put(&mut out, self.shapes.len() as u64);
        for shape in self.shapes {
            put(&mut out, shape.len() as u64);
            for key in shape {
                put(&mut out, key as u64)
            }
        }
        out.extend_from_slice(&self.bytes);
        out
    }
}

struct Reader<'a> {
    bytes: &'a [u8],
    pos: usize,
    strings: Vec<&'a str>,
    shapes: Vec<Vec<&'a str>>,
    remaining: usize,
    max_depth: usize,
}
impl<'a> Reader<'a> {
    fn error(&self, msg: impl std::fmt::Display) -> String {
        format!("loom decode error at {}: {msg}", self.pos)
    }
    fn byte(&mut self) -> Result<u8> {
        let x = *self.bytes.get(self.pos).ok_or_else(|| self.error("unexpected end"))?;
        self.pos += 1;
        Ok(x)
    }
    fn varint(&mut self) -> Result<u64> {
        let mut v = 0;
        for shift in (0..64).step_by(7) {
            let b = self.byte()?;
            if shift == 63 && b > 1 {
                return Err(self.error("varint overflow"));
            }
            v |= u64::from(b & 127) << shift;
            if b < 128 {
                return Ok(v);
            }
        }
        Err(self.error("varint too long"))
    }
    fn uint(&mut self, max: usize) -> Result<usize> {
        let v = self.varint()?;
        if v > max as u64 {
            return Err(self.error(format_args!("value {v} over limit {max}")));
        }
        Ok(v as usize)
    }
    fn string(&mut self) -> Result<&'a str> {
        let i = self.uint(i32::MAX as usize)?;
        self.strings.get(i).copied().ok_or_else(|| self.error(format_args!("string index {i}")))
    }
    fn tables(&mut self) -> Result<()> {
        let count = self.uint(MAX_STRINGS)?;
        for _ in 0..count {
            let n = self.uint(self.bytes.len().min(MAX_STRING_BYTES))?;
            let bytes = self.bytes.get(self.pos..self.pos + n).ok_or_else(|| self.error("string past end"))?;
            let s = std::str::from_utf8(bytes).map_err(|_| self.error("bad utf8"))?;
            self.strings.push(s.strip_prefix('\u{feff}').unwrap_or(s));
            self.pos += n;
        }
        let count = self.uint(MAX_SHAPES)?;
        let mut left = MAX_STRINGS;
        for _ in 0..count {
            let n = self.uint(MAX_COLLECTION)?;
            if n == 0 || n > left {
                return Err(self.error("bad shape"));
            }
            left -= n;
            let mut keys: Vec<&str> = Vec::new();
            for _ in 0..n {
                let key = self.string()?;
                if keys.last().is_some_and(|&prev| !loom_strings::less(prev, key)) {
                    return Err(self.error("shape keys not sorted"));
                }
                keys.push(key);
            }
            self.shapes.push(keys);
        }
        Ok(())
    }
    fn value(&mut self, depth: usize) -> Result<Value<'a>> {
        if self.remaining == 0 {
            return Err(self.error("too many constant values"));
        }
        self.remaining -= 1;
        if depth >= self.max_depth {
            return Err(self.error("value too deep"));
        }
        Ok(match self.byte()? {
            0 => Value::Null,
            tag @ 1..=2 => Value::Bool(tag == 2),
            3 => {
                let v = self.varint()?;
                Value::Int((v >> 1) as i64 ^ -((v & 1) as i64))
            }
            4 => {
                let bits = self
                    .bytes
                    .get(self.pos..)
                    .and_then(|b| b.first_chunk::<8>())
                    .ok_or_else(|| self.error("unexpected end"))?;
                self.pos += 8;
                Value::Double(f64::from_le_bytes(*bits))
            }
            5 => Value::String(self.string()?),
            6 => {
                let n = self.uint(MAX_COLLECTION)?;
                let mut list = Vec::with_capacity(n.min(32));
                for _ in 0..n {
                    list.push(self.value(depth + 1)?)
                }
                Value::List(list)
            }
            7 => {
                let n = self.uint(MAX_COLLECTION)?;
                let mut fields = vec![];
                for _ in 0..n {
                    fields.push((self.string()?, self.value(depth + 1)?))
                }
                Value::Record(fields)
            }
            8 => {
                let i = self.uint(i32::MAX as usize)?;
                let n = self.shapes.get(i).ok_or_else(|| self.error(format_args!("shape index {i}")))?.len();
                let mut fields = Vec::with_capacity(n.min(32));
                for k in 0..n {
                    fields.push((self.shapes[i][k], self.value(depth + 1)?))
                }
                Value::Record(fields)
            }
            _ => return Err(self.error("bad value tag")),
        })
    }
}
