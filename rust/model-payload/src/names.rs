use std::borrow::Cow;
use std::collections::HashSet;

#[derive(Default)]
pub(super) struct Names<'a>(HashSet<Cow<'a, str>>);

const CLASSES: &[[u8; 5]] = include_bytes!("../unicode/classes.bin").as_chunks().0;
const INDEXES: &[[u8; 7]] = include_bytes!("../unicode/indexes.bin").as_chunks().0;
const VALUES: &[[u8; 4]] = include_bytes!("../unicode/values.bin").as_chunks().0;

fn lookup<const N: usize>(rows: &[[u8; N]], scalar: u32) -> Option<&[u8; N]> {
    let i = rows
        .binary_search_by_key(&scalar, |r| u32::from_le_bytes([r[0], r[1], r[2], r[3]]))
        .ok()?;
    rows.get(i)
}

fn combining_class(c: u32) -> u8 {
    #[cfg(not(target_vendor = "apple"))]
    if matches!(c, 0x1acf..=0x1add | 0x1ae0..=0x1aeb | 0x10efa..=0x10efb
        | 0x1e6e3 | 0x1e6e6 | 0x1e6ee..=0x1e6ef | 0x1e6f5)
    {
        return 0;
    }
    lookup(CLASSES, c).map_or(0, |row| row[4])
}

impl<'a> Names<'a> {
    pub(super) fn insert(&mut self, text: &'a str) -> bool {
        if text.is_ascii() {
            return self.0.insert(Cow::Borrowed(text));
        }
        let mut scalars = Vec::with_capacity(text.len());
        let mut append = |c| {
            let class = combining_class(c);
            let index = if class == 0 {
                scalars.len()
            } else {
                scalars
                    .iter()
                    .rposition(|&(_, previous)| previous <= class)
                    .map_or(0, |i| i + 1)
            };
            scalars.insert(index, (c, class));
        };
        for c in text.chars().map(u32::from) {
            if (0xac00..0xd7a4).contains(&c) {
                let syllable = c - 0xac00;
                append(0x1100 + syllable / 588);
                append(0x1161 + syllable / 28 % 21);
                if syllable % 28 != 0 {
                    append(0x11a7 + syllable % 28)
                }
            } else if let Some(row) = lookup(INDEXES, c) {
                let start = u16::from_le_bytes([row[4], row[5]]) as usize;
                for word in &VALUES[start..start + row[6] as usize] {
                    append(u32::from_le_bytes(*word));
                }
            } else {
                append(c)
            }
        }
        let normalized = scalars
            .into_iter()
            .filter_map(|(c, _)| char::from_u32(c))
            .collect();
        self.0.insert(Cow::Owned(normalized))
    }
}
