use crate::vector::{Kept, Limits, Picture};
use std::borrow::Cow;
use std::hash::{BuildHasher, RandomState};
use std::sync::OnceLock;

pub const MAGIC: &[u8; 4] = b"LVT2";
pub const MAX_ENTRIES: usize = 16_384;
pub const MAX_BYTES: usize = 64 << 20;
pub const MAX_NAME_BYTES: usize = 128;
pub const MAX_ICON_SET_ENTRIES: usize = 512;
pub const MAX_ICON_SET_BYTES: usize = 2 << 20;
pub const SCALING_ATTRIBUTE: &str = "data-loom-scaling";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Scaling {
    Vector = 0,
    Raster = 1,
}

#[derive(Clone, Copy, Debug)]
pub struct Entry<'a> {
    pub name: &'a str,
    pub picture: &'a [u8],
    pub scaling: Scaling,
}

pub fn is_valid_name(name: &str) -> bool {
    (1..=MAX_NAME_BYTES).contains(&name.len())
        && name.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-' | b'.'))
}

pub fn encode(entries: &[Entry]) -> Result<Vec<u8>, String> {
    if entries.len() > MAX_ENTRIES {
        return Err(format!("more than {MAX_ENTRIES} vectors"));
    }
    let mut sorted: Vec<_> = entries.iter().collect();
    sorted.sort_by_key(|entry| entry.name);
    let size = |entry: &Entry| 6 + entry.name.len() + entry.picture.len();
    let mut out = Vec::with_capacity((8 + entries.iter().map(size).sum::<usize>()).min(MAX_BYTES));
    out.extend_from_slice(MAGIC);
    out.extend_from_slice(&(entries.len() as u32).to_le_bytes());
    let mut last = None;
    for entry in sorted {
        if !is_valid_name(entry.name) {
            return Err(format!("bad vector name {}", entry.name));
        }
        if last.replace(entry.name) == Some(entry.name) {
            return Err(format!("duplicate vector name {}", entry.name));
        }
        if size(entry) > MAX_BYTES - out.len() {
            return Err(format!("table is larger than {MAX_BYTES} bytes"));
        }
        out.push(entry.name.len() as u8);
        out.extend_from_slice(entry.name.as_bytes());
        out.push(entry.scaling as u8);
        out.extend_from_slice(&(entry.picture.len() as u32).to_le_bytes());
        out.extend_from_slice(entry.picture);
    }
    Ok(out)
}

pub struct Table {
    bytes: Vec<u8>,
    places: Vec<Place>,
    index: Index,
    limits: Limits,
}

struct Place {
    start: u32,
    kept: OnceLock<Option<Box<Kept>>>,
}

struct Index {
    slots: Vec<u32>,
    seed: u64,
}

fn hash(name: &[u8], seed: u64) -> u64 {
    let end = name.last_chunk().copied().unwrap_or_else(|| {
        let mut short = [0; 8];
        short[..name.len()].copy_from_slice(name);
        short
    });
    name.as_chunks().0.iter().chain([&end]).fold(seed ^ name.len() as u64, |hash, word| {
        let product = u128::from(hash ^ u64::from_le_bytes(*word)) * 0x9e37_79b9_7f4a_7c15;
        (product >> 64) as u64 ^ product as u64
    })
}

impl Index {
    fn find(&self, name: &[u8], is_same: impl Fn(usize) -> bool) -> Result<usize, (usize, u32)> {
        let hash = hash(name, self.seed);
        let mark = (hash >> 32) as u32 & !0xffff;
        let mut slot = hash as usize & (self.slots.len() - 1);
        loop {
            let place = (self.slots[slot] & 0xffff) as usize;
            if place == 0 {
                return Err((slot, mark));
            }
            if self.slots[slot] & !0xffff == mark && is_same(place - 1) {
                return Ok(place - 1);
            }
            slot = (slot + 1) & (self.slots.len() - 1);
        }
    }
}

