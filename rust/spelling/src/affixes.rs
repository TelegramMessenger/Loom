use crate::{
    encoding::Encoding,
    flags::{self, FlagSets, FlagTable},
    hash::{Span, Tail},
};
use std::{
    collections::HashMap,
    hash::{BuildHasher, RandomState},
};

pub(crate) const LONGEST: usize = 64;

struct Unit {
    letters: Span,
    mask: u64,
    excluded: bool,
}

#[derive(Default)]
struct Conditions {
    units: Vec<Unit>,
    letters: Vec<u16>,
}

impl Conditions {
    fn push(&mut self, pattern: &[u16]) -> Span {
        let first = self.units.len();
        if pattern == [0x2E] {
            return Span::new(first, first);
        }
        let mut rest = pattern;
        while let Some((&letter, after)) = rest.split_first() {
            let start = self.letters.len();
            let mut excluded = false;
            rest = after;
            match letter {
                0x2E => excluded = true,
                0x5B => {
                    let end = rest.iter().position(|&letter| letter == 0x5D);
                    let mut inner = &rest[..end.unwrap_or(rest.len())];
                    rest = &rest[end.map_or(rest.len(), |end| end + 1)..];
                    if let Some((0x5E, others)) = inner.split_first() {
                        (inner, excluded) = (others, true);
                    }
                    self.letters.extend_from_slice(inner);
                }
                _ => self.letters.push(letter),
            }
            let unique_end = if self.letters.len() > start + 1 {
                let slice = &mut self.letters[start..];
                slice.sort_unstable();
                let mut write = 1;
                for read in 1..slice.len() {
                    if slice[read] != slice[write - 1] {
                        slice[write] = slice[read];
                        write += 1;
                    }
                }
                start + write
            } else {
                self.letters.len()
            };
            self.letters.truncate(unique_end);
            self.units.push(Unit {
                mask: self.letters[start..]
                    .iter()
                    .fold(0, |mask, letter| mask | 1 << (letter & 63)),
                letters: Span::new(start, self.letters.len()),
                excluded,
            });
        }
        Span::new(first, self.units.len())
    }

    fn holds(&self, unit: &Unit, letter: u16) -> bool {
        let is_listed = unit.mask >> (letter & 63) & 1 != 0
            && self.letters[unit.letters.range()]
                .binary_search(&letter)
                .is_ok();
        is_listed != unit.excluded
    }
}

pub(crate) struct Affix {
    pub(crate) flag: u16,
    pub(crate) crosses: bool,
    pub(crate) next: u32,
    strip: Span,
    add: Span,
    condition: Span,
}

pub(crate) struct Line<'a> {
    pub(crate) flag: u16,
    pub(crate) crosses: bool,
    pub(crate) next: u32,
    pub(crate) strip: &'a [u16],
    pub(crate) add: &'a [u16],
}

#[derive(Default)]
pub(crate) struct AffixList<'a> {
    affixes: Vec<Affix>,
    letters: Vec<u16>,
    conditions: Conditions,
    known: HashMap<&'a [u8], Span>,
}

impl<'a> AffixList<'a> {
    pub(crate) fn len(&self) -> usize {
        self.affixes.len()
    }

    pub(crate) fn sets(&self) -> impl Iterator<Item = u32> {
        self.affixes.iter().map(|affix| affix.next)
    }

    pub(crate) fn push(&mut self, line: Line, condition: &'a [u8], encoding: &Encoding) {
        let start = self.letters.len();
        self.letters.extend_from_slice(line.strip);
        let middle = self.letters.len();
        self.letters.extend_from_slice(line.add);
        let units = self
            .known
            .entry(condition)
            .or_insert_with(|| self.conditions.push(&encoding.letters(condition)));
        self.affixes.push(Affix {
            flag: line.flag,
            crosses: line.crosses,
            next: line.next,
            strip: Span::new(start, middle),
            add: Span::new(middle, self.letters.len()),
            condition: *units,
        });
    }
}

pub(crate) struct Group {
    pub(crate) tail: Tail,
    pub(crate) leading_next_mask: u64,
    strip: Span,
    affixes: Span,
    following: Span,
    leading: Span,
}

