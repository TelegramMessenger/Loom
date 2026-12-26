use crate::checksum::adler32;
use crate::copy::{OVERRUN, repeat};
use std::sync::LazyLock;

const QUICK_BITS: usize = 10;
const LITERAL: u32 = 1 << 8;
const BLOCK_END: u32 = 1 << 9;
const LINK: u32 = 1 << 10;
const FIRST_SIZE: usize = 1 << 16;
const LONGEST_WRITE: usize = 258 + OVERRUN;

const LENGTHS: [(u32, u32); 29] = [
    (3, 0),
    (4, 0),
    (5, 0),
    (6, 0),
    (7, 0),
    (8, 0),
    (9, 0),
    (10, 0),
    (11, 1),
    (13, 1),
    (15, 1),
    (17, 1),
    (19, 2),
    (23, 2),
    (27, 2),
    (31, 2),
    (35, 3),
    (43, 3),
    (51, 3),
    (59, 3),
    (67, 4),
    (83, 4),
    (99, 4),
    (115, 4),
    (131, 5),
    (163, 5),
    (195, 5),
    (227, 5),
    (258, 0),
];
const META_ORDER: [usize; 19] = [
    16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
];

static META_MEANINGS: [u32; 19] = plain_meanings();
static LITERAL_MEANINGS: [u32; 288] = literal_meanings();
static DISTANCE_MEANINGS: [u32; 32] = distance_meanings();
static FIXED: LazyLock<(Table, Table)> = LazyLock::new(|| {
    let mut lengths = [8; 288];
    lengths[144..256].fill(9);
    lengths[256..280].fill(7);
    let mut tables = (Table::default(), Table::default());
    let _ = tables.0.build(&LITERAL_MEANINGS, &lengths, false);
    let _ = tables.1.build(&DISTANCE_MEANINGS, &[5; 32], false);
    tables
});

const fn plain_meanings<const COUNT: usize>() -> [u32; COUNT] {
    let mut meanings = [0; COUNT];
    let mut value = 0;
    while value < COUNT {
        meanings[value] = (value as u32) << 16 | LITERAL;
        value += 1;
    }
    meanings
}

const fn literal_meanings() -> [u32; 288] {
    let mut meanings = plain_meanings();
    meanings[256] = BLOCK_END;
    let mut index = 0;
    while index < LENGTHS.len() {
        let (base, extra) = LENGTHS[index];
        meanings[257 + index] = base << 16 | extra << 4;
        index += 1;
    }
    meanings[286] = 0;
    meanings[287] = 0;
    meanings
}

const fn distance_meanings() -> [u32; 32] {
    let mut meanings = [0; 32];
    let mut base = 1;
    let mut index = 0;
    while index < 30 {
        let extra = if index < 4 { 0 } else { index as u32 / 2 - 1 };
        meanings[index] = base << 16 | extra << 4;
        base += 1 << extra;
        index += 1;
    }
    meanings
}

#[derive(Default)]
struct Table {
    entries: Vec<u32>,
    quick_bits: usize,
}

impl Table {
    fn build(&mut self, meanings: &[u32], lengths: &[u8], is_meta: bool) -> Option<()> {
        let mut counts = [0usize; 16];
        for length in lengths {
            counts[usize::from(*length)] += 1;
        }
        counts[0] = 0;
        let mut places = [0usize; 17];
        let mut left = 1usize;
        let mut longest = 1;
        for length in 1..16 {
            left = (left * 2).checked_sub(counts[length])?;
            places[length + 1] = places[length] + counts[length];
            if counts[length] > 0 {
                longest = length;
            }
        }
        let used = places[16];
        if left > 0 && used > 0 && (is_meta || used != counts[1]) {
            return None;
        }
        let mut symbols = [0u16; 288];
        for (symbol, length) in lengths
            .iter()
            .enumerate()
            .filter(|(_, length)| **length > 0)
        {
            let place = &mut places[usize::from(*length)];
            symbols[*place] = symbol as u16;
            *place += 1;
        }
        self.fill(meanings, &symbols[..used], &counts, longest);
        Some(())
    }

