const RING: usize = 1024;
const PER_UNIT: f32 = 16.0;
const NONE: u32 = u32::MAX;

#[derive(Clone, Copy)]
struct Waiting {
    score: f32,
    cost: f32,
    node: u32,
    next: u32,
}

pub(crate) struct BucketQueue {
    sorted: Vec<u128>,
    late: Vec<u128>,
    far: Vec<Waiting>,
    free: u32,
    heads: Vec<u32>,
    waiting: usize,
    current: u32,
}

impl Default for BucketQueue {
    fn default() -> Self {
        Self {
            sorted: Vec::new(),
            late: Vec::new(),
            far: Vec::new(),
            free: NONE,
            heads: vec![NONE; RING],
            waiting: 0,
            current: 0,
        }
    }
}

fn key(node: u32, score: f32, cost: f32) -> u128 {
    u128::from(score.to_bits()) << 64 | u128::from(!cost.to_bits()) << 32 | u128::from(node)
}

impl BucketQueue {
    pub(crate) fn start(&mut self, score: f32) {
        self.sorted.clear();
        self.late.clear();
        self.far.clear();
        self.free = NONE;
        if self.waiting > 0 {
            self.heads.fill(NONE);
            self.waiting = 0;
        }
        self.current = (score * PER_UNIT) as u32;
    }

    #[inline]
    pub(crate) fn push(&mut self, node: u32, score: f32, cost: f32) {
        let bucket = (score * PER_UNIT) as u32;
        if bucket <= self.current {
            self.late.push(key(node, score, cost));
            rise(&mut self.late);
            return;
        }
        let head = &mut self.heads[bucket as usize % RING];
        let item = Waiting { score, cost, node, next: *head };
        if let Some(slot) = self.far.get_mut(self.free as usize) {
            *head = self.free;
            self.free = slot.next;
            *slot = item;
        } else {
            *head = self.far.len() as u32;
            self.far.push(item);
        }
        self.waiting += 1;
    }

    #[inline]
    pub(crate) fn pop(&mut self) -> Option<(u32, f32)> {
        if self.sorted.is_empty() && self.late.is_empty() {
            self.advance()?;
        }
        let first = match (self.sorted.last(), self.late.first()) {
            (Some(sorted), Some(late)) if late < sorted => self.pop_late()?,
            (None, _) => self.pop_late()?,
            _ => self.sorted.pop()?,
        };
        Some((first as u32, f32::from_bits(!((first >> 32) as u32))))
    }

    fn pop_late(&mut self) -> Option<u128> {
        let last = self.late.pop()?;
        let Some(top) = self.late.first_mut() else {
            return Some(last);
        };
        let first = std::mem::replace(top, last);
        sink(&mut self.late);
        Some(first)
    }

    fn advance(&mut self) -> Option<()> {
        if self.waiting == 0 {
            return None;
        }
        loop {
            self.current += 1;
            let head = &mut self.heads[self.current as usize % RING];
            let mut index = std::mem::replace(head, NONE);
            if index == NONE {
                continue;
            }
            while let Some(slot) = self.far.get_mut(index as usize) {
                self.sorted.push(key(slot.node, slot.score, slot.cost));
                let next = std::mem::replace(&mut slot.next, self.free);
                self.free = index;
                index = next;
            }
            self.waiting -= self.sorted.len();
            self.sorted.sort_unstable_by(|a, b| b.cmp(a));
            return Some(());
        }
    }
}

fn rise(entries: &mut [u128]) {
    let mut index = entries.len() - 1;
    let item = entries[index];
    while index > 0 {
        let parent = (index - 1) / 2;
        if item >= entries[parent] {
            break;
        }
        entries[index] = entries[parent];
        index = parent;
    }
    entries[index] = item;
}

fn sink(entries: &mut [u128]) {
    let item = entries[0];
    let mut index = 0;
    loop {
        let mut child = index * 2 + 1;
        if child >= entries.len() {
            break;
        }
        child += usize::from(child + 1 < entries.len() && entries[child + 1] < entries[child]);
        if entries[child] >= item {
            break;
        }
        entries[index] = entries[child];
        index = child;
    }
    entries[index] = item;
}
