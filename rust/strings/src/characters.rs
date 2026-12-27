const EDGES: &[[u8; 4]] = include_bytes!("../unicode/characters.bin").as_chunks().0;

#[derive(Clone, Copy, PartialEq)]
enum Class {
    Other,
    Control,
    Mark,
    Spacing,
    Prepending,
    Picture,
    Consonant,
}

static FREQUENT: [Class; 0x3400] = {
    let mut classes = [Class::Other; 0x3400];
    let mut edge = 0;
    while edge + 1 < EDGES.len() {
        let mut at = u32::from_le_bytes(EDGES[edge]) >> 3;
        while at < u32::from_le_bytes(EDGES[edge + 1]) >> 3 && at < 0x3400 {
            classes[at as usize] = Class::of(EDGES[edge]);
            at += 1;
        }
        edge += 1;
    }
    classes
};

impl Class {
    const fn of(edge: [u8; 4]) -> Self {
        match edge[0] & 7 {
            1 => Self::Control,
            2 => Self::Mark,
            3 => Self::Spacing,
            4 => Self::Prepending,
            5 => Self::Picture,
            6 => Self::Consonant,
            _ => Self::Other,
        }
    }
}

#[inline]
fn class(c: char) -> Class {
    let value = u32::from(c);
    match FREQUENT.get(value as usize) {
        Some(class) => *class,
        None if matches!(value, 0x3400..0xa66f | 0xac00..0xd7a4) => Class::Other,
        None => {
            let after = EDGES.partition_point(|edge| u32::from_le_bytes(*edge) >> 3 <= value);
            Class::of(EDGES[after - 1])
        }
    }
}

fn joins_syllable(before: char, after: char) -> bool {
    let is_leading = |c| matches!(c, '\u{1100}'..='\u{115f}' | '\u{a960}'..='\u{a97c}');
    let is_vowel = |c| matches!(c, '\u{1160}'..='\u{11a7}' | '\u{d7b0}'..='\u{d7c6}');
    let is_trailing = |c| matches!(c, '\u{11a8}'..='\u{11ff}' | '\u{d7cb}'..='\u{d7fb}');
    let is_whole = |c| matches!(c, '\u{ac00}'..='\u{d7a3}');
    let is_open = |c| is_whole(c) && (u32::from(c) - 0xac00).is_multiple_of(28);
    match after {
        ..'\u{1100}' => false,
        _ if is_leading(after) || is_whole(after) => is_leading(before),
        _ if is_vowel(after) => is_leading(before) || is_vowel(before) || is_open(before),
        _ if is_trailing(after) => is_vowel(before) || is_trailing(before) || is_whole(before),
        _ => false,
    }
}

fn is_flag(c: char) -> bool {
    matches!(c, '\u{1f1e6}'..='\u{1f1ff}')
}

fn is_linker(c: char) -> bool {
    matches!(c, '\u{94d}' | '\u{9cd}' | '\u{acd}' | '\u{b4d}' | '\u{c4d}' | '\u{d4d}')
}

pub fn splits_between(before: char, after: char) -> bool {
    match (class(before), class(after)) {
        (Class::Control, _) | (_, Class::Control) => before != '\r' || after != '\n',
        (_, Class::Mark | Class::Spacing) | (Class::Prepending, _) => false,
        (_, Class::Picture) => before != '\u{200d}',
        (kind, Class::Consonant) => kind != Class::Mark,
        _ => !is_flag(after) && !joins_syllable(before, after),
    }
}

#[inline]
pub fn character_length(text: &str) -> usize {
    match text.as_bytes() {
        [first, second, ..] if first.is_ascii() && second.is_ascii() => {
            1 + usize::from(*first == b'\r' && *second == b'\n')
        }
        _ => long_character_length(text),
    }
}

fn long_character_length(text: &str) -> usize {
    let mut letters = text.char_indices();
    let Some((_, mut before)) = letters.next() else { return 0 };
    let mut kind = class(before);
    let mut has_picture = kind == Class::Picture;
    let mut has_consonant = kind == Class::Consonant;
    let mut is_linked = false;
    let mut is_half_flag = is_flag(before);
    for (at, c) in letters {
        let next = class(c);
        let joins = match (kind, next) {
            (Class::Control, _) | (_, Class::Control) => before == '\r' && c == '\n',
            (_, Class::Mark | Class::Spacing) | (Class::Prepending, _) => true,
            (_, Class::Picture) if before == '\u{200d}' => has_picture,
            (_, Class::Consonant) => is_linked,
            _ => is_half_flag && is_flag(c) || joins_syllable(before, c),
        };
        if !joins {
            return at;
        }
        is_half_flag = is_flag(c) && !is_half_flag;
        has_picture = next == Class::Picture || has_picture && next == Class::Mark && before != '\u{200d}';
        has_consonant = next == Class::Consonant || has_consonant && next == Class::Mark && c != '\u{200c}';
        is_linked = has_consonant && next == Class::Mark && (is_linked || is_linker(c));
        (before, kind) = (c, next);
    }
    text.len()
}

pub fn characters(text: &str) -> impl Iterator<Item = &str> {
    let mut rest = text;
    std::iter::from_fn(move || {
        let (first, after) = rest.split_at(character_length(rest));
        rest = after;
        (!first.is_empty()).then_some(first)
    })
}
