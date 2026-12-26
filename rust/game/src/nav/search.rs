use super::{
    field::{DIAGONAL, Field, Frame},
    max, min,
};
use crate::{Point, bucket_queue::BucketQueue};

pub(super) const MOVES: [(i32, i32); 8] = [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)];
pub(super) const IS_DIAGONAL: [bool; 8] = [true, false, true, false, false, true, false, true];
const DIRECTIONS: u32 = 7;
const ROOT: u32 = 8;
const STAMP: u32 = 16;

#[derive(Clone, Copy, Default)]
struct Record {
    cost: f32,
    state: u32,
}

#[derive(Default)]
pub(super) struct Searcher {
    records: Vec<Record>,
    stamp: u32,
    queue: BucketQueue,
    pub expanded: i64,
}

#[derive(Clone, Copy)]
pub(super) struct Query<'a> {
    pub goals: &'a [u32],
    pub aim: usize,
    pub slack: f32,
    pub target: Point,
    pub limit: i64,
}

#[derive(Clone, Copy)]
pub(super) struct Steps {
    pub straight: f32,
    pub diagonal: f32,
}

fn unit_in_last_place(value: f32) -> f32 {
    max(f32::from_bits(value.to_bits() & 0x7F80_0000) * f32::EPSILON, f32::from_bits(1))
}

impl Frame {
    pub fn far(&self) -> f32 {
        let ([x, z], [width, depth]) = (self.origin, self.size);
        [z.abs(), (x + width).abs(), (z + depth).abs()].into_iter().fold(x.abs(), max)
    }

    pub fn tolerance(&self, value: f32, radius: f32) -> f64 {
        f64::from(unit_in_last_place(max(max(self.far(), value.abs()), radius.abs()))) * 8.0
    }

    pub fn steps(&self, radius: f32) -> Steps {
        let spare = unit_in_last_place(self.far()) * 2.0;
        Steps { straight: radius + self.cell * 0.501 + spare, diagonal: radius + self.cell * DIAGONAL * 0.501 + spare }
    }

    #[inline(always)]
    pub fn window<T: Copy>(&self, all: &[T], index: usize, i: usize, j: usize, outside: T) -> [T; 8] {
        let (is_first, is_last) = (i == 0, i + 1 == self.columns);
        let none = [outside, outside, outside];
        let row = |middle: usize| -> [T; 3] {
            if !is_first && !is_last {
                return all[middle - 1..].first_chunk().copied().unwrap_or(none);
            }
            [
                if is_first { outside } else { all[middle - 1] },
                all[middle],
                if is_last { outside } else { all[middle + 1] },
            ]
        };
        let above = if j == 0 { none } else { row(index - self.columns) };
        let here = row(index);
        let below = if j + 1 == self.rows { none } else { row(index + self.columns) };
        [above[0], above[1], above[2], here[0], here[2], below[0], below[1], below[2]]
    }

    pub fn offsets(&self) -> [usize; 8] {
        MOVES.map(|(i, j)| (i as isize + j as isize * self.columns as isize) as usize)
    }
}

struct Heuristic {
    i: u32,
    j: u32,
    cell: f32,
    slack: f32,
}

impl Heuristic {
    #[inline(always)]
    fn at(&self, i: usize, j: usize) -> f32 {
        let (di, dj) = ((i as u32).abs_diff(self.i), (j as u32).abs_diff(self.j));
        let steps = di.max(dj) as f32 + (DIAGONAL - 1.0) * di.min(dj) as f32;
        max(0.0, self.cell * steps - self.slack)
    }
}

struct Best {
    index: usize,
    distance: f32,
    cost: f32,
}

impl Best {
    #[inline(always)]
    fn note(&mut self, index: usize, distance: f32, cost: f32) {
        let is_better = distance < self.distance
            || distance == self.distance && (cost < self.cost || cost == self.cost && index < self.index);
        if is_better {
            *self = Self { index, distance, cost };
        }
    }
}

impl Searcher {
    fn start(&mut self, count: usize) -> u32 {
        if self.records.len() != count || self.stamp > u32::MAX - 2 * STAMP {
            self.records.clear();
            self.records.resize(count, Record::default());
            self.stamp = 0;
        }
        self.stamp += STAMP;
        self.stamp
    }

    pub fn has_seen(&self, index: usize) -> bool {
        self.records[index].state >= self.stamp
    }

    pub fn chain(&self, end: usize, offsets: [usize; 8]) -> Vec<u32> {
        let (mut chain, mut index) = (vec![end as u32], end);
        while self.records[index].state & ROOT == 0 {
            index = index.wrapping_sub(offsets[(self.records[index].state & DIRECTIONS) as usize]);
            chain.push(index as u32);
        }
        chain
    }

