use crate::{
    affixes::{self, AffixList, AffixTree},
    conversion::Conversion,
    encoding::Encoding,
    flags::{FlagSets, Kind, number},
    letters::{LetterSet, Letters},
    tables::{Relations, Replacement, Replacements},
};
use std::collections::HashMap;

pub(crate) const LARGEST_TABLE: usize = 65_536;
const LARGEST_LIST: usize = 1_024;
const LONGEST_LINE: usize = 512;
const LARGEST_AFFIXES: usize = 400_000;
const MOST_FIELDS: usize = 5;
const MOST_BREAKS: usize = 64;
const MOST_RELATED: usize = 64;
const MOST_STEPS: usize = 32;

pub(crate) struct Seam {
    pub(crate) end: Vec<u16>,
    pub(crate) end_flag: u16,
    pub(crate) start: Vec<u16>,
    pub(crate) start_flag: u16,
    pub(crate) is_plain_stem: bool,
    pub(crate) is_joined: bool,
}

pub(crate) struct Step {
    pub(crate) flag: u16,
    pub(crate) is_optional: bool,
    pub(crate) repeats: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum BreakPlace {
    Start,
    Middle,
    End,
}

pub(crate) struct Break {
    pub(crate) letters: Vec<u16>,
    pub(crate) place: BreakPlace,
}

pub(crate) struct Rules {
    pub(crate) letters: &'static Letters,
    pub(crate) prefixes: AffixTree,
    pub(crate) suffixes: AffixTree,
    pub(crate) ignored: LetterSet,
    pub(crate) input: Conversion,
    pub(crate) output: Conversion,
    pub(crate) replacements: Replacements,
    pub(crate) related: Relations,
    pub(crate) tried: Vec<u16>,
    pub(crate) keys: Vec<u16>,
    pub(crate) breaks: Vec<Break>,
    pub(crate) forbidden: u16,
    pub(crate) no_suggest: u16,
    pub(crate) substandard: u16,
    pub(crate) warned: u16,
    pub(crate) forbids_warned: bool,
    pub(crate) needs_affix: u16,
    pub(crate) keeps_case: u16,
    pub(crate) circumfix: u16,
    pub(crate) strips_fully: bool,
    pub(crate) checks_sharps: bool,
    pub(crate) splits: bool,
    pub(crate) similar: usize,
    pub(crate) compound: u16,
    pub(crate) compound_first: u16,
    pub(crate) compound_middle: u16,
    pub(crate) compound_last: u16,
    pub(crate) only_in_compound: u16,
    pub(crate) compound_permit: u16,
    pub(crate) compound_forbid: u16,
    pub(crate) compound_root: u16,
    pub(crate) forces_capital: u16,
    pub(crate) compound_least: usize,
    pub(crate) compound_words: usize,
    pub(crate) syllables: usize,
    pub(crate) vowels: LetterSet,
    pub(crate) forbids_repeated: bool,
    pub(crate) forbids_replaceable: bool,
    pub(crate) forbids_capitals: bool,
    pub(crate) forbids_triple: bool,
    pub(crate) simplifies_triple: bool,
    pub(crate) more_suffixes: bool,
    pub(crate) opens_at_hyphen: bool,
    pub(crate) seams: Vec<Seam>,
    pub(crate) patterns: Vec<Vec<Step>>,
}

impl Rules {
    fn new() -> Self {
        let hyphen = |place| Break {
            letters: vec![0x2D],
            place,
        };
        Self {
            letters: Letters::usual(),
            prefixes: AffixTree::empty(false),
            suffixes: AffixTree::empty(true),
            ignored: LetterSet::default(),
            input: Conversion::default(),
            output: Conversion::default(),
            replacements: Replacements::default(),
            related: Relations::default(),
            tried: Vec::new(),
            keys: Vec::new(),
            breaks: vec![
                hyphen(BreakPlace::Middle),
                hyphen(BreakPlace::Start),
                hyphen(BreakPlace::End),
            ],
            forbidden: 0,
            no_suggest: 0,
            substandard: 0,
            warned: 0,
            forbids_warned: false,
            needs_affix: 0,
            keeps_case: 0,
            circumfix: 0,
            strips_fully: false,
            checks_sharps: false,
            splits: true,
            similar: 4,
            compound: 0,
            compound_first: 0,
            compound_middle: 0,
            compound_last: 0,
            only_in_compound: 0,
            compound_permit: 0,
            compound_forbid: 0,
            compound_root: 0,
            forces_capital: 0,
            compound_least: 3,
            compound_words: 0,
            syllables: 0,
            vowels: LetterSet::default(),
            forbids_repeated: false,
            forbids_replaceable: false,
            forbids_capitals: false,
            forbids_triple: false,
            simplifies_triple: false,
            more_suffixes: false,
            opens_at_hyphen: false,
            seams: Vec::new(),
            patterns: Vec::new(),
        }
    }

