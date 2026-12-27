use crate::parse_double;

use crate::CompileError;
use crate::syntax::Location;
use crate::text::{is_letter, is_number, is_whitespace, source_columns};

#[derive(Clone, Debug, PartialEq)]
pub enum TokenKind {
    Ident(String),
    Number(f64, bool),
    Pixels(f64),
    String(String),
    Symbol(&'static str),
    Eof,
}

#[derive(Clone, Debug)]
pub struct Token {
    pub kind: TokenKind,
    pub loc: Location,
    pub end: u64,
    pub content_line: u32,
    pub integer_magnitude: Option<std::num::NonZeroU64>,
    pub interpolations: Vec<Location>,
}

impl Token {
    fn new(kind: TokenKind, loc: Location, end: u64) -> Self {
        Token { kind, loc, end, content_line: 0, integer_magnitude: None, interpolations: Vec::new() }
    }
}

pub(crate) const OPEN: &str = "\u{1}";
pub(crate) const CLOSE: &str = "\u{2}";

pub struct Lexer<'a> {
    source: &'a str,
    columns: Vec<(u32, u32)>,
    count: usize,
    i: usize,
    pub(crate) line: u32,
    pub(crate) col: u32,
    u16: u64,
    one_line_strings: bool,
    pub(crate) unclosed_comment: Option<Location>,
    spanning_strings: Vec<Location>,
    pub(crate) warnings: Vec<CompileError>,
    pub(crate) collect_warnings: bool,
    comments: Option<Vec<(u64, u64)>>,
}

enum Region {
    Expression(u32),
    QuotedString,
    RawString,
    LineComment,
    BlockComment,
}

impl<'a> Lexer<'a> {
    pub fn new(source: &'a str, offset_base: u64, line: u32) -> Self {
        let columns = if source.is_ascii() && !source.as_bytes().contains(&b'\r') {
            Vec::new()
        } else {
            source_columns(source)
        };
        let count = if columns.is_empty() { source.len() } else { columns.len() };
        Lexer {
            source,
            columns,
            count,
            i: 0,
            line,
            col: 1,
            u16: offset_base,
            one_line_strings: false,
            unclosed_comment: None,
            spanning_strings: Vec::new(),
            warnings: Vec::new(),
            collect_warnings: false,
            comments: None,
        }
    }

