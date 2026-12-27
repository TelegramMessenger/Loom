use crate::{
    dictionary::{LARGEST_LETTERS, LARGEST_WORDS},
    flags::FlagTable,
    hash::Hash,
    letters::Letters,
};
use std::ops::Range;

const HOMONYMS: usize = 64;
const PACKED_LIMIT: usize = 1 << 24;
const PACKED_WORD_MASK: u32 = (1 << 24) - 1;
pub(crate) const SUB_BUCKETS: usize = 32;

pub(crate) const SET_HAS_SUFFIX: u8 = 1;
pub(crate) const SET_HAS_PREFIX: u8 = 2;
pub(crate) const SET_COMPOUND_FIRST: u8 = 4;
pub(crate) const SET_COMPOUND_LAST: u8 = 8;

pub(crate) struct WordProfile {
    pub(crate) max_homonyms: usize,
    pub(crate) suffix_first_ascii: [u64; 2],
    pub(crate) suffix_first_non_ascii: bool,
    pub(crate) compound_first_ascii: [u64; 2],
    pub(crate) compound_first_non_ascii: bool,
    pub(crate) compound_word_has_prefix: bool,
    pub(crate) compound_word_has_suffix: bool,
}

impl WordProfile {
    #[inline(always)]
    fn record(&mut self, first: u16, props: u8) {
        if props == 0 {
            return;
        }
        if props & SET_HAS_SUFFIX != 0 {
            if first < 128 {
                self.suffix_first_ascii[(first >> 6) as usize] |= 1u64 << (first & 63);
            } else {
                self.suffix_first_non_ascii = true;
            }
        }
        if props & SET_COMPOUND_FIRST != 0 {
            if first < 128 {
                self.compound_first_ascii[(first >> 6) as usize] |= 1u64 << (first & 63);
            } else {
                self.compound_first_non_ascii = true;
            }
            if props & SET_HAS_PREFIX != 0 {
                self.compound_word_has_prefix = true;
            }
        }
        if props & SET_COMPOUND_LAST != 0 && props & SET_HAS_SUFFIX != 0 {
            self.compound_word_has_suffix = true;
        }
    }

    #[inline(always)]
    pub(crate) fn has_suffix_first(&self, letter: u16) -> bool {
        if letter < 128 {
            self.suffix_first_ascii[(letter >> 6) as usize] & (1u64 << (letter & 63)) != 0
        } else {
            self.suffix_first_non_ascii
        }
    }

    #[inline(always)]
    pub(crate) fn has_compound_first(&self, letter: u16) -> bool {
        if letter < 128 {
            self.compound_first_ascii[(letter >> 6) as usize] & (1u64 << (letter & 63)) != 0
        } else {
            self.compound_first_non_ascii
        }
    }
}

pub(crate) enum LetterStore {
    Bytes(Vec<u8>),
    Units(Vec<u16>),
}

impl LetterStore {
    fn len(&self) -> usize {
        match self {
            Self::Bytes(bytes) => bytes.len(),
            Self::Units(units) => units.len(),
        }
    }

    fn capacity(&self) -> usize {
        match self {
            Self::Bytes(bytes) => bytes.capacity(),
            Self::Units(units) => units.capacity(),
        }
    }

    fn shrink_to_fit(&mut self) {
        match self {
            Self::Bytes(bytes) => bytes.shrink_to_fit(),
            Self::Units(units) => units.shrink_to_fit(),
        }
    }

    fn push_units(&mut self, word: &[u16]) {
        if let Self::Bytes(bytes) = self {
            if word.iter().all(|&letter| letter <= 0xFF) {
                bytes.extend(word.iter().map(|&letter| letter as u8));
                return;
            }
            let mut units =
                Vec::with_capacity((bytes.len() + word.len()).max(16).next_power_of_two());
            units.extend(bytes.iter().map(|&byte| u16::from(byte)));
            units.extend_from_slice(word);
            *self = Self::Units(units);
            return;
        }
        if let Self::Units(units) = self {
            units.extend_from_slice(word);
        }
    }
}