pub(crate) struct AffixTree {
    pub(crate) affixes: Vec<Affix>,
    letters: Vec<u16>,
    members: Vec<u32>,
    groups: Vec<Group>,
    flag_spans: Vec<(u16, u32, u32)>,
    flag_entries: Vec<u32>,
    at_end: bool,
    starts: Vec<u32>,
    parents: Vec<u32>,
    node_effort: Vec<usize>,
    max_depth: usize,
    links: Links,
    conditions: Conditions,
}

impl AffixTree {
    pub(crate) fn empty(at_end: bool) -> Self {
        Self {
            affixes: Vec::new(),
            letters: Vec::new(),
            members: Vec::new(),
            groups: Vec::new(),
            flag_spans: Vec::new(),
            flag_entries: Vec::new(),
            at_end,
            starts: vec![0, 0],
            parents: vec![0],
            node_effort: vec![0],
            max_depth: 0,
            links: Links::new(),
            conditions: Conditions::default(),
        }
    }

    pub(crate) fn new(
        list: AffixList,
        at_end: bool,
        continued: &[bool],
        sets: &FlagSets<'_>,
    ) -> Self {
        let (mut affixes, mut letters) = (list.affixes, list.letters);
        affixes.shrink_to_fit();
        letters.shrink_to_fit();
        let mut links = Links::new();
        let mut parents = vec![0u32];
        let mut max_depth = 0usize;
        let mut flag_pairs: Vec<(u16, u32)> = Vec::with_capacity(affixes.len());
        let mut lists: Vec<(u32, Vec<u32>)> = Vec::new();
        let mut places = HashMap::new();
        let mut strips = HashMap::new();
        let mut size = 1;
        for (index, affix) in affixes.iter().enumerate() {
            let added = &letters[affix.add.range()];
            max_depth = max_depth.max(added.len());
            let mut node = 0;
            for offset in 0..added.len() {
                let letter = added[if at_end {
                    added.len() - 1 - offset
                } else {
                    offset
                }];
                node = links.node(node, letter).unwrap_or_else(|| {
                    links.insert(size, node, letter);
                    parents.push(node);
                    size += 1;
                    size - 1
                });
            }
            let known = strips.len();
            let strip = *strips.entry(&letters[affix.strip.range()]).or_insert(known);
            let place = *places.entry((node, strip)).or_insert(lists.len());
            if place == lists.len() {
                lists.push((node, Vec::new()));
            }
            lists[place].1.push(index as u32);
            flag_pairs.push((affix.flag, index as u32));
        }
        flag_pairs.sort_by_key(|&(flag, _)| flag);
        let mut flag_spans = Vec::new();
        let mut flag_entries = Vec::with_capacity(flag_pairs.len());
        let mut at = 0;
        while at < flag_pairs.len() {
            let flag = flag_pairs[at].0;
            let start = flag_entries.len() as u32;
            while at < flag_pairs.len() && flag_pairs[at].0 == flag {
                flag_entries.push(flag_pairs[at].1);
                at += 1;
            }
            flag_spans.push((flag, start, flag_entries.len() as u32));
        }
        lists.sort_by_key(|(node, _)| *node);
        let mut starts = vec![0; size as usize + 1];
        for (node, _) in &lists {
            starts[*node as usize + 1] += 1;
        }
        for node in 0..size as usize {
            starts[node + 1] += starts[node];
        }
        let mut members = Vec::new();
        let mut take = |list: &[u32], is_taken: &dyn Fn(&Affix) -> bool| {
            let start = members.len();
            members.extend(
                list.iter()
                    .filter(|&&index| is_taken(&affixes[index as usize])),
            );
            Span::new(start, members.len())
        };
        let groups = lists
            .iter()
            .map(|(_, list)| {
                let strip = affixes[list[0] as usize].strip;
                let mut leading_next_mask = 0u64;
                for &index in list {
                    let next = affixes[index as usize].next;
                    if next != flags::NONE {
                        for &flag in sets.flags(next) {
                            leading_next_mask |= 1u64 << (flag & 63);
                        }
                    }
                }
                Group {
                    tail: Tail::of(&letters[strip.range()]),
                    leading_next_mask,
                    strip,
                    affixes: take(list, &|_| true),
                    following: take(list, &|affix| {
                        continued
                            .get(usize::from(affix.flag))
                            .copied()
                            .unwrap_or(false)
                    }),
                    leading: take(list, &|affix| affix.next != flags::NONE),
                }
            })
            .collect();
        members.shrink_to_fit();
        parents.shrink_to_fit();
        let node_effort = vec![0; parents.len()];
        Self {
            affixes,
            letters,
            members,
            groups,
            flag_spans,
            flag_entries,
            at_end,
            starts,
            parents,
            node_effort,
            max_depth,
            links,
            conditions: list.conditions,
        }
    }

