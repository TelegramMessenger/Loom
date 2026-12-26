use crate::letters::{is_digit, is_letter, is_upper};
use std::ops::Range;

const LONGEST_RUN: usize = 256;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Script {
    Latin,
    Greek,
    Cyrillic,
    Armenian,
    Hebrew,
    Arabic,
    Devanagari,
    Bengali,
    Gurmukhi,
    Gujarati,
    Tamil,
    Telugu,
    Kannada,
    Malayalam,
    Sinhala,
    Georgian,
    Hangul,
}

impl Script {
    pub fn of(letter: u16) -> Option<Self> {
        Some(match letter {
            0x41..=0x5A | 0x61..=0x7A | 0xAA | 0xBA => Self::Latin,
            0xC0..=0xD6 | 0xD8..=0xF6 | 0xF8..=0x2AF => Self::Latin,
            0x1E00..=0x1EFF | 0xFB00..=0xFB06 => Self::Latin,
            0x370..=0x3FF | 0x1F00..=0x1FFF => Self::Greek,
            0x400..=0x52F | 0x1C80..=0x1C8F | 0x2DE0..=0x2DFF | 0xA640..=0xA69F => Self::Cyrillic,
            0x530..=0x58F => Self::Armenian,
            0x590..=0x5FF => Self::Hebrew,
            0x600..=0x6FF | 0x750..=0x77F | 0x8A0..=0x8FF => Self::Arabic,
            0xFB50..=0xFDFF | 0xFE70..=0xFEFC => Self::Arabic,
            0x900..=0x97F => Self::Devanagari,
            0x980..=0x9FF => Self::Bengali,
            0xA00..=0xA7F => Self::Gurmukhi,
            0xA80..=0xAFF => Self::Gujarati,
            0xB80..=0xBFF => Self::Tamil,
            0xC00..=0xC7F => Self::Telugu,
            0xC80..=0xCFF => Self::Kannada,
            0xD00..=0xD7F => Self::Malayalam,
            0xD80..=0xDFF => Self::Sinhala,
            0x10A0..=0x10FF | 0x1C90..=0x1CBF => Self::Georgian,
            0x1100..=0x11FF | 0x3130..=0x318F | 0xAC00..=0xD7AF => Self::Hangul,
            _ => return None,
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Word {
    pub range: Range<usize>,
    pub script: Script,
    pub parts: Vec<Word>,
}

pub fn words(letters: &[u16], range: Range<usize>) -> Vec<Word> {
    let end = range.end.min(letters.len());
    let mut result = Vec::new();
    let mut at = range.start.min(end);
    while at < end {
        let length = letters[at..end]
            .iter()
            .position(|&letter| is_space(letter))
            .unwrap_or(end - at);
        let run = at..at + length;
        if length > 0 && length <= LONGEST_RUN && !is_address(&letters[run.clone()]) {
            gather(letters, run, &mut result);
        }
        at += length + 1;
    }
    result
}

pub(crate) fn is_space(letter: u16) -> bool {
    matches!(
        letter,
        0x09..=0x0D
            | 0x20
            | 0x85
            | 0xA0
            | 0x1680
            | 0x2000..=0x200A
            | 0x2028
            | 0x2029
            | 0x202F
            | 0x205F
            | 0x3000
    )
}

fn is_address(run: &[u16]) -> bool {
    let mut slashes = 0;
    for (at, letter) in run.iter().enumerate() {
        match letter {
            0x40 | 0x23 | 0x5C => return true,
            0x2F => {
                slashes += 1;
                let is_path = run[..at].iter().all(|letter| matches!(letter, 0x2E | 0x7E));
                if is_path || slashes > 1 || run.get(at + 1) == Some(&0x2F) {
                    return true;
                }
            }
            0x2E => {
                let Some(&next) = run.get(at + 1) else {
                    continue;
                };
                let Some(&before) = at.checked_sub(1).and_then(|before| run.get(before)) else {
                    continue;
                };
                let starts_sentence =
                    is_upper(next) && !is_upper(before) && at > 1 && run.len() - at > 2;
                if is_letter(before) && is_letter(next) && !starts_sentence {
                    return true;
                }
            }
            _ => {}
        }
    }
    false
}

fn is_joiner(letter: u16) -> bool {
    matches!(
        letter,
        0x27 | 0x2019 | 0x2D | 0x2011 | 0xAD | 0x200C | 0x200D
    )
}

fn is_hyphen(letter: u16) -> bool {
    matches!(letter, 0x2D | 0x2011)
}

fn is_code(letter: u16) -> bool {
    is_digit(letter) || letter == 0x5F
}

fn gather(letters: &[u16], run: Range<usize>, result: &mut Vec<Word>) {
    let mut at = run.start;
    while at < run.end {
        if !is_letter(letters[at]) {
            at += 1;
            continue;
        }
        let start = at;
        while at < run.end
            && (is_letter(letters[at])
                || is_joiner(letters[at]) && at + 1 < run.end && is_letter(letters[at + 1]))
        {
            at += 1;
        }
        let touches = start > run.start && is_code(letters[start - 1])
            || at < run.end && is_code(letters[at]);
        let Some(script) = script(&letters[start..at]).filter(|_| !touches) else {
            continue;
        };
        let mut parts = Vec::new();
        let mut first = start;
        for part in letters[start..at].split(|&letter| is_hyphen(letter)) {
            let end = first + part.len();
            if !part.is_empty() {
                parts.push(Word {
                    range: first..end,
                    script,
                    parts: Vec::new(),
                });
            }
            first = end + 1;
        }
        if parts.len() < 2 {
            parts.clear();
        }
        result.push(Word {
            range: start..at,
            script,
            parts,
        });
    }
}

fn script(word: &[u16]) -> Option<Script> {
    let mut result = None;
    let (mut letters, mut capitals) = (0, 0);
    for &letter in word.iter().filter(|&&letter| !is_joiner(letter)) {
        letters += 1;
        capitals += usize::from(is_upper(letter));
        match Script::of(letter) {
            None if (0x300..=0x36F).contains(&letter) => {}
            None => return None,
            script if result.is_some() && result != script => return None,
            script => result = script,
        }
    }
    result.filter(|_| letters > 1 && (capitals < letters || letters > 5))
}