pub(crate) struct WordList {
    letters: LetterStore,
    ends: Vec<u32>,
    flags: Vec<u32>,
    buckets: Vec<u32>,
    largest_set: u32,
    longest: usize,
}

impl WordList {
    pub(crate) fn new(largest: usize, declared: Option<usize>) -> Self {
        let entry_cap = declared
            .map(|count| count.saturating_add(count / 8).saturating_add(16))
            .unwrap_or(largest / 12)
            .min((largest / 2).max(16))
            .clamp(16, 512_000);
        let letter_cap = entry_cap
            .saturating_mul(10)
            .min(largest * 3 / 4)
            .clamp(16, 4 << 20);
        let mut ends = Vec::with_capacity(entry_cap);
        let mut flags = Vec::with_capacity(entry_cap);
        ends.push(0);
        flags.push(0);
        Self {
            letters: LetterStore::Bytes(Vec::with_capacity(letter_cap)),
            ends,
            flags,
            buckets: vec![0; (128 + 1) * SUB_BUCKETS + 1],
            largest_set: 0,
            longest: 0,
        }
    }

    #[inline(always)]
    pub(crate) fn push_bytes(
        &mut self,
        word: &[u8],
        flags: u32,
        hidden: bool,
        lower_table: &[u16],
    ) -> bool {
        if self.ends.len() > LARGEST_WORDS
            || self.letters.len().saturating_add(word.len()) > LARGEST_LETTERS
        {
            return false;
        }
        match &mut self.letters {
            LetterStore::Bytes(bytes) => bytes.extend_from_slice(word),
            LetterStore::Units(units) => units.extend(word.iter().map(|&byte| u16::from(byte))),
        }
        self.ends.push(self.letters.len() as u32);
        self.flags.push(flags);
        self.largest_set = self.largest_set.max(flags);
        self.longest = self.longest.max(word.len());
        if !hidden && !word.is_empty() {
            let sub = usize::from(lower_table[usize::from(word[0])] & 31);
            self.buckets[word.len() * SUB_BUCKETS + sub + 1] += 1;
        }
        true
    }

    #[inline(always)]
    pub(crate) fn push(
        &mut self,
        word: &[u16],
        flags: u32,
        hidden: bool,
        casing: &Letters,
    ) -> bool {
        if self.ends.len() > LARGEST_WORDS
            || self.letters.len().saturating_add(word.len()) > LARGEST_LETTERS
        {
            return false;
        }
        self.letters.push_units(word);
        self.ends.push(self.letters.len() as u32);
        self.flags.push(flags);
        self.largest_set = self.largest_set.max(flags);
        self.longest = self.longest.max(word.len());
        if !hidden && !word.is_empty() {
            let sub = usize::from(casing.lower(word[0]) & 31);
            self.buckets[word.len() * SUB_BUCKETS + sub + 1] += 1;
        }
        true
    }

    #[inline(always)]
    fn range(&self, word: usize) -> Range<usize> {
        self.ends[word] as usize..self.ends[word + 1] as usize
    }
}

pub(crate) struct Similar {
    pub(crate) used_letters: u32,
    pub(crate) groups: Vec<LetterGroup>,
    pub(crate) buckets: Vec<u32>,
    pub(crate) letters_hi: Vec<u32>,
    pub(crate) letters_lo: Vec<u32>,
    pub(crate) bigrams: Vec<u64>,
    pub(crate) words: Vec<u32>,
}

struct Lookup {
    table: Vec<u32>,
    marks: Vec<u8>,
    bloom: Vec<u64>,
    max_homonyms: usize,
}

