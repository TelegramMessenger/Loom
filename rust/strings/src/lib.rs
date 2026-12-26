#![forbid(unsafe_code)]

use std::borrow::Cow;
use std::cmp::Ordering;

const CLASSES: &[[u8; 5]] = include_bytes!("../unicode/classes.bin").as_chunks().0;
const INDEXES: &[[u8; 7]] = include_bytes!("../unicode/indexes.bin").as_chunks().0;
const VALUES: &[[u8; 4]] = include_bytes!("../unicode/values.bin").as_chunks().0;
const PAIRS: &[[u8; 12]] = include_bytes!("../unicode/pairs.bin").as_chunks().0;
const CHANGING: &[[u8; 4]] = include_bytes!("../unicode/changing.bin").as_chunks().0;
const FIRST_CHANGING: char = '\u{300}';

pub fn canonical(text: &str) -> Cow<'_, str> {
    if text.chars().all(stands_alone) { Cow::Borrowed(text) } else { Cow::Owned(composed(text)) }
}

pub fn equal(a: &str, b: &str) -> bool {
    match difference(a, b) {
        None => a.len() == b.len(),
        Some((a, b)) => !diverged(a, b) && composed(a) == composed(b),
    }
}

pub fn less(a: &str, b: &str) -> bool {
    let shorter = a.len() < b.len();
    let Some((a, b)) = difference(a, b) else { return shorter };
    if diverged(a, b) {
        return a < b;
    }
    let (a, b) = (composed(a), composed(b));
    if a.starts_with(&b) || b.starts_with(&a) { a != b && shorter } else { a < b }
}

pub fn order(a: &str, b: &str) -> Ordering {
    canonical(a).cmp(&canonical(b))
}

fn difference<'a>(a: &'a str, b: &'a str) -> Option<(&'a str, &'a str)> {
    if a == b {
        return None;
    }
    let same = a.as_bytes().chunks(16).zip(b.as_bytes().chunks(16)).take_while(|(a, b)| a == b).count() * 16;
    let rest = a.as_bytes().get(same..)?.iter().zip(b.as_bytes().get(same..)?);
    let mut place = same + { rest }.position(|(a, b)| a != b)?;
    while !a.is_char_boundary(place) {
        place -= 1;
    }
    if !diverged(&a[place..], &b[place..]) {
        place = a[..place].char_indices().rfind(|&(_, c)| stands_alone(c)).map_or(0, |(place, _)| place);
    }
    Some((&a[place..], &b[place..]))
}

fn diverged(a: &str, b: &str) -> bool {
    a.chars().next() != b.chars().next() && [a, b].iter().all(|text| text.chars().take(2).all(stands_alone))
}

fn stands_alone(c: char) -> bool {
    c < FIRST_CHANGING || CHANGING.partition_point(|&edge| u32::from_le_bytes(edge) <= u32::from(c)) % 2 == 0
}

fn row<const N: usize>(rows: &'static [[u8; N]], scalar: u32) -> Option<&'static [u8; N]> {
    rows.binary_search_by_key(&scalar, |row| u32::from_le_bytes([row[0], row[1], row[2], row[3]]))
        .ok()
        .map(|i| &rows[i])
}

fn combining_class(scalar: u32) -> u8 {
    if scalar < u32::from(FIRST_CHANGING) { 0 } else { row(CLASSES, scalar).map_or(0, |row| row[4]) }
}

fn decompose(scalar: u32, mut append: impl FnMut(u32)) {
    if let Some(syllable) = scalar.checked_sub(0xac00).filter(|&syllable| syllable < 11172) {
        append(0x1100 + syllable / 588);
        append(0x1161 + syllable / 28 % 21);
        if syllable % 28 != 0 {
            append(0x11a7 + syllable % 28);
        }
    } else if let Some(row) = row(INDEXES, scalar) {
        let start = usize::from(u16::from_le_bytes([row[4], row[5]]));
        VALUES[start..][..usize::from(row[6])].iter().for_each(|&value| append(u32::from_le_bytes(value)));
    } else {
        append(scalar);
    }
}

fn compose(first: u32, second: u32) -> Option<u32> {
    match (first, second) {
        (0x1100..0x1113, 0x1161..0x1176) => Some(0xac00 + ((first - 0x1100) * 21 + second - 0x1161) * 28),
        (0xac00..0xd7a4, 0x11a8..0x11c3) if (first - 0xac00).is_multiple_of(28) => Some(first + second - 0x11a7),
        _ => {
            let word = |row: &[u8; 12], i: usize| u32::from_le_bytes([row[i], row[i + 1], row[i + 2], row[i + 3]]);
            let place = PAIRS.binary_search_by_key(&(first, second), |row| (word(row, 0), word(row, 4))).ok()?;
            Some(word(&PAIRS[place], 8))
        }
    }
}

#[derive(Default)]
struct Composer {
    text: String,
    starter: Option<u32>,
    marks: Vec<(u32, u8)>,
}

impl Composer {
    fn push(&mut self, scalar: u32) {
        self.text.extend(char::from_u32(scalar));
    }

    fn add_pair(&mut self, letter: &str) -> bool {
        let mut scalars = letter.chars().map(u32::from);
        let (Some(first), Some(second), None) = (scalars.next(), scalars.next(), scalars.next()) else { return false };
        let Some(whole) = compose(first, second) else { return false };
        let simple = first < 0xc0 || row(INDEXES, first).is_none();
        if simple {
            self.push(whole);
        }
        simple
    }

    fn flush(&mut self) {
        if let Some(starter) = self.starter.take() {
            self.push(starter);
        }
        for i in 0..self.marks.len() {
            self.push(self.marks[i].0);
        }
        self.marks.clear();
    }

    fn add(&mut self, scalar: u32, class: u8) {
        let Some(starter) = self.starter else {
            if class == 0 {
                self.starter = Some(scalar)
            } else {
                self.push(scalar)
            }
            return;
        };
        let reachable = self.marks.last().is_none_or(|&(_, last)| last < class);
        if let Some(composed) = reachable.then(|| compose(starter, scalar)).flatten() {
            self.starter = Some(composed);
        } else if class == 0 {
            self.flush();
            self.starter = Some(scalar);
        } else {
            self.marks.push((scalar, class));
        }
    }
}

fn composed(text: &str) -> String {
    let mut composer = Composer { text: String::with_capacity(text.len()), ..Composer::default() };
    let mut segment = Vec::new();
    let (mut copied, mut last) = (0, 0);
    let mut letters = text.char_indices().peekable();
    while let Some((place, c)) = letters.next() {
        if stands_alone(c) {
            last = place;
            continue;
        }
        while letters.next_if(|&(_, c)| !stands_alone(c)).is_some() {}
        let end = letters.peek().map_or(text.len(), |&(place, _)| place);
        composer.text.push_str(&text[copied..last]);
        if !composer.add_pair(&text[last..end]) {
            for scalar in text[last..end].chars().map(u32::from) {
                if combining_class(scalar) == 0 {
                    emit(&mut segment, &mut composer);
                }
                decompose(scalar, |part| segment.push((part, combining_class(part))));
            }
            emit(&mut segment, &mut composer);
            composer.flush();
        }
        (copied, last) = (end, end);
    }
    composer.text.push_str(&text[copied..]);
    composer.text
}

fn emit(segment: &mut Vec<(u32, u8)>, composer: &mut Composer) {
    segment.sort_by_key(|&(_, class)| class);
    segment.drain(..).for_each(|(scalar, class)| composer.add(scalar, class));
}
