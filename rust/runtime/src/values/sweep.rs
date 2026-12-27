use super::{Arena, ArenaMark, DYNAMIC, TableRange};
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
}

impl Arena {
    pub(crate) fn sweep(&mut self, mark: ArenaMark) -> Sweep<'_> {
        let text = self.ends[..mark.ends].last().copied().unwrap_or(0) as usize;
        let young = Young {
            text: self.text[text..].to_owned(),
            ends: self.ends[mark.ends..].iter().map(|end| end - text as u32).collect(),
            items: self.items[mark.items..].to_vec(),
            keys: self.keys[mark.keys..].to_vec(),
            records: self.records[mark.records..].to_vec(),
            spans: self.spans.after(mark.spans),
        };
        self.rewind(mark);
        Sweep {
            strings: vec![UNKNOWN; young.ends.len()],
            records: vec![UNKNOWN; young.records.len()],
            spans: vec![UNKNOWN; young.spans.count()],
            lists: HashMap::new(),
            shapes: HashMap::new(),
            arena: self,
            mark,
            young,
        }
    }
}

impl Sweep<'_> {
    fn count(&mut self, bytes: usize) {
        self.arena.bytes = (self.arena.bytes + bytes).min(self.arena.limit());
    }

    fn string(&mut self, id: StringId) -> StringId {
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