    pub(crate) fn joins(&self) -> bool {
        self.compound != 0
            || self.compound_first != 0
            || self.compound_last != 0
            || !self.patterns.is_empty()
    }

    pub(crate) fn ignore(&self, word: &mut Vec<u16>) {
        if !self.ignored.is_empty() {
            word.retain(|&letter| !self.ignored.contains(letter));
        }
    }

    pub(crate) fn add_replacement(&mut self, from: &[u16], to: &[u16]) {
        let (at_start, at_end, from) = anchored(from, 0x5E, 0x24);
        if from.is_empty() || from.len() > affixes::LONGEST || to.len() > affixes::LONGEST {
            return;
        }
        self.replacements.push(Replacement {
            from: from.to_vec(),
            to: spaced(to),
            at_start,
            at_end,
        });
    }
}

fn anchored(from: &[u16], start: u16, end: u16) -> (bool, bool, &[u16]) {
    let at_start = from.len() > 1 && from.first() == Some(&start);
    let at_end = from.len() > 1 && from.last() == Some(&end);
    let from = &from[usize::from(at_start)..from.len() - usize::from(at_end)];
    (at_start, at_end, from)
}

fn spaced(letters: &[u16]) -> Vec<u16> {
    let space = |&letter: &u16| if letter == 0x5F { 0x20 } else { letter };
    letters.iter().map(space).collect()
}

struct Table<'a> {
    name: &'a [u8],
    flag: u16,
    at_end: bool,
    left: usize,
    crosses: bool,
}

pub(crate) struct Reading<'a> {
    pub(crate) rules: Rules,
    pub(crate) encoding: Encoding,
    pub(crate) sets: FlagSets<'a>,
}

impl<'a> Reading<'a> {
    pub(crate) fn new(bytes: &'a [u8]) -> Option<Self> {
        if bytes.len() > crate::dictionary::LARGEST_AFFIX_FILE {
            return None;
        }
        let mut reading = Self {
            rules: Rules::new(),
            encoding: Encoding::latin(),
            sets: FlagSets::new(),
        };
        for line in Lines::new(bytes) {
            if !is_affix(line.fields()[0]) {
                reading.take_head(line.fields())?;
            }
        }
        reading.take_lines(bytes)?;
        Some(reading)
    }

    fn take_head(&mut self, fields: &[&[u8]]) -> Option<()> {
        let &[name, value, ..] = fields else {
            return Some(());
        };
        match name {
            b"SET" => self.encoding = Encoding::named(value)?,
            b"FLAG" if value.eq_ignore_ascii_case(b"long") => self.sets.kind = Kind::Long,
            b"FLAG" if value.eq_ignore_ascii_case(b"num") => self.sets.kind = Kind::Number,
            b"FLAG" if value.eq_ignore_ascii_case(b"utf-8") => self.sets.kind = Kind::Letter,
            b"LANG" => {
                let end = value.iter().position(|byte| matches!(byte, b'_' | b'-'));
                self.rules.letters = match &value[..end.unwrap_or(value.len())] {
                    b"tr" | b"az" | b"crh" => Letters::turkic(),
                    _ => Letters::usual(),
                };
            }
            b"IGNORE" => self.rules.ignored = LetterSet::new(&self.encoding.letters(value)),
            _ => {}
        }
        Some(())
    }