impl Lookup {
    #[inline(always)]
    fn insert<T: Eq>(&mut self, list: &WordList, store: &[T], word: usize, hash: Hash) {
        let (table, marks, bloom) = (&mut self.table, &mut self.marks, &mut self.bloom);
        let mask = table.len() - 1;
        let bloom_mask = bloom.len().saturating_sub(1);
        let letters = &store[list.range(word)];
        if !bloom.is_empty() {
            let block = (hash.0 >> 20) as usize & bloom_mask;
            bloom[block] |= bloom_bits(hash);
        }
        let mark = hash.mark();
        let (mut slot, mut same) = (hash.slot() & mask, 0);
        if marks.is_empty() {
            let mark_bits = u32::from(mark) << 24;
            loop {
                let entry = table[slot];
                if entry == 0 {
                    table[slot] = mark_bits | word as u32;
                    self.max_homonyms = self.max_homonyms.max(same + 1);
                    break;
                }
                if entry >> 24 == u32::from(mark)
                    && store[list.range((entry & PACKED_WORD_MASK) as usize)] == *letters
                {
                    same += 1;
                    if same >= HOMONYMS {
                        break;
                    }
                }
                slot = (slot + 1) & mask;
            }
        } else {
            while marks[slot] != 0 {
                if marks[slot] == mark && store[list.range(table[slot] as usize)] == *letters {
                    same += 1;
                    if same >= HOMONYMS {
                        break;
                    }
                }
                slot = (slot + 1) & mask;
            }
            if same < HOMONYMS {
                (table[slot], marks[slot]) = (word as u32, mark);
                self.max_homonyms = self.max_homonyms.max(same + 1);
            }
        }
    }

    fn fill<T: Copy + Into<u16> + Eq>(&mut self, list: &WordList, store: &[T]) {
        for word in 0..list.ends.len() - 1 {
            let mut hash = Hash::default();
            for &raw in &store[list.range(word)] {
                hash.add(raw.into());
            }
            self.insert(list, store, word, hash);
        }
    }
}

pub(crate) struct LetterGroup([[u64; 4]; 32]);

impl LetterGroup {
    pub(crate) const WIDTH: usize = 256;

    pub(crate) fn candidates<const STRANGE_FIRST: bool>(&self, mut absent: u32) -> [u64; 4] {
        let mut one = [0; 4];
        let mut two = [0; 4];
        let mut three = [0; 4];
        while absent != 0 {
            let row = self.0[absent.trailing_zeros() as usize];
            absent &= absent - 1;
            for i in 0..4 {
                if !STRANGE_FIRST {
                    three[i] |= row[i] & two[i];
                }
                two[i] |= row[i] & one[i];
                one[i] |= row[i];
            }
        }
        let rejected = if STRANGE_FIRST { two } else { three };
        rejected.map(|bits| !bits)
    }

    fn new(masks: &[u32]) -> Self {
        fn swap_bits<const SHIFT: usize>(rows: &mut [u32; 32], mask: u32) {
            for block in rows.chunks_exact_mut(SHIFT * 2) {
                for i in 0..SHIFT {
                    let changed = ((block[i] >> SHIFT) ^ block[i + SHIFT]) & mask;
                    block[i] ^= changed << SHIFT;
                    block[i + SHIFT] ^= changed;
                }
            }
        }

        let mut group = [[0; 4]; 32];
        for (i, chunk) in masks.chunks(32).enumerate() {
            let mut rows = [0; 32];
            rows[..chunk.len()].copy_from_slice(chunk);
            swap_bits::<16>(&mut rows, 0x0000_ffff);
            swap_bits::<8>(&mut rows, 0x00ff_00ff);
            swap_bits::<4>(&mut rows, 0x0f0f_0f0f);
            swap_bits::<2>(&mut rows, 0x3333_3333);
            swap_bits::<1>(&mut rows, 0x5555_5555);
            for (row, bits) in group.iter_mut().zip(rows) {
                row[i / 2] |= u64::from(bits) << ((i % 2) * 32);
            }
        }
        Self(group)
    }
}

