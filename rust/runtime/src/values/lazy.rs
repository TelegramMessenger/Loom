use super::{DYNAMIC, Error, Result, STRING_BYTES, VALUE_DEPTH};
use crate::model::{StringId, TableRange, Value};
use crate::session::same_bytes;
use std::collections::BTreeMap;
use std::sync::{Arc, OnceLock};

pub(crate) const CHUNKED: u32 = 1 << 30;
pub(crate) const LAZY_BASE: u32 = DYNAMIC | CHUNKED;
pub(crate) const LOCAL_BITS: u32 = 16;
pub(crate) const LOCAL_MASK: u32 = (1 << LOCAL_BITS) - 1;
pub(crate) const MAX_CHUNKS: usize = 1 << (30 - LOCAL_BITS);
pub(crate) const CHUNK_ROWS: usize = 32;
pub(crate) const MAX_LOCAL: usize = 65_000;
const SMALL: usize = 32;
const LOCAL_SHAPES: usize = 16;

#[inline]
pub(crate) fn is_lazy(id: u32) -> bool {
    id >= LAZY_BASE
}

#[inline]
pub(crate) fn lazy_parts(id: u32) -> (usize, usize) {
    let offset = id - LAZY_BASE;
    ((offset >> LOCAL_BITS) as usize, (offset & LOCAL_MASK) as usize)
}

#[inline]
pub(crate) fn lazy_id(chunk: usize, local: usize) -> u32 {
    LAZY_BASE | ((chunk as u32) << LOCAL_BITS) | (local as u32)
}

pub(crate) struct LazyBacking {
    pub(crate) bytes: Box<[u8]>,
    pub(crate) offsets: Box<[u32]>,
    pub(crate) shape: TableRange,
    pub(crate) field_count: u16,
    pub(crate) key_wire_lens: [u16; SMALL],
    pub(crate) input_for_sorted: [u8; SMALL],
    pub(crate) sorted_for_input: [u8; SMALL],
    pub(crate) sorted_input: bool,
    pub(crate) shaped_wire: bool,
}

pub(crate) struct ChunkData {
    pub(crate) text: String,
    pub(crate) ends: Vec<u32>,
    pub(crate) items: Vec<Value>,
    pub(crate) keys: Vec<StringId>,
    pub(crate) records: Vec<(TableRange, TableRange)>,
}

pub(crate) struct LazyChunk {
    pub(crate) backing: Arc<LazyBacking>,
    pub(crate) first_row: u32,
    pub(crate) row_count: u16,
    pub(crate) data: OnceLock<ChunkData>,
}

impl LazyChunk {
    pub(crate) fn new(backing: Arc<LazyBacking>, first_row: u32, row_count: u16) -> Self {
        Self {
            backing,
            first_row,
            row_count,
            data: OnceLock::new(),
        }
    }

    #[inline]
    pub(crate) fn materialized(&self) -> Option<&ChunkData> {
        self.data.get()
    }

    #[inline]
    pub(crate) fn data(&self, chunk_idx: usize) -> &ChunkData {
        self.data.get_or_init(|| decode_chunk(self, chunk_idx))
    }

    pub(crate) fn string(&self, chunk_idx: usize, local: usize) -> Result<&str> {
        let data = self.data(chunk_idx);
        let end = *data.ends.get(local).ok_or(Error::InvalidReference)? as usize;
        let start = if local == 0 {
            0
        } else {
            data.ends[local - 1] as usize
        };
        data.text.get(start..end).ok_or(Error::InvalidReference)
    }

    pub(crate) fn list(&self, chunk_idx: usize, local: usize, count: usize) -> Result<&[Value]> {
        let data = self.data(chunk_idx);
        let end = local.checked_add(count).ok_or(Error::InvalidReference)?;
        data.items.get(local..end).ok_or(Error::InvalidReference)
    }