fn split(bytes: &[u8]) -> Option<(&[u8], u8, &[u8])> {
    let (name_length, rest) = bytes.split_first()?;
    let (name, rest) = rest.split_at_checked((*name_length).into())?;
    let (scaling, rest) = rest.split_first()?;
    let (length, rest) = rest.split_first_chunk()?;
    Some((name, *scaling, rest.get(..u32::from_le_bytes(*length) as usize).unwrap_or(&[])))
}

impl Table {
    pub fn open(bytes: Vec<u8>, limits: Limits) -> Result<Self, String> {
        if bytes.len() > MAX_BYTES {
            return Err(format!("table is larger than {MAX_BYTES} bytes"));
        }
        let Some(([magic, count], _)) = bytes.as_chunks().0.split_first_chunk() else {
            return Err("not a vector table".into());
        };
        if magic != MAGIC {
            return Err("not a vector table".into());
        }
        let count = u32::from_le_bytes(*count) as usize;
        if count > MAX_ENTRIES {
            return Err("too many vectors".into());
        }
        let mut places: Vec<Place> = Vec::with_capacity(count);
        let mut index = Index { slots: vec![0; (count * 2).next_power_of_two()], seed: RandomState::new().hash_one(0) };
        let mut at = 8;
        for _ in 0..count {
            let (name, scaling, picture) =
                split(&bytes[at..]).filter(|(name, ..)| !name.is_empty()).ok_or("truncated name")?;
            let size = 6 + name.len() + picture.len();
            let name = plain_name(name);
            let name = std::str::from_utf8(name).ok().filter(|name| is_valid_name(name)).ok_or("bad vector name")?;
            if scaling > Scaling::Raster as u8 {
                return Err(format!("bad scaling for {name}"));
            }
            if picture.is_empty() {
                return Err(format!("truncated vector {name}"));
            }
            let Err((slot, mark)) =
                index.find(name.as_bytes(), |place| name_at(&bytes, places[place].start) == name.as_bytes())
            else {
                return Err(format!("duplicate vector name {name}"));
            };
            places.push(Place { start: at as u32, kept: OnceLock::new() });
            index.slots[slot] = mark | places.len() as u32;
            at += size;
        }
        if at != bytes.len() {
            return Err("trailing bytes".into());
        }
        Ok(Self { bytes, places, index, limits })
    }

    pub fn len(&self) -> usize {
        self.places.len()
    }

    pub fn is_empty(&self) -> bool {
        self.places.is_empty()
    }

    pub fn names(&self) -> Vec<&str> {
        let name = |place: &Place| std::str::from_utf8(name_at(&self.bytes, place.start)).unwrap_or_default();
        let mut names: Vec<_> = self.places.iter().map(name).collect();
        names.sort_unstable();
        names
    }

    fn find(&self, name: &str) -> Option<usize> {
        let plain = if name.is_ascii() { Cow::Borrowed(name) } else { name.replace('\u{212a}', "K").into() };
        let name = plain.as_bytes();
        self.index.find(name, |place| name_at(&self.bytes, self.places[place].start) == name).ok()
    }

    fn entry(&self, place: usize) -> Option<(&[u8], u8, &[u8])> {
        split(&self.bytes[self.places[place].start as usize..])
    }

    pub fn contains(&self, name: &str) -> bool {
        self.find(name).is_some()
    }

    pub fn scaling(&self, name: &str) -> Option<Scaling> {
        let (_, scaling, _) = self.entry(self.find(name)?)?;
        Some(if scaling == Scaling::Raster as u8 { Scaling::Raster } else { Scaling::Vector })
    }

    pub fn picture_bytes(&self, name: &str) -> Option<&[u8]> {
        self.entry(self.find(name)?).map(|(.., picture)| picture)
    }

    pub fn picture(&self, name: &str) -> Option<Picture<'_>> {
        let place = self.find(name)?;
        let read = || {
            let (.., bytes) = self.entry(place)?;
            Picture::decode(bytes, &self.limits).ok().map(|picture| Kept::new(picture, &self.bytes).into())
        };
        self.places[place].kept.get_or_init(read).as_ref().map(|kept| kept.picture(&self.bytes))
    }
}

fn plain_name(name: &[u8]) -> &[u8] {
    name.strip_prefix(b"\xef\xbb\xbf").unwrap_or(name)
}

