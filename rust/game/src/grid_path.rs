use crate::{Cell, bucket_queue::BucketQueue};

pub const MAX_CELLS: usize = 1 << 20;
pub const BLOCKED: u8 = 255;
const PER_UNIT: f32 = 16.0;
const DIAGONAL: f32 = std::f32::consts::SQRT_2;

const MOVES: [(i32, i32); 8] = [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)];
const LENGTHS: [f32; 8] = [DIAGONAL, 1.0, DIAGONAL, 1.0, 1.0, DIAGONAL, 1.0, DIAGONAL];
const STRAIGHT: [bool; 8] = [false, true, false, true, true, false, true, false];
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
    fn neighbours<T: Copy>(&self, all: &[T], index: usize, x: u32, y: u32, outside: T) -> [T; 8] {
        let width = self.width;
        let (is_first, is_last) = (x == 0, x as usize + 1 == width);
        let none = [outside; 3];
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

    fn is_walkable(&self, cell: Cell, threshold: u8) -> bool {
        self.index(cell).is_some_and(|index| self.cells[index] < threshold)
    }

    fn cell(&self, index: usize) -> Cell {
        [(index % self.width) as i32, (index / self.width) as i32]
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
        let [mut x, mut y] = from;
        let dx = i64::from(to[0].abs_diff(x));
        let dy = i64::from(to[1].abs_diff(y));
        let (step_x, step_y) = ((to[0] - x).signum(), (to[1] - y).signum());
        let (mut ix, mut iy) = (0, 0);
        while ix < dx || iy < dy {
            let decision = (1 + 2 * ix) * dy - (1 + 2 * iy) * dx;
            if decision == 0
                && !(self.is_walkable([x + step_x, y], threshold) && self.is_walkable([x, y + step_y], threshold))
            {
                return false;
            }
            if decision <= 0 {
                x += step_x;
                ix += 1;
            }
            if decision >= 0 {
                y += step_y;
                iy += 1;
            }
            if !self.is_walkable([x, y], threshold) {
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
        if !self.search(grid, start, goal, diagonal, max_expanded.max(0)) {
            return false;
        }
        let offsets = grid.offsets();
        let mut current = goal;
        path.push(to);
        while current != start {
            current = current.wrapping_sub(offsets[(self.records[current].state & DIRECTIONS) as usize]);
            path.push(grid.cell(current));
        }
        path.reverse();
        if smooth {
            grid.smooth(path);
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

    fn search(&mut self, grid: Grid, start: usize, goal: usize, diagonal: bool, limit: i64) -> bool {
        let stamp = self.next_stamp(grid.cells.len());
        let Self { records, queue, last_expanded, .. } = self;
        let (records, width) = (&mut records[..grid.cells.len()], grid.width);
        let offsets = grid.offsets();
        let (goal_x, goal_y) = ((goal % width) as u32, (goal / width) as u32);
        let heuristic = |x: u32, y: u32| {
            let (dx, dy) = (x.abs_diff(goal_x), y.abs_diff(goal_y));
            if diagonal { dx.max(dy) as f32 + (DIAGONAL - 1.0) * dx.min(dy) as f32 } else { (dx + dy) as f32 }
        };
        let score = heuristic((start % width) as u32, (start / width) as u32);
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
            let y = node / width as u32;
            let x = node - y * width as u32;
            let near = grid.neighbours(grid.cells, current, x, y, BLOCKED);
            let known = grid.neighbours(records, current, x, y, Record::default());
            let (mut open, mut improved) = ([false; 8], [false; 8]);
            let mut costs = [0.0; 8];
            for direction in 0..8 {
                let cost = node_cost + LENGTHS[direction] * (1.0 + f32::from(near[direction]) * 0.0625);
                let Record { cost: before, state } = known[direction];
                costs[direction] = cost;
                open[direction] = near[direction] != BLOCKED;
                improved[direction] = (state < stamp) | (state & DONE == 0) & (cost < before);
            }
            let sides =
                [open[1] & open[3], true, open[1] & open[4], true, true, open[6] & open[3], true, open[6] & open[4]];
            let mut better = 0u32;
            for direction in 0..8 {
                let is_allowed = open[direction] & sides[direction] & (diagonal | STRAIGHT[direction]);
                better |= u32::from(is_allowed & improved[direction]) << direction;
            }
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
