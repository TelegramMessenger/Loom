use std::ops::Range;

use crate::{
    affixes::Group,
    dictionary::Dictionary,
    hash::Hash,
    reader::{Place, Reading, SmallList},
};

struct Search<'a, F> {
    dictionary: &'a Dictionary,
    left: &'a mut usize,
    skipped_bound: &'a mut usize,
    allow_prefixed_suffix: bool,
    take: &'a mut F,
}

impl<F: FnMut(Reading) -> bool> Search<'_, F> {
    #[inline(always)]
    fn spend(&mut self, steps: usize) -> bool {
        *self.left = self.left.saturating_sub(steps);
        *self.left > 0
    }

    fn run(
        &mut self,
        word: &[u16],
        hash: Hash,
        allow_suffix: bool,
        allow_prefix: bool,
    ) -> bool {
        if !self.spend(1 + word.len() / 8) {
            return false;
        }
        let mut steps = 0;
        while let Some(plain) = self.dictionary.words.next(hash, &mut steps, word, &[]) {
            if (self.take)(Reading {
                word: plain,
                prefix: None,
                suffix: None,
                inner: None,
            }) {
                return true;
            }
        }
        if allow_suffix {
            if self.suffixed(word, hash, &[]) {
                return true;
            }
            if *self.left == 0 {
                return false;
            }
        } else {
            let bound = self.dictionary.rules.suffixes.suffix_effort_of(word);
            *self.skipped_bound = self.skipped_bound.saturating_add(bound);
        }
        let prefixes = &self.dictionary.rules.prefixes;
        if !allow_prefix {
            let bound = prefixes.prefix_effort_of(
                word,
                &self.dictionary.rules.suffixes,
                self.dictionary.hints.max_suffix_effort,
            );
            *self.skipped_bound = self.skipped_bound.saturating_add(bound);
            return false;
        }
        let mut node = 0;
        let mut length = 0;
        loop {
            for group in prefixes.groups_at(node) {
                if self.prefixed(word, length, group) {
                    return true;
                }
                if *self.left == 0 {
                    return false;
                }
            }
            let Some(&letter) = word.get(length) else {
                return false;
            };
            let Some(next) = prefixes.node(node, letter) else {
                return false;
            };
            node = next;
            length += 1;
        }
    }

    fn prefixed(&mut self, word: &[u16], length: usize, group: &Group) -> bool {
        let rules = &self.dictionary.rules;
        let strip = rules.prefixes.strip(group);
        let members = rules.prefixes.members(group);
        if !self.spend(1 + word.len() / 8 + members.len())
            || (length == word.len() && (!rules.strips_fully || strip.is_empty()))
        {
            return false;
        }
        let rest = &word[length..];
        let mut fitting = SmallList::<u32, 16>::new();
        for &member in members {
            if rules.prefixes.holds(member, rest) {
                fitting.push(member);
            }
        }
        if fitting.is_empty() {
            return false;
        }
        if strip.is_empty() {
            self.stripped(rest, fitting.as_slice())
        } else {
            with_joined(strip, rest, |inner| self.stripped(inner, fitting.as_slice()))
        }
    }

    fn stripped(&mut self, word: &[u16], prefixes: &[u32]) -> bool {
        let dictionary = self.dictionary;
        let hash = Hash::of(word);
        let mut steps = 0;
        while let Some(plain) = dictionary.words.next(hash, &mut steps, word, &[]) {
            let set = dictionary.words.flags(plain);
            for &prefix in prefixes {
                if dictionary.has(set, dictionary.rules.prefixes.affix(prefix).flag)
                    && (self.take)(Reading {
                        word: plain,
                        prefix: Some(prefix),
                        suffix: None,
                        inner: None,
                    })
                {
                    return true;
                }
            }
        }
        if !self.allow_prefixed_suffix {
            let bound = dictionary
                .rules
                .suffixes
                .suffix_effort_of(word)
                .saturating_mul(prefixes.len().max(1));
            *self.skipped_bound = self.skipped_bound.saturating_add(bound);
            return false;
        }
        self.suffixed(word, hash, prefixes)
    }

    fn suffixed(&mut self, word: &[u16], hash: Hash, prefixes: &[u32]) -> bool {
        let rules = &self.dictionary.rules;
        let suffixes = &rules.suffixes;
        let mut start = hash;
        let mut node = 0;
        let mut rest = word;
        let cost = 2 + word.len() / 8;
        loop {
            for group in suffixes.groups_at(node) {
                if !self.spend(cost) {
                    return false;
                }
                let strip = suffixes.strip(group);
                if rest.is_empty() && (!rules.strips_fully || strip.is_empty()) {
                    continue;
                }
                let group_hash = start.followed_by(group.tail);
                if self.ends(rest, group, group_hash, prefixes) {
                    return true;
                }
                if *self.left == 0 {
                    return false;
                }
                let following = suffixes.following(group);
                if following.is_empty() {
                    continue;
                }
                if !self.spend(following.len()) {
                    return false;
                }
                let mut outer = SmallList::<u32, 16>::new();
                let mut outer_mask = 0u64;
                for &member in following {
                    if suffixes.holds(member, rest) {
                        outer.push(member);
                        outer_mask |= 1u64 << (suffixes.affix(member).flag & 63);
                    }
                }
                if outer.is_empty() {
                    continue;
                }
                let matched = if strip.is_empty() {
                    self.twice(rest, group_hash, outer.as_slice(), outer_mask, prefixes)
                } else {
                    with_joined(rest, strip, |inner| {
                        self.twice(inner, group_hash, outer.as_slice(), outer_mask, prefixes)
                    })
                };
                if matched {
                    return true;
                }
                if *self.left == 0 {
                    return false;
                }
            }
            let Some((&last, before)) = rest.split_last() else {
                return false;
            };
            let Some(next) = suffixes.node(node, last) else {
                return false;
            };
            start.remove(last);
            node = next;
            rest = before;
        }
    }

    fn ends(&mut self, rest: &[u16], group: &Group, hash: Hash, prefixes: &[u32]) -> bool {
        let dictionary = self.dictionary;
        let strip = dictionary.rules.suffixes.strip(group);
        let members = dictionary.rules.suffixes.members(group);
        let cost = members.len().saturating_mul(prefixes.len().max(1));
        let mut steps = 0;
        while let Some(stem) = dictionary.words.next(hash, &mut steps, rest, strip) {
            if !self.spend(cost) {
                return false;
            }
            let set = dictionary.words.flags(stem);
            for &member in members {
                if self.fits_affix(rest, stem, set, None, member, prefixes) {
                    return true;
                }
            }
        }
        false
    }

    #[inline(always)]
    fn fits_affix(
        &mut self,
        rest: &[u16],
        stem: u32,
        set: u32,
        inner: Option<u32>,
        suffix: u32,
        prefixes: &[u32],
    ) -> bool {
        let dictionary = self.dictionary;
        let suffixes = &dictionary.rules.suffixes;
        let first = inner.unwrap_or(suffix);
        let affix = suffixes.affix(first);
        let is_listed = dictionary.has(set, affix.flag);
        if (!is_listed && prefixes.is_empty()) || !suffixes.holds(first, rest) {
            return false;
        }
        if prefixes.is_empty() {
            return (self.take)(Reading {
                word: stem,
                prefix: None,
                suffix: Some(suffix),
                inner,
            });
        }
        let outer = inner.map(|_| suffixes.affix(suffix));
        if !affix.crosses || outer.is_some_and(|outer| !outer.crosses) {
            return false;
        }
        let outer_next = outer.map_or(0, |outer| outer.next);
        for &prefix in prefixes {
            let front = dictionary.rules.prefixes.affix(prefix);
            if !front.crosses || (!is_listed && !dictionary.has(front.next, affix.flag)) {
                continue;
            }
            if (dictionary.has(set, front.flag)
                || dictionary.has(affix.next, front.flag)
                || (inner.is_some() && dictionary.has(outer_next, front.flag)))
                && (self.take)(Reading {
                    word: stem,
                    prefix: Some(prefix),
                    suffix: Some(suffix),
                    inner,
                })
            {
                return true;
            }
        }
        false
    }

    fn twice(
        &mut self,
        word: &[u16],
        hash: Hash,
        outer: &[u32],
        outer_mask: u64,
        prefixes: &[u32],
    ) -> bool {
        let rules = &self.dictionary.rules;
        let suffixes = &rules.suffixes;
        let mut start = hash;
        let mut node = 0;
        let mut rest = word;
        loop {
            for group in suffixes.groups_at(node) {
                let leading = suffixes.leading(group);
                if leading.is_empty() {
                    continue;
                }
                let cost = leading.len().saturating_mul(outer.len()).saturating_add(1);
                if !self.spend(cost) {
                    return false;
                }
                if group.leading_next_mask & outer_mask == 0 {
                    continue;
                }
                let strip = suffixes.strip(group);
                if rest.is_empty() && (!rules.strips_fully || strip.is_empty()) {
                    continue;
                }
                if self.both(rest, group, start.followed_by(group.tail), outer, prefixes) {
                    return true;
                }
                if *self.left == 0 {
                    return false;
                }
            }
            let Some((&last, before)) = rest.split_last() else {
                return false;
            };
            let Some(next) = suffixes.node(node, last) else {
                return false;
            };
            start.remove(last);
            node = next;
            rest = before;
        }
    }

    fn both(
        &mut self,
        rest: &[u16],
        group: &Group,
        hash: Hash,
        outer: &[u32],
        prefixes: &[u32],
    ) -> bool {
        let dictionary = self.dictionary;
        let suffixes = &dictionary.rules.suffixes;
        let strip = suffixes.strip(group);
        let mut steps = 0;
        let Some(mut stem) = dictionary.words.next(hash, &mut steps, rest, strip) else {
            return false;
        };
        let mut pairs = SmallList::<(u32, u32), 16>::new();
        for &inner in suffixes.leading(group) {
            let next = suffixes.affix(inner).next;
            for &suffix in outer {
                if dictionary.has(next, suffixes.affix(suffix).flag) {
                    pairs.push((inner, suffix));
                }
            }
        }
        if pairs.is_empty() {
            return false;
        }
        let cost = pairs.len().saturating_mul(prefixes.len().max(1));
        loop {
            if !self.spend(cost) {
                return false;
            }
            let set = dictionary.words.flags(stem);
            for &(inner, suffix) in pairs.as_slice() {
                if self.fits_affix(rest, stem, set, Some(inner), suffix, prefixes) {
                    return true;
                }
            }
            let Some(next_stem) = dictionary.words.next(hash, &mut steps, rest, strip) else {
                return false;
            };
            stem = next_stem;
        }
    }
}

