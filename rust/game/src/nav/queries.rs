use super::field::Field;
use crate::Point;

struct Nearest {
    index: usize,
    distance: f32,
}

impl Nearest {
    #[inline(always)]
    fn note(&mut self, index: usize, distance: f32) {
        if distance < self.distance || distance == self.distance && index < self.index {
            *self = Self { index, distance };
        }
    }
}

impl Field {
    pub fn index_of(&self, point: Point) -> usize {
        self.frame.row(point[1]) * self.frame.columns + self.frame.column(point[0])
    }

    pub fn offset(&self, point: Point, index: usize) -> f64 {
        let center = self.center(index);
        let (dx, dz) = (f64::from(point[0]) - f64::from(center[0]), f64::from(point[1]) - f64::from(center[1]));
        (dx * dx + dz * dz) * 1.001
    }

    fn is_well_inside(&self, point: Point, index: usize, radius: f32) -> bool {
        let room = self.clearance[index];
        let spare = f64::from(room) - f64::from(radius) - self.frame.tolerance(room, radius);
        spare > 0.0 && spare * spare > self.offset(point, index)
    }

    fn around(&self, point: Point) -> impl Iterator<Item = usize> + use<> {
        let (i, j) = (self.frame.column(point[0]), self.frame.row(point[1]));
        let (rows, columns) = (self.frame.rows, self.frame.columns);
        let across = i.saturating_sub(1)..=(i + 1).min(columns - 1);
        (j.saturating_sub(1)..=(j + 1).min(rows - 1)).flat_map(move |j| across.clone().map(move |i| j * columns + i))
    }

    fn by_distance(&self, point: Point, radius: f32, accepts: impl Fn(usize) -> bool) -> Vec<(f32, u32)> {
        let is_open = |index: &usize| self.clearance[*index] >= radius && accepts(*index);
        let mut found: Vec<(f32, u32)> = self
            .around(point)
            .filter(is_open)
            .map(|index| {
                let center = self.center(index);
                let (x, z) = (center[0] - point[0], center[1] - point[1]);
                (x * x + z * z, index as u32)
            })
            .collect();
        found.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        found
    }

    pub fn visible_cells(&mut self, point: Point, radius: f32, room: f32, accepts: impl Fn(usize) -> bool) -> Vec<u32> {
        if room < radius {
            return Vec::new();
        }
        let mut found = self.by_distance(point, radius, accepts);
        found.retain(|(_, index)| self.sees(point, *index as usize, radius, room));
        found.into_iter().map(|(_, index)| index).collect()
    }

    fn sees(&mut self, point: Point, index: usize, radius: f32, room: f32) -> bool {
        self.is_clear(point, self.center(index), radius, (room, self.clearance[index]), i64::MAX)
    }

    pub fn start_cell(&mut self, point: Point, radius: f32, room: f32) -> Option<usize> {
        if room < radius {
            return self.nearest_walkable(point, radius);
        }
        let found = self.by_distance(point, radius, |_| true);
        found.into_iter().map(|(_, index)| index as usize).find(|index| self.sees(point, *index, radius, room))
    }

    pub fn has_exit(&mut self, point: Point, radius: f32, room: f32, labels: &[i32], target: i32) -> bool {
        self.around(point).any(|index| labels[index] == target && self.sees(point, index, radius, room))
    }

