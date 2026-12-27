use crate::{
    encoding::unescaped,
    flags::{
        self, FlagTable, HIDDEN, PLAIN_FORBIDDEN, PLAIN_HIDDEN, PLAIN_KNOWN, PLAIN_SKIP, number,
    },
    letters::Shape,
    rules::{LARGEST_TABLE, MARK, Reading, Rules, is_end, is_space},
    words::{
        SET_COMPOUND_FIRST, SET_COMPOUND_LAST, SET_HAS_PREFIX, SET_HAS_SUFFIX, WordList,
        WordProfile, Words,
    },
};

pub(crate) const LONGEST_WORD: usize = 128;
pub(crate) const LARGEST_AFFIX_FILE: usize = 16 << 20;
pub(crate) const LARGEST_WORDS: usize = 2_000_000;
pub(crate) const LARGEST_LETTERS: usize = 32_000_000;
const LONGEST_PHONETIC: usize = 512;

pub(crate) struct Hints {
    pub(crate) profile: WordProfile,
    pub(crate) compound_suffix_inner: bool,
    pub(crate) compound_prefix_inner: bool,
    pub(crate) compound_prefix_first: bool,
    pub(crate) compound_suffix_last: bool,
    pub(crate) max_suffix_effort: usize,
}

pub struct Dictionary {
    pub(crate) rules: Rules,
    pub(crate) words: Words,
    pub(crate) flags: FlagTable,
    pub(crate) hints: Hints,
}

impl Dictionary {
    pub const LARGEST_WORD_FILE: usize = 64 << 20;

    pub fn read(affixes: &[u8], words: &[u8]) -> Option<Self> {
        if affixes.len() > LARGEST_AFFIX_FILE || words.len() > Self::LARGEST_WORD_FILE {
            return None;
        }
        let mut reading = Reading::new(affixes)?;
        let mut at = if words.starts_with(&MARK) { 3 } else { 0 };
        while at < words.len() && is_end(words[at]) {
            at += 1;
        }
        let first_end = words[at..]
            .iter()
            .position(|&byte| is_end(byte))
            .map_or(words.len(), |offset| at + offset);
        let first = &words[at..first_end];
        let declared = if first
            .iter()
            .all(|&byte| byte.is_ascii_digit() || is_space(byte))
            || number(first).is_some() && first.contains(&b'#')
        {
            at = first_end;
            number(first.trim_ascii_start())
        } else {
            None
        };
        let (mut list, mut word) = (
            WordList::new(words.len(), declared),
            Vec::with_capacity(LONGEST_WORD),
        );
        let no_ignored = reading.rules.ignored.is_empty();
        while at < words.len() {
            at = add(words, at, no_ignored, &mut reading, &mut list, &mut word)? + 1;
        }
        let mut rules = reading.rules;
        let mut flags = FlagTable::new(reading.sets);
        let mut suffix_bits = [0u64; 1024];
        let mut prefix_bits = [0u64; 1024];
        rules.suffixes.mark_flags(&mut suffix_bits);
        rules.prefixes.mark_flags(&mut prefix_bits);
        let mut set_props = vec![0u8; flags.set_count()];
        for set in 1..set_props.len() as u32 {
            let mut props = 0u8;
            let mut is_forbidden = false;
            let mut is_skip = false;
            let mut is_hidden = false;
            for &flag in flags.flags(set) {
                if flag == rules.forbidden {
                    is_forbidden = true;
                }
                if flag == rules.needs_affix
                    || flag == rules.only_in_compound
                    || (rules.forbids_warned && flag == rules.warned)
                {
                    is_skip = true;
                }
                if flag == HIDDEN {
                    is_hidden = true;
                }
                let word_idx = (flag >> 6) as usize;
                let bit_mask = 1u64 << (flag & 63);
                if suffix_bits[word_idx] & bit_mask != 0 {
                    props |= SET_HAS_SUFFIX;
                }
                if prefix_bits[word_idx] & bit_mask != 0 {
                    props |= SET_HAS_PREFIX;
                }
                if (rules.compound != 0 && flag == rules.compound)
                    || (rules.compound_first != 0 && flag == rules.compound_first)
                {
                    props |= SET_COMPOUND_FIRST;
                }
                if (rules.compound != 0 && flag == rules.compound)
                    || (rules.compound_last != 0 && flag == rules.compound_last)
                {
                    props |= SET_COMPOUND_LAST;
                }
            }
            let state = if is_forbidden {
                PLAIN_FORBIDDEN
            } else if is_skip {
                PLAIN_SKIP
            } else if is_hidden {
                PLAIN_HIDDEN
            } else {
                PLAIN_KNOWN
            };
            flags.set_plain_state(set, state);
            set_props[set as usize] = props;
        }
        let (words, profile) = Words::new(list, rules.letters, &flags, &set_props);
        let compound_suffix_inner = rules.suffixes.any_next_has(&flags, rules.compound_permit);
        let compound_prefix_inner = rules.prefixes.any_next_has(&flags, rules.compound_permit);
        let compound_prefix_first = !rules.prefixes.affixes.is_empty()
            && (compound_suffix_inner
                || profile.compound_word_has_prefix
                || rules.prefixes.any_next_has(&flags, rules.compound)
                || rules.prefixes.any_next_has(&flags, rules.compound_first));
        let compound_suffix_last = !rules.suffixes.affixes.is_empty()
            && (compound_prefix_inner
                || profile.compound_word_has_suffix
                || rules.suffixes.any_next_has(&flags, rules.compound)
                || rules.suffixes.any_next_has(&flags, rules.compound_last));
        let homonyms = profile.max_homonyms.max(1);
        let max_suffix_effort = rules.suffixes.init_suffix_effort(homonyms);
        let hints = Hints {
            profile,
            compound_suffix_inner,
            compound_prefix_inner,
            compound_prefix_first,
            compound_suffix_last,
            max_suffix_effort,
        };
        Some(Self {
            rules,
            words,
            flags,
            hints,
        })
    }

