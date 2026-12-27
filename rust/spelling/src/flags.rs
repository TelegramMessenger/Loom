use crate::{encoding::Encoding, hash::FACTOR};
use std::collections::HashMap;

pub(crate) const HIDDEN: u16 = u16::MAX;
pub(crate) const NONE: u32 = 0;
pub(crate) const PLAIN_KNOWN: u8 = 0;
pub(crate) const PLAIN_HIDDEN: u8 = 1;
pub(crate) const PLAIN_FORBIDDEN: u8 = 2;
pub(crate) const PLAIN_SKIP: u8 = 3;
const ZERO: u16 = u16::MAX - 1;
const LARGEST: usize = 65_500;
const TINY_MASK: usize = 511;
const LARGEST_FLAG_SETS: usize = 500_000;
const LARGEST_FLAGS: usize = 16_000_000;
const CACHE_LIMIT: usize = 256_000;
const BITSET_THRESHOLD: usize = 4_096;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Kind {
    Byte,
    Long,
    Number,
    Letter,
}

struct ShortTable {
    keys: Vec<u64>,
    vals: Vec<u32>,
    count: usize,
}

impl ShortTable {
    fn new() -> Self {
        Self {
            keys: vec![0; 1024],
            vals: vec![0; 1024],
            count: 0,
        }
    }

    #[inline(always)]
    fn slot(key: u64, mask: usize) -> usize {
        (key.wrapping_mul(FACTOR) >> 32) as usize & mask
    }

    #[inline(always)]
    fn get(&self, key: u64) -> Option<u32> {
        let mask = self.keys.len() - 1;
        let mut at = Self::slot(key, mask);
        loop {
            let stored = self.keys[at];
            if stored == key {
                return Some(self.vals[at]);
            }
            if stored == 0 {
                return None;
            }
            at = (at + 1) & mask;
        }
    }

    fn insert(&mut self, key: u64, value: u32) {
        if self.count * 4 >= self.keys.len() * 3 {
            let size = self.keys.len() * 2;
            let mask = size - 1;
            let old_keys = std::mem::replace(&mut self.keys, vec![0; size]);
            let old_vals = std::mem::replace(&mut self.vals, vec![0; size]);
            for (stored, val) in old_keys.into_iter().zip(old_vals) {
                if stored != 0 {
                    let mut at = Self::slot(stored, mask);
                    while self.keys[at] != 0 {
                        at = (at + 1) & mask;
                    }
                    self.keys[at] = stored;
                    self.vals[at] = val;
                }
            }
        }
        let mask = self.keys.len() - 1;
        let mut at = Self::slot(key, mask);
        while self.keys[at] != 0 {
            at = (at + 1) & mask;
        }
        self.keys[at] = key;
        self.vals[at] = value;
        self.count += 1;
    }
}

#[inline(always)]
fn hash_slice(flags: &[u16]) -> u64 {
    let mut h = 0u64;
    for &flag in flags {
        h = h.wrapping_add(u64::from(flag) + 1).wrapping_mul(FACTOR);
    }
    h
}

pub(crate) struct FlagSets<'a> {
    pub(crate) kind: Kind,
    store: Vec<u16>,
    ends: Vec<u32>,
    hidden: Vec<bool>,
    hidden_of: Vec<u32>,
    known: HashMap<&'a [u8], u32>,
    tiny_keys: [u32; TINY_MASK + 1],
    tiny_vals: [u32; TINY_MASK + 1],
    tiny_count: usize,
    short: ShortTable,
    made_table: Vec<u32>,
    made_count: usize,
    aliases: Vec<u32>,
}

impl<'a> FlagSets<'a> {
    pub(crate) fn new() -> Self {
        Self {
            kind: Kind::Byte,
            store: Vec::new(),
            ends: vec![0],
            hidden: vec![false],
            hidden_of: vec![0],
            known: HashMap::new(),
            tiny_keys: [0; TINY_MASK + 1],
            tiny_vals: [0; TINY_MASK + 1],
            tiny_count: 0,
            short: ShortTable::new(),
            made_table: vec![0; 1024],
            made_count: 0,
            aliases: Vec::new(),
        }
    }

    pub(crate) fn len(&self) -> usize {
        self.ends.len()
    }

