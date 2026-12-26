use crate::PATTERN_LIMIT;
use crate::pattern::Pattern;

pub fn problem(pattern: &str) -> Option<String> {
    if pattern.len() > PATTERN_LIMIT {
        return Some(format!("it is longer than {PATTERN_LIMIT} bytes"));
    }
    if Pattern::parse(pattern).is_some() {
        return None;
    }
    let mut check = Check { scalars: pattern.chars().collect(), place: 0 };
    let (message, index) = match check.run() {
        Err(found) => found,
        Ok(()) => return Some(format!("its counts make it longer than {PATTERN_LIMIT} bytes")),
    };
    Some(format!("{message} (character {})", index + 1))
}

type Found = Result<(), (String, usize)>;

struct Check {
    scalars: Vec<char>,
    place: usize,
}

fn found(message: impl Into<String>, index: usize) -> Found {
    Err((message.into(), index))
}

impl Check {
    fn at(&self, index: usize) -> Option<char> {
        self.scalars.get(index).copied()
    }

    fn run(&mut self) -> Found {
        let mut open = Vec::new();
        let (mut is_repeatable, mut is_repeated) = (false, false);
        while let Some(scalar) = self.at(self.place) {
            let start = self.place;
            self.place += 1;
            (is_repeatable, is_repeated) = match scalar {
                '(' => {
                    if self.at(self.place) == Some('?') {
                        return found(self.group(self.place + 1), start);
                    }
                    open.push(start);
                    if open.len() > 16 {
                        return found("groups nest deeper than 16", start);
                    }
                    (false, false)
                }
                ')' if open.pop().is_none() => return found("a ) has no (", start),
                ')' => (true, false),
                '[' => {
                    self.class(start)?;
                    (true, false)
                }
                '\\' => {
                    self.escape(start, false)?;
                    (!matches!(self.at(start + 1), Some('b' | 'B')), false)
                }
                '?' | '*' | '+' | '{' if is_repeated => {
                    let kind = match scalar {
                        '?' => "a lazy repetition is",
                        '+' => "a possessive repetition is",
                        _ => "two repetitions in a row are",
                    };
                    return found(format!("{kind} not supported"), start);
                }
                '{' if !is_repeatable => return found(r"a { as text is written \\{", start),
                '?' | '*' | '+' if !is_repeatable => return found(format!("{scalar} has nothing to repeat"), start),
                '{' if !self.reads_count() => {
                    return found(r"a count is written {2}, {2,} or {2,5}, and a { as text \\{", start);
                }
                '?' | '*' | '+' | '{' => (false, true),
                ']' | '}' => return found(format!(r"a {scalar} as text is written \\{scalar}"), start),
                '|' | '^' | '$' => (false, false),
                _ => (true, false),
            };
        }
        open.last().map_or(Ok(()), |&start| found("a ( has no )", start))
    }

    fn group(&self, index: usize) -> &'static str {
        match self.at(index) {
            Some(':') => "groups without a capture (?:…) are not supported, write (…)",
            Some('=' | '!') => "looking ahead is not supported",
            Some('<') if matches!(self.at(index + 1), Some('=' | '!')) => "looking behind is not supported",
            Some('<' | 'P' | '\'') => "groups with a name are not supported, write (…)",
            Some('-' | 'a'..='z') => "flags such as (?i) are not supported",
            _ => "(? is not supported",
        }
    }

    fn number(&mut self) -> Option<usize> {
        let (start, mut value) = (self.place, 0);
        while let Some(digit) =
            self.at(self.place).and_then(|scalar| scalar.to_digit(10)).filter(|_| value <= PATTERN_LIMIT)
        {
            value = value * 10 + digit as usize;
            self.place += 1;
        }
        (self.place > start && value <= PATTERN_LIMIT).then_some(value)
    }

    fn reads_count(&mut self) -> bool {
        let Some(least) = self.number() else { return false };
        if self.at(self.place) == Some(',') {
            self.place += 1;
            if self.at(self.place) != Some('}') && self.number().is_none_or(|most| most < least) {
                return false;
            }
        }
        self.place += 1;
        self.at(self.place - 1) == Some('}')
    }

    fn class(&mut self, start: usize) -> Found {
        if self.at(self.place) == Some('^') {
            self.place += 1;
        }
        if self.at(self.place) == Some(']') {
            return found(r"a class needs a character, and a ] in it is written \\]", start);
        }
        let mut low: Option<Option<char>> = None;
        while let Some(scalar) = self.at(self.place).filter(|&scalar| scalar != ']') {
            let item = self.place;
            self.place += 1;
            let mut value = Some(scalar);
            if scalar == '\\' {
                self.escape(item, true)?;
                value = match self.at(item + 1) {
                    Some('d' | 'w' | 's' | 'p') => None,
                    Some('n') => Some('\n'),
                    Some('r') => Some('\r'),
                    Some('t') => Some('\t'),
                    other => other,
                };
            }
            if let Some(from) = low.take() {
                if from.is_none() || value < from {
                    return found("a range in a class goes from a lower to a higher character", item);
                }
            } else if self.at(self.place) == Some('-') && self.at(self.place + 1).is_some_and(|next| next != ']') {
                self.place += 1;
                low = Some(value);
            }
        }
        if self.at(self.place).is_none() {
            return found("a [ has no ]", start);
        }
        self.place += 1;
        Ok(())
    }

    fn escape(&mut self, start: usize, is_in_class: bool) -> Found {
        let Some(scalar) = self.at(self.place) else {
            return found("a backslash at the end stands for nothing", start);
        };
        self.place += 1;
        match scalar {
            'd' | 'w' | 's' | 'n' | 'r' | 't' => Ok(()),
            _ if r"\.[](){}|?*+^$-".contains(scalar) => Ok(()),
            'P' if is_in_class => found(r"\\P is not supported in a class", start),
            'p' | 'P' => {
                let name = self.scalars.get(self.place..self.place + 3);
                self.place += 3;
                match name {
                    Some(['{', 'L' | 'M' | 'N', '}']) => Ok(()),
                    _ => found(r"only \\p{L}, \\p{M} and \\p{N} are supported", start),
                }
            }
            'D' | 'W' | 'S' if is_in_class => {
                found(format!(r"\\{scalar} is not supported in a class, for any character write (.|\\n|\\r)"), start)
            }
            'D' | 'W' | 'S' => Ok(()),
            'b' | 'B' if !is_in_class => Ok(()),
            'A' if !is_in_class => found(r"\\A is not supported, write ^", start),
            'Z' | 'z' if !is_in_class => found(format!(r"\\{scalar} is not supported, write $"), start),
            '0'..='9' => found(r"references such as \\1 are not supported", start),
            'a'..='z' | 'A'..='Z' => found(format!(r"\\{scalar} is not supported"), start),
            _ => found(format!("{scalar} needs no backslash"), start),
        }
    }
}
