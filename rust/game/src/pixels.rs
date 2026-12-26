use loom_strings::canonical;
use std::{borrow::Cow, collections::HashMap};

pub const MAX_ART_SIDE: usize = 512;
pub const MAX_ART_COLORS: usize = 60;
const SHORT: usize = 8;
const BLANK: u8 = 254;
const UNKNOWN: u8 = 255;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct PixelArt {
    pub width: usize,
    pub height: usize,
    pub palette: Vec<u32>,
    pub indices: Vec<u8>,
}

fn is_blank(character: &str) -> bool {
    character.chars().next().is_none_or(char::is_whitespace)
}

fn cell_count(width: usize, height: usize) -> Option<usize> {
    let fits = |side| (1..=MAX_ART_SIDE).contains(&side);
    (fits(width) && fits(height)).then(|| width * height)
}

fn single_bytes(data: &str, keys: &HashMap<Cow<str>, u8>, count: usize) -> Option<Vec<u8>> {
    let mut table = [UNKNOWN; 256];
    table[9..14].fill(BLANK);
    table[usize::from(b' ')] = BLANK;
    table[usize::from(b'.')] = 0;
    for (key, &color) in keys {
        let &[byte] = key.as_bytes() else { continue };
        table[usize::from(byte)] = color;
    }
    let mut cells = Vec::with_capacity(count);
    for chunk in data.as_bytes().chunks(16) {
        let mut found = [0; 16];
        let found = &mut found[..chunk.len()];
        found.iter_mut().zip(chunk).for_each(|(color, &byte)| *color = table[usize::from(byte)]);
        if found.iter().fold(0, |most, &color| most.max(color)) < BLANK {
            cells.extend_from_slice(found);
        } else if found.contains(&UNKNOWN) {
            return None;
        } else {
            cells.extend(found.iter().filter(|&&color| color != BLANK));
        }
        if cells.len() > count {
            return None;
        }
    }
    (cells.len() == count).then_some(cells)
}

impl PixelArt {
    pub fn parse(
        data: &str,
        width: usize,
        height: usize,
        palette: &[(&str, u32)],
        characters: impl Fn(&str) -> Vec<&str>,
    ) -> Result<Self, String> {
        let Some(count) = cell_count(width, height) else {
            return Err(format!("pixels size: is [width, height], each 1…{MAX_ART_SIDE}"));
        };
        if palette.is_empty() || palette.len() > MAX_ART_COLORS {
            return Err(format!("pixels palette: has 1…{MAX_ART_COLORS} colours"));
        }
        let mut keys = HashMap::new();
        for (color, &(key, _)) in (1..).zip(palette) {
            let key = canonical(key);
            if key == "." || is_blank(&key) || keys.insert(key, color).is_some() {
                let rule = "are distinct single characters other than \".\" and space";
                return Err(format!("pixels palette keys {rule}"));
            }
        }
        let indices = match single_bytes(data, &keys, count) {
            Some(indices) => indices,
            None => Self::cells(data, &keys, [width, height], characters)?,
        };
        let palette = [0].into_iter().chain(palette.iter().map(|&(_, color)| color)).collect();
        Ok(Self { width, height, palette, indices })
    }

    fn cells(
        data: &str,
        keys: &HashMap<Cow<str>, u8>,
        [width, height]: [usize; 2],
        characters: impl Fn(&str) -> Vec<&str>,
    ) -> Result<Vec<u8>, String> {
        let count = width * height;
        let split = if data.is_ascii() { data.split_inclusive(|_: char| true).collect() } else { characters(data) };
        let mut cells = Vec::with_capacity(count);
        for character in split.into_iter().filter(|character| !is_blank(character)) {
            if cells.len() == count {
                return Err(format!("pixels data has more than {count} pixels"));
            }
            let known = if character == "." { Some(0) } else { keys.get(&canonical(character)).copied() };
            let missing = || format!("pixels data uses \"{character}\", which is not in the palette");
            cells.push(known.ok_or_else(missing)?);
        }
        if cells.len() != count {
            let found = cells.len();
            return Err(format!("pixels data has {found} pixels, size [{width}, {height}] needs {count}"));
        }
        Ok(cells)
    }

