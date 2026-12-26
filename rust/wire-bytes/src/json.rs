use std::borrow::Cow;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Number {
    Int(i64),
    Double(f64),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NumberMode {
    Exact,
    ExactIntegers,
    SafeIntegers,
}

#[derive(Clone, Debug, PartialEq)]
pub enum ValueStart<'a> {
    Null,
    Bool(bool),
    String(Cow<'a, str>),
    Number(Number),
    Array,
    Object,
}

#[derive(Clone, Debug)]
pub struct Scanner<'a> {
    bytes: &'a [u8],
    cursor: usize,
}

impl<'a> Scanner<'a> {
    pub fn new(bytes: &'a [u8], skip_bom: bool) -> Self {
        let cursor = if skip_bom && bytes.starts_with(b"\xEF\xBB\xBF") {
            3
        } else {
            0
        };
        Self { bytes, cursor }
    }

    pub fn cursor(&self) -> usize {
        self.cursor
    }

    pub fn byte(&self) -> Option<u8> {
        self.bytes.get(self.cursor).copied()
    }

    pub fn is_at_end(&self) -> bool {
        self.cursor == self.bytes.len()
    }

    pub fn take(&mut self, expected: u8) -> bool {
        self.take_all(&[expected])
    }

    pub fn take_all(&mut self, expected: &[u8]) -> bool {
        let is_next = self.bytes[self.cursor..].starts_with(expected);
        if is_next {
            self.cursor += expected.len();
        }
        is_next
    }

    pub fn skip_whitespace(&mut self) {
        while let Some(b' ' | b'\n' | b'\r' | b'\t') = self.byte() {
            self.cursor += 1;
        }
    }

    pub fn take_member_separator(&mut self) -> bool {
        self.skip_whitespace();
        let is_next = self.take(b':');
        if is_next {
            self.skip_whitespace();
        }
        is_next
    }

    pub fn take_container_end(&mut self, close: u8, allow_trailing_comma: bool) -> Option<bool> {
        self.skip_whitespace();
        if self.take(close) {
            return Some(true);
        }
        if !self.take(b',') {
            return None;
        }
        self.skip_whitespace();
        Some(allow_trailing_comma && self.take(close))
    }

