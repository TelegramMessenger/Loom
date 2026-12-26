use loom_compiler::{Lexer, TokenKind};
use std::{borrow::Cow, ops::Range};

#[derive(Clone, Copy)]
enum Kind {
    Expression,
    Symbol(&'static str),
    Other,
}

impl Kind {
    fn ends_expression(self) -> bool {
        matches!(self, Self::Expression | Self::Symbol(")" | "]" | "}"))
    }

    fn wraps(self) -> bool {
        matches!(
            self,
            Self::Symbol(
                "+" | "-"
                    | "*"
                    | "/"
                    | "%"
                    | "=="
                    | "!="
                    | "<"
                    | "<="
                    | ">"
                    | ">="
                    | "&&"
                    | "||"
                    | "??"
                    | "?"
                    | ":"
                    | "="
                    | "+="
                    | "-="
                    | "*="
                    | "=>"
                    | "->"
            )
        )
    }
}

struct Region {
    range: Range<usize>,
    comment: bool,
}

fn comments(source: &str, base: usize, regions: &mut Vec<Region>) {
    let mut pos = 0;
    while let Some(next) = source[pos..].find('/') {
        pos += next;
        let rest = &source[pos..];
        let end = if let Some(body) = rest.strip_prefix("/*") {
            body.find("*/").map_or(source.len(), |i| pos + 4 + i)
        } else if rest.starts_with("//") {
            rest.find('\n').map_or(source.len(), |i| {
                pos + i - usize::from(i > 0 && rest.as_bytes()[i - 1] == b'\r')
            })
        } else {
            pos += 1;
            continue;
        };
        regions.push(Region {
            range: base + pos..base + end,
            comment: true,
        });
        pos = end;
    }
}

fn editor_tokens(source: &str) -> Vec<loom_compiler::Token> {
    let (tokens, errors) = Lexer::new(source, 0, 1).tokens_and_errors();
    if !errors
        .iter()
        .any(|error| error.message.starts_with("unexpected character"))
    {
        return tokens;
    }
    let mut clean = String::with_capacity(source.len());
    let mut cursor = source.char_indices().peekable();
    let mut units = 0;
    for token in &tokens {
        let start = cursor.peek().map_or(source.len(), |(byte, _)| *byte);
        while units < token.loc.offset {
            let Some((_, c)) = cursor.next() else { break };
            units += c.len_utf16() as u64;
        }
        let end = cursor.peek().map_or(source.len(), |(byte, _)| *byte);
        let gap = &source[start..end];
        let mut regions = Vec::new();
        comments(gap, 0, &mut regions);
        let mut spans = regions.iter().peekable();
        for (index, c) in gap.char_indices() {
            while spans.peek().is_some_and(|r| index >= r.range.end) {
                spans.next();
            }
            if c.is_whitespace()
                || c == ';'
                || spans.peek().is_some_and(|r| r.range.contains(&index))
            {
                clean.push(c);
            } else {
                clean.extend(std::iter::repeat_n(' ', c.len_utf16()));
            }
        }
        while units < token.end {
            let Some((_, c)) = cursor.next() else { break };
            units += c.len_utf16() as u64;
            clean.push(c);
        }
    }
    Lexer::new(&clean, 0, 1).tokens().unwrap_or(tokens)
}

fn syntax(source: &str) -> (Vec<(usize, Kind)>, Vec<Region>) {
    let raw = editor_tokens(source);
    let ascii = source.is_ascii();
    let (mut units, mut byte) = (0, 0);
    let mut to_byte = |offset| {
        if ascii {
            return offset as usize;
        }
        for c in source[byte..].chars() {
            if units >= offset {
                break;
            }
            units += c.len_utf16() as u64;
            byte += c.len_utf8();
        }
        byte
    };
    let mut tokens = Vec::with_capacity(raw.len());
    let mut regions = Vec::new();
    let mut previous = 0;
    for token in raw {
        let start = to_byte(token.loc.offset);
        let end = to_byte(token.end);
        comments(&source[previous..start], previous, &mut regions);
        let kind = match token.kind {
            TokenKind::String(_) => {
                regions.push(Region {
                    range: start..end,
                    comment: false,
                });
                Kind::Expression
            }
            TokenKind::Ident(_) | TokenKind::Number(_, _) => Kind::Expression,
            TokenKind::Symbol(symbol) => Kind::Symbol(symbol),
            _ => Kind::Other,
        };
        tokens.push((start, kind));
        previous = end;
    }
    (tokens, regions)
}

struct Output<'a> {
    source: &'a str,
    changed: Option<String>,
    length: usize,
}

impl Output<'_> {
    fn push(&mut self, part: &str) {
        if let Some(text) = &mut self.changed {
            text.push_str(part);
        } else if !self.source[self.length..].starts_with(part) {
            let mut text = String::with_capacity(self.source.len());
            text.push_str(&self.source[..self.length]);
            text.push_str(part);
            self.changed = Some(text);
        }
        self.length += part.len();
    }
}

