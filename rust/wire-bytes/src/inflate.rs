use crate::checksum::adler32;
use crate::copy::{OVERRUN, repeat};
use std::sync::LazyLock;

const LITERAL_BITS: usize = 11;
const DISTANCE_BITS: usize = 8;
const LITERAL: u32 = 1 << 12;
const BLOCK_END: u32 = 1 << 13;
const LINK: u32 = 1 << 14;
const INVALID: u32 = LINK | BLOCK_END;
const JOINED: u32 = 1 << 15;
const WORTH_JOINING: usize = 1 << 12;
const LARGEST_RATIO: usize = 1032;
const SHORTEST_MATCH: usize = 3;
const LONGEST_MATCH: usize = 258;
const LONGEST_READ: usize = 24;
const LONGEST_DISTANCE: u32 = 15 + 13;
const LITERALS_AT_ONCE: usize = 6;
const LONGEST_WRITE: usize = LITERALS_AT_ONCE + LONGEST_MATCH + OVERRUN;

pub const ROOM: usize = LONGEST_WRITE;

type Literals = Table<LITERAL_BITS, { 2 << LITERAL_BITS }>;
type Distances = Table<DISTANCE_BITS, { 2 << DISTANCE_BITS }>;
type Metas = Table<7, { 1 << 7 }>;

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
static FIXED: LazyLock<Box<(Literals, Distances)>> = LazyLock::new(|| {
    let mut tables = Box::new((Literals::new(), Distances::new()));
    let mut lengths = [8; 288];
    lengths[144..256].fill(9);
    lengths[256..280].fill(7);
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
        meanings[257 + index] = (base - SHORTEST_MATCH as u32) << 24 | extra;
        index += 1;
    }
    meanings[286] = INVALID;
    meanings[287] = INVALID;
    meanings
}

const fn distance_meanings() -> [u32; 32] {
    let mut meanings = [INVALID; 32];
    let mut base = 1;
    let mut index = 0;
    while index < 30 {
        let extra = if index < 4 { 0 } else { index as u32 / 2 - 1 };
        meanings[index] = base << 16 | extra;
        base += 1 << extra;
        index += 1;
    }
    meanings
}

struct Table<const QUICK_BITS: usize, const SIZE: usize> {
    entries: [u32; SIZE],
}

impl<const QUICK_BITS: usize, const SIZE: usize> Table<QUICK_BITS, SIZE> {
    fn new() -> Self {
        Self { entries: [0; SIZE] }
    }

    fn build(&mut self, meanings: &[u32], lengths: &[u8], is_meta: bool) -> Option<()> {
        let mut counts = [0usize; 16];
        for length in lengths {
            counts[usize::from(*length)] += 1;
        }
        counts[0] = 0;
        let mut places = [0usize; 17];
        let mut left = 1usize;
        for length in 1..16 {
            left = (left * 2).checked_sub(counts[length])?;
            places[length + 1] = places[length] + counts[length];
        }
        let used = places[16];
        if left > 0 && used > 0 && (is_meta || used != counts[1]) {
            return None;
        }
        let mut symbols = [0u16; 288];
        for (symbol, length) in lengths.iter().enumerate() {
            if *length > 0 {
                let place = &mut places[usize::from(*length)];
                symbols[*place] = symbol as u16;
                *place += 1;
            }
        }
        self.fill(meanings, &symbols[..used], &counts);
        Some(())
    }

    fn fill(&mut self, meanings: &[u32], symbols: &[u16], counts: &[usize; 16]) {
        let mut symbols = symbols.iter();
        let mut next_entry = |length: usize| {
            let meaning = symbols
                .next()
                .map_or(INVALID, |symbol| meanings[usize::from(*symbol)]);
            if meaning == INVALID {
                INVALID
            } else {
                meaning + (length << 8 | length) as u32
            }
        };
        self.entries[0] = INVALID;
        let mut code = 0;
        let mut end = 1;
        for (length, count) in (1..=QUICK_BITS).zip(&counts[1..]) {
            self.entries.copy_within(..end, end);
            end *= 2;
            for _ in 0..*count {
                self.entries[code] = next_entry(length);
                code = following(code, length);
            }
        }
        let mut start = 0;
        for length in QUICK_BITS + 1..16 {
            for remaining in (1..=counts[length]).rev() {
                if code < 1 << QUICK_BITS {
                    let mut bits = length - QUICK_BITS;
                    let mut free = (1usize << bits).saturating_sub(remaining);
                    while free > 0 {
                        bits += 1;
                        free = (free * 2).saturating_sub(counts[QUICK_BITS + bits]);
                    }
                    start = end;
                    end += 1 << bits;
                    self.entries[code] = (start as u32) << 16 | LINK | bits as u32;
                }
                let entry = next_entry(length);
                let first = start + (code >> QUICK_BITS);
                for place in (first..end).step_by(1 << (length - QUICK_BITS)) {
                    self.entries[place] = entry;
                }
                code = following(code, length);
            }
        }
    }