    pub fn read_value_start(
        &mut self,
        allow_containers: bool,
        numbers: NumberMode,
        reject_leading_bom: bool,
    ) -> Option<ValueStart<'a>> {
        let byte = self.byte()?;
        match byte {
            b'"' => self.read_string(reject_leading_bom).map(ValueStart::String),
            b'-' | b'0'..=b'9' => self.read_number(numbers).map(ValueStart::Number),
            b'[' | b'{' if allow_containers => {
                self.cursor += 1;
                self.skip_whitespace();
                Some(if byte == b'[' {
                    ValueStart::Array
                } else {
                    ValueStart::Object
                })
            }
            b'n' => self.take_all(b"null").then_some(ValueStart::Null),
            b't' => self.take_all(b"true").then_some(ValueStart::Bool(true)),
            b'f' => self.take_all(b"false").then_some(ValueStart::Bool(false)),
            _ => None,
        }
    }

    pub fn read_string(&mut self, reject_leading_bom: bool) -> Option<Cow<'a, str>> {
        if !self.take(b'"') {
            return None;
        }
        let start = self.plain_text()?;
        let text = if self.take(b'"') {
            Cow::Borrowed(start)
        } else {
            Cow::Owned(self.escaped_text(start)?)
        };
        (!reject_leading_bom || !text.starts_with('\u{FEFF}')).then_some(text)
    }

    fn plain_text(&mut self) -> Option<&'a str> {
        let rest = &self.bytes[self.cursor..];
        let is_special = |byte: &u8| matches!(*byte, b'"' | b'\\' | 0..32);
        let count = rest.iter().position(is_special).unwrap_or(rest.len());
        let text = std::str::from_utf8(&rest[..count]);
        self.cursor += text.map_or_else(|error| error.valid_up_to(), str::len);
        text.ok()
    }

    fn escaped_text(&mut self, start: &str) -> Option<String> {
        let mut text = String::from(start);
        while !self.take(b'"') {
            if !self.take(b'\\') {
                return None;
            }
            text.push(self.escape()?);
            text.push_str(self.plain_text()?);
        }
        Some(text)
    }

    fn escape(&mut self) -> Option<char> {
        let byte = self.byte()?;
        self.cursor += 1;
        match byte {
            b'"' | b'/' | b'\\' => Some(char::from(byte)),
            b'b' => Some('\u{8}'),
            b'f' => Some('\u{C}'),
            b'n' => Some('\n'),
            b'r' => Some('\r'),
            b't' => Some('\t'),
            b'u' => {
                let first = self.code_unit()?;
                if !(0xD800..0xDC00).contains(&first) {
                    return char::from_u32(first);
                }
                if !self.take_all(b"\\u") {
                    return None;
                }
                let second = self
                    .code_unit()?
                    .checked_sub(0xDC00)
                    .filter(|low| *low < 0x400)?;
                char::from_u32(0x10000 + ((first - 0xD800) << 10) + second)
            }
            _ => None,
        }
    }

    fn code_unit(&mut self) -> Option<u32> {
        let digits = self.bytes[self.cursor..].first_chunk::<4>()?;
        let mut unit = 0;
        for digit in digits {
            unit = unit << 4 | char::from(*digit).to_digit(16)?;
        }
        self.cursor += 4;
        Some(unit)
    }

    fn digits(&mut self) -> &'a [u8] {
        let rest = &self.bytes[self.cursor..];
        let count = rest
            .iter()
            .position(|byte| !byte.is_ascii_digit())
            .unwrap_or(rest.len());
        self.cursor += count;
        &rest[..count]
    }

    pub fn read_number(&mut self, mode: NumberMode) -> Option<Number> {
        let start = self.cursor;
        let is_negative = self.take(b'-');
        let whole = self.digits();
        if whole.is_empty() || whole.len() > 1 && whole[0] == b'0' {
            return None;
        }
        let has_fraction = self.take(b'.');
        let fraction = if has_fraction { self.digits() } else { &[] };
        if has_fraction && fraction.is_empty() {
            return None;
        }
        let has_exponent = self.take(b'e') || self.take(b'E');
        let mut exponent = 0;
        if has_exponent {
            let is_exponent_negative = self.take(b'-');
            if !is_exponent_negative {
                self.take(b'+');
            }
            let digits = self.digits();
            if digits.is_empty() {
                return None;
            }
            exponent = digits.iter().fold(0, |sum: i64, digit| {
                (sum * 10 + i64::from(digit - b'0')).min(100_000)
            });
            if is_exponent_negative {
                exponent = -exponent;
            }
        }
        if !has_fraction
            && !has_exponent
            && whole.len() <= 19
            && let Some(integer) = exact_integer(is_negative, whole, &[], 0)
        {
            return Some(Number::Int(integer));
        }
        let token = std::str::from_utf8(&self.bytes[start..self.cursor]).ok()?;
        let scalar = token
            .parse::<f64>()
            .ok()
            .filter(|scalar| scalar.is_finite())?;
        let integer = match mode {
            NumberMode::Exact => None,
            NumberMode::ExactIntegers if scalar == 0.0 => Some(0),
            NumberMode::ExactIntegers => exact_integer(
                is_negative,
                whole,
                fraction,
                exponent - fraction.len() as i64,
            ),
            NumberMode::SafeIntegers => {
                (scalar.abs() < 1e16 && scalar.trunc() == scalar).then_some(scalar as i64)
            }
        };
        Some(integer.map_or(Number::Double(scalar), Number::Int))
    }
}

fn exact_integer(is_negative: bool, whole: &[u8], fraction: &[u8], shift: i64) -> Option<i64> {
    let digits = whole.iter().chain(fraction);
    let count = whole.len() + fraction.len();
    let dropped = usize::try_from(-shift.min(0)).ok()?;
    let kept = count.checked_sub(dropped)?;
    if shift > 19 || digits.clone().skip(kept).any(|digit| *digit != b'0') {
        return None;
    }
    let zeros = std::iter::repeat_n(&b'0', shift.max(0) as usize);
    let magnitude = digits
        .take(kept)
        .chain(zeros)
        .try_fold(0u64, |sum, digit| {
            sum.checked_mul(10)?.checked_add(u64::from(digit - b'0'))
        })?;
    if is_negative {
        0i64.checked_sub_unsigned(magnitude)
    } else {
        i64::try_from(magnitude).ok()
    }
}