    pub fn word_count(&self) -> usize {
        self.words.len()
    }
}

fn scan_field(bytes: &[u8], minimum: u8) -> (usize, bool) {
    const HIGH: u64 = 0x8080_8080_8080_8080;
    let mut skipped = 0;
    let mut high = 0;
    for block in bytes.as_chunks::<8>().0 {
        let value = u64::from_le_bytes(*block);
        let above = (value | HIGH) - u64::from_le_bytes([minimum; 8]);
        let stop = !(above | value) & HIGH;
        if stop != 0 {
            let count = stop.trailing_zeros() as usize / 8;
            high |= value & ((1u64 << (count * 8)) - 1);
            return (skipped + count, high & HIGH != 0);
        }
        high |= value;
        skipped += 8;
    }
    (skipped, high & HIGH != 0)
}

fn add<'a>(
    source: &'a [u8],
    start: usize,
    no_ignored: bool,
    reading: &mut Reading<'a>,
    words: &mut WordList,
    word: &mut Vec<u16>,
) -> Option<usize> {
    let (skip, mut non_ascii) = scan_field(&source[start..], b'\\' + 1);
    let mut at = start + skip;
    let mut slash = None;
    let mut is_escaped = false;
    let mut has_upper = false;
    while at < source.len() {
        let byte = source[at];
        if byte > 0x2F && byte != 0x5C {
            non_ascii |= !byte.is_ascii();
            if byte <= b'Z' {
                has_upper = true;
            }
            at += 1;
            continue;
        }
        if is_end(byte) || byte == b'\t' {
            break;
        }
        if byte == b' ' {
            let next = source[at..]
                .iter()
                .position(|&byte| byte != b' ')
                .map_or(source.len(), |offset| at + offset);
            if is_field(&source[next..]) {
                break;
            }
            at = next;
            continue;
        }
        if byte == b'\\' {
            is_escaped = true;
            at += 1;
            continue;
        }
        if byte == b'/' && at > start && source[at - 1] != b'\\' {
            slash = Some(at);
            at += 1;
            at += scan_field(&source[at..], b' ' + 1).0;
            while at < source.len() {
                let flag_byte = source[at];
                if is_end(flag_byte) || flag_byte == b'\t' || flag_byte == b' ' {
                    break;
                }
                at += 1;
            }
            break;
        }
        at += 1;
    }
    let end = at;
    while at < source.len() && !is_end(source[at]) {
        at += 1;
    }
    let mut last = slash.unwrap_or(end);
    while last > start && source[last - 1] == b' ' {
        last -= 1;
    }
    if last == start {
        return Some(at);
    }
    let slice = &source[start..last];
    if !is_escaped && !non_ascii && no_ignored {
        if slice.len() > LONGEST_WORD {
            return Some(at);
        }
        let set = match slash {
            Some(slash) => reading.sets.set(&source[slash + 1..end])?,
            None => flags::NONE,
        };
        let hidden = reading.sets.is_hidden(set);
        let lower_table = reading.rules.letters.lower_table();
        if !has_upper && end == at {
            return words
                .push_bytes(slice, set, hidden, lower_table)
                .then_some(at);
        }
        word.clear();
        word.extend(slice.iter().map(|&byte| u16::from(byte)));
        if !words.push_bytes(slice, set, hidden, lower_table) {
            return None;
        }
        if end < at {
            learn_fields(&source[end..at], word, reading);
        }
        if has_upper {
            let letters = reading.rules.letters;
            let is_cased = match letters.shape(word) {
                Shape::Mixed | Shape::MixedTitle => true,
                Shape::Upper => set != flags::NONE,
                Shape::Lower | Shape::Title => false,
            };
            if is_cased
                && (reading.rules.forbidden == 0
                    || reading
                        .sets
                        .flags(set)
                        .binary_search(&reading.rules.forbidden)
                        .is_err())
            {
                let hidden_set = reading.sets.adding(HIDDEN, set)?;
                if !words.push(
                    &letters.title(&letters.lowered(word)),
                    hidden_set,
                    true,
                    letters,
                ) {
                    return None;
                }
            }
        }
        return Some(at);
    }
    if no_ignored && slice.len() > LONGEST_WORD * 8 {
        return Some(at);
    }
    if slice.len() > LONGEST_WORD * 8 {
        if !read_long(reading, slice, is_escaped, word) {
            return Some(at);
        }
    } else if is_escaped {
        reading.read(&unescaped(slice), word);
    } else {
        reading.read(slice, word);
    }
    if word.is_empty() || word.len() > LONGEST_WORD {
        return Some(at);
    }
    let set = match slash {
        Some(slash) => reading.sets.set(&source[slash + 1..end])?,
        None => flags::NONE,
    };
    let letters = reading.rules.letters;
    let hidden = reading.sets.is_hidden(set);
    if !words.push(word, set, hidden, letters) {
        return None;
    }
    if end < at {
        learn_fields(&source[end..at], word, reading);
    }
    let is_cased = match letters.shape(word) {
        Shape::Mixed | Shape::MixedTitle => true,
        Shape::Upper => set != flags::NONE,
        Shape::Lower | Shape::Title => false,
    };
    if is_cased && !reading.sets.flags(set).contains(&reading.rules.forbidden) {
        let hidden_set = reading.sets.adding(HIDDEN, set)?;
        if !words.push(
            &letters.title(&letters.lowered(word)),
            hidden_set,
            true,
            letters,
        ) {
            return None;
        }
    }
    Some(at)
}

