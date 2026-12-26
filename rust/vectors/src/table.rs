use crate::vector::{Limits, Picture};
use std::collections::HashSet;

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
    starts: Vec<u32>,
    limits: Limits,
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
        let mut starts = Vec::with_capacity(count);
        let mut seen = HashSet::new();
        let (mut at, mut last): (usize, &[u8]) = (8, b"");
        for _ in 0..count {
            let (name, scaling, picture) =
                split(&bytes[at..]).filter(|(name, ..)| !name.is_empty()).ok_or("truncated name")?;
            let name = std::str::from_utf8(name).ok().filter(|name| is_valid_name(name)).ok_or("bad vector name")?;
            if scaling > Scaling::Raster as u8 {
                return Err(format!("bad scaling for {name}"));
            }
            if picture.is_empty() {
                return Err(format!("truncated vector {name}"));
            }
            if name.as_bytes() <= last && seen.is_empty() {
                seen.extend(starts.iter().map(|start| name_at(&bytes, *start)));
            }
            if !seen.is_empty() && !seen.insert(name.as_bytes()) {
                return Err(format!("duplicate vector name {name}"));
            }
            last = name.as_bytes();
            starts.push(at as u32);
            at += 6 + name.len() + picture.len();
        }
        if at != bytes.len() {
            return Err("trailing bytes".into());
        }
        if !seen.is_empty() {
            drop(seen);
            starts.sort_unstable_by_key(|start| name_at(&bytes, *start));
        }
        Ok(Self { bytes, starts, limits })
    }

    pub fn len(&self) -> usize {
        self.starts.len()
    }

    pub fn is_empty(&self) -> bool {
        self.starts.is_empty()
    }

    pub fn names(&self) -> impl ExactSizeIterator<Item = &str> {
        self.starts.iter().map(|start| std::str::from_utf8(name_at(&self.bytes, *start)).unwrap_or_default())
    }

    fn find(&self, name: &str) -> Option<(u8, &[u8])> {
        let name = name.replace('\u{212a}', "K");
        let place = self.starts.binary_search_by_key(&name.as_bytes(), |start| name_at(&self.bytes, *start)).ok()?;
        split(&self.bytes[self.starts[place] as usize..]).map(|(_, scaling, picture)| (scaling, picture))
    }

    pub fn contains(&self, name: &str) -> bool {
        self.find(name).is_some()
    }

    pub fn scaling(&self, name: &str) -> Option<Scaling> {
        self.find(name)
            .map(|(scaling, _)| if scaling == Scaling::Raster as u8 { Scaling::Raster } else { Scaling::Vector })
    }

    pub fn picture_bytes(&self, name: &str) -> Option<&[u8]> {
        self.find(name).map(|(_, picture)| picture)
    }

    pub fn picture(&self, name: &str) -> Option<Picture<'_>> {
        Picture::decode(self.picture_bytes(name)?, &self.limits).ok()
    }
}

fn name_at(bytes: &[u8], start: u32) -> &[u8] {
    let start = start as usize;
    &bytes[start + 1..start + 1 + usize::from(bytes[start])]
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