    fn take_lines(&mut self, bytes: &'a [u8]) -> Option<()> {
        let mut seen: HashMap<&[u8], usize> = HashMap::new();
        let mut tables: Vec<Table> = Vec::new();
        let mut numbers = HashMap::new();
        let mut last = 0;
        let (mut strip, mut add) = (Vec::new(), Vec::new());
        let (mut starts, mut ends) = (AffixList::default(), AffixList::default());
        for line in Lines::new(bytes) {
            let fields = line.fields();
            if !is_affix(fields[0]) {
                if is_known_rule(fields[0]) {
                    let count = seen.entry(fields[0]).or_default();
                    if *count < LARGEST_TABLE {
                        *count += 1;
                        let is_first = *count == 1;
                        self.take(fields, is_first)?;
                    }
                }
                continue;
            }
            let &[kind, name, crosses, count, ..] = fields else {
                continue;
            };
            let at_end = kind[0] == b'S';
            let is_same = |table: &Table| table.at_end == at_end && table.name == name;
            if !tables.get(last).is_some_and(is_same) {
                last = *numbers.entry((at_end, name)).or_insert(tables.len());
                if last == tables.len() {
                    tables.push(Table {
                        name,
                        flag: self.sets.flag(name),
                        at_end,
                        left: 0,
                        crosses: false,
                    });
                }
            }
            let table = &mut tables[last];
            if table.left == 0 {
                table.left = number(count).unwrap_or(0);
                table.crosses = crosses[0] == b'Y';
                continue;
            }
            table.left -= 1;
            if starts.len() + ends.len() >= LARGEST_AFFIXES {
                return None;
            }
            let list = if at_end { &mut ends } else { &mut starts };
            self.add_affix(fields, table, &mut strip, &mut add, list)?;
        }
        let mut continued = vec![false; 1 << 16];
        let mut seen_sets = vec![false; self.sets.len()];
        for set in starts.sets().chain(ends.sets()) {
            if set == crate::flags::NONE || seen_sets[set as usize] {
                continue;
            }
            seen_sets[set as usize] = true;
            for &flag in self.sets.flags(set) {
                continued[usize::from(flag)] = true;
            }
        }
        self.rules.prefixes = AffixTree::new(starts, false, &continued, &self.sets);
        self.rules.suffixes = AffixTree::new(ends, true, &continued, &self.sets);
        self.rules.replacements.index();
        Some(())
    }

    pub(crate) fn read(&self, bytes: &[u8], word: &mut Vec<u16>) {
        word.clear();
        self.encoding.append(bytes, word);
        self.rules.ignore(word);
    }

