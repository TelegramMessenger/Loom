use crate::json::{Number, NumberMode, Scanner, ValueStart};
use std::{borrow::Cow, mem::take, ops::Range};

pub const NULL: u64 = 0;
pub const FALSE: u64 = 1;
pub const TRUE: u64 = 2;
pub const INT: u64 = 3;
pub const LONG_INT: u64 = 4;
pub const DOUBLE: u64 = 5;
pub const STRING: u64 = 6;
pub const LIST: u64 = 7;
pub const RECORD: u64 = 8;

const MOST_LAYOUTS: usize = 1_024;
const WIDEST_LAYOUT: usize = 64;
const MOST_SIBLINGS: usize = 16;

#[derive(Clone, Copy, Debug)]
pub struct Limits {
    pub nodes: usize,
    pub depth: usize,
    pub is_strict: bool,
}

#[derive(Default)]
struct Layout {
    key: Range<usize>,
    name: [u64; 2],
    shorter: usize,
    width: usize,
    first_longer: usize,
    next_sibling: usize,
}

struct Reader<'a> {
    bytes: &'a [u8],
    scanner: Scanner<'a>,
    limits: Limits,
    layouts: Vec<Layout>,
    words: &'a mut [u64],
    count: usize,
    text: Vec<u8>,
    places: Vec<Range<usize>>,
}

fn likely_count(bytes: &[u8], nodes: usize) -> usize {
    let mut counts = [0; 3];
    for chunk in bytes.chunks(255) {
        let mut found = [0u8; 3];
        for byte in chunk {
            found[0] += u8::from(*byte == b',');
            found[1] += u8::from(*byte == b'[' || *byte == b'{');
            found[2] += u8::from(*byte == b':');
        }
        for (count, found) in counts.iter_mut().zip(found) {
            *count += usize::from(found);
        }
    }
    let [commas, containers, keys] = counts;
    let values = commas.min(nodes) * 2 + containers.min(nodes);
    let likely = 3 + values + keys.min(MOST_LAYOUTS) * 3;
    likely.min(bytes.len() + 2)
}

pub fn read(bytes: &mut [u8], limits: Limits, words: &mut [u64]) -> Option<usize> {
    let likely = likely_count(bytes, limits.nodes);
    if likely > words.len() {
        return Some(likely);
    }
    let mut reader = Reader {
        bytes,
        scanner: Scanner::from_text(std::str::from_utf8(bytes).ok()?, true),
        limits,
        layouts: Vec::new(),
        words,
        count: 1,
        text: Vec::new(),
        places: Vec::new(),
    };
    reader.document()?;
    let (count, text, places) = (reader.count, reader.text, reader.places);
    if count <= words.len() {
        let mut text = &text[..];
        for place in places {
            let (first, rest) = text.split_at(place.len());
            bytes[place].copy_from_slice(first);
            text = rest;
        }
    }
    Some(count)
}