    pub(crate) fn record<'a>(
        &'a self,
        chunk_idx: usize,
        local: usize,
        arena_keys: &'a [StringId],
    ) -> Result<(&'a [StringId], &'a [Value])> {
        let data = self.data(chunk_idx);
        let &(keys_range, vals_range) = data.records.get(local).ok_or(Error::InvalidReference)?;
        let keys = if keys_range.start >= CHUNKED {
            TableRange {
                start: keys_range.start - CHUNKED,
                ..keys_range
            }
            .slice(&data.keys)
            .ok_or(Error::InvalidReference)?
        } else {
            keys_range
                .slice(arena_keys)
                .ok_or(Error::InvalidReference)?
        };
        let vals = vals_range
            .slice(&data.items)
            .ok_or(Error::InvalidReference)?;
        Ok((keys, vals))
    }
}

#[inline]
fn take_u32(cur: &mut &[u8]) -> Option<usize> {
    let (&bytes, rest) = cur.split_first_chunk::<4>()?;
    *cur = rest;
    Some(u32::from_le_bytes(bytes) as usize)
}

#[inline]
fn take_bytes<'a>(cur: &mut &'a [u8]) -> Option<&'a [u8]> {
    let n = take_u32(cur)?;
    let (bytes, rest) = cur.split_at_checked(n)?;
    *cur = rest;
    Some(bytes)
}

#[inline]
fn skip_bytes(cur: &mut &[u8]) -> Option<()> {
    let n = take_u32(cur)?;
    *cur = cur.get(n..)?;
    Some(())
}

#[inline(always)]
fn skip_value_inline(cur: &mut &[u8]) -> Option<()> {
    match *cur {
        [0..=2, rest @ ..] => {
            *cur = rest;
            Some(())
        }
        [3 | 4, rest @ ..] => {
            *cur = rest.get(8..)?;
            Some(())
        }
        [5, b0, b1, b2, b3, rest @ ..] => {
            let n = u32::from_le_bytes([*b0, *b1, *b2, *b3]) as usize;
            *cur = rest.get(n..)?;
            Some(())
        }
        [tag, rest @ ..] => {
            *cur = rest;
            skip_compound(*tag, cur)
        }
        [] => None,
    }
}

#[cold]
fn skip_compound(tag: u8, cur: &mut &[u8]) -> Option<()> {
    match tag {
        6 => {
            let n = take_u32(cur)?;
            if n == 0 {
                return Some(());
            }
            if let Some(body) = cur.get(..n * 9)
                && body
                    .chunks_exact(9)
                    .all(|chunk| chunk[0].wrapping_sub(3) <= 1)
            {
                *cur = &cur[n * 9..];
                return Some(());
            }
            for _ in 0..n {
                skip_value_inline(cur)?;
            }
            Some(())
        }
        7 => {
            let n = take_u32(cur)?;
            for _ in 0..n {
                skip_bytes(cur)?;
                skip_value_inline(cur)?;
            }
            Some(())
        }
        _ => None,
    }
}

impl LazyBacking {
    #[inline]
    pub(crate) fn input_pos_for_sorted(&self, sorted_pos: u32) -> Option<usize> {
        if sorted_pos == u32::MAX {
            return None;
        }
        let pos = sorted_pos as usize;
        if self.sorted_input {
            (pos < self.field_count as usize).then_some(pos)
        } else {
            self.input_for_sorted.get(pos).map(|&i| i as usize)
        }
    }
}

#[inline(always)]
fn skip_fields<'a>(
    cur: &mut &'a [u8],
    backing: &LazyBacking,
    from: usize,
    to: usize,
) -> Option<()> {
    if backing.shaped_wire {
        for _ in from..to {
            skip_value_inline(cur)?;
        }
    } else {
        for &klen in &backing.key_wire_lens[from..to] {
            *cur = cur.get(klen as usize..)?;
            skip_value_inline(cur)?;
        }
    }
    Some(())
}

