use crate::binary::Constants;
use crate::model::Value::{self, *};
use crate::values::{Arena, COLLECTION_LIMIT, Error, Result, STRING_BYTES, Values};
use std::ops::Range;

#[derive(Clone, Copy, Debug)]
pub(crate) struct Cluster {
    pub(crate) end: u32,
    pub(crate) spelling: u32,
    pub(crate) whitespace: bool,
}

struct Text<'a> {
    source: &'a str,
    clusters: &'a [Cluster],
}
impl<'a> Text<'a> {
    fn new(source: &'a str, clusters: &'a [Cluster]) -> Result<Self> {
        if source.len() > STRING_BYTES || clusters.len() > source.len() {
            return Err(Error::Limit("grapheme reply"));
        }
        let mut previous = 0;
        for cluster in clusters {
            let end = cluster.end as usize;
            if end <= previous || !source.is_char_boundary(end) {
                return Err(Error::InvalidReference);
            }
            previous = end;
        }
        if previous != source.len() {
            return Err(Error::InvalidReference);
        }
        Ok(Self { source, clusters })
    }
    fn offset(&self, n: usize) -> usize {
        if n == 0 {
            0
        } else {
            self.clusters[n - 1].end as usize
        }
    }
    fn slice(&self, range: Range<usize>) -> &str {
        &self.source[self.offset(range.start)..self.offset(range.end)]
    }
    fn find(&self, query: &Self, start: usize) -> i64 {
        if start > self.clusters.len() {
            return -1;
        }
        let needle = query.clusters;
        if needle.is_empty() {
            return start as i64;
        }
        if needle.len() > self.clusters.len() - start {
            return -1;
        }
        let mut matched = 0;
        let mut prefix = vec![0; needle.len()];
        for i in 1..needle.len() {
            while matched != 0 && needle[i].spelling != needle[matched].spelling {
                matched = prefix[matched - 1]
            }
            if needle[i].spelling == needle[matched].spelling {
                matched += 1
            }
            prefix[i] = matched;
        }
        matched = 0;
        for (i, c) in self.clusters.iter().enumerate().skip(start) {
            while matched != 0 && c.spelling != needle[matched].spelling {
                matched = prefix[matched - 1]
            }
            if c.spelling == needle[matched].spelling {
                matched += 1
            }
            if matched == needle.len() {
                return (i + 1 - matched) as i64;
            }
        }
        -1
    }
}

pub(crate) fn resolve(
    c: &Constants<'_>,
    arena: &mut Arena,
    op: u8,
    args: &[Value],
    source_clusters: &[Cluster],
    part_clusters: &[Cluster],
) -> Result<Value> {
    let v = Values {
        constants: c,
        arena,
    };
    let a = args.first().copied().unwrap_or(Null);
    let b = args.get(1).copied().unwrap_or(Null);
    let third = args.get(2).copied().unwrap_or(Null);
    let source = super::text::text(v, a)?;
    let text = Text::new(&source, source_clusters)?;
    let count = text.clusters.len();
    let original = |s: &str| {
        if s.len() == source.len() && matches!(a, String(_)) {
            Some(a)
        } else {
            None
        }
    };
    Ok(match op {
        0 => Int(count as i64),
        20 => {
            if count <= 1 && matches!(a, String(_)) {
                return Ok(a);
            }
            let mut out = std::string::String::with_capacity(source.len());
            for i in (0..count).rev() {
                out.push_str(text.slice(i..i + 1))
            }
            arena.string(out)?
        }
        24 | 31 => {
            let span = if op == 31 {
                let position = |value, default| {
                    v.integer(value)
                        .map_or(default, |x| (x.max(0) as usize).min(count))
                };
                let start = position(b, 0);
                start..position(third, count).max(start)
            } else {
                let start = text
                    .clusters
                    .iter()
                    .position(|c| !c.whitespace)
                    .unwrap_or(count);
                let end = text
                    .clusters
                    .iter()
                    .rposition(|c| !c.whitespace)
                    .map_or(start, |i| i + 1);
                start..end
            };
            let selected = text.slice(span);
            if let Some(s) = original(selected) {
                s
            } else {
                arena.string(selected.to_owned())?
            }
        }
        32 | 33 => {
            let pad = if args.len() > 2 {
                super::text::text(v, third)?
            } else {
                " ".into()
            };
            let pattern = Text::new(&pad, part_clusters)?;
            let missing = (v.integer(b).unwrap_or(0).clamp(0, STRING_BYTES as i64) as usize)
                .saturating_sub(count);
            if missing == 0 || pattern.clusters.is_empty() {
                if let Some(s) = original(&source) {
                    return Ok(s);
                } else {
                    return arena.string(source.into_owned());
                }
            }
            let n = missing / pattern.clusters.len();
            let tail = pattern.slice(0..missing % pattern.clusters.len());
            let size = source.len() + n * pad.len() + tail.len();
            if size > STRING_BYTES {
                return Ok(Null);
            }
            let mut out = std::string::String::with_capacity(size);
            if op == 33 {
                out.push_str(&source)
            }
            for _ in 0..n {
                out.push_str(&pad)
            }
            out.push_str(tail);
            if op == 32 {
                out.push_str(&source)
            }
            arena.string(out)?
        }
        11 | 46 | 47 | 74 => {
            if op != 11 && !matches!(b, String(_)) {
                return Ok(Null);
            }
            let other = super::text::text(v, b)?;
            let query = Text::new(&other, part_clusters)?;
            let n = query.clusters.len();
            match op {
                11 => Bool(text.find(&query, 0) >= 0),
                74 => Int(text.find(&query, v.integer(third).unwrap_or(0).max(0) as usize)),
                _ if n > count => Bool(false),
                _ => {
                    let start = if op == 46 { 0 } else { count - n };
                    Bool(
                        text.clusters[start..start + n]
                            .iter()
                            .zip(query.clusters)
                            .all(|(a, b)| a.spelling == b.spelling),
                    )
                }
            }
        }
        96 => {
            let mut words = Vec::new();
            let mut i = 0;
            while i < count {
                if text.clusters[i].whitespace {
                    i += 1;
                    continue;
                }
                let start = i;
                i += 1;
                while i < count && !text.clusters[i].whitespace {
                    i += 1
                }
                if words.len() == COLLECTION_LIMIT {
                    return Ok(Null);
                }
                words.push(text.slice(start..i).to_owned());
            }
            let values = words
                .into_iter()
                .map(|s| arena.string(s))
                .collect::<Result<Vec<_>>>()?;
            arena.list(&values)?
        }
        _ => return Err(Error::Builtin(op)),
    })
}
