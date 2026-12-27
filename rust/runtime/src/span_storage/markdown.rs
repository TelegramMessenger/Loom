use crate::binary::Constants;
use crate::builtins::spans::{emphasis, markdown, rich};
use crate::model::Value;
use crate::span_storage::SpanRun;
use crate::values::{Arena, ArenaMark, Error, Result, Values};
use std::borrow::Cow;
use std::cell::Cell;
use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};

const MAX_KEY_BYTES: usize = 16_384;
const MAX_VALUE_DEPTH: usize = 16;
const MAX_CACHE_ENTRIES: usize = 512;
const MAX_CACHE_ARENA_BYTES: usize = 1 << 20;

#[derive(Default)]
struct IdentityHash(u64);

impl Hasher for IdentityHash {
    fn finish(&self) -> u64 {
        self.0
    }

    fn write(&mut self, bytes: &[u8]) {
        self.0 = hash_bytes(bytes);
    }

    fn write_u64(&mut self, value: u64) {
        self.0 = value;
    }
}

fn hash_bytes(bytes: &[u8]) -> u64 {
    let mut state = 0xcbf2_9ce4_8422_2325_u64;
    let mut chunks = bytes.chunks_exact(8);
    for chunk in &mut chunks {
        let word = u64::from_le_bytes([
            chunk[0], chunk[1], chunk[2], chunk[3], chunk[4], chunk[5], chunk[6], chunk[7],
        ]);
        state = (state ^ word).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
    let rem = chunks.remainder();
    if !rem.is_empty() {
        let mut word = 0u64;
        for (i, &b) in rem.iter().enumerate() {
            word |= u64::from(b) << (i * 8);
        }
        state = (state ^ word).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
    state ^= state >> 33;
    state = state.wrapping_mul(0xff51_afd7_ed55_8ccd);
    state ^ (state >> 33)
}

struct CachedMarkdown {
    key_start: u32,
    key_len: u32,
    next: u32,
    spans_id: u32,
}

struct MarkdownCache {
    constants: Constants<'static>,
    arena: Arena,
    zero: ArenaMark,
    heads: HashMap<u64, u32, BuildHasherDefault<IdentityHash>>,
    items: Vec<CachedMarkdown>,
    key_bytes: Vec<u8>,
    scratch: Vec<u8>,
}

impl MarkdownCache {
    fn new() -> Self {
        let arena = Arena::default();
        let zero = arena.mark();
        Self {
            constants: Constants::default(),
            arena,
            zero,
            heads: HashMap::default(),
            items: Vec::new(),
            key_bytes: Vec::new(),
            scratch: Vec::with_capacity(512),
        }
    }

    fn clear(&mut self) {
        self.heads.clear();
        self.items.clear();
        self.key_bytes.clear();
        self.arena.rewind(self.zero);
    }

    fn lookup(&self, hash: u64, key: &[u8]) -> Option<u32> {
        let mut index = *self.heads.get(&hash)?;
        while index != u32::MAX {
            let item = &self.items[index as usize];
            let start = item.key_start as usize;
            let end = start + item.key_len as usize;
            if &self.key_bytes[start..end] == key {
                return Some(item.spans_id);
            }
            index = item.next;
        }
        None
    }

    fn insert(&mut self, hash: u64, spans_id: u32) {
        let key_start = self.key_bytes.len() as u32;
        let key_len = self.scratch.len() as u32;
        self.key_bytes.extend_from_slice(&self.scratch);
        let index = self.items.len() as u32;
        let next = self.heads.insert(hash, index).unwrap_or(u32::MAX);
        self.items.push(CachedMarkdown {
            key_start,
            key_len,
            next,
            spans_id,
        });
    }
}

enum CacheSlot {
    Empty,
    Ready(Box<MarkdownCache>),
    InUse,
}

thread_local! {
    static MARKDOWN_CACHE: Cell<CacheSlot> = const { Cell::new(CacheSlot::Empty) };
}

struct CacheGuard(Option<Box<MarkdownCache>>);

impl Drop for CacheGuard {
    fn drop(&mut self) {
        if let Some(cache) = self.0.take() {
            let _ = MARKDOWN_CACHE.try_with(|slot| slot.set(CacheSlot::Ready(cache)));
        }
    }
}

fn push(buf: &mut Vec<u8>, bytes: &[u8]) -> Option<()> {
    if bytes.len() > MAX_KEY_BYTES.saturating_sub(buf.len()) {
        return None;
    }
    buf.extend_from_slice(bytes);
    Some(())
}

fn push_str(buf: &mut Vec<u8>, text: &str) -> Option<()> {
    push(buf, &(text.len() as u32).to_le_bytes())?;
    push(buf, text.as_bytes())
}

fn encode_value(buf: &mut Vec<u8>, src: Values<'_>, value: Value, depth: usize) -> Option<()> {
    if depth == 0 {
        return None;
    }
    match value {
        Value::Null => push(buf, &[0]),
        Value::Bool(b) => push(buf, &[1, u8::from(b)]),
        Value::Int(n) => {
            push(buf, &[2])?;
            push(buf, &n.to_le_bytes())
        }
        Value::Double(n) => {
            push(buf, &[3])?;
            push(buf, &n.to_bits().to_le_bytes())
        }
        Value::String(id) => {
            push(buf, &[4])?;
            push_str(buf, src.string(id).ok()?)
        }
        Value::List(range) => {
            push(buf, &[5])?;
            let items = src.list(range).ok()?;
            push(buf, &(items.len() as u32).to_le_bytes())?;
            for &item in items {
                encode_value(buf, src, item, depth - 1)?;
            }
            Some(())
        }
        Value::Record(id) => {
            push(buf, &[6])?;
            let (keys, items) = src.record(id).ok()?;
            push(buf, &(keys.len() as u32).to_le_bytes())?;
            for (&k, &v) in keys.iter().zip(items) {
                push_str(buf, src.string(k).ok()?)?;
                encode_value(buf, src, v, depth - 1)?;
            }
            Some(())
        }
        Value::Spans(id) => {
            push(buf, &[7])?;
            let spans = src.spans(id).ok()?;
            push(buf, &[u8::from(spans.plain)])?;
            push_str(buf, src.string(spans.text).ok()?)?;
            push(buf, &(spans.runs.len() as u32).to_le_bytes())?;
            for &run in spans.runs {
                push(buf, &run.location.to_le_bytes())?;
                push(buf, &run.length.to_le_bytes())?;
                push(buf, &run.attribute_bytes.to_le_bytes())?;
                encode_value(buf, src, run.attributes, depth - 1)?;
            }
            Some(())
        }
    }
}

fn encode_key(
    buf: &mut Vec<u8>,
    src: Values<'_>,
    mode: &str,
    link: &str,
    ink: Value,
    text: &str,
    spans: Value,
) -> Option<()> {
    buf.clear();
    push_str(buf, mode)?;
    push_str(buf, link)?;
    encode_value(buf, src, ink, MAX_VALUE_DEPTH)?;
    if spans == Value::Null {
        push(buf, &[0])?;
        push_str(buf, text)
    } else {
        push(buf, &[1])?;
        encode_value(buf, src, spans, MAX_VALUE_DEPTH)
    }
}

fn transfer_detached(
    src: Values<'_>,
    c: &Constants<'_>,
    value: Value,
    dst: &mut Arena,
    depth: usize,
) -> Result<Value> {
    if depth > 128 {
        return Err(Error::Limit("value depth"));
    }
    match value {
        Value::String(id) => dst.push_text(src.string(id)?),
        Value::List(range) => {
            let items = src.list(range)?;
            let mut copies = Vec::with_capacity(items.len());
            for &item in items {
                copies.push(transfer_detached(src, c, item, dst, depth + 1)?);
            }
            dst.list(&copies)
        }
        Value::Record(id) => {
            let (keys, items) = src.record(id)?;
            let mut out_keys = Vec::with_capacity(keys.len());
            let mut out_values = Vec::with_capacity(items.len());
            for (&k, &v) in keys.iter().zip(items) {
                let Value::String(kid) = dst.push_text(src.string(k)?)? else {
                    return Err(Error::InvalidReference);
                };
                out_keys.push(kid);
                out_values.push(transfer_detached(src, c, v, dst, depth + 1)?);
            }
            dst.record_ordered(c, &out_keys, &out_values)
        }
        Value::Spans(id) => {
            let spans = src.spans(id)?;
            let Value::String(text) = dst.push_text(src.string(spans.text)?)? else {
                return Err(Error::InvalidReference);
            };
            let mut runs = Vec::with_capacity(spans.runs.len());
            for &run in spans.runs {
                runs.push(SpanRun {
                    attributes: transfer_detached(src, c, run.attributes, dst, depth + 1)?,
                    ..run
                });
            }
            dst.store_spans(c, text, &runs, spans.plain)
        }
        other => Ok(other),
    }
}

fn parse_into_detached(
    src: Values<'_>,
    c: &Constants<'_>,
    arena: &mut Arena,
    mode: &str,
    ink: Value,
    link: &str,
    text: &str,
    spans: Value,
) -> Result<Value> {
    let ink = transfer_detached(src, c, ink, arena, 0)?;
    if spans == Value::Null {
        let Value::String(id) = arena.push_text(text)? else {
            return Err(Error::InvalidReference);
        };
        if mode == "rich" {
            emphasis::parse(c, arena, id)
        } else {
            let plain = arena.store_spans(c, id, &[], true)?;
            markdown::compose(c, arena, plain, mode, ink, link)
        }
    } else if matches!(spans, Value::Spans(_)) {
        let input = transfer_detached(src, c, spans, arena, 0)?;
        markdown::compose(c, arena, input, mode, ink, link)
    } else {
        let input = rich::parse_from(src, c, arena, spans)?;
        markdown::compose(c, arena, input, mode, ink, link)
    }
}

impl<'a> Values<'a> {
    fn borrowed_text(self, value: Value) -> Result<Cow<'a, str>> {
        match value {
            Value::String(id) => Ok(Cow::Borrowed(self.string(id)?)),
            other => Ok(Cow::Owned(self.text(other)?)),
        }
    }

    pub fn with_markdown_runs<T>(
        self,
        style: Value,
        text: String,
        spans: Value,
        paint: impl FnOnce(String, Value, Values<'_>) -> T,
    ) -> Result<T> {
        let (mode, ink, link): (Cow<'_, str>, Value, Cow<'_, str>) = match style {
            Value::Null | Value::Bool(false) => return Ok(paint(text, spans, self)),
            Value::Bool(true) => (Cow::Borrowed("semibold"), Value::Null, Cow::Borrowed("")),
            Value::Record(_) => {
                let weight = self.lookup(style, "weight")?;
                let mode = if self.truth(self.lookup(style, "links")?)? {
                    Cow::Borrowed("links")
                } else if weight == Value::Null {
                    Cow::Borrowed("semibold")
                } else {
                    self.borrowed_text(weight)?
                };
                let link = self.lookup(style, "link")?;
                let link = if link == Value::Null {
                    Cow::Borrowed("")
                } else {
                    self.borrowed_text(link)?
                };
                (mode, self.lookup(style, "color")?, link)
            }
            other => (self.borrowed_text(other)?, Value::Null, Cow::Borrowed("")),
        };
        if mode.is_empty() {
            return Ok(paint(text, spans, self));
        }
        if spans == Value::Null && !markdown::has_marker(&mode, &text) {
            return Ok(paint(text, Value::Null, self));
        }
        if let Value::Spans(id) = spans {
            let source = self.string(self.spans(id)?.text)?;
            if !markdown::has_marker(&mode, source) {
                let text = if text == source {
                    text
                } else {
                    source.to_owned()
                };
                return Ok(paint(text, spans, self));
            }
        }
        let cached = MARKDOWN_CACHE
            .try_with(|slot| match slot.replace(CacheSlot::InUse) {
                CacheSlot::Empty => Some(Box::new(MarkdownCache::new())),
                CacheSlot::Ready(cache) => Some(cache),
                CacheSlot::InUse => None,
            })
            .ok()
            .flatten();
        if let Some(cache_box) = cached {
            let mut guard = CacheGuard(Some(cache_box));
            let cache = guard.0.as_mut().unwrap();
            if encode_key(&mut cache.scratch, self, &mode, &link, ink, &text, spans).is_some() {
                let hash = hash_bytes(&cache.scratch);
                if let Some(spans_id) = cache.lookup(hash, &cache.scratch) {
                    let values = Values {
                        constants: &cache.constants,
                        arena: &cache.arena,
                    };
                    let parsed_text = values.string(values.spans(spans_id)?.text)?;
                    let out = if text == parsed_text {
                        text
                    } else {
                        parsed_text.to_owned()
                    };
                    return Ok(paint(out, Value::Spans(spans_id), values));
                }
                if cache.items.len() >= MAX_CACHE_ENTRIES
                    || cache.arena.used_bytes() >= MAX_CACHE_ARENA_BYTES
                    || cache.key_bytes.len() >= MAX_CACHE_ARENA_BYTES
                {
                    cache.clear();
                }
                let mark = cache.arena.mark();
                let parsed = match parse_into_detached(
                    self,
                    &cache.constants,
                    &mut cache.arena,
                    &mode,
                    ink,
                    &link,
                    &text,
                    spans,
                ) {
                    Ok(value) => value,
                    Err(err) => {
                        cache.arena.rewind(mark);
                        return Err(err);
                    }
                };
                let Value::Spans(id) = parsed else {
                    cache.arena.rewind(mark);
                    return Err(Error::InvalidReference);
                };
                cache.insert(hash, id);
                let values = Values {
                    constants: &cache.constants,
                    arena: &cache.arena,
                };
                let parsed_text = values.string(values.spans(id)?.text)?;
                let out = if text == parsed_text {
                    text
                } else {
                    parsed_text.to_owned()
                };
                return Ok(paint(out, parsed, values));
            }
        }
        let mut arena = Arena::default();
        let c = self.constants;
        let ink = self.transfer(ink, &mut arena, 0)?;
        let parsed = if spans == Value::Null {
            let Value::String(id) = arena.string(text)? else {
                return Err(Error::InvalidReference);
            };
            if mode == "rich" {
                emphasis::parse(c, &mut arena, id)?
            } else {
                let plain = arena.store_spans(c, id, &[], true)?;
                markdown::compose(c, &mut arena, plain, &mode, ink, &link)?
            }
        } else {
            let input = rich::parse_from(self, c, &mut arena, spans)?;
            markdown::compose(c, &mut arena, input, &mode, ink, &link)?
        };
        let Value::Spans(id) = parsed else {
            return Err(Error::InvalidReference);
        };
        let values = Values {
            constants: c,
            arena: &arena,
        };
        let text = values.string(values.spans(id)?.text)?.to_owned();
        Ok(paint(text, parsed, values))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::binary::Constants;

    #[test]
    fn displayed_link_keeps_its_target_and_weight() {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let Value::String(link) = arena.push_text("link").unwrap() else {
            panic!()
        };
        let medium = arena.push_text("medium").unwrap();
        let style = arena.record(&constants, &[link], &[medium]).unwrap();
        let values = Values {
            constants: &constants,
            arena: &arena,
        };
        values
            .with_markdown_runs(
                style,
                "[More 😀](info)".into(),
                Value::Null,
                |text, spans, values| {
                    assert_eq!(text, "More 😀");
                    let Value::Spans(id) = spans else { panic!() };
                    let runs = values.spans(id).unwrap().runs;
                    assert_eq!(runs.len(), 1);
                    assert_eq!(runs[0].length, 7);
                    for (key, expected) in [("link", "info"), ("weight", "medium")] {
                        assert_eq!(
                            values
                                .text(values.lookup(runs[0].attributes, key).unwrap())
                                .unwrap(),
                            expected
                        );
                    }
                },
            )
            .unwrap();
    }

    #[test]
    fn cached_markdown_runs_preserve_styles_across_modes_and_reentry() {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let rich = arena.push_text("rich").unwrap();
        let bold = arena.push_text("bold").unwrap();
        let values = Values {
            constants: &constants,
            arena: &arena,
        };
        let collect = |style: Value, input: &str| {
            values
                .with_markdown_runs(style, input.into(), Value::Null, |text, spans, v| {
                    let Value::Spans(id) = spans else { panic!() };
                    let runs: Vec<_> = v
                        .spans(id)
                        .unwrap()
                        .runs
                        .iter()
                        .map(|r| {
                            (
                                r.location,
                                r.length,
                                v.lookup(r.attributes, "weight")
                                    .ok()
                                    .and_then(|val| v.text(val).ok()),
                                v.lookup(r.attributes, "italic")
                                    .ok()
                                    .and_then(|val| v.truth(val).ok()),
                                v.lookup(r.attributes, "link")
                                    .ok()
                                    .and_then(|val| v.text(val).ok()),
                            )
                        })
                        .collect();
                    (text, runs)
                })
                .unwrap()
        };
        let input = "Hi **bold** *em* [doc](https://t.me) 🚀";
        let first_rich = collect(rich, input);
        let second_rich = collect(rich, input);
        assert_eq!(first_rich, second_rich);
        assert_eq!(first_rich.0, "Hi bold em doc 🚀");
        let first_bold = collect(bold, input);
        let second_bold = collect(bold, input);
        assert_eq!(first_bold, second_bold);
        assert_eq!(first_bold.0, "Hi bold *em* doc 🚀");
        assert_ne!(first_rich, first_bold);
        let nested = values
            .with_markdown_runs(rich, input.into(), Value::Null, |outer, _, _| {
                let inner = collect(rich, input);
                (outer, inner.0)
            })
            .unwrap();
        assert_eq!(nested.0, nested.1);
    }
}
