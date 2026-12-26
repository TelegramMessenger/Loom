#[cfg(test)]
mod tests;

use crate::{Cell, bucket_queue::BucketQueue, rows::Rows};

pub const MAX_CELLS: usize = 1 << 20;
pub const BLOCKED: u8 = 255;
const SMALL: usize = 1 << 12;
const PER_UNIT: f32 = 16.0;
const DIAGONAL: f32 = std::f32::consts::SQRT_2;

const MOVES: [(i32, i32); 8] = [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)];
const LENGTHS: [f32; 8] = [DIAGONAL, 1.0, DIAGONAL, 1.0, 1.0, DIAGONAL, 1.0, DIAGONAL];
const SIDES: u32 = 0b0101_1010;
const DIRECTIONS: u32 = 7;
const DONE: u32 = 8;
const STAMP: u32 = 16;

#[derive(Clone, Copy, Default)]
struct Record {
    cost: f32,
    state: u32,
}

#[derive(Clone, Copy)]
struct Grid<'a> {
    width: usize,
    height: usize,
    cells: &'a [u8],
}

impl<'a> Grid<'a> {
    fn new(width: i64, height: i64, cells: &'a [u8]) -> Option<Self> {
        let side = |value: i64| usize::try_from(value).ok().filter(|v| (1..=MAX_CELLS).contains(v));
        let (width, height) = (side(width)?, side(height)?);
        let count = width.checked_mul(height)?;
        (count <= MAX_CELLS && count == cells.len()).then_some(Self { width, height, cells })
    }

    fn index(&self, [x, y]: Cell) -> Option<usize> {
        let (x, y) = (usize::try_from(x).ok()?, usize::try_from(y).ok()?);
        (x < self.width && y < self.height).then(|| y * self.width + x)
    }

    fn offsets(&self) -> [usize; 8] {
        MOVES.map(|(x, y)| (x as isize + y as isize * self.width as isize) as usize)
    }

    #[inline(always)]
    fn neighbours<T: Copy, const PADDED: bool>(&self, all: &[T], index: usize, x: u32, y: u32, outside: T) -> [T; 8] {
        let width = self.width;
        let none = [outside; 3];
        if PADDED {
            let around: &[T] = &all[index - width - 1..][..2 * width + 3];
            let row = |start: usize| -> [T; 3] { around[start..].first_chunk().copied().unwrap_or(none) };
            let (above, here, below) = (row(0), row(width), row(2 * width));
            return [above[0], above[1], above[2], here[0], here[2], below[0], below[1], below[2]];
        }
        let (is_first, is_last) = (x == 0, x as usize + 1 == width);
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
        let above = if y == 0 { none } else { row(index - width) };
        let here = row(index);
        let below = if y as usize + 1 == self.height { none } else { row(index + width) };
        [above[0], above[1], above[2], here[0], here[2], below[0], below[1], below[2]]
    }

    fn pad(&self, padded: &mut Vec<u8>) {
        let width = self.width + 2;
        padded.clear();
        padded.resize(width * (self.height + 2), BLOCKED);
        for (wide, row) in padded[width..].chunks_exact_mut(width).zip(self.cells.chunks_exact(self.width)) {
            wide[1..=self.width].copy_from_slice(row);
        }
    }

    fn line_is_clear(&self, from: Cell, to: Cell, threshold: u8) -> bool {
        let (Some(start), Some(end)) = (self.index(from), self.index(to)) else {
            return false;
        };
        if self.cells[start] >= threshold {
            return false;
        }
        let (first, last) = (start.min(end), start.max(end));
        if from[1] == to[1] {
            return self.cells[first..=last].iter().all(|cell| *cell < threshold);
        }
        if from[0] == to[0] {
            return self.cells[first..=last].iter().step_by(self.width).all(|cell| *cell < threshold);
        }
        let (dx, dy) = (i64::from(to[0].abs_diff(from[0])), i64::from(to[1].abs_diff(from[1])));
        let across = if to[0] > from[0] { 1 } else { usize::MAX };
        let along = if to[1] > from[1] { self.width } else { self.width.wrapping_neg() };
        let (mut index, mut decision) = (start, dy - dx);
        while index != end {
            let (beside, above) = (index.wrapping_add(across), index.wrapping_add(along));
            if decision == 0 {
                if self.cells[beside].max(self.cells[above]) >= threshold {
                    return false;
                }
                index = beside.wrapping_add(along);
                decision = 2 * (dy - dx);
            } else if decision < 0 {
                index = beside;
                decision += 2 * dy;
            } else {
                index = above;
                decision -= 2 * dx;
            }
            if self.cells[index] >= threshold {
                return false;
            }
        }
        true
    }