    pub fn is_joined(&mut self, a: Point, b: Point, radius: f32, labels: &[i32]) -> bool {
        let (index_a, index_b) = (self.index_of(a), self.index_of(b));
        let label = labels[index_a];
        let is_inside = label >= 0 && self.is_well_inside(a, index_a, radius);
        if is_inside && label == labels[index_b] && self.is_well_inside(b, index_b, radius) {
            return true;
        }
        let room_b = self.evaluate(b);
        if room_b < radius {
            return false;
        }
        let room_a = self.evaluate(a);
        let is_free = room_a >= radius;
        let spare = f64::from(super::min(room_a, room_b)) - f64::from(radius);
        let (dx, dz) = (f64::from(b[0]) - f64::from(a[0]), f64::from(b[1]) - f64::from(a[1]));
        if is_free && 4.0 * spare * spare >= dx * dx + dz * dz {
            return true;
        }
        let start = if is_free && is_inside { Some(index_a) } else { self.start_cell(a, radius, room_a) };
        if let Some(start) = start {
            let label = labels[start];
            if label >= 0 && self.has_exit(b, radius, room_b, labels, label) {
                return true;
            }
            let is_joined = is_free
                && self.around(a).any(|index| {
                    let target = labels[index];
                    target >= 0
                        && target != label
                        && self.sees(a, index, radius, room_a)
                        && self.has_exit(b, radius, room_b, labels, target)
                });
            if is_joined {
                return true;
            }
        }
        is_free && self.is_clear(a, b, radius, (room_a, room_b), i64::MAX)
    }

    pub fn nearest_walkable(&mut self, point: Point, radius: f32) -> Option<usize> {
        let frame = self.frame;
        let (columns, rows) = (frame.columns, frame.rows);
        let (i, j) = (frame.column(point[0]), frame.row(point[1]));
        let clearance = &self.clearance;
        if clearance[j * columns + i] >= radius {
            return Some(j * columns + i);
        }
        let mut best = Nearest { index: usize::MAX, distance: f32::INFINITY };
        let mut checks = 0;
        let across = |i: usize| self.xs[i] - point[0];
        let square = |j: usize| {
            let z = self.zs[j] - point[1];
            z * z
        };
        for ring in 1..=i.max(columns - 1 - i).max(j).max(rows - 1 - j) {
            if best.index != usize::MAX && (ring as f32 - 0.5) * frame.cell > best.distance.sqrt() {
                break;
            }
            let (low, high) = (i.saturating_sub(ring), (i + ring).min(columns - 1));
            for j in [j.checked_sub(ring), Some(j + ring).filter(|j| *j < rows)].into_iter().flatten() {
                checks += high - low + 1;
                let away = square(j);
                if away > best.distance {
                    continue;
                }
                let row = &clearance[j * columns..][low..=high];
                for (block, cells) in row.chunks(16).enumerate() {
                    if !cells.iter().fold(false, |found, room| found | (*room >= radius)) {
                        continue;
                    }
                    let first = low + block * 16;
                    for (i, _) in cells.iter().enumerate().filter(|(_, room)| **room >= radius) {
                        let x = across(first + i);
                        best.note(j * columns + first + i, x * x + away);
                    }
                }
            }
            for i in [i.checked_sub(ring), Some(i + ring).filter(|i| *i < columns)].into_iter().flatten() {
                let (first, last) = ((j + 1).saturating_sub(ring), rows.min(j + ring));
                checks += last - first;
                let x = across(i);
                let away = x * x;
                if away > best.distance {
                    continue;
                }
                for j in first..last {
                    if clearance[j * columns + i] >= radius {
                        best.note(j * columns + i, away + square(j));
                    }
                }
            }
        }
        self.work += checks as i64;
        (best.index != usize::MAX).then_some(best.index)
    }

    pub fn smooth(&mut self, points: Vec<Point>, radius: f32, limit: i64) -> Vec<Point> {
        if points.len() <= 2 {
            return points;
        }
        let rooms: Vec<f32> = points.iter().map(|point| self.evaluate(*point)).collect();
        let mut out = vec![points[0]];
        let mut anchor = 0;
        while anchor + 1 < points.len() {
            let mut next = anchor + 1;
            while next + 1 < points.len()
                && self.work < limit
                && self.is_clear(points[anchor], points[next + 1], radius, (rooms[anchor], rooms[next + 1]), limit)
            {
                next += 1;
            }
            if out.last() != Some(&points[next]) {
                out.push(points[next]);
            }
            anchor = next;
        }
        out
    }
}
