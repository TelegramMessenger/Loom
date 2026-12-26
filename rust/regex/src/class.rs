use crate::category;

#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Class {
    bytes: [u64; 4],
    wide: Wide,
    pub(crate) literal: Option<u8>,
}

#[derive(Clone, Debug, PartialEq)]
enum Wide {
    None,
    All,
    Set(Box<Set>),
}

#[derive(Clone, Debug, PartialEq)]
struct Set {
    categories: u8,
    ranges: Vec<(u32, u32)>,
    inverted: bool,
}

pub(crate) const DIGIT: &[(u32, u32)] = &[(48, 57)];
pub(crate) const WORD: &[(u32, u32)] = &[(48, 57), (65, 90), (95, 95), (97, 122)];
pub(crate) const SPACE: &[(u32, u32)] = &[(9, 13), (32, 32)];

pub(crate) fn is_word(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || byte == b'_'
}

pub(crate) fn decode(text: &[u8], at: usize) -> (u32, usize) {
    let next = |index: usize| u32::from(text.get(at + index).copied().unwrap_or(0) & 0x3F);
    let lead = u32::from(text[at]);
    match lead {
        0..0x80 => (lead, at + 1),
        0x80..0xE0 => ((lead & 0x1F) << 6 | next(1), at + 2),
        0xE0..0xF0 => ((lead & 0x0F) << 12 | next(1) << 6 | next(2), at + 3),
        _ => ((lead & 0x07) << 18 | next(1) << 12 | next(2) << 6 | next(3), at + 4),
    }
}

pub(crate) fn before(text: &[u8], mut at: usize) -> usize {
    at -= 1;
    while at > 0 && text[at] & 0xC0 == 0x80 {
        at -= 1;
    }
    at
}

pub(crate) fn after(text: &[u8], mut at: usize) -> usize {
    at += 1;
    while at < text.len() && text[at] & 0xC0 == 0x80 {
        at += 1;
    }
    at
}

pub(crate) fn scalars(text: &[u8]) -> usize {
    text.iter().filter(|&&byte| byte & 0xC0 != 0x80).count()
}

pub(crate) fn find(text: &[u8], from: usize, byte: u8) -> Option<usize> {
    let mut at = from;
    for chunk in text.get(from..)?.chunks(32) {
        if chunk.iter().fold(false, |found, &other| found | (other == byte)) {
            return chunk.iter().position(|&other| other == byte).map(|index| at + index);
        }
        at += chunk.len();
    }
    None
}

impl Class {
    pub(crate) fn new(categories: u8, ranges: Vec<(u32, u32)>, inverted: bool) -> Class {
        let mut bytes = [0u64; 4];
        for byte in 0..128u8 {
            let scalar = u32::from(byte);
            let found =
                category::has(categories, scalar) || ranges.iter().any(|&(low, high)| (low..=high).contains(&scalar));
            if found != inverted {
                bytes[usize::from(byte >> 6)] |= 1 << (byte & 63);
            }
        }
        let literal = match ranges[..] {
            [(low, high)] if low == high && low < 128 && categories == 0 && !inverted => Some(low as u8),
            _ => None,
        };
        let wide = if categories != 0 || ranges.iter().any(|&(_, high)| high >= 128) {
            Wide::Set(Box::new(Set { categories, ranges, inverted }))
        } else if inverted {
            bytes[2..].fill(!0);
            Wide::All
        } else {
            Wide::None
        };
        Class { bytes, wide, literal }
    }

    pub(crate) fn has(&self, byte: u8) -> bool {
        self.bytes[usize::from(byte >> 6)] >> (byte & 63) & 1 != 0
    }

    pub(crate) fn is_wide(&self) -> bool {
        self.wide != Wide::None
    }

    pub(crate) fn has_set(&self) -> bool {
        matches!(self.wide, Wide::Set(_))
    }

    pub(crate) fn accepts_wide(&self, scalar: u32) -> bool {
        match &self.wide {
            Wide::None => false,
            Wide::All => true,
            Wide::Set(set) => {
                let found = set.ranges.iter().any(|&(low, high)| (low..=high).contains(&scalar));
                (found || set.categories != 0 && category::has(set.categories, scalar)) != set.inverted
            }
        }
    }

    pub(crate) fn meets(&self, other: &Class) -> bool {
        self.bytes[0] & other.bytes[0] != 0 || self.bytes[1] & other.bytes[1] != 0 || self.is_wide() && other.is_wide()
    }

    pub(crate) fn starts(&self) -> [u64; 4] {
        let wide = if self.is_wide() { !0 } else { 0 };
        [self.bytes[0], self.bytes[1], wide, wide]
    }

    pub(crate) fn union(&self, other: &Class) -> Option<Class> {
        let wide = match (&self.wide, &other.wide) {
            (Wide::All, _) | (_, Wide::All) => Wide::All,
            (Wide::None, wide) | (wide, Wide::None) => wide.clone(),
            (Wide::Set(a), Wide::Set(b)) if !a.inverted && !b.inverted => Wide::Set(Box::new(Set {
                categories: a.categories | b.categories,
                ranges: [&a.ranges[..], &b.ranges[..]].concat(),
                inverted: false,
            })),
            _ => return None,
        };
        let mut bytes = [0, 1, 2, 3].map(|index| self.bytes[index] | other.bytes[index]);
        bytes[2..].fill(if wide == Wide::All { !0 } else { 0 });
        Some(Class { bytes, wide, literal: None })
    }

    pub(crate) fn step(&self, text: &[u8], at: usize) -> Option<usize> {
        let byte = *text.get(at)?;
        if byte < 128 {
            return self.has(byte).then_some(at + 1);
        }
        let (scalar, next) = decode(text, at);
        self.accepts_wide(scalar).then_some(next)
    }

    pub(crate) fn run(&self, text: &[u8], mut at: usize) -> usize {
        loop {
            at = text[at..].iter().position(|&byte| !self.has(byte)).map_or(text.len(), |index| at + index);
            match self.wide {
                Wide::Set(_) if at < text.len() && text[at] >= 128 => match self.step(text, at) {
                    Some(next) => at = next,
                    None => return at,
                },
                _ => return at,
            }
        }
    }
}
