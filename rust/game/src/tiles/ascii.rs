use super::MAX_SIDE;
use crate::MAX_CELLS;
use loom_strings::canonical;
use std::{borrow::Cow, collections::HashMap};

const UNKNOWN: u64 = u64::MAX;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Ascii {
    pub width: usize,
    pub height: usize,
    pub gids: Vec<u32>,
}

enum Row<'a> {
    Bytes(&'a [u8]),
    Characters(Vec<&'a str>),
}

impl Row<'_> {
    fn len(&self) -> usize {
        match self {
            Self::Bytes(bytes) => bytes.len(),
            Self::Characters(characters) => characters.len(),
        }
    }
}

pub fn ascii(rows: &[&str], legend: &[(&str, u32)], characters: impl Fn(&str) -> Vec<&str>) -> Result<Ascii, String> {
    let height = rows.len();
    if height == 0 {
        return Err("ascii map has no rows".into());
    }
    if height > MAX_SIDE {
        return Err(format!("ascii map has {height} rows, limit {MAX_SIDE}"));
    }
    let mut width = 0;
    let mut split = Vec::with_capacity(height);
    for &row in rows {
        let single = row.is_ascii() && !row.contains("\r\n");
        let row = if single { Row::Bytes(row.as_bytes()) } else { Row::Characters(characters(row)) };
        let count = row.len();
        if count > MAX_SIDE {
            return Err(format!("ascii row has {count} columns, limit {MAX_SIDE}"));
        }
        width = width.max(count);
        split.push(row);
    }
    if width == 0 {
        return Err("ascii map is empty".into());
    }
    if width * height > MAX_CELLS {
        return Err(format!("ascii map has {} cells, limit {MAX_CELLS}", width * height));
    }
    let mut known: HashMap<Cow<str>, u32> = HashMap::from([(".".into(), 0), (" ".into(), 0)]);
    known.extend(legend.iter().map(|&(character, gid)| (canonical(character), gid)));
    let mut single = [UNKNOWN; 256];
    for (character, &gid) in &known {
        if let [byte] = character.as_bytes() {
            single[usize::from(*byte)] = gid.into();
        }
    }
    let unknown = |character: &str, x: usize, y: usize| format!("unknown ascii tile '{character}' at {x},{y}");
    let mut gids = vec![0; width * height];
    for (y, (cells, row)) in gids.chunks_exact_mut(width).zip(&split).enumerate() {
        match row {
            Row::Bytes(bytes) => {
                let mut missing = 0;
                for (cell, &byte) in cells.iter_mut().zip(*bytes) {
                    let gid = single[usize::from(byte)];
                    *cell = gid as u32;
                    missing |= gid >> 32;
                }
                if missing != 0
                    && let Some(x) = bytes.iter().position(|&byte| single[usize::from(byte)] == UNKNOWN)
                {
                    return Err(unknown(char::from(bytes[x]).encode_utf8(&mut [0; 4]), x, y));
                }
            }
            Row::Characters(characters) => {
                for (x, (cell, character)) in cells.iter_mut().zip(characters).enumerate() {
                    *cell = *known.get(&canonical(character)).ok_or_else(|| unknown(character, x, y))?;
                }
            }
        }
    }
    Ok(Ascii { width, height, gids })
}