impl Similar {
    fn build<T: Copy + Into<u16> + Eq + Sync>(
        &mut self,
        list: &WordList,
        store: &[T],
        casing: &Letters,
        flags: &FlagTable,
        set_props: &[u8],
        lookup: &mut Lookup,
    ) -> WordProfile {
        let mut profile = if list.ends.len() > 32_768
            && std::thread::available_parallelism().is_ok_and(|n| n.get() > 1)
        {
            let mut fill = || lookup.fill(list, store);
            let (started, profile) = std::thread::scope(|scope| {
                let started = std::thread::Builder::new()
                    .spawn_scoped(scope, &mut fill)
                    .is_ok();
                let profile = self.fill(list, store, casing, flags, set_props, |_, _| {});
                (started, profile)
            });
            if !started {
                fill();
            }
            profile
        } else {
            self.fill(list, store, casing, flags, set_props, |word, hash| {
                lookup.insert(list, store, word, hash)
            })
        };
        profile.max_homonyms = lookup.max_homonyms;
        profile
    }

    fn fill<T: Copy + Into<u16>>(
        &mut self,
        list: &WordList,
        store: &[T],
        casing: &Letters,
        flags: &FlagTable,
        set_props: &[u8],
        mut insert: impl FnMut(usize, Hash),
    ) -> WordProfile {
        let mut cursor = self.buckets.clone();
        let mut profile = WordProfile {
            max_homonyms: 0,
            suffix_first_ascii: [0; 2],
            suffix_first_non_ascii: false,
            compound_first_ascii: [0; 2],
            compound_first_non_ascii: false,
            compound_word_has_prefix: false,
            compound_word_has_suffix: false,
        };
        for word in 0..list.ends.len() - 1 {
            let letters = &store[list.range(word)];
            let mut hash = Hash::default();
            let Some(&first) = letters.first() else {
                insert(word, hash);
                continue;
            };
            let set = list.flags[word + 1];
            if let Some(&props) = set_props.get(set as usize) {
                profile.record(first.into(), props);
            }
            if (set as usize) < flags.set_count() && flags.is_hidden(set) {
                for &raw in letters {
                    hash.add(raw.into());
                }
                insert(word, hash);
                continue;
            }
            hash.add(first.into());
            let first_low = casing.lower(first.into());
            let mut lmask = 1u64 << (first_low & 63);
            let mut bmask = 0u64;
            let mut before = first_low;
            for &raw in &letters[1..] {
                hash.add(raw.into());
                let low = casing.lower(raw.into());
                lmask |= 1u64 << (low & 63);
                bmask |= bigram_bit(before, low);
                before = low;
            }
            let bucket = letters.len() * SUB_BUCKETS + usize::from(first_low & 31);
            let at = cursor[bucket] as usize;
            cursor[bucket] = (at + 1) as u32;
            self.letters_hi[at] = (lmask >> 32) as u32;
            let lo = lmask as u32;
            if lo != 0 {
                if self.letters_lo.is_empty() {
                    self.letters_lo = vec![0u32; self.words.len()];
                }
                self.letters_lo[at] = lo;
            }
            self.bigrams[at] = bmask;
            self.words[at] = word as u32;
            insert(word, hash);
        }
        if self.letters_lo.is_empty() && self.words.len() >= 32_768 {
            self.used_letters = self.letters_hi.iter().fold(0, |all, mask| all | mask);
            self.groups = self
                .letters_hi
                .chunks(LetterGroup::WIDTH)
                .map(LetterGroup::new)
                .collect();
            self.letters_hi = Vec::new();
        }
        profile
    }
}

pub(crate) struct Words {
    letters: LetterStore,
    ends: Vec<u32>,
    end_mask: u32,
    sets: Vec<u32>,
    flag_shift: u32,
    table: Vec<u32>,
    marks: Vec<u8>,
    bloom: Vec<u64>,
    pub(crate) similar: Similar,
}

#[inline(always)]
pub(crate) fn bigram_bit(first: u16, second: u16) -> u64 {
    1 << (first.wrapping_mul(29).wrapping_add(second) & 63)
}

#[inline(always)]
fn bloom_bits(hash: Hash) -> u64 {
    let value = hash.0;
    (1u64 << ((value >> 46) & 63)) | (1u64 << ((value >> 52) & 63)) | (1u64 << ((value >> 58) & 63))
}