    fn fill(&mut self, meanings: &[u32], symbols: &[u16], counts: &[usize; 16], longest: usize) {
        let quick_bits = longest.min(QUICK_BITS);
        let mut symbols = symbols.iter();
        let mut next_entry = |length: usize| {
            let meaning = symbols
                .next()
                .map_or(0, |symbol| meanings[usize::from(*symbol)]);
            if meaning == 0 {
                0
            } else {
                meaning | length as u32
            }
        };
        self.quick_bits = quick_bits;
        self.entries.clear();
        self.entries.push(0);
        let mut code = 0;
        for (length, count) in (1..=quick_bits).zip(&counts[1..]) {
            self.entries.extend_from_within(..);
            for _ in 0..*count {
                self.entries[code] = next_entry(length);
                code = following(code, length);
            }
        }
        let size = self.entries.len();
        let mut start = 0;
        for length in quick_bits + 1..=longest {
            for remaining in (1..=counts[length]).rev() {
                if code < size {
                    let mut bits = length - quick_bits;
                    let mut free = (1usize << bits).saturating_sub(remaining);
                    while free > 0 {
                        bits += 1;
                        free = (free * 2).saturating_sub(counts[quick_bits + bits]);
                    }
                    start = self.entries.len();
                    self.entries.resize(start + (1 << bits), 0);
                    self.entries[code] = (start as u32) << 16 | (bits as u32) << 4 | LINK;
                }
                let entry = next_entry(length);
                let first = start + (code >> quick_bits);
                for place in self.entries[first..]
                    .iter_mut()
                    .step_by(1 << (length - quick_bits))
                {
                    *place = entry;
                }
                code = following(code, length);
            }
        }
    }

    #[inline(always)]
    fn entry(&self, held: u64) -> u32 {
        let entry = self.entries[held as usize & ((1 << self.quick_bits) - 1)];
        if entry & LINK == 0 {
            entry
        } else {
            self.entries[value(entry, held >> self.quick_bits)]
        }
    }
}

fn following(mut code: usize, length: usize) -> usize {
    let mut bit = 1 << (length - 1);
    while code & bit != 0 {
        code ^= bit;
        bit >>= 1;
    }
    code | bit
}

#[inline(always)]
fn value(entry: u32, held: u64) -> usize {
    (entry >> 16) as usize + (held as usize & ((1 << (entry >> 4 & 15)) - 1))
}

#[inline(always)]
fn word(bytes: &[u8]) -> Option<u64> {
    bytes.first_chunk().map(|word| u64::from_le_bytes(*word))
}

struct Inflater<'a> {
    input: &'a [u8],
    cursor: usize,
    held: u64,
    held_count: usize,
    expected: usize,
    output: Vec<u8>,
    filled: usize,
}

pub fn zlib(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    let ([method, flags], rest) = input.split_first_chunk()?;
    let (body, check) = rest.split_last_chunk()?;
    if body.is_empty()
        || method & 0x0F != 8
        || method >> 4 > 7
        || flags & 0x20 != 0
        || !u16::from_be_bytes([*method, *flags]).is_multiple_of(31)
    {
        return None;
    }
    raw(body, expected).filter(|output| adler32(output) == u32::from_be_bytes(*check))
}

pub fn raw(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    let mut inflater = Inflater {
        input,
        cursor: 0,
        held: 0,
        held_count: 0,
        expected,
        output: Vec::new(),
        filled: 0,
    };
    inflater.run()?;
    (inflater.cursor == input.len() && inflater.filled == expected).then_some(inflater.output)
}

