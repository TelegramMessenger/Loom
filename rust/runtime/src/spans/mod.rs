pub(crate) mod highlight;
pub(crate) mod rich;
use crate::binary::Constants;
use crate::model::{StringId, Value};
use crate::values::{Arena, COLLECTION_LIMIT, Error, Result, STRING_BYTES, Values};
use std::collections::{BTreeMap, BTreeSet};
use std::ops::Range;

const MAX_RUNS: usize = 512;

struct Mark {
    record: u32,
    source: Range<usize>,
    range: Option<Range<usize>>,
    replacement: Option<StringId>,
}

fn boundary(units: &[u16], i: usize) -> usize {
    if i > 0 && units.get(i).is_some_and(|c| (0xdc00..=0xdfff).contains(c)) {
        i - 1
    } else {
        i
    }
}
fn remap(offset: usize, upper: bool, changes: &[(Range<usize>, Range<usize>)]) -> usize {
    let i = changes.partition_point(|(old, _)| {
        old.end < offset || old.end == offset && !(upper && old.is_empty())
    });
    if let Some((old, new)) = changes.get(i) {
        if offset > old.start {
            return if upper { new.end } else { new.start };
        }
    }
    if i == 0 {
        offset
    } else {
        let (old, new) = &changes[i - 1];
        new.end + (offset - old.end)
    }
}

fn edit(v: Values<'_>, source: Vec<u16>, marks: &mut [Mark]) -> Result<Option<Vec<u16>>> {
    let mut order: Vec<_> = marks
        .iter()
        .enumerate()
        .filter(|(_, m)| m.replacement.is_some())
        .map(|(i, _)| i)
        .collect();
    if order.is_empty() {
        return Ok(Some(source));
    }
    order.sort_unstable_by_key(|&i| (marks[i].source.start, !marks[i].source.is_empty(), i));
    let mut out = Vec::with_capacity(source.len());
    let mut changes = Vec::with_capacity(order.len());
    let mut cursor = 0;
    for i in order {
        let mark = &mut marks[i];
        if mark.source.start < cursor {
            mark.range = None;
            continue;
        }
        out.extend_from_slice(&source[cursor..mark.source.start]);
        let text = v.string(mark.replacement.ok_or(Error::InvalidReference)?)?;
        if text.len() > STRING_BYTES.saturating_sub(out.len()) {
            return Ok(None);
        }
        let start = out.len();
        out.extend(text.encode_utf16());
        let dest = start..out.len();
        mark.range = (!dest.is_empty()).then_some(dest.clone());
        changes.push((mark.source.clone(), dest));
        cursor = mark.source.end;
    }
    out.extend_from_slice(&source[cursor..]);
    let bytes = char::decode_utf16(out.iter().copied())
        .map(|c| c.unwrap_or(char::REPLACEMENT_CHARACTER).len_utf8())
        .sum::<usize>();
    if bytes > STRING_BYTES {
        return Ok(None);
    }
    for mark in marks.iter_mut().filter(|m| m.replacement.is_none()) {
        let start = remap(mark.source.start, false, &changes);
        let end = remap(mark.source.end, true, &changes);
        mark.range = (start < end).then_some(start..end);
    }
    Ok(Some(out))
}

fn read_marks(v: Values<'_>, units: &[u16], items: &[Value]) -> Result<Vec<Mark>> {
    let mut marks = Vec::with_capacity(items.len().min(COLLECTION_LIMIT));
    for &item in items.iter().take(COLLECTION_LIMIT) {
        let Value::Record(id) = item else { continue };
        let Some(offset) = v
            .integer(v.lookup(item, "offset")?)
            .and_then(|n| usize::try_from(n).ok())
            .filter(|&i| i <= units.len())
        else {
            continue;
        };
        let Some(length) = v
            .integer(v.lookup(item, "length")?)
            .and_then(|n| usize::try_from(n).ok())
        else {
            continue;
        };
        let replacement = if let Value::String(id) = v.lookup(item, "replacement")? {
            Some(id)
        } else {
            None
        };
        let source =
            boundary(units, offset)..boundary(units, offset + length.min(units.len() - offset));
        if source.is_empty() && !(length == 0 && replacement.is_some()) {
            continue;
        }
        marks.push(Mark {
            record: id,
            range: Some(source.clone()),
            source,
            replacement,
        });
    }
    Ok(marks)
}
fn excluded(name: &str) -> bool {
    matches!(name, "offset" | "length" | "replacement" | "text")
}