    pub(crate) fn mark_flags(&self, bits: &mut [u64; 1024]) {
        for &(flag, _, _) in &self.flag_spans {
            bits[(flag >> 6) as usize] |= 1u64 << (flag & 63);
        }
    }

    pub(crate) fn any_next_has(&self, flags: &FlagTable, flag: u16) -> bool {
        flag != 0
            && self
                .affixes
                .iter()
                .any(|affix| flags.contains(affix.next, flag))
    }

    pub(crate) fn init_suffix_effort(&mut self, max_homonyms: usize) -> usize {
        let nodes = self.parents.len();
        if self.groups.is_empty() || nodes == 0 {
            return 0;
        }
        let mut twice_const = vec![0usize; nodes];
        let mut twice_lead = vec![0usize; nodes];
        let lead_factor = 1usize.saturating_add(max_homonyms);
        for node in 0..nodes {
            let mut tc = if node == 0 {
                0
            } else {
                twice_const[self.parents[node] as usize]
            };
            let mut tl = if node == 0 {
                0
            } else {
                twice_lead[self.parents[node] as usize]
            };
            for group in self.groups_at(node as u32) {
                let leading = self.leading(group).len();
                if leading > 0 {
                    tc = tc.saturating_add(1);
                    tl = tl.saturating_add(leading.saturating_mul(lead_factor));
                }
            }
            twice_const[node] = tc;
            twice_lead[node] = tl;
        }
        let max_tc = twice_const.into_iter().max().unwrap_or(0);
        let max_tl = twice_lead.into_iter().max().unwrap_or(0);
        let mut path_cost = vec![0usize; nodes];
        for node in 0..nodes {
            let mut own = 0usize;
            for group in self.groups_at(node as u32) {
                own = own.saturating_add(18);
                own = own.saturating_add(self.members(group).len().saturating_mul(max_homonyms));
                let following = self.following(group).len();
                if following > 0 {
                    own = own
                        .saturating_add(following)
                        .saturating_add(max_tc)
                        .saturating_add(following.saturating_mul(max_tl));
                }
            }
            self.node_effort[node] = own;
            let parent = if node == 0 {
                0
            } else {
                path_cost[self.parents[node] as usize]
            };
            path_cost[node] = parent.saturating_add(own);
        }
        path_cost.into_iter().max().unwrap_or(0)
    }

    #[inline]
    pub(crate) fn suffix_effort_of(&self, word: &[u16]) -> usize {
        if self.groups.is_empty() {
            return 0;
        }
        let mut node = 0u32;
        let mut total = self.node_effort[0];
        for &letter in word.iter().rev() {
            let Some(next) = self.node(node, letter) else {
                break;
            };
            node = next;
            total = total.saturating_add(self.node_effort[node as usize]);
        }
        total
    }

    #[inline]
    pub(crate) fn prefix_effort_of(
        &self,
        word: &[u16],
        suffixes: &Self,
        max_suffix_effort: usize,
    ) -> usize {
        if self.groups.is_empty() {
            return 0;
        }
        let mut node = 0u32;
        let mut length = 0usize;
        let mut total = 0usize;
        loop {
            for group in self.groups_at(node) {
                let members = self.members(group).len();
                let rest = &word[length..];
                let sfx = if rest.len() > suffixes.max_depth {
                    suffixes.suffix_effort_of(rest)
                } else {
                    max_suffix_effort
                };
                total = total
                    .saturating_add(17)
                    .saturating_add(members)
                    .saturating_add(sfx.saturating_mul(members.max(1)));
            }
            let Some(&letter) = word.get(length) else {
                break;
            };
            let Some(next) = self.node(node, letter) else {
                break;
            };
            node = next;
            length += 1;
        }
        total
    }

