use super::Rect;

pub(super) const SPAN: usize = 8;

#[derive(Clone, Copy)]
pub(super) struct Footprint {
    pub area: i64,
    pub buckets: Rect,
}

pub(super) struct Buckets {
    pub columns: usize,
    count: usize,
    first: Vec<u32>,
    blocked_end: Vec<u32>,
    items: Vec<u32>,
    stamps: Vec<u32>,
    stamp: u32,
}

impl Buckets {
    pub fn new(columns: usize, rows: usize) -> Self {
        let (columns, rows) = (columns.div_ceil(SPAN), rows.div_ceil(SPAN));
        let count = columns * rows;
        Self {
            columns,
            count,
            first: vec![0; count + 1],
            blocked_end: vec![0; count],
            items: Vec::new(),
            stamps: Vec::new(),
            stamp: 0,
        }
    }

    pub fn rebuild(&mut self, blocked: &[Footprint], open: &[Footprint]) {
        let Self { columns, count, first, blocked_end, items, stamps, .. } = self;
        let columns = *columns;
        let ranges = |footprint: &Footprint| {
            let Rect { j0, i0, j1, i1 } = footprint.buckets;
            let rows = if footprint.buckets.is_empty() { 0..0 } else { j0 as usize..j1 as usize + 1 };
            rows.map(move |j| j * columns + i0 as usize..j * columns + i1 as usize + 1)
        };
        first.fill(0);
        for range in blocked.iter().chain(open).flat_map(ranges) {
            first[range].iter_mut().for_each(|bucket| *bucket += 1);
        }
        let mut total = 0;
        for bucket in first.iter_mut() {
            total += std::mem::replace(bucket, total);
        }
        items.clear();
        items.resize(total as usize, 0);
        let mut fill = |cursor: &mut [u32], footprints: &[Footprint], offset: usize| {
            for (index, footprint) in footprints.iter().enumerate() {
                for range in ranges(footprint) {
                    for next in &mut cursor[range] {
                        items[*next as usize] = (offset + index) as u32;
                        *next += 1;
                    }
                }
            }
        };
        blocked_end.copy_from_slice(&first[..*count]);
        fill(blocked_end, blocked, 0);
        if !open.is_empty() {
            fill(&mut blocked_end.clone(), open, blocked.len());
        }
        if stamps.len() < blocked.len() + open.len() {
            stamps.clear();
            stamps.resize(blocked.len() + open.len(), 0);
            self.stamp = 0;
        }
    }

    #[inline]
    pub fn at(&self, bucket: usize) -> (&[u32], &[u32]) {
        let (first, middle) = (self.first[bucket] as usize, self.blocked_end[bucket] as usize);
        (&self.items[first..middle], &self.items[middle..self.first[bucket + 1] as usize])
    }

    pub fn start_visit(&mut self) {
        if self.stamp == u32::MAX {
            self.stamps.fill(0);
            self.stamp = 0;
        }
        self.stamp += 1;
    }

    #[inline]
    pub fn visit(&mut self, i: (usize, usize), j: (usize, usize), mut accept: impl FnMut(usize) -> bool) -> bool {
        for row in j.0 / SPAN..=j.1 / SPAN {
            let (low, high) = (row * self.columns + i.0 / SPAN, row * self.columns + i.1 / SPAN);
            for bucket in low..=high {
                for item in &self.items[self.first[bucket] as usize..self.first[bucket + 1] as usize] {
                    let known = &mut self.stamps[*item as usize];
                    if *known != self.stamp {
                        *known = self.stamp;
                        if !accept(*item as usize) {
                            return false;
                        }
                    }
                }
            }
        }
        true
    }
}
