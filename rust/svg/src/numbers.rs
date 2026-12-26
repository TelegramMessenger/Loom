pub(crate) fn is_space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\t' | b'\n' | b'\r')
}

pub(crate) fn read(bytes: &[u8], index: &mut usize, limit: usize) -> Option<f64> {
    let begin = *index;
    let mut k = begin;
    let at = |k: usize| if k < limit { bytes[k] } else { 0 };
    let negative = at(k) == b'-';
    if negative || at(k) == b'+' {
        k += 1;
    }
    let mut digits = 0usize;
    let mut significand = 0u64;
    let mut scale = 1u64;
    while at(k).is_ascii_digit() {
        significand = significand
            .wrapping_mul(10)
            .wrapping_add(u64::from(at(k) - b'0'));
        k += 1;
        digits += 1;
    }
    if at(k) == b'.' {
        k += 1;
        while at(k).is_ascii_digit() {
            significand = significand
                .wrapping_mul(10)
                .wrapping_add(u64::from(at(k) - b'0'));
            scale = scale.wrapping_mul(10);
            k += 1;
            digits += 1;
        }
    }
    if digits == 0 {
        return None;
    }
    let end = k;
    if at(k) | 0x20 == b'e' {
        let mut exponent = k + 1;
        if matches!(at(exponent), b'+' | b'-') {
            exponent += 1;
        }
        if at(exponent).is_ascii_digit() {
            k = exponent + 1;
            while at(k).is_ascii_digit() {
                k += 1;
            }
        }
    }
    *index = k;
    if k == end && digits <= 19 && significand <= 1 << 53 {
        let value = if scale == 1 {
            significand as f64
        } else {
            significand as f64 / scale as f64
        };
        return Some(if negative { -value } else { value });
    }
    std::str::from_utf8(&bytes[begin..k])
        .ok()?
        .parse()
        .ok()
        .filter(|value: &f64| value.is_finite())
}

pub(crate) struct Scanner<'a> {
    pub bytes: &'a [u8],
    pub at: usize,
}

impl<'a> Scanner<'a> {
    pub fn new(text: &'a str) -> Self {
        Self {
            bytes: text.as_bytes(),
            at: 0,
        }
    }

    pub fn at_end(&self) -> bool {
        self.at >= self.bytes.len()
    }

    pub fn current(&self) -> Option<u8> {
        self.bytes.get(self.at).copied()
    }

    pub fn consume(&mut self, byte: u8) -> bool {
        let found = self.current() == Some(byte);
        self.at += usize::from(found);
        found
    }

    pub fn skip_space(&mut self) {
        while self.current().is_some_and(is_space) {
            self.at += 1;
        }
    }

    pub fn number(&mut self) -> Option<f64> {
        while self.current().is_some_and(|b| is_space(b) || b == b',') {
            self.at += 1;
        }
        self.number_here()
    }

    pub fn number_here(&mut self) -> Option<f64> {
        read(self.bytes, &mut self.at, self.bytes.len())
    }

    pub fn unit(&mut self, units: &[(&str, f64)]) -> f64 {
        if !self.current().is_some_and(|b| b.is_ascii_alphabetic()) {
            return 1.0;
        }
        for &(name, scale) in units {
            let end = self.at + name.len();
            if self
                .bytes
                .get(self.at..end)
                .is_some_and(|found| found.to_ascii_lowercase() == name.as_bytes())
            {
                self.at = end;
                return scale;
            }
        }
        1.0
    }
}

pub(crate) fn list(text: &str) -> Vec<f64> {
    let mut scanner = Scanner::new(text);
    std::iter::from_fn(|| scanner.number()).collect()
}