    #[inline(always)]
    pub(crate) fn is_hidden(&self, set: u32) -> bool {
        self.hidden[set as usize]
    }

    pub(crate) fn flags(&self, set: u32) -> &[u16] {
        listed(&self.store, &self.ends, set)
    }

    fn parse_into(&self, bytes: &[u8], stack: &mut [u16; 16], heap: &mut Vec<u16>) -> usize {
        match self.kind {
            Kind::Byte => {
                if bytes.len() <= stack.len() {
                    let mut len = 0;
                    for &byte in bytes {
                        if byte != 0 {
                            stack[len] = u16::from(byte);
                            len += 1;
                        }
                    }
                    return len;
                }
                let mut present = [false; 256];
                for &byte in bytes {
                    present[usize::from(byte)] = true;
                }
                heap.clear();
                for (byte, &seen) in present.iter().enumerate().skip(1) {
                    if seen {
                        heap.push(byte as u16);
                    }
                }
                usize::MAX
            }
            Kind::Long => {
                let pairs = bytes.as_chunks::<2>().0;
                if pairs.len() <= stack.len() {
                    let mut len = 0;
                    for &pair in pairs {
                        let flag = u16::from_be_bytes(pair);
                        if flag != 0 {
                            stack[len] = flag;
                            len += 1;
                        }
                    }
                    return len;
                }
                if bytes.len() > BITSET_THRESHOLD {
                    let mut bits = [0u64; 1024];
                    for &pair in pairs {
                        let flag = u16::from_be_bytes(pair);
                        if flag != 0 {
                            bits[(flag >> 6) as usize] |= 1u64 << (flag & 63);
                        }
                    }
                    collect_bitset(&bits, heap);
                    return usize::MAX;
                }
                heap.clear();
                heap.extend(
                    pairs
                        .iter()
                        .map(|&pair| u16::from_be_bytes(pair))
                        .filter(|&f| f != 0),
                );
                usize::MAX
            }
            Kind::Letter => {
                if bytes.len() > BITSET_THRESHOLD {
                    let mut bits = [0u64; 1024];
                    let mut rest = bytes;
                    while !rest.is_empty() {
                        let mut take = rest.len().min(512);
                        if take < rest.len() {
                            let mut back = 0;
                            while take > 1 && back < 3 && rest[take] & 0xC0 == 0x80 {
                                take -= 1;
                                back += 1;
                            }
                        }
                        heap.clear();
                        Encoding::Utf8.append(&rest[..take], heap);
                        rest = &rest[take..];
                        for &flag in heap.iter() {
                            if flag != 0 {
                                bits[(flag >> 6) as usize] |= 1u64 << (flag & 63);
                            }
                        }
                    }
                    collect_bitset(&bits, heap);
                    return usize::MAX;
                }
                *heap = Encoding::Utf8.letters(bytes);
                heap.retain(|&flag| flag != 0);
                usize::MAX
            }
            Kind::Number => {
                if bytes.len() > BITSET_THRESHOLD {
                    let mut bits = [0u64; 1024];
                    for part in bytes.split(|&byte| byte == b',') {
                        if let Some(flag) = numbered(part) {
                            bits[(flag >> 6) as usize] |= 1u64 << (flag & 63);
                        }
                    }
                    collect_bitset(&bits, heap);
                    return usize::MAX;
                }
                let mut len = 0;
                let mut spilled = false;
                for part in bytes.split(|&byte| byte == b',') {
                    let Some(flag) = numbered(part) else {
                        continue;
                    };
                    if spilled {
                        heap.push(flag);
                    } else if len < stack.len() {
                        stack[len] = flag;
                        len += 1;
                    } else {
                        heap.clear();
                        heap.extend_from_slice(&stack[..len]);
                        heap.push(flag);
                        spilled = true;
                    }
                }
                if spilled { usize::MAX } else { len }
            }
        }
    }

    pub(crate) fn flag(&self, bytes: &[u8]) -> u16 {
        match self.kind {
            Kind::Byte => bytes.first().map_or(0, |&byte| u16::from(byte)),
            Kind::Long => bytes
                .first_chunk()
                .map_or(0, |&pair| u16::from_be_bytes(pair)),
            Kind::Letter => Encoding::Utf8.letters(bytes).first().copied().unwrap_or(0),
            Kind::Number => bytes
                .split(|&byte| byte == b',')
                .find_map(numbered)
                .unwrap_or(0),
        }
    }

