use loom_wire_bytes::json::{Number, NumberMode, Scanner, ValueStart};
use loom_wire_bytes::{
    adler32, crc32, decode_base64, decode_zstandard, inflate_raw, inflate_zlib, sha256, xxhash64,
};

struct Walker<'a> {
    scanner: Scanner<'a>,
    options: i64,
    output: Vec<u8>,
}

impl Walker<'_> {
    fn record(&mut self, kind: u8, content: &[u8]) {
        self.output.push(kind);
        self.output
            .extend_from_slice(&(self.scanner.cursor() as u64).to_le_bytes());
        self.output.extend_from_slice(content);
    }

    fn string(&mut self) -> Option<()> {
        let text = self.scanner.read_string(self.options & 8 != 0)?;
        self.record(b's', text.as_bytes());
        Some(())
    }

    fn value(&mut self, depth: usize) -> Option<()> {
        let modes = [
            NumberMode::Exact,
            NumberMode::ExactIntegers,
            NumberMode::SafeIntegers,
        ];
        let numbers = modes[(self.options & 3) as usize];
        match self
            .scanner
            .read_value_start(depth > 0, numbers, self.options & 8 != 0)?
        {
            ValueStart::Null => self.record(b'n', &[]),
            ValueStart::Bool(flag) => self.record(b'b', &[u8::from(flag)]),
            ValueStart::String(text) => self.record(b's', text.as_bytes()),
            ValueStart::Number(Number::Int(value)) => self.record(b'i', &value.to_le_bytes()),
            ValueStart::Number(Number::Double(value)) => {
                self.record(b'd', &value.to_bits().to_le_bytes());
            }
            ValueStart::Array => self.members(depth, b']', false)?,
            ValueStart::Object => self.members(depth, b'}', true)?,
        }
        Some(())
    }

    fn members(&mut self, depth: usize, close: u8, has_keys: bool) -> Option<()> {
        self.record(close, &[]);
        if self.scanner.take(close) {
            return Some(());
        }
        loop {
            if has_keys {
                self.string()?;
                if !self.scanner.take_member_separator() {
                    return None;
                }
            }
            self.value(depth - 1)?;
            if self
                .scanner
                .take_container_end(close, self.options & 4 != 0)?
            {
                self.record(close, &[]);
                return Some(());
            }
        }
    }
}

fn walk(bytes: &[u8], options: i64) -> Option<Vec<u8>> {
    let scanner = Scanner::new(bytes, options & 16 != 0);
    let mut walker = Walker {
        scanner,
        options,
        output: Vec::new(),
    };
    walker.scanner.skip_whitespace();
    walker.value(40)?;
    walker.scanner.skip_whitespace();
    walker.scanner.is_at_end().then_some(walker.output)
}

fn answer(kind: u8, option: i64, bytes: &[u8]) -> Option<Vec<u8>> {
    let size = usize::try_from(option);
    match kind {
        b'z' => inflate_zlib(bytes, size.ok()?),
        b'r' => inflate_raw(bytes, size.ok()?),
        b's' => decode_zstandard(bytes, size.ok()?),
        b'b' => decode_base64(bytes),
        b't' => std::str::from_utf8(bytes)
            .ok()
            .map(|text| text.as_bytes().to_vec()),
        b'j' => walk(bytes, option),
        b'c' => {
            let mut sums = crc32(bytes).to_le_bytes().to_vec();
            sums.extend_from_slice(&adler32(bytes).to_le_bytes());
            sums.extend_from_slice(&xxhash64(bytes).to_le_bytes());
            Some(sums)
        }
        b'm' => {
            let (key, message) = bytes.split_at(size.ok()?);
            Some(sha256::hmac(key, message).to_vec())
        }
        _ => {
            let mut hasher = sha256::Hasher::new();
            let mut digests = sha256::digest(bytes).to_vec();
            for piece in bytes.chunks(size.ok()?) {
                hasher.update(piece);
                digests.extend_from_slice(&hasher.finalize());
            }
            Some(digests)
        }
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let paths: Vec<_> = std::env::args_os().skip(1).collect();
    let input = std::fs::read(&paths[0])?;
    let mut rest = input.as_slice();
    let mut output = Vec::new();
    while let Some((header, tail)) = rest.split_first_chunk::<13>() {
        let option = i64::from_le_bytes(header[1..9].try_into()?);
        let (bytes, tail) = tail.split_at(u32::from_le_bytes(header[9..].try_into()?) as usize);
        rest = tail;
        match answer(header[0], option, bytes) {
            Some(result) => {
                output.extend_from_slice(&(result.len() as u32).to_le_bytes());
                output.extend_from_slice(&result);
            }
            None => output.extend_from_slice(&u32::MAX.to_le_bytes()),
        }
    }
    std::fs::write(&paths[1], output)?;
    Ok(())
}