    fn smooth(&self, path: &mut Vec<Cell>) {
        if path.len() <= 2 {
            return;
        }
        let cost = |[x, y]: Cell| self.cells[y as usize * self.width + x as usize];
        let step = |a: Cell, b: Cell| [b[0] - a[0], b[1] - a[1]];
        let last = path.len() - 1;
        let (mut write, mut anchor, mut straight) = (1, path[0], true);
        let mut worst = cost(anchor).max(cost(path[1]));
        let mut before = path[0];
        for index in 1..last {
            let (here, next) = (path[index], path[index + 1]);
            worst = worst.max(cost(next));
            straight = straight && step(here, next) == step(before, here);
            if !straight && !self.line_is_clear(anchor, next, worst.saturating_add(1)) {
                path[write] = here;
                write += 1;
                anchor = here;
                worst = cost(anchor).max(cost(next));
                straight = true;
            }
            before = here;
        }
        path[write] = path[last];
        path.truncate(write + 1);
    }
}

pub fn line_is_clear(width: i64, height: i64, blocked: &[u8], from: Cell, to: Cell) -> bool {
    Grid::new(width, height, blocked).is_some_and(|grid| grid.line_is_clear(from, to, BLOCKED))
}

#[derive(Default)]
pub struct GridPathfinder {
    records: Vec<Record>,
    stamp: u32,
    queue: BucketQueue,
    padded: Vec<u8>,
    last_expanded: i64,
}

impl GridPathfinder {
    pub fn last_expanded(&self) -> i64 {
        self.last_expanded
    }

    #[allow(clippy::too_many_arguments)]
    pub fn find_path(
        &mut self,
        width: i64,
        height: i64,
        blocked: &[u8],
        from: Cell,
        to: Cell,
        diagonal: bool,
        smooth: bool,
        max_expanded: i64,
        path: &mut Vec<Cell>,
    ) -> bool {
        path.clear();
        self.last_expanded = 0;
        let Some(grid) = Grid::new(width, height, blocked) else {
            return false;
        };
        let (Some(start), Some(goal)) = (grid.index(from), grid.index(to)) else {
            return false;
        };
        if blocked[start] == BLOCKED || blocked[goal] == BLOCKED {
            return false;
        }
        if start == goal {
            path.push(from);
            return true;
        }
        let limit = max_expanded.max(0);
        let is_found = if blocked.len() <= SMALL {
            let mut padded = std::mem::take(&mut self.padded);
            grid.pad(&mut padded);
            let wide = Grid { width: grid.width + 2, height: grid.height + 2, cells: &padded };
            let start = start + wide.width + 1 + 2 * from[1] as usize;
            let is_found = self.trace::<true>(wide, start, to.map(|axis| axis + 1), diagonal, limit, path);
            path.iter_mut().for_each(|[x, y]| (*x, *y) = (*x - 1, *y - 1));
            self.padded = padded;
            is_found
        } else {
            self.trace::<false>(grid, start, to, diagonal, limit, path)
        };
        if !is_found {
            return false;
        }
        path.reverse();
        if smooth {
            grid.smooth(path);
        }
        true
    }

