use super::{
    Arena, ArenaMark, CHUNKED, DYNAMIC, LazyChunk, TableRange, is_lazy, lazy_parts,
};
use crate::model::{StringId, Value};
use crate::span_storage::SpanStorage;
use std::collections::HashMap;

const UNKNOWN: u32 = u32::MAX;

struct Young {
    text: String,
    ends: Vec<u32>,
    items: Vec<Value>,
    keys: Vec<StringId>,
    records: Vec<(TableRange, TableRange)>,
    spans: SpanStorage,
    chunks: Vec<LazyChunk>,
}

pub(crate) struct Sweep<'a> {
    arena: &'a mut Arena,
    mark: ArenaMark,
    young: Young,
    strings: Vec<u32>,
    records: Vec<u32>,
    spans: Vec<u32>,
    lists: HashMap<(u32, u32), u32>,
    shapes: HashMap<(u32, u32), u32>,
    chunk_strings: HashMap<u32, u32>,
    chunk_records: HashMap<u32, u32>,
    chunk_lists: HashMap<(u32, u32), u32>,
    chunk_shapes: HashMap<(usize, u32, u32), u32>,
}

impl Arena {
    pub(crate) fn sweep(&mut self, mark: ArenaMark) -> Sweep<'_> {
        let text = self.ends[..mark.ends].last().copied().unwrap_or(0) as usize;
        let chunks = self.chunks.split_off(mark.chunks);
        let young = Young {
            text: self.text[text..].to_owned(),
            ends: self.ends[mark.ends..].iter().map(|end| end - text as u32).collect(),
            items: self.items[mark.items..].to_vec(),
            keys: self.keys[mark.keys..].to_vec(),
            records: self.records[mark.records..].to_vec(),
            spans: self.spans.after(mark.spans),
            chunks,
        };
        self.rewind(mark);
        Sweep {
            strings: vec![UNKNOWN; young.ends.len()],
            records: vec![UNKNOWN; young.records.len()],
            spans: vec![UNKNOWN; young.spans.count()],
            lists: HashMap::new(),
            shapes: HashMap::new(),
            chunk_strings: HashMap::new(),
            chunk_records: HashMap::new(),
            chunk_lists: HashMap::new(),
            chunk_shapes: HashMap::new(),
            arena: self,
            mark,
            young,
        }
    }

    pub(crate) fn compact(&mut self, reserve: ArenaMark) -> Sweep<'_> {
        let mut fresh = Self {
            app: self.app,
            forms: self.forms.clone(),
            ..Default::default()
        };
        fresh.reserve_for(self, reserve);
        let old = std::mem::replace(self, fresh);
        let young = Young {
            text: old.text,
            ends: old.ends,
            items: old.items,
            keys: old.keys,
            records: old.records,
            spans: old.spans,
            chunks: old.chunks,
        };
        Sweep {
            strings: vec![UNKNOWN; young.ends.len()],
            records: vec![UNKNOWN; young.records.len()],
            spans: vec![UNKNOWN; young.spans.count()],
            lists: HashMap::new(),
            shapes: HashMap::new(),
            chunk_strings: HashMap::new(),
            chunk_records: HashMap::new(),
            chunk_lists: HashMap::new(),
            chunk_shapes: HashMap::new(),
            arena: self,
            mark: ArenaMark::default(),
            young,
        }
    }
}

