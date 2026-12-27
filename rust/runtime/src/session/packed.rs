use crate::binary::Constants;
use crate::model::Value;
use std::sync::atomic::{AtomicBool, Ordering::Relaxed};
use crate::values::{Arena, COLLECTION_LIMIT, Error, Known, Result, STRING_BYTES, VALUE_DEPTH};

const LIMIT: Error = Error::Limit("input value");
const MALFORMED: Error = Error::Unsupported("malformed rows");
const SMALL: usize = 32;

#[derive(Default)]
pub(crate) struct Amounts {
    pub(crate) values: usize,
    pub(crate) records: usize,
    pub(crate) texts: usize,
    pub(crate) bytes: usize,
}

pub struct Rows<'a> {
    data: &'a [u8],
    count: usize,
    amounts: Amounts,
    broken: AtomicBool,
}

impl std::fmt::Debug for Rows<'_> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let mut data = self.data;
        let mut list = f.debug_list();
        while super::packet::one(&mut data, |row| {
            list.entry(&row);
        })
        .is_some()
        {}
        list.finish()
    }
}

impl<'a> Rows<'a> {
    pub(super) fn read(
        data: &mut &'a [u8],
        count: usize,
        level: usize,
        left: &mut usize,
    ) -> Option<Self> {
        let mut amounts = Amounts::default();
        let mut cursor = Cursor(data);
        for _ in 0..count {
            cursor.pass(level, left, &mut amounts)?;
        }
        let (rows, rest) = data.split_at(data.len() - cursor.0.len());
        *data = rest;
        Some(Self {
            data: rows,
            count,
            amounts,
            broken: AtomicBool::new(false),
        })
    }

    pub fn count(&self) -> usize {
        self.count
    }

    pub fn bytes(&self) -> &'a [u8] {
        self.data
    }

    pub(super) fn is_broken(&self) -> bool {
        self.broken.load(Relaxed)
    }

    pub(super) fn import(
        &self,
        constants: &Constants<'_>,
        arena: &mut Arena,
        left: &mut usize,
        depth: usize,
    ) -> Result<Value> {
        if self.count > COLLECTION_LIMIT {
            return Err(LIMIT);
        }
        arena.reserve(&self.amounts, self.count);
        let mut row = Cursor(self.data);
        let made = arena.import_items(None, self.count, |arena, _| {
            row.import(constants, arena, left, depth + 1)
        });
        if made == Err(MALFORMED) {
            self.broken.store(true, Relaxed);
        }
        made
    }
}

#[inline]
fn chunk<const N: usize>(bytes: &[u8], at: usize) -> Option<[u8; N]> {
    bytes.get(at..)?.first_chunk().copied()
}

#[inline]
pub(crate) fn same_bytes(a: &[u8], b: &[u8]) -> bool {
    let n = a.len();
    if n != b.len() {
        return false;
    }
    match n {
        0..4 => a.iter().zip(b).all(|(a, b)| a == b),
        4..8 => {
            chunk::<4>(a, 0) == chunk::<4>(b, 0) && chunk::<4>(a, n - 4) == chunk::<4>(b, n - 4)
        }
        8..=16 => {
            chunk::<8>(a, 0) == chunk::<8>(b, 0) && chunk::<8>(a, n - 8) == chunk::<8>(b, n - 8)
        }
        _ => a == b,
    }
}

#[derive(Clone, Copy)]
struct Cursor<'a>(&'a [u8]);

impl<'a> Cursor<'a> {
    #[inline]
    fn byte(&mut self) -> Option<u8> {
        let (&byte, rest) = self.0.split_first()?;
        self.0 = rest;
        Some(byte)
    }

