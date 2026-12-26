use super::polygon::Polygons;
use crate::{
    Point3,
    number::{max, min},
};

const MAX_CELLS: usize = 1 << 16;
const MAX_ENTRIES: usize = 1 << 21;

pub(super) type Span = [u16; 4];

#[derive(Default)]
pub(super) struct Table {
    pub origin: [f32; 2],
    pub cell: f32,
    inverse: f32,
    pub columns: usize,
    pub rows: usize,
}

#[derive(Default)]
pub(super) struct Entries {
    pub first: Vec<u32>,
    pub items: Vec<u16>,
}

#[inline(always)]
fn place(value: f32, count: usize) -> usize {
    if value >= (count - 1) as f32 {
        count - 1
    } else if value >= 1.0 {
        value as usize
    } else {
        0
    }
}

fn places(values: &[f32], margin: f32, origin: f32, inverse: f32, count: usize) -> [Vec<u16>; 2] {
    let mut places = [vec![0; values.len()], vec![0; values.len()]];
    let last = (count - 1) as f32;
    let place = |value: f32| ((value - origin) * inverse).clamp(0.0, last) as i32 as u16;
    let [lows, highs] = &mut places;
    for ((low, high), (a, b)) in lows.iter_mut().zip(highs).zip(values.iter().zip(&values[1..])) {
        *low = place(if b < a { *b } else { *a } - margin);
        *high = place(if b < a { *a } else { *b } + margin);
    }
    places
}

impl Table {
    pub fn new(polygons: &Polygons, weld: f32) -> Self {
        let (mut low, mut high, mut extent) = ([f32::INFINITY; 2], [f32::NEG_INFINITY; 2], 0.0);
        for bounds in &polygons.bounds {
            for axis in 0..2 {
                low[axis] = low[axis].min(bounds.low[axis]);
                high[axis] = high[axis].max(bounds.high[axis]);
            }
            extent += max(bounds.high[0] - bounds.low[0], bounds.high[1] - bounds.low[1]);
        }
        let mut table = Self { cell: 1.0, inverse: 1.0, columns: 1, rows: 1, ..Self::default() };
        if polygons.len() == 0 {
            return table;
        }
        let margin = weld + 1e-3;
        (low, high) = (low.map(|side| side - margin), high.map(|side| side + margin));
        table.origin = low;
        let size = [high[0] - low[0], high[1] - low[1]];
        let average = extent / polygons.len() as f32;
        table.divide(max(max(average, max(size[0], size[1]) / 1024.0), 1e-3), size);
        while table.columns * table.rows > 1 && table.entries(polygons, weld) > MAX_ENTRIES {
            table.divide(table.cell * 2.0, size);
        }
        table
    }

    fn divide(&mut self, mut cell: f32, size: [f32; 2]) {
        loop {
            let [columns, rows] = size.map(|side| ((side / cell).ceil().min(1e6) as usize).max(1));
            if columns * rows <= MAX_CELLS {
                (self.columns, self.rows, self.cell, self.inverse) = (columns, rows, cell, 1.0 / cell);
                return;
            }
            cell *= 1.5;
        }
    }

    fn entries(&self, polygons: &Polygons, margin: f32) -> usize {
        let count = |polygon: usize| {
            let bounds = polygons.bounds[polygon];
            let [left, top, right, bottom] = self.span(bounds.low, bounds.high, margin).map(usize::from);
            (right - left + 1) * (bottom - top + 1) * (polygons.shapes[polygon].count as usize + 1)
        };
        (0..polygons.len()).map(count).sum()
    }

    #[inline(always)]
    pub fn column(&self, x: f32) -> usize {
        place((x - self.origin[0]) * self.inverse, self.columns)
    }

    #[inline(always)]
    pub fn row(&self, z: f32) -> usize {
        place((z - self.origin[1]) * self.inverse, self.rows)
    }

    pub fn is_past(&self, point: Point3, [column, row]: [usize; 2], radius: usize, distance: f32) -> bool {
        let sides = [(point[0], self.origin[0], column, self.columns), (point[2], self.origin[1], row, self.rows)];
        let mut bound = f32::INFINITY;
        for (value, origin, center, count) in sides {
            if center > radius {
                bound = min(bound, max(0.0, value - (origin + (center - radius) as f32 * self.cell)));
            }
            if center + radius + 1 < count {
                bound = min(bound, max(0.0, origin + (center + radius + 1) as f32 * self.cell - value));
            }
        }
        bound == f32::INFINITY || bound * bound > distance
    }

    #[inline(always)]
    pub fn span(&self, low: [f32; 2], high: [f32; 2], margin: f32) -> Span {
        [
            self.column(low[0] - margin) as u16,
            self.row(low[1] - margin) as u16,
            self.column(high[0] + margin) as u16,
            self.row(high[1] + margin) as u16,
        ]
    }

    pub fn columns_of(&self, xs: &[f32], margin: f32) -> [Vec<u16>; 2] {
        places(xs, margin, self.origin[0], self.inverse, self.columns)
    }

    pub fn rows_of(&self, zs: &[f32], margin: f32) -> [Vec<u16>; 2] {
        places(zs, margin, self.origin[1], self.inverse, self.rows)
    }

    pub fn sort(&self, spans: impl Iterator<Item = Span> + Clone) -> Entries {
        let columns = self.columns;
        let mut first = vec![0u32; columns * self.rows + 1];
        for [left, top, right, bottom] in spans.clone().map(|span| span.map(usize::from)) {
            for row in top..=bottom {
                for column in left..=right {
                    first[row * columns + column] += 1;
                }
            }
        }
        let mut total = 0;
        for count in &mut first {
            total += std::mem::replace(count, total);
        }
        let mut items = vec![0; total as usize];
        for (item, [left, top, right, bottom]) in spans.map(|span| span.map(usize::from)).enumerate() {
            for row in top..=bottom {
                for column in left..=right {
                    let next = &mut first[row * columns + column];
                    items[*next as usize] = item as u16;
                    *next += 1;
                }
            }
        }
        first.rotate_right(1);
        first[0] = 0;
        Entries { first, items }
    }
}