impl Sweep<'_> {
    fn count(&mut self, bytes: usize) {
        self.arena.bytes = (self.arena.bytes + bytes).min(self.arena.limit());
    }

    fn string(&mut self, id: StringId) -> StringId {
        if is_lazy(id.0) {
            let (chunk_idx, local) = lazy_parts(id.0);
            let Some(rel) = chunk_idx.checked_sub(self.mark.chunks) else {
                return id;
            };
            if let Some(&kept) = self.chunk_strings.get(&id.0) {
                return StringId(DYNAMIC | kept);
            }
            let text = self.young.chunks[rel]
                .string(chunk_idx, local)
                .unwrap_or("")
                .to_owned();
            let kept = self.arena.ends.len() as u32;
            self.arena.text.push_str(&text);
            self.arena.ends.push(self.arena.text.len() as u32);
            self.count(text.len() + size_of::<u32>());
            self.chunk_strings.insert(id.0, kept);
            return StringId(DYNAMIC | kept);
        }
        let Some(at) = id.0.checked_sub(DYNAMIC + self.mark.ends as u32) else {
            return id;
        };
        let at = at as usize;
        if self.strings[at] == UNKNOWN {
            let start = if at == 0 { 0 } else { self.young.ends[at - 1] };
            let text = &self.young.text[start as usize..self.young.ends[at] as usize];
            self.strings[at] = self.arena.ends.len() as u32;
            self.arena.text.push_str(text);
            self.arena.ends.push(self.arena.text.len() as u32);
            let bytes = text.len() + size_of::<u32>();
            self.count(bytes);
        }
        StringId(DYNAMIC | self.strings[at])
    }

    fn items(&mut self, range: TableRange) -> TableRange {
        let from = range.start as usize - self.mark.items;
        let start = self.arena.items.len();
        let end = start + range.count as usize;
        self.arena.items.resize(end, Value::Null);
        for at in 0..range.count as usize {
            let value = self.value(self.young.items[from + at]);
            self.arena.items[start + at] = value;
        }
        self.count(range.count as usize * size_of::<Value>());
        TableRange { start: start as u32, ..range }
    }

    fn shape(&mut self, range: TableRange) -> TableRange {
        if range.count == 0 {
            let start = range.start.min(self.mark.keys as u32);
            return TableRange { start, count: 0 };
        }
        if ((range.start + range.count) as usize) <= self.mark.keys {
            return range;
        }
        let known = self.shapes.get(&(range.start, range.count)).copied();
        let start = known.unwrap_or_else(|| {
            let from = range.start as usize - self.mark.keys;
            let keys: Vec<_> = (0..range.count as usize)
                .map(|at| self.string(self.young.keys[from + at]))
                .collect();
            let start = self.arena.keys.len() as u32;
            self.count(size_of_val(keys.as_slice()));
            self.arena.keys.extend(keys);
            self.shapes.insert((range.start, range.count), start);
            start
        });
        TableRange { start, ..range }
    }

    fn record(&mut self, id: u32) -> u32 {
        if is_lazy(id) {
            let (chunk_idx, local) = lazy_parts(id);
            let Some(rel) = chunk_idx.checked_sub(self.mark.chunks) else {
                return id;
            };
            if let Some(&kept) = self.chunk_records.get(&id) {
                return DYNAMIC | kept;
            }
            let (keys_range, vals_copy, local_keys) = {
                let data = self.young.chunks[rel].data(chunk_idx);
                let (kr, vr) = data.records[local];
                let vals = data.items[vr.start as usize..(vr.start + vr.count) as usize].to_vec();
                let lk = if kr.start >= CHUNKED {
                    let s = (kr.start - CHUNKED) as usize;
                    Some(data.keys[s..s + kr.count as usize].to_vec())
                } else {
                    None
                };
                (kr, vals, lk)
            };
            let shape = if let Some(lk) = local_keys {
                let key = (rel, keys_range.start, keys_range.count);
                let start = if let Some(&s) = self.chunk_shapes.get(&key) {
                    s
                } else {
                    let moved: Vec<_> = lk.into_iter().map(|k| self.string(k)).collect();
                    let s = self.arena.keys.len() as u32;
                    self.count(size_of_val(moved.as_slice()));
                    self.arena.keys.extend(moved);
                    self.chunk_shapes.insert(key, s);
                    s
                };
                TableRange {
                    start,
                    count: keys_range.count,
                }
            } else {
                self.shape(keys_range)
            };
            let start = self.arena.items.len();
            self.arena.items.resize(start + vals_copy.len(), Value::Null);
            for (i, v) in vals_copy.into_iter().enumerate() {
                let moved = self.value(v);
                self.arena.items[start + i] = moved;
            }
            self.count(keys_range.count as usize * size_of::<Value>());
            let vals = TableRange {
                start: start as u32,
                count: keys_range.count,
            };
            let kept = self.arena.records.len() as u32;
            self.arena.records.push((shape, vals));
            self.count(size_of::<(TableRange, TableRange)>());
            self.chunk_records.insert(id, kept);
            return DYNAMIC | kept;
        }
        let Some(at) = id.checked_sub(DYNAMIC + self.mark.records as u32) else {
            return id;
        };
        if self.records[at as usize] == UNKNOWN {
            let (keys, values) = self.young.records[at as usize];
            let made = (self.shape(keys), self.items(values));
            self.records[at as usize] = self.arena.records.len() as u32;
            self.arena.records.push(made);
            self.count(size_of::<(TableRange, TableRange)>());
        }
        DYNAMIC | self.records[at as usize]
    }

    fn list(&mut self, range: TableRange) -> TableRange {
        if range.start < DYNAMIC {
            return range;
        }
        if is_lazy(range.start) {
            let (chunk_idx, local) = lazy_parts(range.start);
            let Some(rel) = chunk_idx.checked_sub(self.mark.chunks) else {
                return range;
            };
            if range.count == 0 {
                return TableRange {
                    start: DYNAMIC | self.mark.items as u32,
                    count: 0,
                };
            }
            if let Some(&kept) = self.chunk_lists.get(&(range.start, range.count)) {
                return TableRange {
                    start: DYNAMIC | kept,
                    ..range
                };
            }
            let vals = {
                let data = self.young.chunks[rel].data(chunk_idx);
                data.items[local..local + range.count as usize].to_vec()
            };
            let start = self.arena.items.len();
            self.arena.items.resize(start + vals.len(), Value::Null);
            for (i, v) in vals.into_iter().enumerate() {
                let moved = self.value(v);
                self.arena.items[start + i] = moved;
            }
            self.count(range.count as usize * size_of::<Value>());
            self.chunk_lists.insert((range.start, range.count), start as u32);
            return TableRange {
                start: DYNAMIC | start as u32,
                ..range
            };
        }
        let first = range.start - DYNAMIC;
        if range.count == 0 {
            let start = DYNAMIC | first.min(self.mark.items as u32);
            return TableRange { start, count: 0 };
        }
        if (first as usize) < self.mark.items {
            return range;
        }
        let known = self.lists.get(&(first, range.count)).copied();
        let start = known.unwrap_or_else(|| {
            let start = self.items(TableRange { start: first, ..range }).start;
            self.lists.insert((first, range.count), start);
            start
        });
        TableRange { start: DYNAMIC | start, ..range }
    }

    fn span(&mut self, id: u32) -> u32 {
        let Some(at) = id.checked_sub(DYNAMIC + self.mark.spans.0 as u32) else {
            return id;
        };
        if self.spans[at as usize] == UNKNOWN {
            let (text, mut runs, plain) = self.young.spans.taken(at as usize, self.mark.spans.1);
            let text = self.string(text);
            for run in &mut runs {
                run.attributes = self.value(run.attributes);
            }
            let (made, bytes) = self.arena.spans.keep(text, &runs, plain);
            self.spans[at as usize] = made;
            self.count(bytes);
        }
        DYNAMIC | self.spans[at as usize]
    }

    pub(crate) fn value(&mut self, value: Value) -> Value {
        match value {
            Value::String(id) => Value::String(self.string(id)),
            Value::List(range) => Value::List(self.list(range)),
            Value::Record(id) => Value::Record(self.record(id)),
            Value::Spans(id) => Value::Spans(self.span(id)),
            other => other,
        }
    }

    pub(crate) fn values(&mut self, values: &mut [Value]) {
        for value in values {
            *value = self.value(*value);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::binary::Constants;
    use crate::session::Input;
    use crate::values::Values;

    #[test]
    fn empty_nested_and_shared_values_survive_a_sweep_once() {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let record = Input::Record(&[
            ("name", Input::Text("a")),
            ("none", Input::Record(&[])),
            ("tags", Input::List(&[Input::Text(""), Input::List(&[]), Input::Int(3)])),
        ]);
        let old = record.value(&constants, &mut arena).unwrap();
        let mark = arena.mark();
        arena.push_text("dropped").unwrap();
        let new = record.value(&constants, &mut arena).unwrap();
        let bare = Input::Record(&[]).value(&constants, &mut arena).unwrap();
        let Value::List(range) = arena.list(&[old, new, bare, new]).unwrap() else { panic!() };
        let tail = Value::List(TableRange { start: range.start + 1, count: 3 });
        let end = Value::List(TableRange { start: range.start + 4, count: 0 });
        let mut held = [Value::List(range), tail, end, new, old, bare, Value::List(range), Value::Int(4)];
        let read = |arena: &Arena, value| Values { constants: &constants, arena }.text(value).unwrap();
        let wanted = held.map(|value| read(&arena, value));
        let used = arena.used_bytes();
        arena.sweep(mark).values(&mut held);
        assert_eq!(held.map(|value| read(&arena, value)), wanted);
        assert_eq!((held[0], held[4]), (held[6], old));
        let Value::List(range) = held[0] else { panic!() };
        let items = Values { constants: &constants, arena: &arena }.list(range).unwrap();
        assert_eq!((items[1], items[3]), (held[3], held[3]));
        assert!(arena.used_bytes() < used + 3 * size_of::<Value>());
        arena.sweep(mark).values(&mut held[3..4]);
        assert_eq!(read(&arena, held[3]), wanted[3]);
        assert!(arena.used_bytes() < used);
    }
}
