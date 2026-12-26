#![forbid(unsafe_code)]

mod category;
mod class;
mod exact;
mod pattern;
mod problem;
mod search;
mod sequence;

use class::after;
use exact::Exact;
use pattern::{Assertion, Node, Pattern};
use search::{Scratch, Search};
use sequence::{Exhausted, Sequence};
use std::sync::{Arc, Mutex, PoisonError};

pub use problem::problem;

pub const PATTERN_LIMIT: usize = 128;
pub const INPUT_LIMIT: usize = 4096;
pub const WORK_LIMIT: usize = 65536;
pub const MAX_GROUPS: usize = 8;
pub const MAX_MATCHES: usize = 64;

const SLOTS: usize = 64;
const UNSET: usize = usize::MAX;

#[derive(Clone, Copy)]
struct Match {
    start: usize,
    end: usize,
    group: (usize, usize),
}

fn collect(text: &str, limit: Option<usize>, mut find: impl FnMut(&[u8], usize) -> Option<Match>) -> Vec<&str> {
    let (mut results, mut from) = (Vec::new(), 0);
    while from <= text.len() && results.len() < limit.unwrap_or(1) {
        let Some(found) = find(text.as_bytes(), from) else { break };
        if found.group.0 != UNSET {
            results.push(&text[found.group.0..found.group.1]);
        }
        if limit.is_none() {
            break;
        }
        from = if found.end > found.start { found.end } else { after(text.as_bytes(), found.start) };
    }
    results
}

enum Engine {
    Invalid,
    Sequence(Sequence),
    Search(Search),
    Exact(Exact),
}

struct Program {
    pattern: Box<str>,
    group: Option<usize>,
    groups: usize,
    expanded: usize,
    engine: Engine,
}

impl Program {
    fn new(pattern: &str, group: Option<usize>) -> Program {
        let mut program = Program { pattern: pattern.into(), group, groups: 0, expanded: 0, engine: Engine::Invalid };
        if let Some(parsed) = Pattern::parse(pattern) {
            (program.groups, program.expanded) = (parsed.groups, parsed.expanded);
            let has_empty_loop = parsed.tree.has_empty_loop();
            program.engine = match group {
                Some(group) if has_empty_loop => Engine::Exact(Exact::new(parsed, group)),
                _ => match (!has_empty_loop).then(|| Sequence::new(&parsed, group)).flatten() {
                    Some(sequence) => Engine::Sequence(sequence),
                    None => Engine::Search(Search::new(parsed, group.unwrap_or(0))),
                },
            };
        }
        program
    }

    fn reads(&self, text: &str) -> bool {
        !matches!(self.engine, Engine::Invalid) && (text.len() + 1) * (self.expanded + 1) <= WORK_LIMIT
    }

    fn matches(&self, text: &[u8]) -> bool {
        match &self.engine {
            Engine::Sequence(sequence) => match sequence.find(text, 0, &mut WORK_LIMIT.max(text.len() * 8)) {
                Ok(found) => found.is_some(),
                Err(Exhausted) => {
                    Pattern::parse(&self.pattern).is_some_and(|parsed| Search::new(parsed, 0).matches(text))
                }
            },
            Engine::Search(search) => search.matches(text),
            _ => false,
        }
    }

    fn find_all<'a>(&self, text: &'a str, limit: Option<usize>) -> Vec<&'a str> {
        let group = self.group.unwrap_or(0);
        if group > self.groups {
            return Vec::new();
        }
        let mut is_exhausted = false;
        let mut check = |found: Result<Option<Match>, Exhausted>| {
            is_exhausted = found.is_err();
            found.ok().flatten()
        };
        let results = match &self.engine {
            Engine::Invalid => return Vec::new(),
            Engine::Sequence(sequence) => {
                let mut budget = WORK_LIMIT.max(text.len() * 8);
                collect(text, limit, |bytes, from| check(sequence.find(bytes, from, &mut budget)))
            }
            Engine::Search(search) => {
                let mut scratch = Scratch::default();
                collect(text, limit, |bytes, from| check(search.within_budget(bytes, from, &mut scratch)))
            }
            Engine::Exact(exact) => return exactly(exact, text, limit),
        };
        match is_exhausted.then(|| Pattern::parse(&self.pattern)).flatten() {
            Some(parsed) => exactly(&Exact::new(parsed, group), text, limit),
            None => results,
        }
    }
}

fn exactly<'a>(exact: &Exact, text: &'a str, limit: Option<usize>) -> Vec<&'a str> {
    let mut threads = exact.threads(text.as_bytes());
    collect(text, limit, |bytes, from| exact.find(bytes, from, &mut threads))
}

