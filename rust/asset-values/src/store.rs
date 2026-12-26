use crate::record::rises;
use crate::values::Values;
use crate::writer::Writer;
use crate::{Limits, tag};
use loom_strings::less;

const LONGEST_TEXT: usize = 1 << 20;

pub fn store(input: &[u8], is_blob: bool, limits: Limits) -> Option<Vec<u8>> {
    if input.len() > limits.input_bytes {
        return None;
    }
    let mut reader = Reader {
        input,
        rest: input,
        remaining: limits.nodes,
        is_sorted: true,
        writer: Writer::new(limits.nodes.min(input.len()), input.len()),
    };
    if is_blob {
        reader.rest = input.strip_prefix(b"LST1")?;
        reader.remaining -= 1;
        reader.record(limits.depth, 5000, 256)?;
    } else {
        reader.value(limits.depth)?;
    }
    if !reader.rest.is_empty() || !reader.writer.has_valid_text() {
        return None;
    }
    let reply = reader.writer.finish();
    if reader.is_sorted { Some(reply) } else { Some(Values::split(&reply, limits)?.sorted(true).0) }
}

struct Reader<'a> {
    input: &'a [u8],
    rest: &'a [u8],
    remaining: usize,
    is_sorted: bool,
    writer: Writer,
}

impl<'a> Reader<'a> {
    fn byte(&mut self) -> Option<u8> {
        let (&byte, rest) = self.rest.split_first()?;
        self.rest = rest;
        Some(byte)
    }

    fn number(&mut self) -> Option<u64> {
        let mut number = 0;
        for shift in (0..64).step_by(7) {
            let byte = self.byte()?;
            if shift == 63 && byte > 1 {
                return None;
            }
            number |= u64::from(byte & 0x7f) << shift;
            if byte < 0x80 {
                break;
            }
        }
        Some(number)
    }

    fn size(&mut self, most: usize) -> Option<usize> {
        usize::try_from(self.number()?).ok().filter(|&size| size <= most)
    }

    fn count(&mut self, most: usize, least_bytes: usize) -> Option<usize> {
        let count = self.size(most.min(self.remaining))?;
        (count <= self.rest.len() / least_bytes).then_some(count)
    }

    fn text(&mut self, longest: usize) -> Option<&'a [u8]> {
        let size = self.size(longest)?;
        let (text, rest) = self.rest.split_at_checked(size)?;
        self.rest = rest;
        let starts_inside_a_letter = text.first().is_some_and(|byte| byte & 0xc0 == 0x80);
        (!starts_inside_a_letter).then_some(text)
    }

    fn follows(&mut self, last: &[u8], key: &[u8]) -> Option<bool> {
        if last.is_ascii() && key.is_ascii() {
            return Some(last < key);
        }
        let (last, key) = (str::from_utf8(last).ok()?, str::from_utf8(key).ok()?);
        self.is_sorted = self.is_sorted && rises(last, key);
        Some(less(last, key))
    }

    fn value(&mut self, depth: usize) -> Option<()> {
        self.remaining = self.remaining.checked_sub(1)?;
        match u32::from(self.byte()?) {
            tag @ (tag::NULL | tag::NO | tag::YES) => self.writer.node(tag, 0, 0, 0),
            tag::INT => {
                let number = self.number()?;
                self.writer.node(tag::INT, 0, 0, number >> 1 ^ (number & 1).wrapping_neg());
            }
            tag::DOUBLE => {
                let (bytes, rest) = self.rest.split_first_chunk()?;
                self.rest = rest;
                let number = f64::from_le_bytes(*bytes);
                if !number.is_finite() {
                    return None;
                }
                self.writer.node(tag::DOUBLE, 0, 0, number.to_bits());
            }
            tag::STRING => {
                let text = self.text(LONGEST_TEXT)?;
                self.writer.string(text);
            }
            tag::LIST => {
                let place = self.writer.open();
                for _ in 0..self.count(self.remaining, 1)? {
                    self.value(depth.checked_sub(1)?)?;
                    self.writer.child([0, 0]);
                }
                self.writer.close(tag::LIST, place);
            }
            tag::RECORD => self.record(depth, self.remaining, LONGEST_TEXT)?,
            _ => return None,
        }
        Some(())
    }

    fn record(&mut self, depth: usize, most_keys: usize, longest_key: usize) -> Option<()> {
        let place = self.writer.open();
        let mut last = None;
        for _ in 0..self.count(most_keys, 2)? {
            let key = self.text(longest_key)?;
            if let Some(last) = last.replace(key)
                && !self.follows(last, key)?
            {
                return None;
            }
            let start = self.input.len() - self.rest.len() - key.len();
            self.value(depth.checked_sub(1)?)?;
            self.writer.child([start as u32, key.len() as u32]);
        }
        self.writer.close_record(place, |start, size| &self.input[start as usize..][..size as usize]);
        Some(())
    }
}