    #[inline(always)]
    pub(crate) fn groups_at(&self, node: u32) -> &[Group] {
        let node = node as usize;
        &self.groups[self.starts[node] as usize..self.starts[node + 1] as usize]
    }

    #[inline(always)]
    pub(crate) fn node(&self, after: u32, letter: u16) -> Option<u32> {
        self.links.node(after, letter)
    }

    #[inline(always)]
    pub(crate) fn affix(&self, index: u32) -> &Affix {
        &self.affixes[index as usize]
    }

    #[inline(always)]
    pub(crate) fn strip(&self, group: &Group) -> &[u16] {
        &self.letters[group.strip.range()]
    }

    #[inline(always)]
    pub(crate) fn members(&self, group: &Group) -> &[u32] {
        &self.members[group.affixes.range()]
    }

    #[inline(always)]
    pub(crate) fn following(&self, group: &Group) -> &[u32] {
        &self.members[group.following.range()]
    }

    #[inline(always)]
    pub(crate) fn leading(&self, group: &Group) -> &[u32] {
        &self.members[group.leading.range()]
    }

    #[inline(always)]
    pub(crate) fn stripped(&self, index: u32) -> &[u16] {
        &self.letters[self.affix(index).strip.range()]
    }

    #[inline(always)]
    pub(crate) fn added(&self, index: u32) -> &[u16] {
        &self.letters[self.affix(index).add.range()]
    }

    #[inline]
    pub(crate) fn of_flag(&self, flag: u16) -> &[u32] {
        match self
            .flag_spans
            .binary_search_by_key(&flag, |&(key, _, _)| key)
        {
            Ok(pos) => {
                let (_, start, end) = self.flag_spans[pos];
                &self.flag_entries[start as usize..end as usize]
            }
            Err(_) => &[],
        }
    }

    #[inline]
    pub(crate) fn holds(&self, index: u32, rest: &[u16]) -> bool {
        let units = &self.conditions.units[self.affix(index).condition.range()];
        if units.is_empty() {
            return true;
        }
        let strip = self.stripped(index);
        if units.len() > strip.len() + rest.len() {
            return false;
        }
        if units.len() == 1 {
            let letter = if self.at_end {
                strip.last().or_else(|| rest.last())
            } else {
                strip.first().or_else(|| rest.first())
            };
            return letter.is_some_and(|&letter| self.conditions.holds(&units[0], letter));
        }
        let holds = |(unit, &letter): (&Unit, &u16)| self.conditions.holds(unit, letter);
        if self.at_end {
            let letters = strip.iter().rev().chain(rest.iter().rev());
            units.iter().rev().zip(letters).all(holds)
        } else {
            units.iter().zip(strip.iter().chain(rest)).all(holds)
        }
    }

    pub(crate) fn append(&self, index: u32, word: &[u16], result: &mut Vec<u16>) -> bool {
        let (strip, add) = (self.stripped(index), self.added(index));
        let rest = if self.at_end {
            word.strip_suffix(strip)
        } else {
            word.strip_prefix(strip)
        };
        let Some(rest) = rest.filter(|rest| self.holds(index, rest)) else {
            return false;
        };
        result.clear();
        let (first, second) = if self.at_end {
            (rest, add)
        } else {
            (add, rest)
        };
        result.extend_from_slice(first);
        result.extend_from_slice(second);
        true
    }
}

#[derive(Clone, Copy, Default)]
struct Link {
    key: u64,
    node: u32,
}

struct Links {
    entries: Vec<Link>,
    count: usize,
    root_ascii: [u32; 128],
    root_mask: u64,
    factor: u64,
}