#[inline(always)]
pub(crate) fn peek_two_slices<'a>(
    backing: &'a LazyBacking,
    row_index: usize,
    pos_a: Option<usize>,
    pos_b: Option<usize>,
) -> Option<(Option<&'a [u8]>, Option<&'a [u8]>)> {
    let start = *backing.offsets.get(row_index)? as usize;
    let end = *backing.offsets.get(row_index + 1)? as usize;
    let mut cur = backing.bytes.get(start + 5..end)?;
    match (pos_a, pos_b) {
        (None, None) => Some((None, None)),
        (Some(a), None) => {
            skip_fields(&mut cur, backing, 0, a)?;
            if !backing.shaped_wire {
                cur = cur.get(backing.key_wire_lens[a] as usize..)?;
            }
            Some((Some(cur), None))
        }
        (None, Some(b)) => {
            skip_fields(&mut cur, backing, 0, b)?;
            if !backing.shaped_wire {
                cur = cur.get(backing.key_wire_lens[b] as usize..)?;
            }
            Some((None, Some(cur)))
        }
        (Some(a), Some(b)) => {
            let (lo, hi) = if a <= b { (a, b) } else { (b, a) };
            skip_fields(&mut cur, backing, 0, lo)?;
            if !backing.shaped_wire {
                cur = cur.get(backing.key_wire_lens[lo] as usize..)?;
            }
            let s_lo = cur;
            let s_hi = if hi == lo {
                s_lo
            } else {
                skip_value_inline(&mut cur)?;
                skip_fields(&mut cur, backing, lo + 1, hi)?;
                if !backing.shaped_wire {
                    cur = cur.get(backing.key_wire_lens[hi] as usize..)?;
                }
                cur
            };
            if a <= b {
                Some((Some(s_lo), Some(s_hi)))
            } else {
                Some((Some(s_hi), Some(s_lo)))
            }
        }
    }
}

#[inline(always)]
pub(crate) fn slice_str_bytes<'a>(mut cur: &'a [u8]) -> Option<&'a [u8]> {
    if *cur.first()? != 5 {
        return None;
    }
    cur = &cur[1..];
    take_bytes(&mut cur)
}

#[inline(always)]
pub(crate) fn peek_field_slice<'a>(
    backing: &'a LazyBacking,
    row_index: usize,
    sorted_pos: usize,
) -> Option<&'a [u8]> {
    let start = *backing.offsets.get(row_index)? as usize;
    let end = *backing.offsets.get(row_index + 1)? as usize;
    let mut cur = backing.bytes.get(start + 5..end)?;
    let target = if backing.sorted_input {
        sorted_pos
    } else {
        *backing.input_for_sorted.get(sorted_pos)? as usize
    };
    if backing.shaped_wire {
        for _ in 0..target {
            skip_value_inline(&mut cur)?;
        }
    } else {
        let lens = &backing.key_wire_lens;
        for &klen in &lens[..target] {
            cur = cur.get(klen as usize..)?;
            skip_value_inline(&mut cur)?;
        }
        cur = cur.get(*lens.get(target)? as usize..)?;
    }
    Some(cur)
}

#[inline(always)]
pub(crate) fn peek_str_bytes<'a>(
    backing: &'a LazyBacking,
    row_index: usize,
    sorted_pos: usize,
) -> Option<&'a [u8]> {
    let mut cur = peek_field_slice(backing, row_index, sorted_pos)?;
    if *cur.first()? != 5 {
        return None;
    }
    cur = &cur[1..];
    take_bytes(&mut cur)
}

#[inline(always)]
pub(crate) fn peek_str_at<'a>(
    backing: &'a LazyBacking,
    row_index: usize,
    sorted_pos: usize,
) -> Option<&'a str> {
    std::str::from_utf8(peek_str_bytes(backing, row_index, sorted_pos)?).ok()
}

pub(crate) enum Peeked {
    Ready(Value),
    Text,
    Complex,
}