    fn at(&self, k: usize) -> &'a str {
        if self.columns.is_empty() {
            return &self.source[k..k + 1];
        }
        let (s, e) = self.columns[k];
        &self.source[s as usize..e as usize]
    }

    fn byte(&self, k: usize) -> usize {
        if self.columns.is_empty() { k } else { self.columns.get(k).map_or(self.source.len(), |p| p.0 as usize) }
    }

    fn is(&self, k: usize, text: &str) -> bool {
        k < self.count && self.at(k) == text
    }

    fn current(&self) -> &'a str {
        self.at(self.i)
    }

    fn is_newline(text: &str) -> bool {
        text == "\n" || text == "\r\n"
    }

    fn error(&self, message: String, loc: Location) -> CompileError {
        CompileError::new(message, loc.line, loc.column)
    }

    fn is_percent_end(&self, from: usize) -> bool {
        let mut j = from;
        while j < self.count {
            match self.at(j) {
                ")" | "," | "]" | "}" | ":" | ";" | "\n" | "\r\n" => return true,
                c if is_whitespace(c) => j += 1,
                "/" if j + 1 < self.count => {
                    if self.is(j + 1, "/") {
                        return true;
                    }
                    if !self.is(j + 1, "*") {
                        return false;
                    }
                    j += 2;
                    while j + 1 < self.count && (!self.is(j, "*") || !self.is(j + 1, "/")) {
                        j += 1;
                    }
                    if j + 1 >= self.count {
                        return false;
                    }
                    j += 2;
                }
                _ => return false,
            }
        }
        true
    }

    fn advance(&mut self) {
        let c = self.current();
        self.u16 += if c.len() == 1 { 1 } else { c.encode_utf16().count() as u64 };
        if Self::is_newline(c) {
            self.line += 1;
            self.col = 1;
        } else {
            self.col += 1;
        }
        self.i += 1;
    }

    fn is_identifier_start(c: &str) -> bool {
        match c.as_bytes() {
            [b] if b.is_ascii() => matches!(b, b'@'..=b'Z' | b'_' | b'a'..=b'z'),
            _ => is_letter(c),
        }
    }

    fn is_identifier_part(c: &str) -> bool {
        match c.as_bytes() {
            [b] if b.is_ascii() => matches!(b, b'0'..=b'9' | b'@'..=b'Z' | b'_' | b'a'..=b'z'),
            _ => is_letter(c) || is_number(c),
        }
    }

    fn at_raw_quote(&self) -> bool {
        self.is(self.i, "\"") && self.is(self.i + 1, "\"") && self.is(self.i + 2, "\"")
    }

    fn scan_interpolation(&mut self) -> bool {
        let mut regions = vec![Region::Expression(1)];
        while self.i < self.count {
            let Some(region) = regions.last_mut() else { break };
            let c = self.current();
            let next = (self.i + 1 < self.count).then(|| self.at(self.i + 1));
            match region {
                Region::Expression(depth) => match c {
                    "(" => *depth += 1,
                    ")" if *depth > 1 => *depth -= 1,
                    ")" => {
                        regions.pop();
                        if regions.is_empty() {
                            return true;
                        }
                    }
                    "\"" if self.at_raw_quote() => {
                        regions.push(Region::RawString);
                        self.advance();
                        self.advance();
                    }
                    "\"" => regions.push(Region::QuotedString),
                    "/" if next == Some("/") => {
                        regions.push(Region::LineComment);
                        self.advance();
                    }
                    "/" if next == Some("*") => {
                        regions.push(Region::BlockComment);
                        self.advance();
                    }
                    _ => {}
                },
                Region::QuotedString => {
                    if c == "\\"
                        && let Some(next) = next
                    {
                        if next == "(" {
                            regions.push(Region::Expression(1));
                        }
                        self.advance();
                    } else if c == "\"" {
                        regions.pop();
                    }
                }
                Region::RawString => {
                    if self.at_raw_quote() {
                        regions.pop();
                        self.advance();
                        self.advance();
                    }
                }
                Region::LineComment => {
                    if Self::is_newline(c) {
                        regions.pop();
                    }
                }
                Region::BlockComment => {
                    if c == "*" && next == Some("/") {
                        regions.pop();
                        self.advance();
                    }
                }
            }
            self.advance();
        }
        false
    }

    pub fn tokens(&mut self) -> Result<Vec<Token>, CompileError> {
        self.read_tokens(false)
    }

    pub(crate) fn read_tokens(&mut self, document: bool) -> Result<Vec<Token>, CompileError> {
        let mut produced = Vec::with_capacity(self.count / 3 + 1);
        loop {
            let token = match self.token() {
                Ok(token) => token,
                Err(error) if document && !self.spanning_strings.is_empty() => {
                    let end = Location { line: self.line, column: self.col, offset: self.u16 };
                    produced.push(Token::new(TokenKind::Eof, end, end.offset));
                    let mut parser = crate::Parser::new(produced, false);
                    if let Err(failure) = parser.file(false)
                        && !parser.found_unclosed_brace
                        && (failure.line, failure.column) < (end.line, end.column)
                    {
                        if let Some(at) = self
                            .spanning_strings
                            .iter()
                            .rev()
                            .find(|l| (l.line, l.column) <= (failure.line, failure.column))
                        {
                            return Err(self.error("unterminated string".into(), *at));
                        }
                        return Err(failure);
                    }
                    return Err(error);
                }
                Err(error) => return Err(error),
            };
            let ended = token.kind == TokenKind::Eof;
            produced.push(token);
            if ended {
                return Ok(produced);
            }
        }
    }

    pub fn tokens_and_errors(&mut self) -> (Vec<Token>, Vec<CompileError>) {
        let start_comments = self.comments.as_ref().map_or(0, Vec::len);
        let start = (self.i, self.line, self.col, self.u16);
        if let Ok(tokens) = self.tokens() {
            return (tokens, Vec::new());
        }
        (self.i, self.line, self.col, self.u16) = start;
        if let Some(comments) = &mut self.comments {
            comments.truncate(start_comments);
        }
        self.one_line_strings = true;
        let mut produced = Vec::with_capacity(self.count / 3 + 1);
        let mut errors = Vec::new();
        loop {
            self.skip_trivia();
            let before = (self.i, self.line, self.col, self.u16);
            match self.token() {
                Ok(token) => {
                    let ended = token.kind == TokenKind::Eof;
                    produced.push(token);
                    if ended {
                        return (produced, errors);
                    }
                }
                Err(error) => {
                    errors.push(error);
                    (self.i, self.line, self.col, self.u16) = before;
                    let loc = Location { line: self.line, column: self.col, offset: self.u16 };
                    let raw = self.at_raw_quote();
                    let quoted = self.is(self.i, "\"");
                    self.advance();
                    while quoted && self.i < self.count && (raw || !Self::is_newline(self.current())) {
                        self.advance();
                    }
                    if quoted {
                        produced.push(Token::new(TokenKind::String(String::new()), loc, self.u16));
                    }
                }
            }
        }
    }

    fn token(&mut self) -> Result<Token, CompileError> {
        self.skip_trivia();
        let loc = Location { line: self.line, column: self.col, offset: self.u16 };
        if self.i >= self.count {
            return Ok(Token::new(TokenKind::Eof, loc, self.u16));
        }
        let c = self.current();
        if Self::is_identifier_start(c) {
            let start = self.byte(self.i);
            while self.i < self.count && Self::is_identifier_part(self.current()) {
                self.advance();
            }
            Ok(Token::new(TokenKind::Ident(self.source[start..self.byte(self.i)].to_owned()), loc, self.u16))
        } else if is_number(c) {
            let mut s = String::new();
            let mut is_int = true;
            while self.i < self.count {
                let d = self.current();
                let continues = is_number(d)
                    || d == "_"
                    || (d == "." && is_int && self.i + 1 < self.count && is_number(self.at(self.i + 1)));
                if !continues {
                    break;
                }
                if d == "." {
                    is_int = false;
                }
                if d != "_" {
                    s.push_str(d);
                }
                self.advance();
            }
            let Some(v) = parse_double(&s) else {
                return Err(self.error(format!("bad number {s}"), loc));
            };
            if self.is(self.i, "%") && self.is_percent_end(self.i + 1) {
                self.advance();
                s.push('%');
                return Ok(Token::new(TokenKind::String(s), loc, self.u16));
            }
            if self.is(self.i, "p")
                && self.is(self.i + 1, "x")
                && !(self.i + 2 < self.count && Self::is_identifier_part(self.at(self.i + 2)))
            {
                self.advance();
                self.advance();
                return Ok(Token::new(TokenKind::Pixels(v), loc, self.u16));
            }
            let mut number = Token::new(TokenKind::Number(v, is_int), loc, self.u16);
            if is_int && v >= 9e15 {
                number.integer_magnitude = s.parse().ok();
            }
            Ok(number)
        } else if self.at_raw_quote() {
            self.advance();
            self.advance();
            self.advance();
            if self.i < self.count && Self::is_newline(self.current()) {
                self.advance();
            }
            let content_line = self.line;
            let mut s = String::new();
            loop {
                if self.i >= self.count {
                    return Err(self.error("unterminated \"\"\" string".into(), loc));
                }
                if self.at_raw_quote() {
                    self.advance();
                    self.advance();
                    self.advance();
                    break;
                }
                let d = self.current();
                s.push_str(if d == OPEN || d == CLOSE { " " } else { d });
                self.advance();
            }
            let mut token = Token::new(TokenKind::String(s), loc, self.u16);
            token.content_line = content_line;
            Ok(token)
        } else if c == "\"" {
            self.advance();
            let mut s = String::new();
            let mut interpolations = Vec::new();
            loop {
                if self.i >= self.count || (self.one_line_strings && Self::is_newline(self.current())) {
                    return Err(self.error("unterminated string".into(), loc));
                }
                let d = self.current();
                if d == "\"" {
                    self.advance();
                    break;
                }
                if d == "\\" && self.i + 1 < self.count {
                    let n = self.at(self.i + 1);
                    let escape = (self.line, self.col);
                    self.advance();
                    self.advance();
                    match n {
                        "n" => s.push('\n'),
                        "t" => s.push('\t'),
                        "(" => {
                            interpolations.push(Location { line: self.line, column: self.col, offset: self.u16 });
                            let start = self.i;
                            if !self.scan_interpolation() {
                                return Err(self.error("unterminated string".into(), loc));
                            }
                            s.push_str(OPEN);
                            for k in start..self.i {
                                s.push_str(self.at(k));
                            }
                            s.push_str(CLOSE);
                            self.advance();
                        }
                        _ => {
                            if self.collect_warnings && n.len() == 1 && n.as_bytes()[0].is_ascii_alphanumeric() {
                                let code = n.as_bytes()[0];
                                self.warnings.push(CompileError::new(format!("\\{n} is not a string escape: the backslash is dropped and the text keeps \"{n}\". For a regular expression write \\\\{n}; for a character by its code use fromCodepoints([{code}])"),escape.0,escape.1));
                            }
                            s.push_str(n);
                        }
                    }
                    continue;
                }
                if Self::is_newline(d) && self.spanning_strings.last().is_none_or(|l| l.offset != loc.offset) {
                    self.spanning_strings.push(loc);
                }
                s.push_str(d);
                self.advance();
            }
            let mut token = Token::new(TokenKind::String(s), loc, self.u16);
            token.interpolations = interpolations;
            Ok(token)
        } else {
            let matched = match c {
                "." if self.is(self.i + 1, ".") && self.is(self.i + 2, ".") => "...",
                "&" if self.is(self.i + 1, "&") => "&&",
                "|" if self.is(self.i + 1, "|") => "||",
                "=" if self.is(self.i + 1, ">") => "=>",
                "=" if self.is(self.i + 1, "=") => "==",
                "!" if self.is(self.i + 1, "=") => "!=",
                "<" if self.is(self.i + 1, "=") => "<=",
                ">" if self.is(self.i + 1, "=") => ">=",
                "+" if self.is(self.i + 1, "=") => "+=",
                "-" if self.is(self.i + 1, "=") => "-=",
                "*" if self.is(self.i + 1, "=") => "*=",
                "?" if self.is(self.i + 1, "?") => "??",
                "?" if self.is(self.i + 1, ".") => "?.",
                "-" if self.is(self.i + 1, ">") => "->",
                "{" => "{",
                "}" => "}",
                "(" => "(",
                ")" => ")",
                "[" => "[",
                "]" => "]",
                "," => ",",
                ":" => ":",
                "." => ".",
                "=" => "=",
                "+" => "+",
                "-" => "-",
                "*" => "*",
                "/" => "/",
                "%" => "%",
                "<" => "<",
                ">" => ">",
                "!" => "!",
                "?" => "?",
                "$" => "$",
                _ => return Err(self.error(format!("unexpected character '{c}'"), loc)),
            };
            self.i += matched.len();
            self.u16 += matched.len() as u64;
            self.col += matched.len() as u32;
            Ok(Token::new(TokenKind::Symbol(matched), loc, self.u16))
        }
    }

    pub(crate) fn formatting_tokens(mut self) -> (Vec<Token>, Vec<(u64, u64)>) {
        self.comments = Some(Vec::new());
        let mut tokens = Vec::new();
        loop {
            self.skip_trivia();
            let start = self.i;
            let mut offset = self.u16;
            let mut line = self.line;
            match self.token() {
                Ok(token) => {
                    let done = token.kind == TokenKind::Eof;
                    tokens.push(token);
                    if done {
                        break;
                    }
                }
                Err(_) if self.i == start && self.i < self.count => self.advance(),
                Err(_) => {
                    let byte = self.byte(start);
                    for raw in self.source[byte..].split_inclusive('\n') {
                        let body = raw.strip_suffix("\r\n").or_else(|| raw.strip_suffix('\n')).unwrap_or(raw);
                        let mut part = Lexer::new(body, offset, line);
                        part.comments = Some(Vec::new());
                        while let Ok(t) = part.token() {
                            if t.kind == TokenKind::Eof {
                                break;
                            }
                            tokens.push(t);
                        }
                        if let Some(comments) = &mut self.comments {
                            comments.extend(part.comments.unwrap_or_default());
                        }
                        offset += raw.encode_utf16().count() as u64;
                        line += 1;
                    }
                    break;
                }
            }
        }
        (tokens, self.comments.unwrap_or_default())
    }

    fn skip_trivia(&mut self) {
        while self.i < self.count {
            let c = self.current();
            if is_whitespace(c) || c == ";" {
                self.advance();
                continue;
            }
            if c == "/" && self.is(self.i + 1, "/") {
                let start = self.u16;
                while self.i < self.count && !Self::is_newline(self.current()) {
                    self.advance();
                }
                if let Some(comments) = &mut self.comments {
                    comments.push((start, self.u16));
                }
                continue;
            }
            if c == "/" && self.is(self.i + 1, "*") {
                let opening = Location { line: self.line, column: self.col, offset: self.u16 };
                let start = self.u16;
                self.advance();
                self.advance();
                while self.i + 1 < self.count && !(self.is(self.i, "*") && self.is(self.i + 1, "/")) {
                    self.advance();
                }
                if self.i + 1 >= self.count {
                    self.unclosed_comment = Some(opening);
                }
                for _ in self.i..self.count.min(self.i + 2) {
                    self.advance();
                }
                if let Some(comments) = &mut self.comments {
                    comments.push((start, self.u16));
                }
                continue;
            }
            return;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn kinds(source: &str) -> Vec<TokenKind> {
        Lexer::new(source, 0, 1).tokens().unwrap().into_iter().map(|t| t.kind).collect()
    }

    #[test]
    fn symbols_take_the_longest_listed_form() {
        use TokenKind::*;
        assert_eq!(
            kinds("a??.b ?. -> ... .5"),
            [
                Ident("a".into()),
                Symbol("??"),
                Symbol("."),
                Ident("b".into()),
                Symbol("?."),
                Symbol("->"),
                Symbol("..."),
                Symbol("."),
                Number(5.0, true),
                Eof
            ]
        );
    }

    #[test]
    fn numbers_and_percentages() {
        use TokenKind::*;
        assert_eq!(
            kinds("1_000 2.5 3.x"),
            [Number(1000.0, true), Number(2.5, false), Number(3.0, true), Symbol("."), Ident("x".into()), Eof]
        );
        assert_eq!(
            kinds("50%, 5 % 2"),
            [String("50%".into()), Symbol(","), Number(5.0, true), Symbol("%"), Number(2.0, true), Eof]
        );
        assert_eq!(kinds("(50%)")[1], String("50%".into()));
        assert_eq!(kinds("50% /* c */)")[0], String("50%".into()));
        assert_eq!(kinds("50%x")[1], Symbol("%"));
    }

    #[test]
    fn an_unfinished_comment_goes_to_the_end() {
        use TokenKind::*;
        for source in ["a /* b", "a /* b *", "a /*", "a /* }", "a /* e\u{301}", "a /* b */", "a /**/", "a /*/"] {
            assert_eq!(kinds(source), [Ident("a".into()), Eof], "{source}");
        }
        assert_eq!(kinds("/* b */ a"), [Ident("a".into()), Eof]);
    }

    #[test]
    fn strings_keep_interpolated_code() {
        let tokens = Lexer::new("  \"a\\(f(\"x)\") + 1)b\\n\"", 0, 1).tokens().unwrap();
        assert_eq!(tokens[0].kind, TokenKind::String("a\u{1}f(\"x)\") + 1\u{2}b\n".into()));
        assert_eq!(tokens[0].interpolations, [Location { line: 1, column: 7, offset: 6 }]);
        let raw = Lexer::new("x = \"\"\"\nline \u{1}\n\"\"\"", 0, 1).tokens().unwrap();
        assert_eq!(raw[2].kind, TokenKind::String("line  \n".into()));
        assert_eq!(raw[2].content_line, 2);
    }

    #[test]
    fn positions_count_clusters_and_utf16() {
        let tokens = Lexer::new("\"e\u{301}😀\" x\r\n  y", 0, 1).tokens().unwrap();
        assert_eq!(tokens[1].loc, Location { line: 1, column: 6, offset: 7 });
        assert_eq!(tokens[2].loc, Location { line: 2, column: 3, offset: 12 });
    }

    #[test]
    fn mistakes_are_stepped_over() {
        use TokenKind::*;
        let (tokens, errors) = Lexer::new("a # b \"c\nd \"e\"", 0, 1).tokens_and_errors();
        let kinds: Vec<TokenKind> = tokens.into_iter().map(|t| t.kind).collect();
        assert_eq!(
            kinds,
            [Ident("a".into()), Ident("b".into()), String("".into()), Ident("d".into()), String("e".into()), Eof]
        );
        assert_eq!(errors.iter().map(|e| (e.line, e.column)).collect::<Vec<_>>(), [(1, 3), (1, 7)]);
    }

    #[test]
    fn errors_point_at_the_token() {
        let error = Lexer::new("a\n  #", 0, 1).tokens().unwrap_err();
        assert_eq!((error.line, error.column, error.message.as_str()), (2, 3, "unexpected character '#'"));
        let error = Lexer::new("x = \"abc", 0, 1).tokens().unwrap_err();
        assert_eq!((error.line, error.column), (1, 5));
    }
}
