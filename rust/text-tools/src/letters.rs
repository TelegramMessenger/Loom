use crate::unicode;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::ops::Range;

const JOINER: u16 = 0x200D;
const HINTS: [usize; 12] = [2, 3, 4, 4, 4, 4, 4, 2, 2, 2, 2, 4];

pub(crate) struct Letters<'a> {
    pub(crate) units: &'a [u16],
    flags: Cell<(usize, usize)>,
    marks: Cell<(usize, usize)>,
    accents: Cell<(usize, usize)>,
    syllables: Cell<(usize, usize)>,
    chains: RefCell<HashMap<usize, usize>>,
}

impl<'a> Letters<'a> {
    pub(crate) fn new(units: &'a [u16]) -> Self {
        Self {
            units,
            flags: Cell::default(),
            marks: Cell::default(),
            accents: Cell::default(),
            syllables: Cell::default(),
            chains: RefCell::default(),
        }
    }

    pub(crate) fn at(&self, index: usize) -> Range<usize> {
        let mut found = self.composed(index);
        self.join_letters(&mut found);
        self.add_hint(&mut found);
        self.join_flags(&mut found);
        if let Some(pictures) = self.pictures(found.start)
            && pictures.start <= found.start
            && pictures.end >= found.end
        {
            found = pictures;
        }
        if self.unit(found.end) == JOINER {
            found.end += 1;
        }
        found
    }

    pub(crate) fn scalar(&self, at: usize) -> (char, Range<usize>) {
        let unit = self.unit(at);
        if unit & 0xF800 != 0xD800 {
            return (char::from_u32(unit.into()).unwrap_or_default(), at..at + 1);
        }
        let start = if unit & 0xFC00 == 0xDC00 && at > 0 && self.unit(at - 1) & 0xFC00 == 0xD800 { at - 1 } else { at };
        match char::decode_utf16([self.unit(start), self.unit(start + 1)]).next() {
            Some(Ok(letter)) => (letter, start..start + 2),
            _ => ('\u{FFFD}', at..at + 1),
        }
    }

    fn unit(&self, at: usize) -> u16 {
        self.units.get(at).copied().unwrap_or(0)
    }

    fn before(&self, at: usize) -> usize {
        self.scalar(at - 1).1.start
    }

    fn end_while(&self, mut at: usize, joins: impl Fn(&Self, usize) -> bool) -> usize {
        while at < self.units.len() && joins(self, at) {
            at = self.scalar(at).1.end;
        }
        at
    }

    fn start_of_run(&self, known: &Cell<(usize, usize)>, at: usize, joins: impl Fn(&Self, usize) -> bool) -> usize {
        let (mut start, end) = known.get();
        if !(start..end).contains(&at) {
            start = at;
            while start > 0 && joins(self, self.before(start)) {
                start = self.before(start);
            }
            known.set((start, self.end_while(at, joins)));
        }
        start
    }

    fn composed(&self, index: usize) -> Range<usize> {
        let (mut letter, mut found) = self.scalar(index);
        while found.start > 0 && unicode::extends(letter.into()) {
            let (before, range) = self.scalar(found.start - 1);
            (letter, found.start) = (before, range.start);
        }
        self.join_syllables(letter, &mut found);
        let (start, end) = self.accents.get();
        if (start..end).contains(&found.end) {
            found.end = end;
        } else {
            let start = found.end;
            found.end = self.end_while(start, |letters, at| unicode::extends(letters.scalar(at).0.into()));
            self.accents.set((start, found.end));
        }
        found
    }

    fn join_syllables(&self, letter: char, found: &mut Range<usize>) {
        let kind = |unit: u32| match unit {
            0x1100..=0x115F => 1,
            0x1160..=0x11A2 => 2,
            0x11A3..=0x11A7 => 3,
            0x11A8..=0x11F9 => 4,
            0xAC00..=0xD7AF if (unit - 0xAC00).is_multiple_of(28) => 5,
            0xAC00..=0xD7AF => 6,
            _ => 0,
        };
        let mut last = kind(letter.into());
        if last == 0 {
            return;
        }
        let mut next = if last == 3 { 2 } else { last };
        while found.start > 0 {
            let before = kind(self.unit(found.start - 1).into());
            match (before, next) {
                (1, 1 | 2 | 5 | 6) | (2 | 5, 2 | 4) | (4 | 6, 4) => next = before,
                (3, 4) => {}
                _ => break,
            }
            found.start -= 1;
        }
        let first = found.end;
        let (start, end) = self.syllables.get();
        let is_run = last == kind(self.unit(first - 1).into());
        loop {
            if (start..end).contains(&found.end) && last == kind(self.unit(found.end - 1).into()) {
                found.end = end;
                break;
            }
            let after = kind(self.unit(found.end).into());
            if !matches!((last, after), (1, 1 | 2 | 3 | 5 | 6) | (2 | 3 | 5, 2..=4) | (4 | 6, 4)) {
                break;
            }
            last = after;
            found.end += 1;
        }
        if is_run && !(start..end).contains(&first) {
            self.syllables.set((first, found.end));
        }
    }