#[inline(always)]
pub(crate) fn peek_field(
    backing: &LazyBacking,
    row_index: usize,
    sorted_pos: usize,
) -> Option<Peeked> {
    let cur = peek_field_slice(backing, row_index, sorted_pos)?;
    let (&tag, rest) = cur.split_first()?;
    match tag {
        0 => Some(Peeked::Ready(Value::Null)),
        1 => Some(Peeked::Ready(Value::Bool(false))),
        2 => Some(Peeked::Ready(Value::Bool(true))),
        3 => {
            let (&bytes, _) = rest.split_first_chunk::<8>()?;
            Some(Peeked::Ready(Value::Int(i64::from_le_bytes(bytes))))
        }
        4 => {
            let (&bytes, _) = rest.split_first_chunk::<8>()?;
            Some(Peeked::Ready(Value::Double(f64::from_le_bytes(bytes))))
        }
        5 => Some(Peeked::Text),
        _ => Some(Peeked::Complex),
    }
}

struct LocalShape<'a> {
    names: [&'a [u8]; SMALL],
    len: usize,
    dest: [u8; SMALL],
    shape: TableRange,
}

struct ChunkDecoder<'a> {
    base: u32,
    text: String,
    ends: Vec<u32>,
    items: Vec<Value>,
    keys: Vec<StringId>,
    records: Vec<(TableRange, TableRange)>,
    empty_string: Option<u32>,
    shapes: Vec<LocalShape<'a>>,
}

impl<'a> ChunkDecoder<'a> {
    fn push_str(&mut self, text: &str) -> Value {
        if text.is_empty() {
            if let Some(id) = self.empty_string {
                return Value::String(StringId(self.base | id));
            }
            let idx = self.ends.len() as u32;
            self.ends.push(self.text.len() as u32);
            self.empty_string = Some(idx);
            return Value::String(StringId(self.base | idx));
        }
        let idx = self.ends.len() as u32;
        self.text.push_str(text);
        self.ends.push(self.text.len() as u32);
        Value::String(StringId(self.base | idx))
    }

    #[inline]
    fn empty_list(&self) -> Value {
        Value::List(TableRange {
            start: self.base | self.items.len() as u32,
            count: 0,
        })
    }

    fn value(&mut self, cur: &mut &'a [u8], depth: usize) -> Value {
        if depth > VALUE_DEPTH {
            return Value::Null;
        }
        let Some((&tag, rest)) = cur.split_first() else {
            return Value::Null;
        };
        *cur = rest;
        match tag {
            0 => Value::Null,
            1 => Value::Bool(false),
            2 => Value::Bool(true),
            3 => {
                let Some((&bytes, rest)) = cur.split_first_chunk::<8>() else {
                    return Value::Null;
                };
                *cur = rest;
                Value::Int(i64::from_le_bytes(bytes))
            }
            4 => {
                let Some((&bytes, rest)) = cur.split_first_chunk::<8>() else {
                    return Value::Null;
                };
                *cur = rest;
                Value::Double(f64::from_le_bytes(bytes))
            }
            5 => {
                let Some(bytes) = take_bytes(cur) else {
                    return Value::Null;
                };
                if bytes.len() > STRING_BYTES {
                    return Value::Null;
                }
                let Ok(s) = std::str::from_utf8(bytes) else {
                    return Value::Null;
                };
                self.push_str(s)
            }
            6 => self.list(cur, depth + 1),
            7 => self.nested_record(cur, depth + 1),
            _ => Value::Null,
        }
    }

    fn list(&mut self, cur: &mut &'a [u8], depth: usize) -> Value {
        let Some(n) = take_u32(cur) else {
            return self.empty_list();
        };
        if n == 0 {
            return self.empty_list();
        }
        if let Some(body) = cur.get(..n * 9) {
            let mut all_doubles = true;
            for i in 0..n {
                if body[i * 9] != 4 {
                    all_doubles = false;
                    break;
                }
            }
            if all_doubles {
                let start = self.items.len() as u32;
                self.items.reserve(n);
                for chunk in body.chunks_exact(9) {
                    let bytes: [u8; 8] = chunk[1..9].try_into().unwrap();
                    self.items.push(Value::Double(f64::from_le_bytes(bytes)));
                }
                *cur = &cur[n * 9..];
                return Value::List(TableRange {
                    start: self.base | start,
                    count: n as u32,
                });
            }
        }
        let start = self.items.len();
        self.items.resize(start + n, Value::Null);
        for i in 0..n {
            let item = self.value(cur, depth);
            self.items[start + i] = item;
        }
        Value::List(TableRange {
            start: self.base | start as u32,
            count: n as u32,
        })
    }