    fn trace<const PADDED: bool>(
        &mut self,
        grid: Grid,
        start: usize,
        to: Cell,
        diagonal: bool,
        limit: i64,
        path: &mut Vec<Cell>,
    ) -> bool {
        let mut current = to[1] as usize * grid.width + to[0] as usize;
        if !self.search::<PADDED>(grid, start, current, diagonal, limit) {
            return false;
        }
        let offsets = grid.offsets();
        let mut cell = to;
        path.push(cell);
        while current != start {
            let direction = (self.records[current].state & DIRECTIONS) as usize;
            current = current.wrapping_sub(offsets[direction]);
            cell = [cell[0] - MOVES[direction].0, cell[1] - MOVES[direction].1];
            path.push(cell);
        }
        true
    }

    fn next_stamp(&mut self, count: usize) -> u32 {
        if count > self.records.len() || self.stamp > u32::MAX - 2 * STAMP {
            let size = count.max(self.records.len());
            self.records.clear();
            self.records.resize(size, Record::default());
            self.stamp = 0;
        }
        self.stamp += STAMP;
        self.stamp
    }

    fn search<const PADDED: bool>(
        &mut self,
        grid: Grid,
        start: usize,
        goal: usize,
        diagonal: bool,
        limit: i64,
    ) -> bool {
        let stamp = self.next_stamp(grid.cells.len());
        let Self { records, queue, last_expanded, .. } = self;
        let records = &mut records[..grid.cells.len()];
        let offsets = grid.offsets();
        let rows = Rows::new(grid.width);
        let ([goal_x, goal_y], [start_x, start_y]) = (rows.split(goal as u32), rows.split(start as u32));
        let heuristic = |x: u32, y: u32| {
            let (dx, dy) = (x.abs_diff(goal_x), y.abs_diff(goal_y));
            if diagonal { dx.max(dy) as f32 + (DIAGONAL - 1.0) * dx.min(dy) as f32 } else { (dx + dy) as f32 }
        };
        let score = heuristic(start_x, start_y);
        queue.start(score, PER_UNIT);
        records[start] = Record { cost: 0.0, state: stamp };
        queue.push(start as u32, score, 0.0, PER_UNIT);
        while let Some((node, node_cost)) = queue.pop() {
            let current = node as usize;
            let record = &mut records[current];
            if record.state & DONE != 0 || node_cost > record.cost {
                continue;
            }
            record.state |= DONE;
            *last_expanded += 1;
            if *last_expanded > limit {
                return false;
            }
            if current == goal {
                return true;
            }
            let [x, y] = rows.split(node);
            let near = grid.neighbours::<_, PADDED>(grid.cells, current, x, y, BLOCKED);
            let known = grid.neighbours::<_, PADDED>(records, current, x, y, Record::default());
            let mut costs = [0.0; 8];
            for direction in 0..8 {
                costs[direction] = node_cost + LENGTHS[direction] * (1.0 + f32::from(near[direction]) * 0.0625);
            }
            let (mut before, mut states) = ([0.0; 8], [0; 8]);
            for direction in 0..8 {
                (before[direction], states[direction]) = (known[direction].cost, known[direction].state);
            }
            let (mut improved, mut open) = (0u32, 0u32);
            for direction in 0..8 {
                let is_better = (states[direction] < stamp)
                    | (states[direction] & DONE == 0) & (costs[direction] < before[direction]);
                improved |= u32::from(is_better) << direction;
                open |= u32::from(near[direction] != BLOCKED) << direction;
            }
            let corner = |a: u32, b: u32, direction: u32| (open >> a & open >> b & 1) << direction;
            let corners = corner(1, 3, 0) | corner(1, 4, 2) | corner(6, 3, 5) | corner(6, 4, 7);
            let mut better = open & improved & (SIDES | if diagonal { corners } else { 0 });
            while better != 0 {
                let direction = better.trailing_zeros() as usize;
                better &= better - 1;
                let (next, cost) = (current.wrapping_add(offsets[direction]), costs[direction]);
                let (x, y) = (x.wrapping_add_signed(MOVES[direction].0), y.wrapping_add_signed(MOVES[direction].1));
                records[next] = Record { cost, state: stamp | direction as u32 };
                queue.push(next as u32, cost + heuristic(x, y), cost, PER_UNIT);
            }
        }
        false
    }
}