fn read_long(reading: &Reading<'_>, slice: &[u8], is_escaped: bool, word: &mut Vec<u16>) -> bool {
    word.clear();
    let mut escaped = Vec::new();
    let mut rest = slice;
    while !rest.is_empty() {
        let mut take = rest.len().min(512);
        if take < rest.len() {
            let mut back = 0;
            while take > 1 && back < 3 && rest[take] & 0xC0 == 0x80 {
                take -= 1;
                back += 1;
            }
            if is_escaped && take > 1 && rest[take - 1] == b'\\' && rest[take] == b'/' {
                take -= 1;
            }
        }
        let part = &rest[..take];
        rest = &rest[take..];
        let before = word.len();
        if is_escaped {
            escaped.clear();
            for &byte in part {
                if byte == b'/' && escaped.last() == Some(&b'\\') {
                    escaped.pop();
                }
                escaped.push(byte);
            }
            reading.encoding.append(&escaped, word);
        } else {
            reading.encoding.append(part, word);
        }
        let ignored = &reading.rules.ignored;
        let mut write = before;
        for read in before..word.len() {
            let letter = word[read];
            if !ignored.contains(letter) {
                word[write] = letter;
                write += 1;
            }
        }
        word.truncate(write);
        if word.len() > LONGEST_WORD {
            return false;
        }
    }
    true
}

fn learn_fields(fields: &[u8], word: &[u16], reading: &mut Reading<'_>) {
    if reading.rules.replacements.len() >= LARGEST_TABLE {
        return;
    }
    for field in fields.split(|&byte| is_space(byte)) {
        if let Some(sound) = field.strip_prefix(b"ph:")
            && sound.len() <= LONGEST_PHONETIC
        {
            learn(&reading.encoding.letters(sound), word, &mut reading.rules);
        }
    }
}

fn learn(sound: &[u16], word: &[u16], rules: &mut Rules) {
    if sound.is_empty() || rules.replacements.len() >= LARGEST_TABLE {
        return;
    }
    let arrow = sound.windows(2).position(|pair| pair == [0x2D, 0x3E]);
    match (arrow, sound) {
        (Some(arrow), _) if arrow > 0 => {
            rules.add_replacement(&sound[..arrow], &sound[arrow + 2..]);
        }
        (_, [start @ .., _, 0x2A]) if !start.is_empty() && word.len() > 1 => {
            rules.add_replacement(start, &word[..word.len() - 1]);
        }
        _ => rules.add_replacement(sound, word),
    }
}

fn is_field(text: &[u8]) -> bool {
    matches!(text, [b'a'..=b'z', b'a'..=b'z', b':', byte, ..] if !is_end(*byte))
}

#[test]
fn scan_field_stops_at_delimiters_and_tracks_non_ascii_bytes() {
    for minimum in [b'\\' + 1, b' ' + 1] {
        let mut bytes = [b'a'; 16];
        for i in 0..bytes.len() {
            for byte in 0..=u8::MAX {
                bytes[i] = byte;
                let end = if byte >= minimum { bytes.len() } else { i };
                assert_eq!(scan_field(&bytes, minimum), (end, byte >= 128));
            }
            bytes[i] = b'a';
        }
    }
}