    fn nested_record(&mut self, cur: &mut &'a [u8], depth: usize) -> Value {
        let Some(n) = take_u32(cur) else {
            return Value::Null;
        };
        if n == 0 {
            let id = self.records.len() as u32;
            let empty = TableRange {
                start: CHUNKED | self.keys.len() as u32,
                count: 0,
            };
            let vals = TableRange {
                start: self.items.len() as u32,
                count: 0,
            };
            self.records.push((empty, vals));
            return Value::Record(self.base | id);
        }
        if n <= SMALL {
            let mut names = [&[][..]; SMALL];
            let mut vals = [Value::Null; SMALL];
            let mut ascii = true;
            let mut sorted = true;
            for i in 0..n {
                let Some(name) = take_bytes(cur) else {
                    return Value::Null;
                };
                if !name.is_ascii() {
                    ascii = false;
                }
                if i > 0 && names[i - 1] >= name {
                    sorted = false;
                }
                names[i] = name;
                vals[i] = self.value(cur, depth);
            }
            if ascii {
                if let Some(found) = self.shapes.iter().find(|s| {
                    s.len == n
                        && s.names[..n]
                            .iter()
                            .zip(&names[..n])
                            .all(|(a, b)| same_bytes(a, b))
                }) {
                    let shape = found.shape;
                    let dest = found.dest;
                    let mut ordered = [Value::Null; SMALL];
                    for i in 0..n {
                        ordered[dest[i] as usize] = vals[i];
                    }
                    let start = self.items.len() as u32;
                    self.items.extend_from_slice(&ordered[..n]);
                    let id = self.records.len() as u32;
                    self.records.push((
                        shape,
                        TableRange {
                            start,
                            count: n as u32,
                        },
                    ));
                    return Value::Record(self.base | id);
                }
                if sorted {
                    let keys_start = self.keys.len() as u32;
                    let mut dest = [0u8; SMALL];
                    for i in 0..n {
                        dest[i] = i as u8;
                        let s = std::str::from_utf8(names[i]).unwrap_or("");
                        let Value::String(sid) = self.push_str(s) else {
                            unreachable!()
                        };
                        self.keys.push(sid);
                    }
                    let shape = TableRange {
                        start: CHUNKED | keys_start,
                        count: n as u32,
                    };
                    if self.shapes.len() < LOCAL_SHAPES {
                        self.shapes.push(LocalShape {
                            names,
                            len: n,
                            dest,
                            shape,
                        });
                    }
                    let start = self.items.len() as u32;
                    self.items.extend_from_slice(&vals[..n]);
                    let id = self.records.len() as u32;
                    self.records.push((
                        shape,
                        TableRange {
                            start,
                            count: n as u32,
                        },
                    ));
                    return Value::Record(self.base | id);
                }
                let mut order = [0usize; SMALL];
                for i in 0..n {
                    order[i] = i;
                }
                order[..n].sort_by(|&a, &b| names[a].cmp(names[b]));
                if order[..n].windows(2).all(|w| names[w[0]] != names[w[1]]) {
                    let keys_start = self.keys.len() as u32;
                    let mut dest = [0u8; SMALL];
                    let mut ordered = [Value::Null; SMALL];
                    for (sorted_pos, &input_pos) in order[..n].iter().enumerate() {
                        dest[input_pos] = sorted_pos as u8;
                        ordered[sorted_pos] = vals[input_pos];
                        let s = std::str::from_utf8(names[input_pos]).unwrap_or("");
                        let Value::String(sid) = self.push_str(s) else {
                            unreachable!()
                        };
                        self.keys.push(sid);
                    }
                    let shape = TableRange {
                        start: CHUNKED | keys_start,
                        count: n as u32,
                    };
                    if self.shapes.len() < LOCAL_SHAPES {
                        self.shapes.push(LocalShape {
                            names,
                            len: n,
                            dest,
                            shape,
                        });
                    }
                    let start = self.items.len() as u32;
                    self.items.extend_from_slice(&ordered[..n]);
                    let id = self.records.len() as u32;
                    self.records.push((
                        shape,
                        TableRange {
                            start,
                            count: n as u32,
                        },
                    ));
                    return Value::Record(self.base | id);
                }
            }
            let mut fields = BTreeMap::new();
            for i in 0..n {
                let s = std::str::from_utf8(names[i]).unwrap_or("");
                let key = loom_strings::canonical(s);
                fields
                    .entry(key)
                    .and_modify(|pair: &mut (&str, Value)| pair.1 = vals[i])
                    .or_insert((s, vals[i]));
            }
            return self.finish_btree_record(fields);
        }
        let mut fields = BTreeMap::new();
        for _ in 0..n {
            let Some(name) = take_bytes(cur) else {
                return Value::Null;
            };
            let s = std::str::from_utf8(name).unwrap_or("");
            let val = self.value(cur, depth);
            let key = loom_strings::canonical(s);
            fields
                .entry(key)
                .and_modify(|pair: &mut (&str, Value)| pair.1 = val)
                .or_insert((s, val));
        }
        self.finish_btree_record(fields)
    }