#[derive(Clone, Copy)]
pub(crate) struct SearchMode {
    pub(crate) suffix: bool,
    pub(crate) prefix: bool,
    pub(crate) prefixed_suffix: bool,
}

impl Dictionary {
    pub(crate) fn each(
        &self,
        word: &[u16],
        range: Range<usize>,
        hash: Hash,
        left: &mut usize,
        take: &mut impl FnMut(Reading) -> bool,
    ) -> bool {
        let mut skipped = 0;
        self.each_mode(
            word,
            range,
            hash,
            left,
            SearchMode {
                suffix: true,
                prefix: true,
                prefixed_suffix: true,
            },
            &mut skipped,
            take,
        )
    }

    pub(crate) fn each_mode(
        &self,
        word: &[u16],
        range: Range<usize>,
        hash: Hash,
        left: &mut usize,
        mode: SearchMode,
        skipped_bound: &mut usize,
        take: &mut impl FnMut(Reading) -> bool,
    ) -> bool {
        Search {
            dictionary: self,
            left,
            skipped_bound,
            allow_prefixed_suffix: mode.prefixed_suffix,
            take,
        }
        .run(&word[range], hash, mode.suffix, mode.prefix)
    }

    #[inline(always)]
    pub(crate) fn has(&self, set: u32, flag: u16) -> bool {
        self.flags.contains(set, flag)
    }