#[inline(always)]
fn matches_bytes(stored: &[u8], head: &[u16], tail: &[u16]) -> bool {
    if stored.len() != head.len() + tail.len() {
        return false;
    }
    stored[..head.len()]
        .iter()
        .zip(head)
        .all(|(&byte, &unit)| u16::from(byte) == unit)
        && stored[head.len()..]
            .iter()
            .zip(tail)
            .all(|(&byte, &unit)| u16::from(byte) == unit)
}

impl Words {
    pub(crate) fn new(
        mut list: WordList,
        casing: &Letters,
        flags: &FlagTable,
        set_props: &[u8],
    ) -> (Self, WordProfile) {
        if list.letters.capacity() > list.letters.len() + list.letters.len() / 4 + 4096 {
            list.letters.shrink_to_fit();
        }
        let count = list.ends.len() - 1;
        let size = (count * 3 / 2).max(16).next_power_of_two();
        let packed_table = count < PACKED_LIMIT;
        let table = vec![0u32; size];
        let marks = if packed_table {
            Vec::new()
        } else {
            vec![0u8; size]
        };
        let bloom_size = if count >= 4096 {
            (count / 8).next_power_of_two().clamp(512, 32_768)
        } else {
            0
        };
        let bloom = vec![0u64; bloom_size];
        let longest = list.longest;
        let mut buckets = std::mem::take(&mut list.buckets);
        buckets.truncate((longest + 1) * SUB_BUCKETS + 1);
        buckets.shrink_to_fit();
        for i in 1..buckets.len() {
            buckets[i] += buckets[i - 1];
        }
        let shown = buckets[buckets.len() - 1] as usize;
        let mut similar = Similar {
            used_letters: 0,
            groups: Vec::new(),
            letters_hi: vec![0u32; shown],
            letters_lo: Vec::new(),
            bigrams: vec![0u64; shown],
            words: vec![0u32; shown],
            buckets,
        };
        let mut lookup = Lookup {
            table,
            marks,
            bloom,
            max_homonyms: 0,
        };
        let profile = match &list.letters {
            LetterStore::Bytes(bytes) => {
                similar.build(&list, bytes, casing, flags, set_props, &mut lookup)
            }
            LetterStore::Units(units) => {
                similar.build(&list, units, casing, flags, set_props, &mut lookup)
            }
        };
        let spare = (list.letters.len() as u32).leading_zeros();
        let bits = u32::BITS - spare;
        let is_packed = bits < u32::BITS && list.largest_set <= u32::MAX >> bits;
        if list.ends.capacity() > list.ends.len() + list.ends.len() / 4 + 4096 {
            list.ends.shrink_to_fit();
        }
        let sets = if is_packed {
            for (end, &flag) in list.ends.iter_mut().zip(&list.flags) {
                *end |= flag << bits;
            }
            Vec::new()
        } else {
            if list.flags.capacity() > list.flags.len() + list.flags.len() / 4 + 4096 {
                list.flags.shrink_to_fit();
            }
            list.flags
        };
        let built = Self {
            ends: list.ends,
            sets,
            end_mask: if is_packed { (1 << bits) - 1 } else { u32::MAX },
            flag_shift: if is_packed { bits } else { 0 },
            letters: list.letters,
            table: lookup.table,
            marks: lookup.marks,
            bloom: lookup.bloom,
            similar,
        };
        (built, profile)
    }

    pub(crate) fn len(&self) -> usize {
        self.ends.len() - 1
    }

    #[inline(always)]
    fn offset(&self, index: usize) -> usize {
        (self.ends[index] & self.end_mask) as usize
    }

    #[inline(always)]
    pub(crate) fn is_bytes(&self) -> bool {
        matches!(self.letters, LetterStore::Bytes(_))
    }

    #[inline(always)]
    pub(crate) fn word_bytes(&self, word: u32) -> &[u8] {
        let word = word as usize;
        match &self.letters {
            LetterStore::Bytes(bytes) => &bytes[self.offset(word)..self.offset(word + 1)],
            LetterStore::Units(_) => &[],
        }
    }