    fn finish_btree_record(
        &mut self,
        fields: BTreeMap<std::borrow::Cow<'a, str>, (&'a str, Value)>,
    ) -> Value {
        let count = fields.len() as u32;
        let keys_start = self.keys.len() as u32;
        let vals_start = self.items.len() as u32;
        self.keys.reserve(fields.len());
        self.items.reserve(fields.len());
        for (_, (name, val)) in fields {
            let Value::String(sid) = self.push_str(name) else {
                unreachable!()
            };
            self.keys.push(sid);
            self.items.push(val);
        }
        let shape = TableRange {
            start: CHUNKED | keys_start,
            count,
        };
        let vals = TableRange {
            start: vals_start,
            count,
        };
        let id = self.records.len() as u32;
        self.records.push((shape, vals));
        Value::Record(self.base | id)
    }
}

fn decode_chunk(chunk: &LazyChunk, chunk_idx: usize) -> ChunkData {
    let backing = &chunk.backing;
    let first = chunk.first_row as usize;
    let count = chunk.row_count as usize;
    let field_count = backing.field_count as usize;
    let base = LAZY_BASE | ((chunk_idx as u32) << LOCAL_BITS);
    let mut decoder = ChunkDecoder {
        base,
        text: String::new(),
        ends: Vec::new(),
        items: Vec::with_capacity(count * field_count),
        keys: Vec::new(),
        records: vec![(TableRange::default(), TableRange::default()); count],
        empty_string: None,
        shapes: Vec::new(),
    };
    let mut fields = [Value::Null; SMALL];
    for r in 0..count {
        let start = backing.offsets[first + r] as usize;
        let end = backing.offsets[first + r + 1] as usize;
        let mut cur = &backing.bytes[start + 5..end];
        if backing.sorted_input {
            for (i, field) in fields.iter_mut().take(field_count).enumerate() {
                if !backing.shaped_wire {
                    cur = &cur[backing.key_wire_lens[i] as usize..];
                }
                *field = decoder.value(&mut cur, 2);
            }
        } else {
            for i in 0..field_count {
                if !backing.shaped_wire {
                    cur = &cur[backing.key_wire_lens[i] as usize..];
                }
                let at = backing.sorted_for_input[i] as usize;
                fields[at] = decoder.value(&mut cur, 2);
            }
        }
        let vals_start = decoder.items.len() as u32;
        decoder.items.extend_from_slice(&fields[..field_count]);
        decoder.records[r] = (
            backing.shape,
            TableRange {
                start: vals_start,
                count: field_count as u32,
            },
        );
    }
    ChunkData {
        text: decoder.text,
        ends: decoder.ends,
        items: decoder.items,
        keys: decoder.keys,
        records: decoder.records,
    }
}