    pub fn color(text: &str) -> Option<u32> {
        let digits = text.strip_prefix('#').unwrap_or(text);
        if !digits.bytes().all(|digit| digit.is_ascii_hexdigit()) {
            return None;
        }
        let value = u32::from_str_radix(digits, 16).ok()?;
        let digit = |place: u32| (value >> (4 * place) & 15) * 17;
        let doubled = |count: u32| (0..count).fold(0, |all, place| all | digit(place) << (8 * place));
        match digits.len() {
            3 => Some(doubled(3) << 8 | 0xFF),
            4 => Some(doubled(4)),
            6 => Some(value << 8 | 0xFF),
            8 => Some(value),
            _ => None,
        }
    }

    pub fn encoded(&self) -> String {
        let mut text = String::with_capacity(64);
        let mut rest = self.indices.as_slice();
        while let Some(&color) = rest.first() {
            let run = run(rest, color);
            if run > 1 {
                push_number(run, &mut text);
            }
            text.extend(char::from_u32(65 + u32::from(color)));
            rest = &rest[run..];
        }
        text
    }

    pub fn decode(text: &str, width: usize, height: usize, colors: usize) -> Option<Vec<u8>> {
        let count = cell_count(width, height)?;
        if !(1..=MAX_ART_COLORS + 1).contains(&colors) || text.len() > count * 2 {
            return None;
        }
        let mut cells = Vec::with_capacity(count + SHORT);
        let mut run = 0;
        for &byte in text.as_bytes() {
            if byte.is_ascii_digit() {
                run = run * 10 + usize::from(byte - b'0');
                if run == 0 || run > count {
                    return None;
                }
                continue;
            }
            let color = byte.checked_sub(b'A').filter(|&color| usize::from(color) < colors)?;
            let length = run.max(1);
            if length > count - cells.len() {
                return None;
            }
            let end = cells.len() + length;
            if length <= SHORT {
                cells.extend_from_slice(&[color; SHORT]);
                cells.truncate(end);
            } else {
                cells.resize(end, color);
            }
            run = 0;
        }
        (run == 0 && cells.len() == count).then_some(cells)
    }

    pub fn premultiplied_rgba(&self) -> Vec<u8> {
        let Some(size) = self.width.checked_mul(self.height).and_then(|count| count.checked_mul(4)) else {
            return Vec::new();
        };
        let mut colors = [[0; 4]; 256];
        for (color, &rgba) in colors.iter_mut().zip(&self.palette).skip(1) {
            let [red, green, blue, alpha] = rgba.to_be_bytes();
            let scaled = |channel: u8| (u32::from(channel) * u32::from(alpha) / 255) as u8;
            *color = [scaled(red), scaled(green), scaled(blue), alpha];
        }
        let mut pixels = vec![0; size];
        for (pixel, &index) in pixels.as_chunks_mut::<4>().0.iter_mut().zip(&self.indices) {
            *pixel = colors[usize::from(index)];
        }
        pixels
    }
}

fn run(cells: &[u8], color: u8) -> usize {
    let short = cells.iter().take(16).take_while(|&&other| other == color).count();
    if short < 16 {
        return short;
    }
    let same = |chunk: &&[u8; 16]| chunk.iter().fold(0, |different, other| different | (other ^ color)) == 0;
    let length = cells.as_chunks::<16>().0.iter().take_while(same).count() * 16;
    length + cells[length..].iter().take_while(|&&other| other == color).count()
}

fn push_number(number: usize, text: &mut String) {
    if number >= 10 {
        push_number(number / 10, text);
    }
    text.push(char::from(b'0' + (number % 10) as u8));
}
