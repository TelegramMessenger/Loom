use super::*;

const PLACES: usize = 127;
const ARGUMENTS: usize = 8;
const SLOTS: usize = 16;
const FUNCTIONS: usize = 32;
const SHORTEST_PAUSE: u32 = 16;
const LONGEST_PAUSE: u32 = 1024;

#[derive(Default)]
pub(super) struct Calls {
    pub(super) external: u64,
    functions: [Function; FUNCTIONS],
    entries: Vec<Entry>,
}

#[derive(Default)]
struct Function {
    id: u32,
    tries: u32,
    pause: u32,
    next_pause: u32,
}

impl Function {
    fn seeks(&mut self, id: u32) -> bool {
        if self.id != id {
            *self = Self {
                id,
                tries: 16,
                pause: 0,
                next_pause: SHORTEST_PAUSE,
            };
        }
        let seeks = self.pause == 0;
        self.pause = self.pause.saturating_sub(1);
        seeks
    }

    fn hit(&mut self) {
        self.tries = (self.tries + 4).min(64);
        self.next_pause = SHORTEST_PAUSE;
    }

    fn miss(&mut self) {
        self.tries = self.tries.saturating_sub(1);
        if self.tries == 0 {
            self.tries = 4;
            self.pause = self.next_pause;
            self.next_pause = (2 * self.next_pause).clamp(SHORTEST_PAUSE, LONGEST_PAUSE);
        }
    }
}

#[derive(Default)]
struct Entry {
    function: Option<ExprId>,
    depth: usize,
    arguments: Vec<Value>,
    reads: Vec<SlotId>,
    slots: Vec<(SlotId, Value)>,
    result: Value,
    work: usize,
    bytes: usize,
    rewinds: u64,
    held: bool,
}

fn same(a: Value, b: Value) -> bool {
    match (a, b) {
        (Value::Double(x), Value::Double(y)) => x.to_bits() == y.to_bits(),
        _ => a == b,
    }
}

fn digest(value: Value) -> usize {
    match value {
        Value::Null => 1,
        Value::Bool(v) => v as usize,
        Value::Int(v) => v as usize,
        Value::Double(v) => (v.to_bits() >> 32) as usize,
        Value::String(id) => id.0 as usize,
        Value::Record(id) | Value::Spans(id) => id as usize,
        Value::List(range) => (range.start ^ range.count) as usize,
    }
}

impl Machine<'_, '_> {
    #[inline(never)]
    pub(super) fn apply(&mut self, f: ExprId, start: usize, depth: usize) -> Result<Value> {
        let function = f.0 as usize % FUNCTIONS;
        if self.budget.enforced || !self.budget.calls.functions[function].seeks(f.0) {
            return self.run_from(f, start, depth, 0, usize::MAX, 0);
        }
        let count = self.stack.len() - start;
        let mut arguments = [Value::Null; ARGUMENTS];
        let Some(arguments) = arguments.get_mut(..count) else {
            return self.run_from(f, start, depth, 0, usize::MAX, 0);
        };
        arguments.copy_from_slice(&self.stack[start..]);
        let place = arguments.iter().fold(f.0 as usize, |sum, &v| {
            sum.wrapping_mul(31).wrapping_add(digest(v))
        }) % PLACES;
        let known = self.budget.calls.entries.get(place).filter(|entry| {
            entry.function == Some(f)
                && entry.depth % DEPTH_UNIT >= depth % DEPTH_UNIT
                && entry.depth / DEPTH_UNIT >= depth / DEPTH_UNIT
                && (entry.rewinds == self.arena.rewinds
                    || entry.held && self.arena.holds(entry.rewinds))
                && entry.arguments.len() == count
                && entry
                    .arguments
                    .iter()
                    .zip(&*arguments)
                    .all(|(&a, &b)| same(a, b))
                && entry
                    .slots
                    .iter()
                    .all(|&(id, v)| same(self.slots[id.0 as usize], v))
        });
        if let Some(entry) = known
            && self.budget.expression >= entry.work
            && self.arena.limit() - self.arena.used_bytes() >= entry.bytes
        {
            self.reads.extend_from_slice(&entry.reads);
            self.arena.charge(entry.bytes)?;
            let (work, result) = (entry.work, entry.result);
            self.budget.calls.functions[function].hit();
            self.budget.instruction(work)?;
            return Ok(result);
        }
        self.budget.calls.functions[function].miss();
        let work = self.budget.expression;
        let bytes = self.arena.used_bytes();
        let reads = self.reads.len();
        let external = self.budget.calls.external;
        let result = self.run_from(f, start, depth, 0, usize::MAX, 0)?;
        let work = work - self.budget.expression;
        let reads = &self.reads[reads..];
        if work < 128 || reads.len() > 512 || external != self.budget.calls.external {
            return Ok(result);
        }
        let mut slots = [(SlotId(0), Value::Null); SLOTS];
        let mut read = 0;
        for &id in reads {
            if !slots[..read].iter().any(|&(s, _)| id == s) {
                let Some(slot) = slots.get_mut(read) else {
                    return Ok(result);
                };
                *slot = (id, self.slots[id.0 as usize]);
                read += 1;
            }
        }
        let bytes = self.arena.used_bytes() - bytes;
        let plain = arguments
            .iter()
            .chain([&result])
            .all(|v| v.scalar().is_some());
        let held = plain || self.arena.hold(bytes);
        let entries = &mut self.budget.calls.entries;
        if entries.is_empty() {
            entries.resize_with(PLACES, Entry::default);
        }
        let entry = &mut entries[place];
        entry.function = Some(f);
        entry.depth = depth;
        entry.arguments.clear();
        entry.arguments.extend_from_slice(arguments);
        entry.reads.clear();
        entry.reads.extend_from_slice(reads);
        entry.slots.clear();
        entry.slots.extend_from_slice(&slots[..read]);
        entry.result = result;
        entry.work = work;
        entry.bytes = bytes;
        entry.rewinds = self.arena.rewinds;
        entry.held = held;
        Ok(result)
    }
}