    #[inline]
    fn eight(&mut self) -> Option<[u8; 8]> {
        let (&bytes, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(bytes)
    }

    #[inline]
    fn count(&mut self) -> Option<usize> {
        let (&bytes, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(u32::from_le_bytes(bytes) as usize)
    }

    #[inline]
    fn bytes(&mut self) -> Option<&'a [u8]> {
        let n = self.count()?;
        let (bytes, rest) = self.0.split_at_checked(n)?;
        self.0 = rest;
        Some(bytes)
    }

    fn pass(&mut self, level: usize, left: &mut usize, all: &mut Amounts) -> Option<()> {
        if level >= 64 {
            return None;
        }
        match self.byte()? {
            0..=2 => {}
            3 | 4 => {
                self.eight()?;
            }
            5 => self.pass_text(all)?,
            tag @ (6 | 7) => {
                let record = tag == 7;
                let n = self.items(left, if record { 5 } else { 1 })?;
                all.values += n;
                all.records += usize::from(record);
                if n > 0 && level == 63 {
                    return None;
                }
                for _ in 0..n {
                    if record && self.bytes()?.len() > STRING_BYTES {
                        return None;
                    }
                    match self.0 {
                        [0..=2, rest @ ..] => self.0 = rest,
                        [3 | 4, rest @ ..] => self.0 = rest.get(8..)?,
                        [5, rest @ ..] => {
                            self.0 = rest;
                            self.pass_text(all)?;
                        }
                        _ => self.pass(level + 1, left, all)?,
                    }
                }
            }
            _ => return None,
        }
        Some(())
    }

    #[inline]
    fn pass_text(&mut self, all: &mut Amounts) -> Option<()> {
        let size = self.bytes()?.len();
        all.texts += 1;
        all.bytes += size;
        (size <= STRING_BYTES).then_some(())
    }

    fn items(&mut self, left: &mut usize, minimum: usize) -> Option<usize> {
        let n = self.count()?;
        *left = left.checked_sub(n)?;
        (n <= self.0.len() / minimum).then_some(n)
    }

    #[inline]
    fn plain(&mut self) -> Option<Value> {
        let (&tag, rest) = self.0.split_first()?;
        if tag < 3 {
            self.0 = rest;
            return Some(if tag == 0 { Value::Null } else { Value::Bool(tag == 2) });
        }
        if tag > 4 {
            return None;
        }
        let (&bytes, rest) = rest.split_first_chunk()?;
        self.0 = rest;
        Some(if tag == 3 {
            Value::Int(i64::from_le_bytes(bytes))
        } else {
            Value::Double(f64::from_le_bytes(bytes))
        })
    }

    fn import(
        &mut self,
        constants: &Constants<'_>,
        arena: &mut Arena,
        left: &mut usize,
        depth: usize,
    ) -> Result<Value> {
        if depth > VALUE_DEPTH {
            return Err(LIMIT);
        }
        let before = *left;
        *left = left.checked_sub(16).ok_or(LIMIT)?;
        if let Some(value) = self.plain() {
            return Ok(value);
        }
        let whole = self.0;
        match self.byte().ok_or(MALFORMED)? {
            5 => {
                let text = self.bytes().and_then(|bytes| std::str::from_utf8(bytes).ok()).ok_or(MALFORMED)?;
                if text.len() > STRING_BYTES {
                    return Err(Error::Limit("input string"));
                }
                *left = left.checked_sub(text.len()).ok_or(LIMIT)?;
                arena.push_text(text)
            }
            6 => {
                let n = self.count().ok_or(MALFORMED)?;
                if n == 0 {
                    return Ok(arena.empty_list());
                }
                if n > COLLECTION_LIMIT {
                    return Err(LIMIT);
                }
                let items = *self;
                if let Some(list) = arena.import_plain(n, || self.plain())? {
                    *left = left.checked_sub(16 * n).ok_or(LIMIT)?;
                    return Ok(list);
                }
                *self = items;
                arena.import_items(None, n, |a, _| self.import(constants, a, left, depth + 1))
            }
            7 => {
                let n = self.count().ok_or(MALFORMED)?;
                let mut names = *self;
                let first = names.bytes();
                let mark = arena.mark();
                if let Some(known) = first.and_then(|first| arena.known_record(n, first)) {
                    if let Some(made) = self.record(known, n, constants, arena, left, depth)? {
                        return Ok(made);
                    }
                }
                arena.rewind(mark);
                (self.0, *left) = (whole, before);
                super::packet::one(&mut self.0, |row| row.import(constants, arena, left, depth))
                    .ok_or(MALFORMED)?
            }
            _ => Err(MALFORMED),
        }
    }

    fn record(
        &mut self,
        known: Known,
        n: usize,
        constants: &Constants<'_>,
        arena: &mut Arena,
        left: &mut usize,
        depth: usize,
    ) -> Result<Option<Value>> {
        let mut fields = [Value::Null; SMALL];
        for i in 0..n {
            let name = self.bytes().ok_or(MALFORMED)?;
            let Some(at) = arena.known_place(known, i, name) else {
                return Ok(None);
            };
            *left = left.checked_sub(name.len()).ok_or(LIMIT)?;
            fields[at] = self.import(constants, arena, left, depth + 1)?;
        }
        arena.known_made(known, &fields[..n])
    }
}

#[cfg(test)]
mod tests {
    use super::super::{Input, packet};
    use crate::binary::Constants;
    use crate::model::Value;
    use crate::values::{Arena, Error, STRING_BYTES, Values};