    #[inline(always)]
    pub(crate) fn word_units(&self, word: u32) -> &[u16] {
        let word = word as usize;
        match &self.letters {
            LetterStore::Units(units) => &units[self.offset(word)..self.offset(word + 1)],
            LetterStore::Bytes(_) => &[],
        }
    }

    pub(crate) fn copy_letters(&self, word: u32, out: &mut Vec<u16>) {
        out.clear();
        let word = word as usize;
        let range = self.offset(word)..self.offset(word + 1);
        match &self.letters {
            LetterStore::Bytes(bytes) => {
                out.extend(bytes[range].iter().map(|&byte| u16::from(byte)));
            }
            LetterStore::Units(units) => out.extend_from_slice(&units[range]),
        }
    }

    #[inline(always)]
    pub(crate) fn flags(&self, word: u32) -> u32 {
        let end = word as usize + 1;
        match self.sets.get(end) {
            Some(&flags) => flags,
            None => self.ends[end] >> self.flag_shift,
        }
    }

    #[inline(always)]
    pub(crate) fn next_bytes_direct(
        &self,
        hash: Hash,
        steps: &mut usize,
        word: &[u8],
    ) -> Option<u32> {
        let LetterStore::Bytes(bytes) = &self.letters else {
            return None;
        };
        let mark = u32::from(hash.mark());
        let mask = self.table.len() - 1;
        let mut slot = hash.slot().wrapping_add(*steps) & mask;
        if self.marks.is_empty() {
            loop {
                let entry = self.table[slot];
                if entry == 0 {
                    return None;
                }
                *steps += 1;
                if entry >> 24 == mark {
                    let id = entry & PACKED_WORD_MASK;
                    let w = id as usize;
                    if &bytes[self.offset(w)..self.offset(w + 1)] == word {
                        return Some(id);
                    }
                }
                slot = (slot + 1) & mask;
            }
        }
        let mark_u8 = mark as u8;
        while self.marks[slot] != 0 {
            *steps += 1;
            if self.marks[slot] == mark_u8 {
                let id = self.table[slot];
                let w = id as usize;
                if &bytes[self.offset(w)..self.offset(w + 1)] == word {
                    return Some(id);
                }
            }
            slot = (slot + 1) & mask;
        }
        None
    }

    #[inline(always)]
    pub(crate) fn might_contain(&self, hash: Hash) -> bool {
        if self.bloom.is_empty() {
            return true;
        }
        let block = (hash.0 >> 20) as usize & (self.bloom.len() - 1);
        let bits = bloom_bits(hash);
        self.bloom[block] & bits == bits
    }

    #[inline]
    pub(crate) fn next(
        &self,
        hash: Hash,
        steps: &mut usize,
        head: &[u16],
        tail: &[u16],
    ) -> Option<u32> {
        if *steps == 0 && !self.might_contain(hash) {
            return None;
        }
        self.probe(hash, steps, head, tail)
    }