fn name_at(bytes: &[u8], start: u32) -> &[u8] {
    let start = start as usize;
    plain_name(&bytes[start + 1..start + 1 + usize::from(bytes[start])])
}

fn is_space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\t' | b'\n' | b'\r')
}

pub fn scaling_of_svg(text: &str) -> Option<Scaling> {
    root_attributes(text.as_bytes()).map_or(Some(Scaling::Vector), scaling_attribute)
}

fn scaling_attribute(mut rest: &[u8]) -> Option<Scaling> {
    let position =
        |bytes: &[u8], is_end: &dyn Fn(u8) -> bool| bytes.iter().position(|byte| is_end(*byte)).unwrap_or(bytes.len());
    loop {
        rest = &rest[position(rest, &|byte| !is_space(byte))..];
        let Some(&first) = rest.first() else {
            return Some(Scaling::Vector);
        };
        if first == b'/' {
            rest = &rest[1..];
            continue;
        }
        let name;
        (name, rest) = rest.split_at(position(rest, &|byte| is_space(byte) || byte == b'=' || byte == b'/'));
        rest = &rest[position(rest, &|byte| !is_space(byte))..];
        let Some(after) = rest.strip_prefix(b"=") else {
            continue;
        };
        rest = &after[position(after, &|byte| !is_space(byte))..];
        let Some((&quote @ (b'"' | b'\''), after)) = rest.split_first() else {
            continue;
        };
        let is_wanted = name == SCALING_ATTRIBUTE.as_bytes();
        let Some(end) = after.iter().position(|byte| *byte == quote) else {
            return (!is_wanted).then_some(Scaling::Vector);
        };
        if is_wanted {
            return match &after[..end] {
                b"vector" => Some(Scaling::Vector),
                b"raster" => Some(Scaling::Raster),
                _ => None,
            };
        }
        rest = &after[end + 1..];
    }
}

fn root_attributes(text: &[u8]) -> Option<&[u8]> {
    let mut rest = text.strip_prefix(b"\xef\xbb\xbf").unwrap_or(text);
    loop {
        let (&first, after) = rest.split_first()?;
        if is_space(first) {
            rest = after;
            continue;
        }
        if first != b'<' {
            return None;
        }
        rest = if let Some(after) = after.strip_prefix(b"?") {
            after_text(after, b"?>")?
        } else if let Some(after) = after.strip_prefix(b"!--") {
            after_text(after, b"-->")?
        } else if let Some(after) = after.strip_prefix(b"!DOCTYPE") {
            after_doctype(after)?
        } else {
            let tag = after.strip_prefix(b"svg")?;
            let is_name = tag.first().is_some_and(|byte| is_space(*byte) || matches!(byte, b'/' | b'>'));
            return is_name.then(|| opening_tag(tag)).flatten();
        };
    }
}

fn after_text<'a>(text: &'a [u8], end: &[u8]) -> Option<&'a [u8]> {
    text.windows(end.len()).position(|window| window == end).map(|place| &text[place + end.len()..])
}

fn after_doctype(text: &[u8]) -> Option<&[u8]> {
    let (mut quote, mut depth) = (None, 0usize);
    for (place, &byte) in text.iter().enumerate() {
        match (quote, byte) {
            (Some(active), _) => quote = quote.filter(|_| active != byte),
            (None, b'"' | b'\'') => quote = Some(byte),
            (None, b'[') => depth += 1,
            (None, b']') => depth = depth.saturating_sub(1),
            (None, b'>') if depth == 0 => return Some(&text[place + 1..]),
            _ => {}
        }
    }
    None
}

fn opening_tag(text: &[u8]) -> Option<&[u8]> {
    let (mut quote, mut quoted_end) = (None, None);
    for (place, &byte) in text.iter().enumerate() {
        match (quote, byte) {
            (Some(active), _) if active == byte => quote = None,
            (Some(_), b'>') => quoted_end = quoted_end.or(Some(place)),
            (None, b'"' | b'\'') => quote = Some(byte),
            (None, b'>') => return Some(&text[..place]),
            _ => {}
        }
    }
    quoted_end.map(|end| &text[..end])
}