fn horizontal(c: char) -> bool {
    matches!(
        c,
        '\t' | ' ' | '\u{00a0}' | '\u{1680}' | '\u{2000}'
            ..='\u{200a}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

pub fn format<'a>(source: &'a str, indent: &str, tracking_line: usize) -> (Cow<'a, str>, usize) {
    let (tokens, regions) = syntax(source);
    let mut open: Vec<(usize, bool)> = Vec::new();
    let mut output = Output {
        source,
        changed: None,
        length: 0,
    };
    let mut position = 0;
    let mut token = 0;
    let mut region = 0;
    let mut entered = None;
    let mut shift = ("", 0);
    let mut blank = 0;
    let mut output_line = tracking_line;
    let mut lines_written = 0;
    let mut kept = 0;
    let mut kept_ending = 0;
    let mut level = 0;
    let mut statement = 0;
    for (index, line) in source.split('\n').enumerate() {
        if index + 1 == tracking_line {
            output_line = lines_written + 1
        }
        let has_ending = position + line.len() < source.len();
        let (raw, ending) = match (has_ending, line.strip_suffix('\r')) {
            (true, Some(raw)) => (raw, "\r\n"),
            (true, None) => (line, "\n"),
            _ => (line, ""),
        };
        let end = position + raw.len();
        while regions.get(region).is_some_and(|r| r.range.end <= position) {
            region += 1
        }
        let inside = regions.get(region).filter(|r| r.range.start < position);
        let (prefix, body) = if let Some(inside) = inside {
            blank = 0;
            if entered != Some(region) {
                entered = Some(region);
                let last = source[inside.range.end..]
                    .find('\n')
                    .map_or(source.len(), |i| inside.range.end + i);
                if !inside.comment
                    || !source[position..last]
                        .split('\n')
                        .all(|s| s.starts_with(shift.0) || s.chars().all(char::is_whitespace))
                {
                    shift = ("", 0);
                }
            }
            match raw.strip_prefix(shift.0) {
                Some(rest) if !raw.chars().all(char::is_whitespace) => (shift.1, rest),
                _ => (0, raw),
            }
        } else {
            while regions.get(region).is_some_and(|r| r.range.end <= end) {
                region += 1
            }
            let begins = regions.get(region).is_some_and(|r| r.range.start < end);
            let trimmed = if begins {
                raw.trim_start_matches(char::is_whitespace)
            } else {
                raw.trim_matches(horizontal)
            };
            level = open.last().map_or(0, |(l, _)| l + 1);
            statement = level;
            if let Some(&(at, kind)) = tokens.get(token) {
                let previous = token.checked_sub(1).map(|i| tokens[i].1);
                match kind {
                    Kind::Symbol("}" | ")" | "]") if at < end => {
                        level = open.last().map_or(0, |s| s.0)
                    }
                    Kind::Symbol("." | "?.") => {
                        if previous.is_some_and(Kind::ends_expression) {
                            level += 1
                        }
                        statement = level;
                    }
                    _ if open.last().is_none_or(|s| s.1)
                        && previous.is_some_and(|prev| {
                            if prev.ends_expression() {
                                kind.wraps()
                            } else {
                                prev.wraps()
                            }
                        }) =>
                    {
                        level += 1
                    }
                    _ => {}
                }
            }
            if trimmed.is_empty() {
                blank += 1;
                (0, "")
            } else {
                blank = 0;
                if begins {
                    shift = (&raw[..raw.len() - trimmed.len()], level)
                }
                (level, trimmed)
            }
        };
        if blank <= 1 {
            for _ in 0..prefix {
                output.push(indent)
            }
            output.push(body);
            output.push(ending);
            lines_written += 1;
            if lines_written == 1 || !body.is_empty() || (prefix > 0 && !indent.is_empty()) {
                kept = output.length;
                kept_ending = ending.len();
            }
        }
        while let Some(&(at, kind)) = tokens.get(token) {
            if at >= end {
                break;
            }
            match kind {
                Kind::Symbol("{") => {
                    if open.last().is_none_or(|s| s.1) {
                        level = level.min(statement)
                    }
                    open.push((level, true));
                }
                Kind::Symbol("(" | "[") => open.push((level, false)),
                Kind::Symbol("}" | ")" | "]") => level = level.min(open.pop().map_or(0, |s| s.0)),
                _ => {}
            }
            token += 1;
        }
        position = end + ending.len();
    }
    if !source.ends_with('\n') {
        kept -= kept_ending
    }
    let text = match output.changed {
        Some(mut s) => {
            s.truncate(kept);
            Cow::Owned(s)
        }
        None => Cow::Borrowed(&source[..kept]),
    };
    (text, output_line)
}