    pub(crate) fn probe(
        &self,
        hash: Hash,
        steps: &mut usize,
        head: &[u16],
        tail: &[u16],
    ) -> Option<u32> {
        let mark = u32::from(hash.mark());
        let mask = self.table.len() - 1;
        let mut slot = hash.slot().wrapping_add(*steps) & mask;
        if self.marks.is_empty() {
            match &self.letters {
                LetterStore::Bytes(bytes) => {
                    if tail.is_empty() {
                        loop {
                            let entry = self.table[slot];
                            if entry == 0 {
                                return None;
                            }
                            *steps += 1;
                            if entry >> 24 == mark {
                                let id = entry & PACKED_WORD_MASK;
                                let w = id as usize;
                                let stored = &bytes[self.offset(w)..self.offset(w + 1)];
                                if stored.len() == head.len()
                                    && stored
                                        .iter()
                                        .zip(head)
                                        .all(|(&byte, &unit)| u16::from(byte) == unit)
                                {
                                    return Some(id);
                                }
                            }
                            slot = (slot + 1) & mask;
                        }
                    }
                    loop {
                        let entry = self.table[slot];
                        if entry == 0 {
                            return None;
                        }
                        *steps += 1;
                        if entry >> 24 == mark {
                            let id = entry & PACKED_WORD_MASK;
                            let w = id as usize;
                            let stored = &bytes[self.offset(w)..self.offset(w + 1)];
                            if matches_bytes(stored, head, tail) {
                                return Some(id);
                            }
                        }
                        slot = (slot + 1) & mask;
                    }
                }
                LetterStore::Units(units) => {
                    if tail.is_empty() {
                        loop {
                            let entry = self.table[slot];
                            if entry == 0 {
                                return None;
                            }
                            *steps += 1;
                            if entry >> 24 == mark {
                                let id = entry & PACKED_WORD_MASK;
                                let w = id as usize;
                                if &units[self.offset(w)..self.offset(w + 1)] == head {
                                    return Some(id);
                                }
                            }
                            slot = (slot + 1) & mask;
                        }
                    }
                    let target_len = head.len() + tail.len();
                    loop {
                        let entry = self.table[slot];
                        if entry == 0 {
                            return None;
                        }
                        *steps += 1;
                        if entry >> 24 == mark {
                            let id = entry & PACKED_WORD_MASK;
                            let w = id as usize;
                            let letters = &units[self.offset(w)..self.offset(w + 1)];
                            if letters.len() == target_len
                                && letters.starts_with(head)
                                && letters.ends_with(tail)
                            {
                                return Some(id);
                            }
                        }
                        slot = (slot + 1) & mask;
                    }
                }
            }
        }
        let mark_u8 = mark as u8;
        match &self.letters {
            LetterStore::Bytes(bytes) => {
                while self.marks[slot] != 0 {
                    *steps += 1;
                    if self.marks[slot] == mark_u8 {
                        let id = self.table[slot];
                        let w = id as usize;
                        let stored = &bytes[self.offset(w)..self.offset(w + 1)];
                        if matches_bytes(stored, head, tail) {
                            return Some(id);
                        }
                    }
                    slot = (slot + 1) & mask;
                }
                None
            }
            LetterStore::Units(units) => {
                let target_len = head.len() + tail.len();
                while self.marks[slot] != 0 {
                    *steps += 1;
                    if self.marks[slot] == mark_u8 {
                        let id = self.table[slot];
                        let w = id as usize;
                        let letters = &units[self.offset(w)..self.offset(w + 1)];
                        if letters.len() == target_len
                            && letters.starts_with(head)
                            && letters.ends_with(tail)
                        {
                            return Some(id);
                        }
                    }
                    slot = (slot + 1) & mask;
                }
                None
            }
        }
    }

    pub(crate) fn contains(&self, word: &[u16]) -> bool {
        self.next(Hash::of(word), &mut 0, word, &[]).is_some()
    }
}

#[cfg(test)]
mod tests {
    use super::{WordList, Words};
    use crate::{
        flags::{FlagSets, FlagTable},
        hash::Hash,
        letters::Letters,
    };

    struct Dice(u64);

    impl Dice {
        fn next(&mut self) -> u64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            self.0
        }

        fn number(&mut self, start: usize, end: usize) -> usize {
            start + (self.next() as usize) % (end - start)
        }