    pub(crate) fn add_alias(&mut self, bytes: &[u8]) -> Option<()> {
        let mut stack = [0u16; 16];
        let mut heap = Vec::new();
        let len = self.parse_into(bytes, &mut stack, &mut heap);
        let set = if len == usize::MAX {
            self.insert_slice(&mut heap)?
        } else {
            self.insert_slice(&mut stack[..len])?
        };
        self.aliases.push(set);
        Some(())
    }

    #[inline(always)]
    fn tiny_slot(key: u32) -> usize {
        ((key.wrapping_mul(0x9E37_79B9)) >> 23) as usize & TINY_MASK
    }

    #[inline(always)]
    pub(crate) fn set(&mut self, bytes: &'a [u8]) -> Option<u32> {
        if bytes.is_empty() {
            return Some(NONE);
        }
        if bytes.len() <= 2 {
            let tiny_key = if bytes.len() == 1 {
                (1u32 << 8) | u32::from(bytes[0])
            } else {
                (1u32 << 16) | (u32::from(bytes[0]) << 8) | u32::from(bytes[1])
            };
            let mut at = Self::tiny_slot(tiny_key);
            loop {
                let stored = self.tiny_keys[at];
                if stored == tiny_key {
                    return Some(self.tiny_vals[at]);
                }
                if stored == 0 {
                    break;
                }
                at = (at + 1) & TINY_MASK;
            }
            if self.tiny_count < 320 {
                let set = self.resolve_uncached(bytes)?;
                self.tiny_keys[at] = tiny_key;
                self.tiny_vals[at] = set;
                self.tiny_count += 1;
                return Some(set);
            }
        }
        let key = match bytes {
            [a, b, c, d] => Some((1u64 << 32) | u64::from(u32::from_be_bytes([*a, *b, *c, *d]))),
            [a, b, c, d, e, f] => Some(u64::from_be_bytes([0, 1, *a, *b, *c, *d, *e, *f])),
            _ if bytes.len() < 8 => Some(
                bytes
                    .iter()
                    .fold(1, |key: u64, &byte| key << 8 | u64::from(byte)),
            ),
            _ => None,
        };
        let found = match key {
            Some(key) => self.short.get(key),
            None => self.known.get(bytes).copied(),
        };
        if let Some(found) = found {
            return Some(found);
        }
        let set = self.resolve_uncached(bytes)?;
        match key {
            Some(key) if self.short.count < CACHE_LIMIT => self.short.insert(key, set),
            None if self.known.len() < CACHE_LIMIT => {
                self.known.insert(bytes, set);
            }
            _ => {}
        }
        Some(set)
    }

    fn resolve_uncached(&mut self, bytes: &'a [u8]) -> Option<u32> {
        let place = number(bytes)
            .filter(|_| !self.aliases.is_empty() && bytes.iter().all(u8::is_ascii_digit));
        match place {
            Some(place) => Some(
                place
                    .checked_sub(1)
                    .and_then(|place| self.aliases.get(place).copied())
                    .unwrap_or(NONE),
            ),
            None => {
                let mut stack = [0u16; 16];
                let mut heap = Vec::new();
                let len = self.parse_into(bytes, &mut stack, &mut heap);
                if len == usize::MAX {
                    self.insert_slice(&mut heap)
                } else {
                    self.insert_slice(&mut stack[..len])
                }
            }
        }
    }