    #[inline]
    pub(crate) fn marks(&self, reading: Reading, flag: u16) -> bool {
        self.has(self.words.flags(reading.word), flag) || self.marks_affix(reading, flag)
    }

    #[inline]
    pub(crate) fn marks_affix(&self, reading: Reading, flag: u16) -> bool {
        reading
            .prefix
            .is_some_and(|prefix| self.has(self.rules.prefixes.affix(prefix).next, flag))
            || reading
                .suffix
                .is_some_and(|suffix| self.has(self.rules.suffixes.affix(suffix).next, flag))
            || reading
                .inner
                .is_some_and(|inner| self.has(self.rules.suffixes.affix(inner).next, flag))
    }

    #[inline]
    pub(crate) fn fits(&self, reading: Reading, place: Place) -> bool {
        let set = self.words.flags(reading.word);
        let has_prefix = reading.prefix.is_some();
        let has_suffix = reading.suffix.is_some();
        if has_prefix || has_suffix {
            let prefix = reading
                .prefix
                .map_or(0, |index| self.rules.prefixes.affix(index).next);
            let suffix = reading
                .suffix
                .map_or(0, |index| self.rules.suffixes.affix(index).next);
            let inner = reading
                .inner
                .map_or(0, |index| self.rules.suffixes.affix(index).next);
            if self.rules.circumfix != 0
                && has_suffix
                && self.has(prefix, self.rules.circumfix)
                    != self.has(
                        if reading.inner.is_some() {
                            inner
                        } else {
                            suffix
                        },
                        self.rules.circumfix,
                    )
            {
                return false;
            }
            if self.rules.needs_affix != 0
                && (!has_prefix || self.has(prefix, self.rules.needs_affix))
                && (!has_suffix || self.has(suffix, self.rules.needs_affix))
            {
                return false;
            }
            if place == Place::Alone {
                if self.has(prefix, self.rules.only_in_compound)
                    || self.has(suffix, self.rules.only_in_compound)
                    || self.has(inner, self.rules.only_in_compound)
                {
                    return false;
                }
            } else {
                if reading.inner.is_some() && place != Place::Last && !self.rules.more_suffixes {
                    return false;
                }
                if place == Place::Opening {
                    return true;
                }
                if self.rules.compound_forbid != 0
                    && (self.has(prefix, self.rules.compound_forbid)
                        || self.has(inner, self.rules.compound_forbid)
                        || (place != Place::Last && self.has(suffix, self.rules.compound_forbid)))
                {
                    return false;
                }
                if place == Place::Last
                    && has_suffix
                    && self.has(suffix, self.rules.only_in_compound)
                {
                    return false;
                }
                if has_suffix
                    && place != Place::Last
                    && !self.has(suffix, self.rules.compound_permit)
                {
                    return false;
                }
                if has_prefix
                    && place != Place::First
                    && !self.has(prefix, self.rules.compound_permit)
                {
                    return false;
                }
            }
        } else if self.has(set, self.rules.needs_affix) {
            return false;
        }
        place != Place::Alone || !self.has(set, self.rules.only_in_compound)
    }
}

fn with_joined<R>(head: &[u16], tail: &[u16], run: impl FnOnce(&[u16]) -> R) -> R {
    let len = head.len() + tail.len();
    if len <= 32 {
        let mut buffer = [0u16; 32];
        buffer[..head.len()].copy_from_slice(head);
        buffer[head.len()..len].copy_from_slice(tail);
        run(&buffer[..len])
    } else if len <= 128 {
        let mut buffer = [0u16; 128];
        buffer[..head.len()].copy_from_slice(head);
        buffer[head.len()..len].copy_from_slice(tail);
        run(&buffer[..len])
    } else {
        let mut buffer = Vec::with_capacity(len);
        buffer.extend_from_slice(head);
        buffer.extend_from_slice(tail);
        run(&buffer)
    }
}