    struct Writer(Vec<u8>, u64);

    impl Writer {
        fn pick(&mut self, below: u64) -> usize {
            self.1 ^= self.1 << 13;
            self.1 ^= self.1 >> 7;
            self.1 ^= self.1 << 17;
            (self.1 % below) as usize
        }

        fn text(&mut self, text: &str) {
            self.0.extend((text.len() as u32).to_le_bytes());
            self.0.extend(text.bytes());
        }

        fn head(&mut self, tag: u8, count: usize) {
            self.0.push(tag);
            self.0.extend((count as u32).to_le_bytes());
        }

        fn value(&mut self, depth: usize) {
            match self.pick(if depth > 4 { 7 } else { 10 }) {
                0 => self.0.push(0),
                1 | 2 => {
                    let flag = self.pick(2) as u8;
                    self.0.push(1 + flag);
                }
                3 => {
                    self.0.push(3);
                    self.0.extend(self.1.to_le_bytes());
                }
                4 => {
                    self.0.push(4);
                    self.0.extend((self.1 as f64 / 7.0).to_le_bytes());
                }
                5 | 6 => {
                    let texts = ["", "a", "Übergröße und mehr davon", "a text of some length", "日本"];
                    let at = self.pick(texts.len() as u64);
                    self.0.push(5);
                    self.text(texts[at]);
                }
                7 => {
                    let count = self.pick(6);
                    self.head(6, count);
                    let tag = self.pick(3);
                    for _ in 0..count {
                        if tag == 0 {
                            self.value(depth + 1);
                        } else {
                            self.0.push(tag as u8);
                        }
                    }
                }
                _ => self.record(depth),
            }
        }

        fn record(&mut self, depth: usize) {
            const KINDS: [&[&str]; 7] = [
                &["id", "name", "a long name of a field", "tags"],
                &["name", "id", "tags", "a long name of a field"],
                &["count", "emoji", "id", "mine"],
                &["sender", "text"],
                &["id", "größe"],
                &["id", "id", "text"],
                &[],
            ];
            let kind = self.pick(40);
            if kind == 39 {
                self.head(7, 40);
                for i in 0..40 {
                    self.text(&format!("field {i}"));
                    self.0.push(0);
                }
                return;
            }
            let names = KINDS[if kind < 25 { depth.min(3) } else { kind % KINDS.len() }];
            self.head(7, names.len());
            for name in names {
                self.text(name);
                self.value(depth + 1);
            }
        }

        fn rows(seed: u64, count: usize) -> Self {
            let mut w = Self(b"LPI1".to_vec(), seed);
            for _ in 0..3 {
                w.head(6, 1);
            }
            w.head(6, count);
            for _ in 0..count {
                w.record(0);
            }
            w
        }
    }

    fn inner<T>(root: Input<'_>, work: impl FnOnce(Input<'_>) -> T) -> T {
        let Input::List(&[Input::List(&[Input::List(&[value])])]) = root else {
            panic!()
        };
        work(value)
    }

    type Made = Result<(String, usize, usize), Error>;