    fn add_affix(
        &mut self,
        fields: &[&'a [u8]],
        table: &Table,
        strip: &mut Vec<u16>,
        add: &mut Vec<u16>,
        list: &mut AffixList<'a>,
    ) -> Option<()> {
        let (text, next) = parts(fields[3]);
        let letters = |text: &'a [u8]| if text == b"0" { &[][..] } else { text };
        self.read(letters(fields[2]), strip);
        self.read(letters(text), add);
        if add.len() > affixes::LONGEST || strip.len() > affixes::LONGEST {
            return Some(());
        }
        let condition = fields.get(4).filter(|field| field[0] != b'#');
        let line = affixes::Line {
            flag: table.flag,
            crosses: table.crosses,
            next: self.sets.set(next)?,
            strip,
            add,
        };
        list.push(line, condition.copied().unwrap_or_default(), &self.encoding);
        Some(())
    }

    fn take(&mut self, fields: &[&'a [u8]], is_first: bool) -> Option<()> {
        let rules = &mut self.rules;
        match fields[0] {
            b"FULLSTRIP" => rules.strips_fully = true,
            b"CHECKSHARPS" => rules.checks_sharps = true,
            b"NOSPLITSUGS" => rules.splits = false,
            b"FORBIDWARN" => rules.forbids_warned = true,
            b"COMPOUNDMORESUFFIXES" => rules.more_suffixes = true,
            b"CHECKCOMPOUNDDUP" => rules.forbids_repeated = true,
            b"CHECKCOMPOUNDREP" => rules.forbids_replaceable = true,
            b"CHECKCOMPOUNDCASE" => rules.forbids_capitals = true,
            b"CHECKCOMPOUNDTRIPLE" => rules.forbids_triple = true,
            b"SIMPLIFIEDTRIPLE" => rules.simplifies_triple = true,
            _ => {}
        }
        let &[name, value, ref more @ ..] = fields else {
            return Some(());
        };
        let letters = |bytes: &[u8]| self.encoding.letters(bytes);
        let line = |bytes: &[u8]| {
            let mut line = letters(bytes);
            line.truncate(LONGEST_LINE);
            line
        };
        let flag = || self.sets.flag(value);
        match name {
            b"LANG" if is_first => {
                rules.opens_at_hyphen = value == b"hu" || value.starts_with(b"hu_");
            }
            b"AF" if !is_first => self.sets.add_alias(value)?,
            b"TRY" => rules.tried = line(value),
            b"KEY" => rules.keys = line(value),
            b"FORBIDDENWORD" => rules.forbidden = flag(),
            b"NOSUGGEST" => rules.no_suggest = flag(),
            b"SUBSTANDARD" => rules.substandard = flag(),
            b"WARN" => rules.warned = flag(),
            b"NEEDAFFIX" | b"PSEUDOROOT" => rules.needs_affix = flag(),
            b"KEEPCASE" => rules.keeps_case = flag(),
            b"CIRCUMFIX" => rules.circumfix = flag(),
            b"COMPOUNDFLAG" => rules.compound = flag(),
            b"COMPOUNDBEGIN" | b"COMPOUNDFIRST" => rules.compound_first = flag(),
            b"COMPOUNDMIDDLE" => rules.compound_middle = flag(),
            b"COMPOUNDEND" | b"COMPOUNDLAST" => rules.compound_last = flag(),
            b"ONLYINCOMPOUND" => rules.only_in_compound = flag(),
            b"COMPOUNDPERMITFLAG" => rules.compound_permit = flag(),
            b"COMPOUNDFORBIDFLAG" => rules.compound_forbid = flag(),
            b"COMPOUNDROOT" => rules.compound_root = flag(),
            b"FORCEUCASE" => rules.forces_capital = flag(),
            b"COMPOUNDMIN" => rules.compound_least = number(value).unwrap_or(3).max(1),
            b"COMPOUNDWORDMAX" => rules.compound_words = number(value).unwrap_or(0),
            b"MAXNGRAMSUGS" => rules.similar = number(value).unwrap_or(4).min(20),
            b"COMPOUNDSYLLABLE" => {
                rules.syllables = number(value).unwrap_or(0);
                if let Some(vowels) = more.first() {
                    rules.vowels = LetterSet::new(&letters(vowels));
                }
            }
            b"BREAK" if is_first => rules.breaks.clear(),
            b"BREAK" if rules.breaks.len() < MOST_BREAKS => {
                rules.breaks.push(broken(&letters(value)));
            }
            b"MAP" if !is_first && rules.related.len() < LARGEST_LIST => {
                rules.related.push(groups(&line(value)));
            }
            b"COMPOUNDRULE" if !is_first && rules.patterns.len() < LARGEST_LIST => {
                rules.patterns.push(steps(&self.sets, value));
            }
            _ => {}
        }
        let (Some(&second), false) = (more.first(), is_first) else {
            return Some(());
        };
        match name {
            b"REP" => rules.add_replacement(&letters(value), &letters(second)),
            b"ICONV" => {
                let entry = self.conversion(value, second);
                self.rules.input.push(entry);
            }
            b"OCONV" => {
                let entry = self.conversion(value, second);
                self.rules.output.push(entry);
            }
            b"CHECKCOMPOUNDPATTERN" if rules.seams.len() < LARGEST_LIST => {
                let seam = self.seam(value, second, more.get(1));
                self.rules.seams.push(seam);
            }
            _ => {}
        }
        Some(())
    }

    fn conversion(&self, from: &[u8], to: &[u8]) -> Replacement {
        let from = self.encoding.letters(from);
        let (at_start, at_end, from) = anchored(&from, 0x5F, 0x5F);
        let to = if to == b"0" { &[] } else { to };
        Replacement {
            from: from.to_vec(),
            to: spaced(&self.encoding.letters(to)),
            at_start,
            at_end,
        }
    }

    fn seam(&self, end: &[u8], start: &[u8], joined: Option<&&[u8]>) -> Seam {
        let ((end, end_flag), (start, start_flag)) = (parts(end), parts(start));
        let is_plain_stem = end == b"0";
        let end = if is_plain_stem { &[] } else { end };
        Seam {
            end: self.encoding.letters(end),
            end_flag: self.sets.flag(end_flag),
            start: self.encoding.letters(start),
            start_flag: self.sets.flag(start_flag),
            is_plain_stem,
            is_joined: joined.is_some_and(|joined| joined[0] != b'#'),
        }
    }
}

fn is_known_rule(name: &[u8]) -> bool {
    matches!(
        name,
        b"FULLSTRIP"
            | b"CHECKSHARPS"
            | b"NOSPLITSUGS"
            | b"FORBIDWARN"
            | b"COMPOUNDMORESUFFIXES"
            | b"CHECKCOMPOUNDDUP"
            | b"CHECKCOMPOUNDREP"
            | b"CHECKCOMPOUNDCASE"
            | b"CHECKCOMPOUNDTRIPLE"
            | b"SIMPLIFIEDTRIPLE"
            | b"LANG"
            | b"AF"
            | b"TRY"
            | b"KEY"
            | b"FORBIDDENWORD"
            | b"NOSUGGEST"
            | b"SUBSTANDARD"
            | b"WARN"
            | b"NEEDAFFIX"
            | b"PSEUDOROOT"
            | b"KEEPCASE"
            | b"CIRCUMFIX"
            | b"COMPOUNDFLAG"
            | b"COMPOUNDBEGIN"
            | b"COMPOUNDFIRST"
            | b"COMPOUNDMIDDLE"
            | b"COMPOUNDEND"
            | b"COMPOUNDLAST"
            | b"ONLYINCOMPOUND"
            | b"COMPOUNDPERMITFLAG"
            | b"COMPOUNDFORBIDFLAG"
            | b"COMPOUNDROOT"
            | b"FORCEUCASE"
            | b"COMPOUNDMIN"
            | b"COMPOUNDWORDMAX"
            | b"MAXNGRAMSUGS"
            | b"COMPOUNDSYLLABLE"
            | b"BREAK"
            | b"MAP"
            | b"COMPOUNDRULE"
            | b"REP"
            | b"ICONV"
            | b"OCONV"
            | b"CHECKCOMPOUNDPATTERN"
    )
}

fn is_affix(name: &[u8]) -> bool {
    matches!(name, b"SFX" | b"PFX")
}

fn parts(field: &[u8]) -> (&[u8], &[u8]) {
    let slash =
        (0..field.len()).find(|&at| field[at] == b'/' && (at == 0 || field[at - 1] != b'\\'));
    slash.map_or((field, &[]), |slash| (&field[..slash], &field[slash + 1..]))
}

fn broken(letters: &[u16]) -> Break {
    let (place, letters) = match letters {
        [0x5E, rest @ ..] if !rest.is_empty() => (BreakPlace::Start, rest),
        [rest @ .., 0x24] if !rest.is_empty() => (BreakPlace::End, rest),
        _ => (BreakPlace::Middle, letters),
    };
    Break {
        letters: letters.to_vec(),
        place,
    }
}

fn groups(letters: &[u16]) -> Vec<Vec<u16>> {
    let mut result = Vec::new();
    let mut at = 0;
    while at < letters.len() {
        let end = if letters[at] == 0x28 {
            letters[at..].iter().position(|&letter| letter == 0x29)
        } else {
            None
        };
        match end {
            Some(end) => {
                result.push(letters[at + 1..at + end].to_vec());
                at += end + 1;
            }
            None => {
                result.push(vec![letters[at]]);
                at += 1;
            }
        }
    }
    result.retain(|group| !group.is_empty());
    result.truncate(MOST_RELATED);
    result
}

fn steps(sets: &FlagSets, bytes: &[u8]) -> Vec<Step> {
    let is_letter = sets.kind == Kind::Letter;
    let units = if is_letter {
        Encoding::Utf8.letters(bytes)
    } else {
        bytes.iter().map(|&byte| byte.into()).collect()
    };
    let mut steps: Vec<Step> = Vec::new();
    let mut at = 0;
    while at < units.len() && steps.len() < MOST_STEPS {
        let unit = units[at];
        if let (0x2A | 0x3F, Some(last)) = (unit, steps.last_mut()) {
            (last.is_optional, last.repeats) = (true, unit == 0x2A);
            at += 1;
            continue;
        }
        let end = if unit == 0x28 {
            units[at..].iter().position(|&letter| letter == 0x29)
        } else {
            None
        };
        let flag = match end {
            Some(end) => {
                let inner = &units[at + 1..at + end];
                at += end;
                if is_letter {
                    inner.first().copied().unwrap_or(0)
                } else {
                    let inner: Vec<_> = inner.iter().map(|&unit| unit as u8).collect();
                    sets.flag(&inner)
                }
            }
            None => unit,
        };
        steps.push(Step {
            flag,
            is_optional: false,
            repeats: false,
        });
        at += 1;
    }
    steps
}

struct Line<'a> {
    list: [&'a [u8]; MOST_FIELDS],
    count: usize,
}

impl<'a> Line<'a> {
    fn fields(&self) -> &[&'a [u8]] {
        &self.list[..self.count]
    }
}

pub(crate) const MARK: [u8; 3] = [0xEF, 0xBB, 0xBF];

pub(crate) fn is_end(byte: u8) -> bool {
    matches!(byte, b'\n' | b'\r')
}

pub(crate) fn is_space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\t')
}

struct Lines<'a> {
    rest: &'a [u8],
}

impl<'a> Lines<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self {
            rest: bytes.strip_prefix(&MARK).unwrap_or(bytes),
        }
    }
}

impl<'a> Iterator for Lines<'a> {
    type Item = Line<'a>;

    fn next(&mut self) -> Option<Line<'a>> {
        while !self.rest.is_empty() {
            let end = self.rest.iter().position(|&byte| is_end(byte));
            let text = &self.rest[..end.unwrap_or(self.rest.len())];
            self.rest = self.rest.get(text.len() + 1..).unwrap_or_default();
            let mut line = Line {
                list: [&[]; MOST_FIELDS],
                count: 0,
            };
            let fields = text.split(|&byte| is_space(byte));
            for (place, field) in line.list.iter_mut().zip(fields.filter(|field| !field.is_empty())) {
                *place = field;
                line.count += 1;
            }
            if line.count > 0 && line.list[0][0] != b'#' {
                return Some(line);
            }
        }
        None
    }
}