    pub fn over_regions(
        &mut self,
        field: &mut Field,
        start: usize,
        query: Query,
        edges: &[u8],
        tracks_best: bool,
    ) -> (usize, bool) {
        let allowed = |_: &mut Field, _: &[Record], _: u32, index: usize, _: usize, _: usize, _: [f32; 2]| edges[index];
        if tracks_best {
            self.run::<true>(field, &[start as u32], query, allowed)
        } else {
            self.run::<false>(field, &[start as u32], query, allowed)
        }
    }

    pub fn over_clearance(&mut self, field: &mut Field, starts: &[u32], query: Query, radius: f32) -> (usize, bool) {
        let frame = field.frame;
        let steps = frame.steps(radius);
        let needed = IS_DIAGONAL.map(|is_diagonal| if is_diagonal { steps.diagonal } else { steps.straight });
        self.run::<true>(field, starts, query, |field, records, stamp, index, i, j, costs| {
            let known = frame.window(records, index, i, j, Record::default());
            let mut improved = [false; 8];
            for direction in 0..8 {
                let Record { cost: before, state } = known[direction];
                improved[direction] = (state < stamp) | (costs[usize::from(IS_DIAGONAL[direction])] < before);
            }
            let improved = bits(improved);
            let room = field.clearance[index];
            let near = frame.window(&field.clearance, index, i, j, f32::NEG_INFINITY);
            let (mut is_open, mut is_passed) = ([false; 8], [false; 8]);
            for direction in 0..8 {
                is_passed[direction] = near[direction] >= radius;
                is_open[direction] = min(room, near[direction]) >= needed[direction];
            }
            let (mut open, passed) = (bits(is_open) & improved, bits(is_passed) & improved);
            let unsure = passed & !open;
            if unsure != 0 {
                let (cleared, tested) = field.open_edges(index, unsure, radius);
                open |= cleared;
                field.work += i64::from(tested.count_ones());
            }
            open & passed
        })
    }

    #[inline(always)]
    fn run<const TRACKS_BEST: bool>(
        &mut self,
        field: &mut Field,
        starts: &[u32],
        query: Query,
        mut allowed: impl FnMut(&mut Field, &[Record], u32, usize, usize, usize, [f32; 2]) -> u8,
    ) -> (usize, bool) {
        let frame = field.frame;
        let stamp = self.start(field.clearance.len());
        let Self { records, queue, .. } = self;
        let columns = frame.columns;
        let heuristic = Heuristic {
            i: (query.aim % columns) as u32,
            j: (query.aim / columns) as u32,
            cell: frame.cell,
            slack: query.slack,
        };
        let score = |index: usize| heuristic.at(index % columns, index / columns);
        let first = starts[0] as usize;
        let per_unit = 16.0 / frame.cell;
        queue.start(score(first), per_unit);
        for start in starts {
            records[*start as usize] = Record { cost: 0.0, state: stamp | ROOT };
            queue.push(*start, score(*start as usize), 0.0, per_unit);
        }
        let (offsets, lengths) = (field.offsets, [frame.cell, frame.cell * DIAGONAL]);
        let goals = query.goals.iter().min().zip(query.goals.iter().max()).map_or(0..0, |(a, b)| *a..*b + 1);
        let mut best = Best { index: first, distance: f32::INFINITY, cost: f32::INFINITY };
        let (mut expanded, mut is_reached) = (0, false);
        while let Some((node, cost)) = queue.pop() {
            let index = node as usize;
            let record = &mut records[index];
            if cost > record.cost {
                continue;
            }
            if expanded >= query.limit {
                break;
            }
            record.cost = f32::NEG_INFINITY;
            expanded += 1;
            let j = (node / columns as u32) as usize;
            let i = index - j * columns;
            if TRACKS_BEST {
                let (x, z) = (field.xs[i] - query.target[0], field.zs[j] - query.target[1]);
                best.note(index, x * x + z * z, cost);
            }
            if goals.contains(&node) && query.goals.contains(&node) {
                best.index = index;
                is_reached = true;
                break;
            }
            let costs = lengths.map(|length| cost + length);
            let mut open = allowed(field, records, stamp, index, i, j, costs);
            while open != 0 {
                let direction = open.trailing_zeros() as usize;
                open &= open - 1;
                let cost = costs[usize::from(IS_DIAGONAL[direction])];
                let next = index.wrapping_add(offsets[direction]);
                let known = &mut records[next];
                if known.state >= stamp && cost >= known.cost {
                    continue;
                }
                let (di, dj) = MOVES[direction];
                let (i, j) = (i.wrapping_add_signed(di as isize), j.wrapping_add_signed(dj as isize));
                *known = Record { cost, state: stamp | direction as u32 };
                queue.push(next as u32, cost + heuristic.at(i, j), cost, per_unit);
            }
        }
        field.work += expanded;
        self.expanded = expanded;
        (best.index, is_reached)
    }
}

#[inline(always)]
pub(super) fn bits(flags: [bool; 8]) -> u8 {
    (u64::from_le_bytes(flags.map(u8::from)).wrapping_mul(0x0102_0408_1020_4080) >> 56) as u8
}