    pub(crate) fn adding(&mut self, flag: u16, set: u32) -> Option<u32> {
        if flag == 0 {
            return Some(set);
        }
        if flag == HIDDEN {
            let cached = self.hidden_of[set as usize];
            if cached != 0 {
                return Some(cached);
            }
            let existing = self.flags(set);
            let added = if existing.len() < 16 {
                let mut stack = [0u16; 16];
                stack[..existing.len()].copy_from_slice(existing);
                stack[existing.len()] = HIDDEN;
                self.insert_slice(&mut stack[..existing.len() + 1])?
            } else {
                let mut flags = Vec::with_capacity(existing.len() + 1);
                flags.extend_from_slice(existing);
                flags.push(HIDDEN);
                self.insert_slice(&mut flags)?
            };
            self.hidden_of[set as usize] = added;
            return Some(added);
        }
        let existing = self.flags(set);
        if existing.len() < 16 {
            let mut stack = [0u16; 16];
            stack[..existing.len()].copy_from_slice(existing);
            stack[existing.len()] = flag;
            return self.insert_slice(&mut stack[..existing.len() + 1]);
        }
        let mut flags = existing.to_vec();
        flags.push(flag);
        self.insert_slice(&mut flags)
    }

    fn insert_slice(&mut self, flags: &mut [u16]) -> Option<u32> {
        if flags.is_empty() {
            return Some(NONE);
        }
        let unique = if flags.len() == 1 {
            1
        } else if flags.len() == 2 {
            if flags[0] > flags[1] {
                flags.swap(0, 1);
            }
            if flags[0] == flags[1] { 1 } else { 2 }
        } else {
            flags.sort_unstable();
            let mut write = 1;
            for read in 1..flags.len() {
                if flags[read] != flags[write - 1] {
                    flags[write] = flags[read];
                    write += 1;
                }
            }
            write
        };
        let slice = &flags[..unique];
        let hash = hash_slice(slice);
        let mask = self.made_table.len() - 1;
        let mut at = (hash >> 32) as usize & mask;
        loop {
            let existing = self.made_table[at];
            if existing == 0 {
                break;
            }
            if listed(&self.store, &self.ends, existing) == slice {
                return Some(existing);
            }
            at = (at + 1) & mask;
        }
        if self.ends.len() >= LARGEST_FLAG_SETS
            || self.store.len().saturating_add(slice.len()) > LARGEST_FLAGS
        {
            return None;
        }
        if self.made_count * 4 >= self.made_table.len() * 3 {
            let size = self.made_table.len() * 2;
            let new_mask = size - 1;
            let old = std::mem::replace(&mut self.made_table, vec![0; size]);
            for set in old {
                if set != 0 {
                    let h = hash_slice(listed(&self.store, &self.ends, set));
                    let mut slot = (h >> 32) as usize & new_mask;
                    while self.made_table[slot] != 0 {
                        slot = (slot + 1) & new_mask;
                    }
                    self.made_table[slot] = set;
                }
            }
            at = (hash >> 32) as usize & new_mask;
            while self.made_table[at] != 0 {
                at = (at + 1) & new_mask;
            }
        }
        self.store.extend_from_slice(slice);
        let set = self.ends.len() as u32;
        self.ends.push(self.store.len() as u32);
        self.hidden.push(slice.last() == Some(&HIDDEN));
        self.hidden_of.push(0);
        self.made_table[at] = set;
        self.made_count += 1;
        Some(set)
    }
}

fn collect_bitset(bits: &[u64; 1024], heap: &mut Vec<u16>) {
    heap.clear();
    for (word_idx, &word) in bits.iter().enumerate() {
        let mut active = word;
        let base = (word_idx as u16) << 6;
        while active != 0 {
            let bit = active.trailing_zeros() as u16;
            heap.push(base | bit);
            active &= active - 1;
        }
    }
}

pub(crate) fn number(bytes: &[u8]) -> Option<usize> {
    let mut value = None;
    for &byte in bytes.iter().take_while(|byte| byte.is_ascii_digit()) {
        let next = value.unwrap_or(0) * 10 + usize::from(byte - b'0');
        if next > 100_000_000 {
            return None;
        }
        value = Some(next);
    }
    value
}

fn numbered(bytes: &[u8]) -> Option<u16> {
    let value = number(bytes).filter(|&value| value <= LARGEST)?;
    Some(if value == 0 { ZERO } else { value as u16 })
}

#[inline(always)]
fn listed<'a>(store: &'a [u16], ends: &[u32], set: u32) -> &'a [u16] {
    match set.checked_sub(1) {
        Some(before) => &store[ends[before as usize] as usize..ends[set as usize] as usize],
        None => &[],
    }
}