        fn word(&mut self, letters: &[u16], start: usize, end: usize) -> Vec<u16> {
            let len = self.number(start, end);
            (0..len)
                .map(|_| letters[self.number(0, letters.len())])
                .collect()
        }
    }

    fn build(list: WordList) -> Words {
        let flags = FlagTable::new(FlagSets::new());
        Words::new(list, Letters::usual(), &flags, &[]).0
    }

    fn stored(words: &Words, index: u32) -> Vec<u16> {
        let mut out = Vec::new();
        words.copy_letters(index, &mut out);
        out
    }

    #[test]
    fn words_are_found_in_their_order() {
        let mut dice = Dice(0xBEE);
        let alphabet: Vec<u16> = "abcAш".encode_utf16().collect();
        let mut list = WordList::new(0, None);
        let mut plain: Vec<Vec<u16>> = (0..3_000).map(|_| dice.word(&alphabet, 2, 7)).collect();
        plain.extend(std::iter::repeat_n(vec![0x7A], 70));
        for (index, word) in plain.iter().enumerate() {
            assert!(list.push(word, index as u32, false, Letters::usual()));
        }
        let words = build(list);
        assert_eq!(words.len(), plain.len());
        for _ in 0..2_000 {
            let word = dice.word(&alphabet, 0, 7);
            let cut = dice.number(0, word.len() + 1);
            let mut steps = 0;
            let mut found = Vec::new();
            while let Some(next) =
                words.next(Hash::of(&word), &mut steps, &word[..cut], &word[cut..])
            {
                found.push(next as usize);
            }
            let expected: Vec<usize> = plain
                .iter()
                .enumerate()
                .filter_map(|(i, item)| (item == &word).then_some(i))
                .collect();
            assert_eq!(found, expected);
        }
        let mut steps = 0;
        let mut homonyms = Vec::new();
        while let Some(next) = words.next(Hash::of(&[0x7A]), &mut steps, &[0x7A], &[]) {
            homonyms.push(next as usize);
        }
        assert_eq!(homonyms, (3_000..3_064).collect::<Vec<_>>());
    }

    #[test]
    fn flag_sets_at_word_boundaries() {
        let first: Vec<u16> = "go".encode_utf16().collect();
        let second: Vec<u16> = "поехали".encode_utf16().collect();
        let limit = u32::MAX >> 4;
        for flags in [0u32, limit, limit + 1, u32::MAX] {
            let mut list = WordList::new(0, None);
            assert!(list.push(&first, flags, false, Letters::usual()));
            assert!(list.push(&second, 5, false, Letters::usual()));
            assert!(list.push(&first, 9, false, Letters::usual()));
            let words = build(list);
            assert_eq!(words.len(), 3);
            assert_eq!(
                (0..words.len() as u32)
                    .map(|i| stored(&words, i))
                    .collect::<Vec<_>>(),
                vec![first.clone(), second.clone(), first.clone()]
            );
            assert_eq!(
                (0..words.len() as u32)
                    .map(|i| words.flags(i))
                    .collect::<Vec<_>>(),
                vec![flags, 5, 9]
            );
            assert!(words.contains(&second));
            let hash = Hash::of(&first);
            let mut steps = 0;
            assert_eq!(
                words.next(hash, &mut steps, &first[..1], &first[1..]),
                Some(0)
            );
            assert_eq!(
                words.next(hash, &mut steps, &first[..1], &first[1..]),
                Some(2)
            );
            assert_eq!(words.next(hash, &mut steps, &first[..1], &first[1..]), None);
        }
    }

    #[test]
    fn word_offsets_across_powers_of_two() {
        assert_eq!(build(WordList::new(0, None)).len(), 0);
        for length in 1..=65usize {
            let mut list = WordList::new(0, None);
            for item in 1..=length {
                assert!(list.push(&[item as u16], item as u32, false, Letters::usual()));
            }
            let words = build(list);
            assert_eq!(stored(&words, (length - 1) as u32), vec![length as u16]);
            assert_eq!(words.flags((length - 1) as u32), length as u32);
        }
    }

    #[test]
    fn words_of_the_same_mark_stay_apart() {
        let word = [0x61u16, 0x62];
        let hash = Hash::of(&word);
        let mut list = WordList::new(0, None);
        assert!(list.push(&word, 0, false, Letters::usual()));
        let words = build(list);
        let mut alike = 0usize;
        for letter in 0..u16::MAX {
            for other in [[0x61, letter], [letter, 0x62]] {
                if other == word {
                    continue;
                }
                let found = Hash::of(&other);
                if found.mark() != hash.mark() || found.slot() & 15 != hash.slot() & 15 {
                    continue;
                }
                let mut steps = 0;
                assert_eq!(
                    words.next(found, &mut steps, &other[..1], &other[1..]),
                    None
                );
                alike += 1;
            }
        }
        assert!(alike > 4);
    }
}