impl Inflater<'_> {
    fn run(&mut self) -> Option<()> {
        let mut literals = Table::default();
        let mut distances = Table::default();
        loop {
            let is_last = self.bits(1)? == 1;
            match self.bits(2)? {
                0 => self.copy_stored()?,
                1 => self.expand(&FIXED.0, &FIXED.1)?,
                2 => {
                    self.read_codes(&mut literals, &mut distances)?;
                    self.expand(&literals, &distances)?;
                }
                _ => return None,
            }
            if is_last {
                self.return_whole_bytes();
                return Some(());
            }
        }
    }

    fn grow(&mut self, count: usize) {
        if self.output.len() < self.filled + count {
            let size = (self.output.len() * 2)
                .max(self.filled + count)
                .max(FIRST_SIZE);
            self.output.resize(size.min(self.expected), 0);
        }
    }

    fn fill(&mut self) {
        if let Some(word) = word(&self.input[self.cursor..]) {
            self.held |= word << self.held_count;
            self.cursor += (63 - self.held_count) >> 3;
            self.held_count |= 56;
            return;
        }
        while self.held_count <= 48 && self.cursor < self.input.len() {
            self.held |= u64::from(self.input[self.cursor]) << self.held_count;
            self.cursor += 1;
            self.held_count += 8;
        }
    }

    fn drop(&mut self, count: usize) {
        self.held >>= count;
        self.held_count -= count;
    }

    fn return_whole_bytes(&mut self) {
        self.cursor -= self.held_count / 8;
        self.held = 0;
        self.held_count = 0;
    }

    fn bits(&mut self, count: usize) -> Option<usize> {
        if self.held_count < count {
            self.fill();
        }
        if self.held_count < count {
            return None;
        }
        let value = self.held as usize & ((1 << count) - 1);
        self.drop(count);
        Some(value)
    }

    fn entry(&mut self, table: &Table) -> Option<u32> {
        if self.held_count < 15 {
            self.fill();
        }
        let entry = table.entry(self.held);
        let length = (entry & 15) as usize;
        if entry == 0 || length > self.held_count {
            return None;
        }
        self.drop(length);
        Some(entry)
    }

    fn copy_stored(&mut self) -> Option<()> {
        self.return_whole_bytes();
        let counts = self.bits(32)?;
        let count = counts & 0xFFFF;
        if count != !counts >> 16 & 0xFFFF {
            return None;
        }
        self.return_whole_bytes();
        let bytes = self.input[self.cursor..].get(..count)?;
        if count > self.expected - self.filled {
            return None;
        }
        self.grow(count);
        self.output[self.filled..self.filled + count].copy_from_slice(bytes);
        self.filled += count;
        self.cursor += count;
        Some(())
    }

    fn read_codes(&mut self, literals: &mut Table, distances: &mut Table) -> Option<()> {
        let literal_count = self.bits(5)? + 257;
        let distance_count = self.bits(5)? + 1;
        let meta_count = self.bits(4)? + 4;
        if literal_count > 286 || distance_count > 30 {
            return None;
        }
        let mut meta_lengths = [0; 19];
        for place in &META_ORDER[..meta_count] {
            meta_lengths[*place] = self.bits(3)? as u8;
        }
        let mut meta = Table::default();
        meta.build(&META_MEANINGS, &meta_lengths, true)?;
        let mut lengths = [0; 286 + 30];
        let lengths = &mut lengths[..literal_count + distance_count];
        let mut count = 0;
        while count < lengths.len() {
            let (value, times) = match self.entry(&meta)? >> 16 {
                16 => (*lengths[..count].last()?, self.bits(2)? + 3),
                17 => (0, self.bits(3)? + 3),
                18 => (0, self.bits(7)? + 11),
                length => (length as u8, 1),
            };
            lengths.get_mut(count..count + times)?.fill(value);
            count += times;
        }
        if lengths[256] == 0 {
            return None;
        }
        let (literal_lengths, distance_lengths) = lengths.split_at(literal_count);
        literals.build(&LITERAL_MEANINGS, literal_lengths, false)?;
        distances.build(&DISTANCE_MEANINGS, distance_lengths, false)
    }

    fn expand(&mut self, literals: &Table, distances: &Table) -> Option<()> {
        let start = self.filled;
        loop {
            let entry = self.entry(literals)?;
            if entry & BLOCK_END != 0 {
                return Some(());
            }
            self.write(entry, distances)?;
            if self.filled - start < 8 {
                continue;
            }
            if self.output.len() - self.filled < 512 {
                self.grow((self.expected - self.filled).min(512));
            }
            if self.expand_quickly(literals, distances) {
                return Some(());
            }
        }
    }

    fn expand_quickly(&mut self, literals: &Table, distances: &Table) -> bool {
        let input = self.input;
        let output = self.output.as_mut_slice();
        let (mut held, mut held_count) = (self.held, self.held_count);
        let (mut cursor, mut filled) = (self.cursor, self.filled);
        let mut is_finished = false;
        while filled + LONGEST_WRITE <= output.len() {
            if held_count < 48 {
                let Some(word) = word(&input[cursor..]) else {
                    break;
                };
                held |= word << held_count;
                cursor += (63 - held_count) >> 3;
                held_count |= 56;
            }
            let entry = literals.entry(held);
            let mut used = (entry & 15) as usize;
            if entry & LITERAL != 0 {
                output[filled] = (entry >> 16) as u8;
                filled += 1;
                held >>= used;
                held_count -= used;
                continue;
            }
            if entry & BLOCK_END != 0 {
                held >>= used;
                held_count -= used;
                is_finished = true;
                break;
            }
            if entry == 0 {
                break;
            }
            let length = value(entry, held >> used);
            used += (entry >> 4 & 15) as usize;
            let far = distances.entry(held >> used);
            if far == 0 {
                break;
            }
            used += (far & 15) as usize;
            let distance = value(far, held >> used);
            if distance > filled {
                break;
            }
            used += (far >> 4 & 15) as usize;
            held >>= used;
            held_count -= used;
            repeat(output, filled, distance, length);
            filled += length;
        }
        (self.held, self.held_count) = (held, held_count);
        (self.cursor, self.filled) = (cursor, filled);
        is_finished
    }

    fn write(&mut self, entry: u32, distances: &Table) -> Option<()> {
        if entry & LITERAL != 0 {
            if self.filled == self.expected {
                return None;
            }
            self.grow(1);
            self.output[self.filled] = (entry >> 16) as u8;
            self.filled += 1;
            return Some(());
        }
        let length = (entry >> 16) as usize + self.bits((entry >> 4 & 15) as usize)?;
        let far = self.entry(distances)?;
        let distance = (far >> 16) as usize + self.bits((far >> 4 & 15) as usize)?;
        if distance > self.filled || length > self.expected - self.filled {
            return None;
        }
        self.grow(length);
        for place in self.filled..self.filled + length {
            self.output[place] = self.output[place - distance];
        }
        self.filled += length;
        Some(())
    }
}