impl Links {
    fn new() -> Self {
        Self {
            entries: vec![Link::default(); 64],
            count: 0,
            root_ascii: [0; 128],
            root_mask: 0,
            factor: RandomState::new().hash_one(0) | 1,
        }
    }

    #[inline(always)]
    fn key(node: u32, letter: u16) -> u64 {
        u64::from(node) << 16 | u64::from(letter)
    }

    #[inline(always)]
    fn slot(&self, key: u64) -> usize {
        (key.wrapping_mul(self.factor) >> 32) as usize & (self.entries.len() - 1)
    }

    #[inline(always)]
    fn node(&self, after: u32, letter: u16) -> Option<u32> {
        if after == 0 {
            if letter < 128 {
                let node = self.root_ascii[usize::from(letter)];
                return (node != 0).then_some(node);
            }
            if self.root_mask >> (letter & 63) & 1 == 0 {
                return None;
            }
        }
        let key = Self::key(after, letter);
        let mask = self.entries.len() - 1;
        let mut at = self.slot(key);
        while self.entries[at].node != 0 {
            if self.entries[at].key == key {
                return Some(self.entries[at].node);
            }
            at = (at + 1) & mask;
        }
        None
    }

    fn insert(&mut self, next: u32, after: u32, letter: u16) {
        if after == 0 {
            if letter < 128 {
                self.root_ascii[usize::from(letter)] = next;
            }
            self.root_mask |= 1 << (letter & 63);
        }
        if self.count * 2 >= self.entries.len() {
            self.grow();
        }
        self.put(next, Self::key(after, letter));
        self.count += 1;
    }

    fn put(&mut self, node: u32, key: u64) {
        let mask = self.entries.len() - 1;
        let mut at = self.slot(key);
        while self.entries[at].node != 0 {
            at = (at + 1) & mask;
        }
        self.entries[at] = Link { key, node };
    }

    fn grow(&mut self) {
        let size = self.entries.len() * 2;
        let old = std::mem::replace(&mut self.entries, vec![Link::default(); size]);
        for entry in old {
            if entry.node != 0 {
                self.put(entry.node, entry.key);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{AffixList, AffixTree, Line, Links};
    use crate::{
        encoding::Encoding,
        flags::{self, FlagSets},
    };
    use std::collections::HashMap;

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

    #[test]
    fn many_links_stay_apart() {
        let mut links = Links::new();
        let mut plain: HashMap<usize, u32> = HashMap::new();
        for node in 0..400u32 {
            for letter in 0..5u16 {
                if (node as usize + letter as usize) % 3 != 0 {
                    let next = plain.len() as u32 + 1;
                    links.insert(next, node, 0x61 + letter);
                    plain.insert(node as usize * 5 + letter as usize, next);
                }
            }
        }
        for node in 0..401u32 {
            for letter in 0..5u16 {
                assert_eq!(
                    links.node(node, 0x61 + letter),
                    plain.get(&(node as usize * 5 + letter as usize)).copied()
                );
            }
        }
    }

    #[test]
    fn affixes_are_listed_by_their_flags() {
        let mut dice = Dice(0xAFF1);
        let ab: Vec<u16> = "ab".encode_utf16().collect();
        let abc: Vec<u16> = "abc".encode_utf16().collect();
        let mut list = AffixList::default();
        for _ in 0..400 {
            let strip = dice.word(&ab, 0, 3);
            let add = dice.word(&abc, 0, 4);
            list.push(
                Line {
                    flag: dice.number(1, 9) as u16,
                    crosses: true,
                    next: flags::NONE,
                    strip: &strip,
                    add: &add,
                },
                b".",
                &Encoding::Utf8,
            );
        }
        let sets = FlagSets::new();
        let tree = AffixTree::new(list, true, &[false; 9], &sets);
        for flag in 0..10u16 {
            let expected: Vec<u32> = tree
                .affixes
                .iter()
                .enumerate()
                .filter_map(|(i, affix)| (affix.flag == flag).then_some(i as u32))
                .collect();
            assert_eq!(tree.of_flag(flag), expected.as_slice());
        }
    }
}
