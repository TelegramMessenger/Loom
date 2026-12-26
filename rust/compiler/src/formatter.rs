use crate::{Lexer, Token, TokenKind};

fn ends_expression(kind: &TokenKind) -> bool {
    matches!(
        kind,
        TokenKind::Ident(_) | TokenKind::Number(..) | TokenKind::String(_) | TokenKind::Symbol(")" | "]" | "}")
    )
}

fn continues_expression(tokens: &[Token], index: usize) -> bool {
    if index == 0 {
        return false;
    }
    let previous = &tokens[index - 1].kind;
    let deciding = if ends_expression(previous) { &tokens[index].kind } else { previous };
    matches!(
        deciding,
        TokenKind::Symbol(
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

pub fn format(source: &str, indent: &str, tracked_line: usize) -> (String, usize) {
    let (tokens, comments) = Lexer::new(source, 0, 1).formatting_tokens();
    let mut ranges: Vec<_> = comments.into_iter().map(|(start, end)| (start, end, true)).collect();
    ranges
        .extend(tokens.iter().filter(|t| matches!(t.kind, TokenKind::String(_))).map(|t| (t.loc.offset, t.end, false)));
    ranges.sort_unstable_by_key(|r| r.0);
    let lines: Vec<_> = source.split('\n').collect();
    let mut output: Vec<(String, &str)> = Vec::with_capacity(lines.len());
    let mut range = 0;
    let mut entered = None;
    let mut moved = ("", String::new());
    let mut token = 0;
    let mut level: usize = 0;
    let mut statement_level = 0;
    let mut stack: Vec<(usize, bool)> = Vec::new();
    let mut offset = 0;
    let mut blank = false;
    let mut line_number = tracked_line;
    for (index, &line) in lines.iter().enumerate() {
        if index + 1 == tracked_line {
            line_number = output.len() + 1;
        }
        let (raw, ending) = if index + 1 == lines.len() {
            (line, "")
        } else if let Some(raw) = line.strip_suffix('\r') {
            (raw, "\r\n")
        } else {
            (line, "\n")
        };
        let end = offset + raw.encode_utf16().count() as u64;
        while range < ranges.len() && ranges[range].1 <= offset {
            range += 1;
        }
        if let Some(&(start, stop, comment)) = ranges.get(range).filter(|r| r.0 < offset) {
            if entered != Some(start) {
                entered = Some(start);
                let mut position = offset;
                let moves = comment
                    && lines[index..]
                        .iter()
                        .take_while(|l| {
                            let inside = position < stop;
                            position += l.encode_utf16().count() as u64 + 1;
                            inside
                        })
                        .all(|l| l.starts_with(moved.0) || l.trim().is_empty());
                if !moves {
                    moved = ("", String::new());
                }
            }
            let content = match raw.strip_prefix(moved.0) {
                Some(tail) if !raw.trim().is_empty() => format!("{}{tail}", moved.1),
                _ => raw.to_owned(),
            };
            output.push((content, ending));
            blank = false;
        } else {
            while range < ranges.len() && ranges[range].1 <= end {
                range += 1;
            }
            let verbatim = ranges.get(range).is_some_and(|r| r.0 < end);
            let trimmed = if verbatim {
                raw.trim_start()
            } else {
                raw.trim_matches(|c: char| {
                    c == '\t'
                        || c == ' '
                        || c == '\u{a0}'
                        || (c.is_whitespace()
                            && !matches!(c, '\r' | '\n' | '\u{b}' | '\u{c}' | '\u{85}' | '\u{2028}' | '\u{2029}'))
                })
            };
            level = stack.last().map_or(0, |(level, _)| level + 1);
            statement_level = level;
            if let Some(current) = tokens.get(token) {
                match current.kind {
                    TokenKind::Symbol("}" | ")" | "]") => {
                        if current.loc.offset < end {
                            level = stack.last().map_or(0, |p| p.0);
                        }
                    }
                    TokenKind::Symbol("." | "?.") => {
                        if token > 0 && ends_expression(&tokens[token - 1].kind) {
                            level += 1;
                        }
                        statement_level = level;
                    }
                    _ if stack.last().is_none_or(|p| p.1) && continues_expression(&tokens, token) => level += 1,
                    _ => {}
                }
            }
            if trimmed.is_empty() {
                if !blank {
                    output.push((String::new(), ending));
                }
                blank = true;
            } else {
                blank = false;
                let leading = indent.repeat(level);
                if verbatim {
                    moved = (&raw[..raw.len() - raw.trim_start().len()], leading.clone());
                }
                output.push((leading + trimmed, ending));
            }
        }
        while let Some(current) = tokens.get(token).filter(|t| t.loc.offset < end) {
            match current.kind {
                TokenKind::Symbol("{") => {
                    if stack.last().is_none_or(|p| p.1) {
                        level = level.min(statement_level);
                    }
                    stack.push((level, true));
                }
                TokenKind::Symbol("(" | "[") => stack.push((level, false)),
                TokenKind::Symbol("}" | ")" | "]") => level = level.min(stack.pop().map_or(0, |p| p.0)),
                _ => {}
            }
            token += 1;
        }
        offset = end + ending.len() as u64;
    }
    while output.len() > 1 && output.last().is_some_and(|(s, _)| s.is_empty()) {
        output.pop();
    }
    if !source.ends_with('\n')
        && let Some((_, ending)) = output.last_mut()
    {
        *ending = "";
    }
    let mut result = String::with_capacity(source.len());
    for (text, ending) in output {
        result.push_str(&text);
        result.push_str(ending);
    }
    (result, line_number)
}