    fn join_letters(&self, found: &mut Range<usize>) {
        let is_letter = |at: usize| unicode::is_joined_letter(self.scalar(at).0);
        if self.unit(found.start) != JOINER && !is_letter(found.start) {
            return;
        }
        let mut at = found.start;
        while at > 1 {
            at -= 1;
            if self.unit(at) == JOINER {
                at -= 1;
            }
            if at == 0 || !unicode::joins_letters(self.unit(at)) {
                break;
            }
            at = self.composed(at - 1).start;
            if self.unit(at) & 0xF800 == 0xD800 || !is_letter(at) {
                break;
            }
            found.start = at;
        }
        let mut passed = Vec::new();
        while found.len() > 1 && found.end < self.units.len() {
            let last = self.unit(found.end - 1);
            if last != JOINER && !unicode::joins_letters(last) {
                break;
            }
            if let Some(&end) = self.chains.borrow().get(&found.end) {
                found.end = end;
                break;
            }
            passed.push(found.end);
            if self.unit(found.end) == JOINER {
                found.end += 1;
            }
            if found.end == self.units.len() || !is_letter(found.end) {
                break;
            }
            found.end = self.composed(found.end).end;
        }
        if !passed.is_empty() {
            self.chains.borrow_mut().extend(passed.into_iter().map(|place| (place, found.end)));
        }
    }

    fn add_hint(&self, found: &mut Range<usize>) {
        for at in found.end.saturating_sub(5)..=found.start {
            let unit = usize::from(self.unit(at));
            if unit & 0xFFF0 != 0xF860 {
                continue;
            }
            let mut end = at + HINTS.get(unit & 0xF).unwrap_or(&0) + 1;
            if end < found.end {
                continue;
            }
            if end <= self.units.len() {
                let mut next = at + 1;
                while next < end {
                    let part = self.composed(next);
                    next = part.end;
                    if next > end {
                        end = part.start;
                        break;
                    }
                }
                *found = at..end.max(at);
            }
            return;
        }
    }

    fn is_flag(&self, at: usize) -> bool {
        self.unit(at) == 0xD83C && matches!(self.unit(at + 1), 0xDDE6..=0xDDFF)
    }

    fn join_flags(&self, found: &mut Range<usize>) {
        if found.len() == 2 && self.is_flag(found.start) {
            let first = self.start_of_run(&self.flags, found.start, Self::is_flag);
            if !(found.start - first).is_multiple_of(4) {
                found.start -= 2;
            } else if self.is_flag(found.end) {
                found.end += 2;
            }
        }
    }

    fn pictures(&self, index: usize) -> Option<Range<usize>> {
        let is_picture = |at: usize| unicode::is_picture(self.scalar(at).0);
        let is_first = |at: usize| unicode::joins_letter_after(self.scalar(at).0);
        let mut start = index;
        if self.joins_picture(index) {
            start = self.start_of_run(&self.marks, index, Self::joins_picture);
            if start == 0 {
                return None;
            }
            start = self.before(start);
        }
        let mut end = self.scalar(start).1.end;
        if is_picture(start) {
            loop {
                let mut at = start;
                if at > 0 && self.unit(at - 1) == JOINER {
                    at -= 1;
                    while at > 0 && self.extends_picture(self.before(at)) {
                        at = self.before(at);
                    }
                }
                if at == start || at == 0 || !is_picture(self.before(at)) {
                    break;
                }
                start = self.before(at);
            }
            if start > 0 && is_first(self.before(start)) {
                start = self.before(start);
            }
        } else if start == index && is_first(start) {
            end = self.next_picture(end)?.0;
        } else {
            return None;
        }
        while let Some((next, true)) = self.next_picture(end) {
            end = next;
        }
        Some(start..self.end_while(end, Self::joins_picture))
    }

    fn next_picture(&self, from: usize) -> Option<(usize, bool)> {
        let mut at = self.end_while(from, Self::extends_picture);
        let is_joined = self.unit(at) == JOINER;
        at += usize::from(is_joined);
        let (letter, range) = self.scalar(at);
        (at < self.units.len() && unicode::is_picture(letter)).then_some((range.end, is_joined))
    }

    fn extends_picture(&self, at: usize) -> bool {
        let letter = self.scalar(at).0;
        unicode::joins_in_search(letter) || unicode::is_private_mark(letter)
    }

    fn joins_picture(&self, at: usize) -> bool {
        let letter = self.scalar(at).0;
        unicode::joins_letter_before(letter) || unicode::is_private_mark(letter)
    }
}
