use super::*;
use crate::binary::Constants;

const REALIGN_BUDGET: usize = 64;
const COMPARED_DEPTH: usize = 128;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Edit {
    pub start: usize,
    pub old_end: usize,
    pub new_end: usize,
}

impl Edit {
    pub fn is_nothing(self) -> bool {
        self.start == self.old_end && self.start == self.new_end
    }

    pub fn place(self, row: usize) -> Option<usize> {
        if row < self.start {
            Some(row)
        } else if row >= self.old_end {
            Some(row - self.old_end + self.new_end)
        } else {
            None
        }
    }

    pub(super) fn between(
        a: Values<'_>,
        (before, seen): (u32, Value),
        b: Values<'_>,
        (count, now): (u32, Value),
    ) -> Self {
        Self::find(before as usize, count as usize, equal_rows(a, seen, b, now))
    }

    fn covering(self, count: usize, same: impl Fn(usize, usize) -> bool) -> Self {
        let compared = self.start.min(count - self.old_end);
        let mut before = compared..self.start;
        let mut after = self.old_end..count - compared;
        let start = before.find(|&i| !same(i, i)).unwrap_or(self.start);
        let moved = |i: usize| i - self.old_end + self.new_end;
        let old_end = after.rfind(|&i| !same(i, moved(i))).map_or(self.old_end, |i| i + 1);
        Self { start, old_end, new_end: moved(old_end) }
    }

    fn find(m: usize, n: usize, same: impl Fn(usize, usize) -> bool) -> Self {
        let limit = m.min(n);
        let edit = |start, old_end, new_end| Self {
            start,
            old_end,
            new_end,
        };
        let (mut front, mut back) = (0, 0);
        let (mut front_miss, mut back_miss) = (false, false);
        while front + back < limit {
            if !same(front, front) {
                front_miss = true;
                break;
            }
            front += 1;
            if front + back >= limit {
                break;
            }
            if !same(m - 1 - back, n - 1 - back) {
                back_miss = true;
                break;
            }
            back += 1;
        }
        if front_miss {
            let mut skipped = m.saturating_sub(n);
            let mut budget = REALIGN_BUDGET;
            while front + skipped < m - back && budget > 0 {
                let old = front + skipped;
                if same(old, old + n - m) {
                    return edit(front, old, old + n - m);
                }
                skipped += 1;
                budget -= 1;
            }
            if front + skipped < m - back {
                while front + back < limit && same(m - 1 - back, n - 1 - back) {
                    back += 1;
                }
            }
            return edit(front, m - back, n - back);
        }
        let mut start = front;
        if back_miss {
            start = (m - back).min(n - back);
            while start > front && !same(start - 1, start - 1) {
                start -= 1;
            }
        }
        edit(start, m - back, n - back)
    }
}

fn equal_rows<'a>(
    a: Values<'a>,
    seen: Value,
    b: Values<'a>,
    now: Value,
) -> impl Fn(usize, usize) -> bool + 'a {
    let (old, new) = (items(a, seen), items(b, now));
    let shared = std::ptr::eq(a.arena, b.arena);
    move |i, j| match (old, new) {
        (Some(old), Some(new)) => {
            shared && old[i] == new[j] || same(a, old[i], b, new[j], 0) == Some(true)
        }
        (None, None) => i == j,
        _ => false,
    }
}

fn same(a: Values<'_>, x: Value, b: Values<'_>, y: Value, depth: usize) -> Option<bool> {
    if x == y && std::ptr::eq(a.arena, b.arena) {
        return Some(true);
    }
    if depth > COMPARED_DEPTH {
        return None;
    }
    let all = |xs: &[Value], ys: &[Value]| {
        if xs.len() != ys.len() {
            return Some(false);
        }
        for (&x, &y) in xs.iter().zip(ys) {
            if !same(a, x, b, y, depth + 1)? {
                return Some(false);
            }
        }
        Some(true)
    };
    Some(match (x, y) {
        (Value::Null, Value::Null) => true,
        (Value::Bool(x), Value::Bool(y)) => x == y,
        (Value::Int(x), Value::Int(y)) => x == y,
        (Value::Double(x), Value::Double(y)) => x == y || x.to_bits() == y.to_bits(),
        (Value::String(x), Value::String(y)) => a.string(x).ok()? == b.string(y).ok()?,
        (Value::List(x), Value::List(y)) => all(a.list(x).ok()?, b.list(y).ok()?)?,
        (Value::Record(x), Value::Record(y)) => {
            let ((ak, av), (bk, bv)) = (a.record(x).ok()?, b.record(y).ok()?);
            let name = |(&x, &y)| a.string(x).ok() == b.string(y).ok();
            ak.len() == bk.len() && ak.iter().zip(bk).all(name) && all(av, bv)?
        }
        (Value::Spans(x), Value::Spans(y)) => {
            let (x, y) = (a.spans(x).ok()?, b.spans(y).ok()?);
            let mut equal = x.plain == y.plain
                && x.runs.len() == y.runs.len()
                && a.string(x.text).ok()? == b.string(y.text).ok()?;
            for (x, y) in x.runs.iter().zip(y.runs) {
                equal = equal
                    && x.location == y.location
                    && x.length == y.length
                    && same(a, x.attributes, b, y.attributes, depth + 1)?;
            }
            equal
        }
        _ => false,
    })
}

fn items(values: Values<'_>, list: Value) -> Option<&[Value]> {
    match list {
        Value::List(range) => values.list(range).ok(),
        _ => None,
    }
}

impl FrameState {
    pub(super) fn keep_seen(
        &mut self,
        before: &HashMap<InstanceId, rows::List>,
        prior: Option<Values<'_>>,
        constants: &Constants<'_>,
    ) -> Result<()> {
        for (id, list) in &mut self.lists {
            let Some((seen, count)) = before.get(id).and_then(|old| old.seen) else {
                continue;
            };
            let Some(prior) = prior else {
                list.seen = Some((seen, count));
                continue;
            };
            let mark = self.arena.mark();
            let copy = prior.transfer(seen, &mut self.arena, 0)?;
            let values = Values {
                constants,
                arena: &self.arena,
            };
            let unchanged = count == list.count && items(values, copy) == items(values, list.items);
            list.seen = Some((if unchanged { list.items } else { copy }, count));
            if unchanged {
                self.arena.rewind(mark);
            }
        }
        Ok(())
    }
}

impl Session<'_> {
    pub fn row_edit(&mut self, id: InstanceId) -> Result<Option<Edit>> {
        Ok(self.row_edits(id)?.map(|(edit, _)| edit))
    }

    pub(crate) fn row_edits(&mut self, id: InstanceId) -> Result<Option<(Edit, Edit)>> {
        let list = self.frame.lists.get(&id).ok_or(Error::InvalidReference)?;
        let (seen, now, count) = (list.seen, list.items, list.count);
        let values = self.values();
        let edits = seen.map(|(seen, before)| {
            let edit = Edit::between(values, (before, seen), values, (count, now));
            (edit, edit.covering(before as usize, equal_rows(values, seen, values, now)))
        });
        if let Some(list) = self.frame.lists.get_mut(&id) {
            list.seen = Some((now, count));
        }
        Ok(edits)
    }
}