    fn import(value: Input<'_>, room: usize) -> Made {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let full = arena.limit() - room;
        arena.charge(full).unwrap();
        let mut left = room;
        let made = value.import(&constants, &mut arena, &mut left, 0)?;
        let view = Values {
            constants: &constants,
            arena: &arena,
        };
        let Value::List(range) = made else { panic!() };
        let list = view.list(range)?.iter().map(|&row| view.text(row).unwrap());
        Ok((list.collect::<Vec<_>>().join("\n"), left, arena.used_bytes()))
    }

    fn both(data: &[u8], room: usize) -> (Option<Made>, Option<Made>) {
        let packed = packet::page(data, |root| {
            inner(root, |value| {
                assert!(matches!(value, Input::Rows(_)));
                import(value, room)
            })
        });
        let mut rest = &data[4..];
        let read = packet::one(&mut rest, |root| inner(root, |value| import(value, room)));
        (packed, read)
    }

    #[test]
    fn long_lists_give_the_values_and_the_charges_of_the_read_tree() {
        let mut refused = 0;
        for seed in 1..60u64 {
            let mut w = Writer::rows(seed.wrapping_mul(0x9e37_79b9_7f4a_7c15), 300);
            let (packed, read) = both(&w.0, 8 << 20);
            assert!(packed.as_ref().unwrap().is_ok());
            assert_eq!(packed, read, "seed {seed}");
            let room = 1000 + w.pick(60_000);
            let (packed, read) = both(&w.0, room);
            assert_eq!(packed.as_ref().unwrap().is_ok(), read.as_ref().unwrap().is_ok());
            refused += usize::from(packed.unwrap().is_err());
        }
        assert!(refused > 5);
    }

    #[test]
    fn only_a_value_and_the_records_in_it_hold_packed_rows() {
        fn packed(value: Input<'_>) -> bool {
            match value {
                Input::Rows(rows) => rows.count() == 256,
                Input::List(items) => items.first().is_some_and(|&item| packed(item)),
                Input::Record(fields) => fields.first().is_some_and(|&(_, item)| packed(item)),
                _ => false,
            }
        }
        for (path, expected) in [
            (&[][..], false),
            (&[6, 6], false),
            (&[6, 6, 6], true),
            (&[6, 6, 6, 6], false),
            (&[6, 6, 6, 6, 6], false),
            (&[7, 7, 7, 6], false),
            (&[6, 6, 6, 7], true),
            (&[6, 6, 6, 6, 6, 7], true),
            (&[6, 6, 6, 7, 6], true),
        ] {
            let mut w = Writer(b"LPI1".to_vec(), 1);
            for &tag in path {
                w.head(tag, 1);
                if tag == 7 {
                    w.text("field");
                }
            }
            w.head(6, 256);
            for _ in 0..256 {
                w.head(7, 0);
            }
            assert_eq!(packet::page(&w.0, packed), Some(expected), "{path:?}");
        }
    }

    #[test]
    fn broken_rows_refuse_the_whole_packet() {
        let mut w = Writer(b"LPI1".to_vec(), 1);
        for _ in 0..3 {
            w.head(6, 1);
        }
        w.head(6, 256);
        for _ in 0..256 {
            w.head(7, 1);
            w.text("name");
            w.0.push(5);
            w.text("text");
        }
        assert!(both(&w.0, 1 << 20).0.unwrap().is_ok());
        for cut in [1, 5, 100, 2000] {
            assert!(packet::page(&w.0[..w.0.len() - cut], |_| ()).is_none());
        }
        for at in [w.0.len() - 1, w.0.len() - 10] {
            let mut bad = w.0.clone();
            bad[at] = 0xff;
            assert_eq!(both(&bad, 1 << 20), (None, None));
        }
        let last = w.0.len() - 8;
        w.0.truncate(last);
        w.0.extend((STRING_BYTES as u32 + 1).to_le_bytes());
        w.0.resize(w.0.len() + STRING_BYTES + 1, b'a');
        assert!(packet::page(&w.0, |_| ()).is_none());
    }
}