impl Reader<'_> {
    fn document(&mut self) -> Option<()> {
        self.scanner.skip_whitespace();
        self.value(self.limits.depth)?;
        self.scanner.skip_whitespace();
        if !self.scanner.is_at_end() {
            return None;
        }
        self.set(0, self.count as u64);
        for layout in take(&mut self.layouts).iter().skip(1) {
            self.push((layout.shorter | layout.width << 12) as u64);
            self.push_all(layout.name);
        }
        Some(())
    }

    fn set(&mut self, index: usize, word: u64) {
        if let Some(place) = self.words.get_mut(index) {
            *place = word;
        }
    }

    fn push(&mut self, word: u64) {
        self.set(self.count, word);
        self.count += 1;
    }

    fn push_all(&mut self, [first, second]: [u64; 2]) {
        self.push(first);
        self.push(second);
    }

    fn string(&mut self, start: usize, text: Cow<'_, str>) -> [u64; 2] {
        let start = start + 1;
        if let Cow::Owned(text) = &text {
            self.text.extend_from_slice(text.as_bytes());
            self.places.push(start..start + text.len());
        }
        [STRING | (text.len() as u64) << 4, start as u64]
    }

    fn key(&mut self) -> Option<[u64; 2]> {
        let start = self.scanner.cursor();
        let text = self.scanner.read_string(false)?;
        Some(self.string(start, text))
    }

    #[inline(always)]
    fn value(&mut self, depth: usize) -> Option<()> {
        self.limits.nodes = self.limits.nodes.checked_sub(1)?;
        let numbers = if self.limits.is_strict {
            NumberMode::Exact
        } else {
            NumberMode::ExactIntegers
        };
        let start = self.scanner.cursor();
        match self.scanner.read_value_start(depth > 0, numbers, false)? {
            ValueStart::Null => self.push(NULL),
            ValueStart::Bool(false) => self.push(FALSE),
            ValueStart::Bool(true) => self.push(TRUE),
            ValueStart::String(text) => {
                let words = self.string(start, text);
                self.push_all(words);
            }
            ValueStart::Number(Number::Int(number)) if number << 4 >> 4 == number => {
                self.push(INT | (number << 4) as u64);
            }
            ValueStart::Number(Number::Int(number)) => self.push_all([LONG_INT, number as u64]),
            ValueStart::Number(Number::Double(number)) => self.push_all([DOUBLE, number.to_bits()]),
            ValueStart::Array => self.list(depth - 1)?,
            ValueStart::Object => self.record(depth - 1)?,
        }
        Some(())
    }

    fn ended(&mut self, close: u8) -> Option<bool> {
        let allows_trailing_comma = !self.limits.is_strict;
        self.scanner
            .take_container_end(close, allows_trailing_comma)
    }

    #[inline(never)]
    fn list(&mut self, depth: usize) -> Option<()> {
        let head = self.count;
        self.push(LIST);
        let mut count = 0;
        let mut has_ended = self.scanner.take(b']');
        while !has_ended {
            self.value(depth)?;
            count += 1;
            has_ended = self.ended(b']')?;
        }
        self.set(head, LIST | count << 4);
        Some(())
    }

    #[inline(never)]
    fn record(&mut self, depth: usize) -> Option<()> {
        let head = self.count;
        self.push(RECORD);
        let mut layout = 0;
        let mut others = 0;
        let mut has_ended = self.scanner.take(b'}');
        while !has_ended {
            let longer = if others == 0 {
                self.longer(layout)?
            } else {
                None
            };
            if let Some(longer) = longer {
                layout = longer;
            } else {
                let key = self.key()?;
                self.push_all(key);
                others += 1;
            }
            if !self.scanner.take_member_separator() {
                return None;
            }
            self.value(depth)?;
            has_ended = self.ended(b'}')?;
        }
        self.set(head, RECORD | (layout as u64) << 4 | others << 16);
        Some(())
    }

    fn longer(&mut self, layout: usize) -> Option<Option<usize>> {
        if self.layouts.is_empty() {
            self.layouts.push(Layout::default());
        }
        let mut previous = None;
        let mut candidate = self.layouts[layout].first_longer;
        let mut siblings = 0;
        while candidate != 0 {
            let longer = &self.layouts[candidate];
            if self.scanner.take_all(&self.bytes[longer.key.clone()]) {
                return Some(Some(candidate));
            }
            previous = Some(candidate);
            candidate = longer.next_sibling;
            siblings += 1;
        }
        let width = self.layouts[layout].width;
        let index = self.layouts.len();
        if siblings >= MOST_SIBLINGS || index >= MOST_LAYOUTS || width >= WIDEST_LAYOUT {
            return Some(None);
        }
        let start = self.scanner.cursor();
        let name = self.key()?;
        match previous {
            Some(previous) => self.layouts[previous].next_sibling = index,
            None => self.layouts[layout].first_longer = index,
        }
        self.layouts.push(Layout {
            key: start..self.scanner.cursor(),
            name,
            shorter: layout,
            width: width + 1,
            ..Layout::default()
        });
        Some(Some(index))
    }
}