pub(crate) struct FlagTable {
    store: Vec<u16>,
    ends: Vec<u32>,
    masks: Vec<u64>,
    plain: Vec<u8>,
}

impl FlagTable {
    pub(crate) fn new(sets: FlagSets) -> Self {
        let (mut store, mut ends) = {
            let FlagSets { store, ends, .. } = sets;
            (store, ends)
        };
        store.shrink_to_fit();
        ends.shrink_to_fit();
        let masks: Vec<u64> = (0..ends.len() as u32)
            .map(|set| {
                listed(&store, &ends, set)
                    .iter()
                    .fold(0, |mask, &flag| mask | bit(flag))
            })
            .collect();
        let plain = vec![PLAIN_KNOWN; masks.len()];
        Self {
            store,
            ends,
            masks,
            plain,
        }
    }

    pub(crate) fn set_plain_state(&mut self, set: u32, state: u8) {
        self.plain[set as usize] = state;
    }

    pub(crate) fn set_count(&self) -> usize {
        self.masks.len()
    }

    #[inline(always)]
    pub(crate) fn plain_state(&self, set: u32) -> u8 {
        self.plain[set as usize]
    }

    #[inline(always)]
    pub(crate) fn is_hidden(&self, set: u32) -> bool {
        self.masks[set as usize] >> 63 != 0 && self.flags(set).last() == Some(&HIDDEN)
    }

    #[inline(always)]
    pub(crate) fn contains(&self, set: u32, flag: u16) -> bool {
        flag != 0
            && self.masks[set as usize] & bit(flag) != 0
            && self.flags(set).binary_search(&flag).is_ok()
    }

    #[inline(always)]
    pub(crate) fn flags(&self, set: u32) -> &[u16] {
        listed(&self.store, &self.ends, set)
    }
}

#[inline(always)]
fn bit(flag: u16) -> u64 {
    1 << (flag & 63)
}

#[cfg(test)]
mod tests {
    use super::{FlagSets, FlagTable, Kind, ZERO};
    use std::collections::BTreeSet;

    struct Dice(u64);

    impl Dice {
        fn next(&mut self) -> u64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            self.0
        }

        fn number(&mut self, limit: usize) -> usize {
            (self.next() as usize) % limit
        }
    }

    #[test]
    fn a_single_flag_is_the_first_of_a_value() {
        let mut sets = FlagSets::new();
        assert_eq!(sets.flag(b"zyxwvutsrqponmlkji"), u16::from(b'z'));
        assert_eq!(sets.flag(b"\0b"), 0);
        assert_eq!(sets.flag(b""), 0);
        sets.kind = Kind::Long;
        assert_eq!(sets.flag(b"zyxw"), 0x7A79);
        assert_eq!(sets.flag(b"z"), 0);
        sets.kind = Kind::Letter;
        assert_eq!(sets.flag("яz".as_bytes()), 0x44F);
        sets.kind = Kind::Number;
        assert_eq!(sets.flag(b"x,0,7"), ZERO);
        assert_eq!(sets.flag(b"70000,12"), 12);
    }

    #[test]
    fn flags_of_a_set() {
        let mut dice = Dice(0xF1A6);
        let mut sets = FlagSets::new();
        let lists: Vec<Vec<u16>> = (0..300)
            .map(|_| {
                let len = dice.number(9);
                (0..len).map(|_| (dice.number(200) * 32) as u16).collect()
            })
            .collect();
        let numbers: Vec<u32> = lists
            .iter()
            .map(|list| {
                let mut filtered: Vec<u16> = list.iter().copied().filter(|&f| f != 0).collect();
                sets.insert_slice(&mut filtered).unwrap()
            })
            .collect();
        let table = FlagTable::new(sets);
        for (list, number) in lists.iter().zip(numbers) {
            let expected: Vec<u16> = list
                .iter()
                .copied()
                .filter(|&f| f != 0)
                .collect::<BTreeSet<_>>()
                .into_iter()
                .collect();
            assert_eq!(table.flags(number), expected.as_slice());
            for flag in (0..6_400u16).step_by(32) {
                assert_eq!(
                    table.contains(number, flag),
                    flag != 0 && list.contains(&flag)
                );
            }
            assert!(!table.contains(number, 64 * 100 + 33));
        }
    }
}