fn fits(text: &str, pattern: &str) -> bool {
    pattern.len() <= PATTERN_LIMIT && text.len() <= INPUT_LIMIT && (text.len() + 1) * (pattern.len() + 1) <= WORK_LIMIT
}

fn requested(group: i64) -> Option<usize> {
    usize::try_from(group).ok().filter(|&group| group <= MAX_GROUPS)
}

fn cap(limit: i64) -> Option<usize> {
    Some(limit.clamp(1, MAX_MATCHES as i64) as usize)
}

pub fn matches(text: &str, pattern: &str) -> Option<bool> {
    let program = fits(text, pattern).then(|| Program::new(pattern, None))?;
    program.reads(text).then(|| program.matches(text.as_bytes()))
}

pub fn extract<'a>(text: &'a str, pattern: &str, group: i64) -> Option<&'a str> {
    let group = requested(group)?;
    let program = fits(text, pattern).then(|| Program::new(pattern, Some(group)))?;
    program.reads(text).then(|| program.find_all(text, None).pop())?
}

pub fn find_all<'a>(text: &'a str, pattern: &str, limit: i64, group: i64) -> Option<Vec<&'a str>> {
    let group = requested(group)?;
    let program = fits(text, pattern).then(|| Program::new(pattern, Some(group)))?;
    program.reads(text).then(|| program.find_all(text, cap(limit)))
}

pub fn evaluation_cost(input_bytes: usize, pattern: &str) -> usize {
    if input_bytes > INPUT_LIMIT || pattern.len() > PATTERN_LIMIT {
        return 0;
    }
    let counted = if pattern.contains('{') { Pattern::parse(pattern) } else { None };
    let work = (input_bytes + 1) * (counted.map_or(pattern.len(), |parsed| parsed.expanded) + 1);
    if work <= WORK_LIMIT { work } else { 0 }
}

#[derive(Default)]
pub struct Cache {
    programs: Mutex<Vec<Option<Arc<Program>>>>,
}

impl Cache {
    pub fn matches(&self, text: &str, pattern: &str) -> Option<bool> {
        let program = fits(text, pattern).then(|| self.program(pattern, None))?;
        program.reads(text).then(|| program.matches(text.as_bytes()))
    }

    pub fn extract<'a>(&self, text: &'a str, pattern: &str, group: i64) -> Option<&'a str> {
        let group = requested(group)?;
        let program = fits(text, pattern).then(|| self.program(pattern, Some(group)))?;
        program.reads(text).then(|| program.find_all(text, None).pop())?
    }

    pub fn find_all<'a>(&self, text: &'a str, pattern: &str, limit: i64, group: i64) -> Option<Vec<&'a str>> {
        let group = requested(group)?;
        let program = fits(text, pattern).then(|| self.program(pattern, Some(group)))?;
        program.reads(text).then(|| program.find_all(text, cap(limit)))
    }

    fn program(&self, pattern: &str, group: Option<usize>) -> Arc<Program> {
        let start = group.map_or(0, |group| group as u32 + 1);
        let hash = pattern.bytes().fold(start, |hash, byte| (hash ^ u32::from(byte)).wrapping_mul(0x0100_0193));
        let slot = (hash >> 16 ^ hash) as usize % SLOTS;
        let kept = self.programs.lock().unwrap_or_else(PoisonError::into_inner).get(slot).cloned().flatten();
        if let Some(program) = kept.filter(|program| program.group == group && *program.pattern == *pattern) {
            return program;
        }
        let program = Arc::new(Program::new(pattern, group));
        let mut programs = self.programs.lock().unwrap_or_else(PoisonError::into_inner);
        programs.resize(SLOTS, None);
        programs[slot] = Some(program.clone());
        program
    }
}

pub struct Filter {
    search: Search,
    expanded: usize,
}

impl Filter {
    pub fn new(pattern: &str) -> Option<Filter> {
        let mut parsed = Pattern::parse(pattern)?;
        let repeated = Node::Repeat(Box::new(parsed.tree), 0, None);
        parsed.tree = Node::Sequence(vec![Node::Assert(Assertion::Start), repeated, Node::Assert(Assertion::End)]);
        Some(Filter { expanded: parsed.expanded, search: Search::new(parsed, 0) })
    }

    pub fn admits(&self, input_bytes: usize) -> bool {
        input_bytes <= INPUT_LIMIT && (input_bytes + 1) * (self.expanded + 1) <= WORK_LIMIT
    }

    pub fn matches(&self, text: &str) -> bool {
        self.search.matches(text.as_bytes())
    }
}
