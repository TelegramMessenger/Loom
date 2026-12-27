use super::*;
use crate::model::TableRange;

const PLACES: usize = 31;

#[derive(Default)]
pub(super) struct Calls {
    pub(super) external: u64,
    entries: Vec<Option<Entry>>,
}

struct Entry {
    function: ExprId,
    depth: usize,
    argument: Option<i64>,
    reads: Vec<SlotId>,
    slots: Vec<(SlotId, Value)>,
    result: Value,
    work: usize,
    bytes: usize,
    rewinds: u64,
    shape: Option<TableRange>,
}

fn same(a: Value, b: Value) -> bool {
    match (a, b) {
        (Value::Double(x), Value::Double(y)) => x.to_bits() == y.to_bits(),
        _ => a == b,
    }
}

impl Machine<'_, '_> {
    pub(super) fn apply(
        &mut self,
        f: ExprId,
        argument: Option<i64>,
        start: usize,
        depth: usize,
    ) -> Result<Value> {
        let index = (f.0 as usize ^ argument.unwrap_or(0) as usize) % PLACES;
        if let Some(Some(entry)) = self.budget.calls.entries.get(index)
            && entry.function == f
            && entry.depth == depth
            && entry.rewinds == self.arena.rewinds
            && entry.argument == argument
            && entry
                .slots
                .iter()
                .all(|&(id, v)| same(self.slots[id.0 as usize], v))
            && self.arena.same_shape(entry.shape)
            && self.budget.expression >= entry.work
            && self.arena.limit() - self.arena.used_bytes() >= entry.bytes
        {
            self.reads.extend_from_slice(&entry.reads);
            self.arena.charge(entry.bytes)?;
            let (work, result) = (entry.work, entry.result);
            self.budget.instruction(work)?;
            return Ok(result);
        }
        let work = self.budget.expression;
        let bytes = self.arena.used_bytes();
        let reads = self.reads.len();
        let external = self.budget.calls.external;
        let shape = self.arena.last_shape();
        let result = self.run_from(f, start, depth, 0, usize::MAX, 0)?;
        let work = work - self.budget.expression;
        let reads = &self.reads[reads..];
        if !self.budget.enforced
            && work >= 128
            && reads.len() <= 512
            && external == self.budget.calls.external
            && self.arena.same_shape(shape)
        {
            let entries = &mut self.budget.calls.entries;
            if entries.is_empty() {
                entries.resize_with(PLACES, || None);
            }
            let mut slots = Vec::new();
            for &id in reads {
                if !slots.iter().any(|&(s, _)| id == s) {
                    if slots.len() == 16 {
                        return Ok(result);
                    }
                    slots.push((id, self.slots[id.0 as usize]));
                }
            }
            entries[index] = Some(Entry {
                function: f,
                depth,
                argument,
                reads: reads.to_vec(),
                slots,
                result,
                work,
                bytes: self.arena.used_bytes() - bytes,
                rewinds: self.arena.rewinds,
                shape,
            });
        }
        Ok(result)
    }
}