fn styles(
    v: Values<'_>,
    marks: &[Mark],
    points: &[usize],
    base: Value,
    merged: bool,
) -> Result<Vec<(Vec<StringId>, Vec<Value>)>> {
    let mut base_fields = BTreeMap::new();
    if let Value::Record(id) = base {
        let (keys, values) = v.record(id)?;
        for (&key, &item) in keys.iter().zip(values) {
            let name = v.string(key)?;
            if !excluded(name) {
                base_fields.insert(name, (key, item));
            }
        }
    }
    let mut events = Vec::new();
    let mut spoiler_key = None;
    for (index, mark) in marks.iter().enumerate() {
        let Some(range) = &mark.range else { continue };
        let first = points.partition_point(|&p| p < range.start);
        let end = points.partition_point(|&p| p <= range.end) - 1;
        if first < end {
            events.push((first, true, index));
            events.push((end, false, index))
        }
        if merged
            && range.end > points[points.len() - 2]
            && v.truth(v.lookup(Value::Record(mark.record), "spoiler")?)?
        {
            let (keys, _) = v.record(mark.record)?;
            for &key in keys {
                if v.string(key)? == "spoiler" {
                    spoiler_key = Some(key);
                    break;
                }
            }
        }
    }
    events.sort_unstable();
    let mut events = events.into_iter().peekable();
    let mut active: BTreeMap<&str, BTreeMap<usize, (StringId, Value)>> = BTreeMap::new();
    let mut out = Vec::with_capacity(points.len() - 1);
    let mut value_nodes = 1usize;
    for i in 0..points.len() - 1 {
        while let Some((_, add, index)) = events.next_if(|event| event.0 == i) {
            let (keys, values) = v.record(marks[index].record)?;
            for (&key, &item) in keys.iter().zip(values) {
                let name = v.string(key)?;
                if excluded(name) {
                    continue;
                }
                if add {
                    active.entry(name).or_default().insert(index, (key, item));
                } else if let Some(fields) = active.get_mut(name) {
                    fields.remove(&index);
                    if fields.is_empty() {
                        active.remove(name);
                    }
                }
            }
        }
        let mut fields = base_fields.clone();
        for (&name, versions) in &active {
            if let Some((_, &field)) = versions.last_key_value() {
                fields.insert(name, field);
            }
        }
        if i + 2 == points.len() {
            if let Some(key) = spoiler_key {
                fields.insert("spoiler", (key, Value::Bool(true)));
            }
        }
        value_nodes += fields.len() + 2;
        if value_nodes > 1 << 20 {
            return Err(Error::Limit("text run fields"));
        }
        out.push(fields.into_values().unzip())
    }
    Ok(out)
}

pub(crate) fn text_runs(
    constants: &Constants<'_>,
    arena: &mut Arena,
    args: &[Value],
) -> Result<Value> {
    let v = Values { constants, arena };
    let [Value::String(text), Value::List(mark_list), ..] = args else {
        return Ok(Value::Null);
    };
    let base = args.get(2).copied().unwrap_or(Value::Null);
    let source = v.string(*text)?;
    if source.len() > STRING_BYTES || !matches!(base, Value::Null | Value::Record(_)) {
        return Ok(Value::Null);
    }
    let units: Vec<_> = source.encode_utf16().collect();
    let mut marks = read_marks(v, &units, v.list(*mark_list)?)?;
    let Some(units) = edit(v, units, &mut marks)? else {
        return Ok(Value::Null);
    };
    if units.is_empty() {
        return arena.list(&[]);
    }
    let mut cuts = BTreeSet::from([0, units.len()]);
    for mark in &marks {
        if let Some(range) = &mark.range {
            cuts.insert(range.start);
            cuts.insert(range.end);
        }
    }
    let merged = cuts.len() > MAX_RUNS + 1;
    let mut points: Vec<_> = cuts.into_iter().take(MAX_RUNS).collect();
    if points.last() != Some(&units.len()) {
        points.push(units.len());
    }
    let fields = match styles(v, &marks, &points, base, merged) {
        Ok(f) => f,
        Err(Error::Limit("text run fields")) => return Ok(Value::Null),
        Err(e) => return Err(e),
    };
    let Value::String(text_key) = arena.string("text".into())? else {
        return Err(Error::InvalidReference);
    };
    let mut out = Vec::with_capacity(fields.len());
    for ((mut keys, mut values), range) in fields.into_iter().zip(points.windows(2)) {
        let text =
            String::from_utf16(&units[range[0]..range[1]]).map_err(|_| Error::InvalidReference)?;
        keys.push(text_key);
        values.push(arena.string(text)?);
        out.push(arena.record(constants, &keys, &values)?);
    }
    let list = arena.list(&out)?;
    crate::builtins::collection::admit(Values { constants, arena }, list)
}