    fn join_literals(&mut self) {
        for index in (0..1 << QUICK_BITS).rev() {
            let first = self.entries[index];
            if first & LITERAL == 0 {
                continue;
            }
            let second = self.entries[index >> (first & 15)];
            let both = (first & 0x0F0F) + (second & 0x0FFF);
            if second & (LINK | BLOCK_END) == 0 && both >> 8 <= QUICK_BITS as u32 {
                let place = if second & LITERAL == 0 { 24 } else { 16 };
                let value = second >> place << 24;
                self.entries[index] = value | first & 0xFF_0000 | JOINED | second & LITERAL | both;
            }
        }
    }

    #[inline(always)]
    fn quick(&self, held: u64) -> u32 {
        self.entries[held as usize & ((1 << QUICK_BITS) - 1)]
    }

    #[inline(always)]
    fn linked(&self, entry: u32, held: u64) -> u32 {
        if entry & INVALID != LINK {
            return entry;
        }
        let place = (entry >> 16) as usize + low_bits(held >> QUICK_BITS, entry & 0xFF);
        self.entries[place & (SIZE - 1)]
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
fn low_bits(held: u64, count: u32) -> usize {
    (held & !(u64::MAX << (count & 63))) as usize
}

#[inline(always)]
fn extra(entry: u32, held: u64) -> usize {
    low_bits(held, entry & 0xFF) >> (entry >> 8 & 15)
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
    limit: usize,
    output: &'a mut [u8],
    filled: usize,
}

#[derive(Default)]
pub struct InflateScratch {
    tables: Option<Box<(Literals, Distances)>>,
}

impl InflateScratch {
    pub fn zlib(&mut self, input: &[u8], expected: usize) -> Option<Vec<u8>> {
        whole_with(input, expected, self, |input, output, scratch| {
            scratch.zlib_into(input, output)
        })
    }

    pub fn raw(&mut self, input: &[u8], expected: usize) -> Option<Vec<u8>> {
        whole_with(input, expected, self, |input, output, scratch| {
            scratch.raw_into(input, output)
        })
    }

    pub fn zlib_into(&mut self, input: &[u8], output: &mut [u8]) -> Option<()> {
        zlib_header_and_check(input, output, |body, output| self.raw_into(body, output))
    }

    pub fn raw_into(&mut self, input: &[u8], output: &mut [u8]) -> Option<()> {
        let limit = output.len().checked_sub(ROOM)?;
        let mut inflater = Inflater {
            input,
            cursor: 0,
            held: 0,
            held_count: 0,
            limit,
            output,
            filled: 0,
        };
        inflater.run(&mut self.tables)?;
        (inflater.cursor == input.len() && inflater.filled == limit).then_some(())
    }
}

pub fn zlib(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    InflateScratch::default().zlib(input, expected)
}

pub fn raw(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    InflateScratch::default().raw(input, expected)
}

fn whole_with(
    input: &[u8],
    expected: usize,
    scratch: &mut InflateScratch,
    unpack: fn(&[u8], &mut [u8], &mut InflateScratch) -> Option<()>,
) -> Option<Vec<u8>> {
    if expected > input.len().saturating_mul(LARGEST_RATIO) {
        return None;
    }
    let mut output = vec![0; expected.checked_add(ROOM)?];
    unpack(input, &mut output, scratch)?;
    output.truncate(expected);
    Some(output)
}

fn zlib_header_and_check(
    input: &[u8],
    output: &mut [u8],
    unpack: impl FnOnce(&[u8], &mut [u8]) -> Option<()>,
) -> Option<()> {
    let ([method, flags], rest) = input.split_first_chunk()?;
    let (body, check) = rest.split_last_chunk()?;
    if method & 0x0F != 8
        || method >> 4 > 7
        || flags & 0x20 != 0
        || !u16::from_be_bytes([*method, *flags]).is_multiple_of(31)
    {
        return None;
    }
    unpack(body, output)?;
    let content = &output[..output.len() - ROOM];
    (adler32(content) == u32::from_be_bytes(*check)).then_some(())
}

pub fn zlib_into(input: &[u8], output: &mut [u8]) -> Option<()> {
    InflateScratch::default().zlib_into(input, output)
}

pub fn raw_into(input: &[u8], output: &mut [u8]) -> Option<()> {
    InflateScratch::default().raw_into(input, output)
}

impl Inflater<'_> {
    fn run(&mut self, tables: &mut Option<Box<(Literals, Distances)>>) -> Option<()> {
        loop {
            let is_last = self.bits(1)? == 1;
            match self.bits(2)? {
                0 => self.copy_stored()?,
                1 => self.expand(&FIXED.0, &FIXED.1)?,
                2 => {
                    let tables = tables
                        .get_or_insert_with(|| Box::new((Literals::new(), Distances::new())));
                    self.read_codes(&mut tables.0, &mut tables.1)?;
                    self.expand(&tables.0, &tables.1)?;
                }
                _ => return None,
            }
            if is_last {
                self.return_whole_bytes();
                return Some(());
            }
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

    fn entry<const QUICK_BITS: usize, const SIZE: usize>(
        &mut self,
        table: &Table<QUICK_BITS, SIZE>,
    ) -> Option<(u32, usize)> {
        if self.held_count < 15 {
            self.fill();
        }
        let entry = table.linked(table.quick(self.held), self.held);
        let length = (entry >> 8 & 15) as usize;
        if entry == INVALID || length > self.held_count {
            return None;
        }
        self.drop(length);
        let extra = self.bits((entry & 0xFF) as usize - length)?;
        Some((entry, extra))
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
        if count > self.limit - self.filled {
            return None;
        }
        self.output[self.filled..self.filled + count].copy_from_slice(bytes);
        self.filled += count;
        self.cursor += count;
        Some(())
    }

    fn read_codes(&mut self, literals: &mut Literals, distances: &mut Distances) -> Option<()> {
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
        let mut meta = Metas::new();
        meta.build(&META_MEANINGS, &meta_lengths, true)?;
        let mut lengths = [0; 286 + 30];
        let lengths = &mut lengths[..literal_count + distance_count];
        let mut count = 0;
        while count < lengths.len() {
            let (value, times) = match self.entry(&meta)?.0 >> 16 {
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
        if self.input.len() - self.cursor > WORTH_JOINING {
            literals.join_literals();
        }
        distances.build(&DISTANCE_MEANINGS, distance_lengths, false)
    }

    fn expand(&mut self, literals: &Literals, distances: &Distances) -> Option<()> {
        loop {
            let is_finished = self.expand_quickly(literals, distances)?;
            if self.filled > self.limit {
                return None;
            }
            if is_finished {
                return Some(());
            }
            let (entry, extra) = self.entry(literals)?;
            if entry & BLOCK_END != 0 {
                return Some(());
            }
            if entry & (LITERAL | JOINED) != 0 {
                self.write((entry >> 16) as u8)?;
            }
            if entry & LITERAL == 0 {
                let length = SHORTEST_MATCH + (entry >> 24) as usize + extra;
                self.copy_match(length, distances)?;
            } else if entry & JOINED != 0 {
                self.write((entry >> 24) as u8)?;
            }
        }
    }

    fn expand_quickly(&mut self, literals: &Literals, distances: &Distances) -> Option<bool> {
        let input = self.input;
        let output = &mut *self.output;
        if input.len() < LONGEST_READ || output.len() < LONGEST_WRITE {
            return Some(false);
        }
        let in_end = input.len() - LONGEST_READ;
        let out_end = output.len() - LONGEST_WRITE;
        let (mut held, mut held_count) = (self.held, self.held_count as u32);
        let (mut cursor, mut filled) = (self.cursor, self.filled);
        let mut is_finished = false;
        macro_rules! drop {
            ($entry:expr) => {
                held >>= $entry & 63;
                held_count = held_count.wrapping_sub($entry & 0xFF);
            };
        }
        if held_count < 15 {
            if cursor > in_end {
                return Some(false);
            }
            let first = u64::from_le_bytes(*input[cursor..].first_chunk::<8>().unwrap());
            held |= first << (held_count & 63);
            cursor += (!held_count >> 3 & 7) as usize;
            held_count |= 56;
        }
        let mut entry = literals.quick(held);
        while cursor <= in_end && filled <= out_end {
            let ahead = input[cursor..].first_chunk::<LONGEST_READ>().unwrap();
            let word0 = u64::from_le_bytes(*ahead.first_chunk::<8>().unwrap());
            held |= word0 << (held_count & 63);
            let mut read = (!held_count >> 3 & 7) as usize;
            held_count |= 56;
            let room = output[filled..].first_chunk_mut::<8>().unwrap();
            let mut written = 0;
            macro_rules! put {
                () => {
                    room[written..written + 2]
                        .copy_from_slice(&((entry >> 16) as u16).to_le_bytes());
                    written += 1 + (entry / JOINED & 1) as usize;
                    drop!(entry);
                    entry = literals.quick(held);
                };
            }
            if entry & LITERAL != 0 {
                put!();
                if entry & LITERAL != 0 {
                    put!();
                    if entry & LITERAL != 0 {
                        put!();
                        cursor += read;
                        filled += written;
                        continue;
                    }
                }
            }
            if entry & INVALID != 0 {
                entry = literals.linked(entry, held);
                if entry & INVALID == INVALID {
                    return None;
                }
                if entry & LITERAL != 0 {
                    put!();
                    cursor += read;
                    filled += written;
                    continue;
                }
                if entry & BLOCK_END != 0 {
                    drop!(entry);
                    cursor += read;
                    filled += written;
                    is_finished = true;
                    break;
                }
            }
            room[written] = (entry >> 16) as u8;
            written += (entry / JOINED) as usize & 1;
            let length = SHORTEST_MATCH + (entry >> 24) as usize + extra(entry, held);
            drop!(entry);
            let mut far = distances.quick(held);
            if held_count < LONGEST_DISTANCE + LITERAL_BITS as u32 {
                let word1 = u64::from_le_bytes(*ahead[read & 7..].first_chunk::<8>().unwrap());
                held |= word1 << (held_count & 63);
                read += (!held_count >> 3 & 7) as usize;
                held_count |= 56;
            }
            if far & LINK != 0 {
                far = distances.linked(far, held);
                if far == INVALID {
                    return None;
                }
            }
            let distance = (far >> 16) as usize + extra(far, held);
            drop!(far);
            entry = literals.quick(held);
            cursor += read;
            filled += written;
            if distance > filled {
                return None;
            }
            let src = filled - distance;
            if distance >= 16 && length <= 16 {
                output.copy_within(src..src + 16, filled);
            } else if distance >= 32 && length <= 32 {
                output.copy_within(src..src + 32, filled);
            } else if distance >= OVERRUN && length <= OVERRUN {
                output.copy_within(src..src + OVERRUN, filled);
            } else {
                repeat(output, filled, distance, length);
            }
            filled += length;
        }
        (self.held, self.held_count) = (held, held_count as usize);
        (self.cursor, self.filled) = (cursor, filled);
        Some(is_finished)
    }

    fn write(&mut self, byte: u8) -> Option<()> {
        if self.filled == self.limit {
            return None;
        }
        self.output[self.filled] = byte;
        self.filled += 1;
        Some(())
    }

    fn copy_match(&mut self, length: usize, distances: &Distances) -> Option<()> {
        let (far, extra) = self.entry(distances)?;
        let distance = (far >> 16) as usize + extra;
        if distance > self.filled || length > self.limit - self.filled {
            return None;
        }
        repeat(self.output, self.filled, distance, length);
        self.filled += length;
        Some(())
    }
}
