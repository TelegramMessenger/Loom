use super::field::{DIAGONAL, Field};
use super::share::share;
use crate::Point;
use std::{ops::Range, thread::available_parallelism};

pub(super) struct Region {
    radius: f32,
    last_use: u64,
    edge_work: i64,
    pub labels: Vec<i32>,
    pub edges: Vec<u8>,
    parts: Vec<Part>,
}

struct Part {
    size: u32,
    first: u32,
    last: u32,
}

const ORDER: [usize; 8] = [4, 3, 6, 1, 7, 5, 2, 0];

#[derive(Default)]
pub(super) struct RegionCache {
    version: Option<u64>,
    clock: u64,
    pub entries: Vec<Region>,
}

impl Region {
    pub fn size(&self, label: i32) -> i64 {
        i64::from(self.parts[label as usize].size)
    }

    pub fn use_edges(&mut self) -> i64 {
        std::mem::take(&mut self.edge_work)
    }

    pub fn only_closest(&self, field: &Field, label: i32, target: Point) -> Option<u32> {
        let Part { first, last, .. } = self.parts[label as usize];
        let columns = field.frame.columns;
        let (first, last) = (first as usize / columns, last as usize / columns);
        let near = field.frame.row(target[1]).clamp(first, last);
        let (mut best, mut found, mut is_single) = (f32::INFINITY, None, false);
        let mut scan = |j: usize| {
            let dz = field.zs[j] - target[1];
            let square = dz * dz;
            if square > best {
                return false;
            }
            let base = j * columns;
            for (i, _) in self.labels[base..][..columns].iter().enumerate().filter(|(_, known)| **known == label) {
                let dx = field.xs[i] - target[0];
                let distance = dx * dx + square;
                if distance <= best {
                    is_single = distance < best;
                    best = distance;
                    found = Some((base + i) as u32);
                }
            }
            true
        };
        let _ = (near..=last).all(&mut scan);
        let _ = (first..near).rev().all(&mut scan);
        found.filter(|_| is_single)
    }
}

impl RegionCache {
    pub fn find(&mut self, version: u64, radius: f32) -> Option<usize> {
        if self.version != Some(version) {
            return None;
        }
        let slot = self.entries.iter().position(|entry| entry.radius.to_bits() == radius.to_bits())?;
        self.clock += 1;
        self.entries[slot].last_use = self.clock;
        Some(slot)
    }

    pub fn decide(&self, version: u64, start: usize, exits: &[u32], radius: f32) -> Option<bool> {
        if self.version != Some(version) {
            return None;
        }
        for entry in &self.entries {
            let label = entry.labels[start];
            let is_joined = label >= 0 && exits.iter().any(|exit| entry.labels[*exit as usize] == label);
            if entry.radius <= radius && !is_joined {
                return Some(false);
            }
            if entry.radius >= radius && is_joined {
                return Some(true);
            }
        }
        None
    }

    pub fn ensure(&mut self, field: &mut Field, radius: f32) -> usize {
        if self.version != Some(field.version) {
            self.entries.clear();
            self.version = Some(field.version);
        } else if let Some(slot) = self.find(field.version, radius) {
            return slot;
        }
        let count = field.clearance.len();
        let most = if count > 65_536 { 2 } else { 4 };
        let oldest = (0..self.entries.len()).min_by_key(|slot| self.entries[*slot].last_use);
        let (slot, labels, edges) = match oldest {
            Some(slot) if self.entries.len() >= most => {
                let entry = &mut self.entries[slot];
                (slot, std::mem::take(&mut entry.labels), std::mem::take(&mut entry.edges))
            }
            _ => (self.entries.len(), Vec::new(), Vec::new()),
        };
        self.clock += 1;
        let mut region = Region { radius, last_use: self.clock, edge_work: 0, labels, edges, parts: Vec::new() };
        region.build(field);
        field.work += count as i64;
        if slot == self.entries.len() {
            self.entries.push(region);
        } else {
            self.entries[slot] = region;
        }
        slot
    }
}

const PASSABLE: i32 = i32::MIN;
const BLOCK: usize = 32;
const MIRRORED: usize = 256;
const THREADED: usize = 1 << 17;

type Run = Range<usize>;

fn free_runs(clearance: &[f32], columns: usize, radius: f32) -> Vec<Run> {
    let mut runs: Vec<Run> = Vec::new();
    for (row, cells) in clearance.chunks_exact(columns).enumerate() {
        let mut start = row * columns;
        let mut is_joined = false;
        for block in cells.chunks(BLOCK) {
            let end = start + block.len();
            let is_free = block.iter().fold(false, |found, room| found | (*room >= radius));
            match runs.last_mut().filter(|_| is_joined) {
                Some(run) if is_free => run.end = end,
                _ if is_free => runs.push(start..end),
                _ => {}
            }
            is_joined = is_free;
            start = end;
        }
    }
    runs
}
const TESTED: u32 = 8;

struct Pair {
    needed: f32,
    tested: f32,
    certain: f32,
    bit: i32,
}

fn compare(links: &mut [i32], unsure: &mut [i32], a: &[f32], b: &[f32], radius: f32, pair: Pair) {
    let Pair { needed, tested, certain, bit } = pair;
    for (((link, unsure), a), b) in links.iter_mut().zip(unsure).zip(a).zip(b) {
        let room = if b < a { *b } else { *a };
        let (is_open, is_passed) = (room >= needed, room >= radius);
        let is_certain = (room < tested) & (a + b >= certain) & is_passed;
        *link |= (i32::from(is_open) * bit) | (i32::from(is_certain) * (bit | (bit << TESTED)));
        *unsure |= i32::from(is_passed & !is_open & !is_certain) * bit;
    }
}

fn link(field: &Field, links: &mut [i32], first: usize, runs: &[Run], radius: f32) -> Vec<(u32, u8)> {
    let frame = field.frame;
    let columns = frame.columns;
    let steps = frame.steps(radius);
    let tolerance = field.tolerance as f32;
    let is_simple = field.open.is_empty();
    let pair = |needed: f32, length: f32, direction: usize| Pair {
        needed,
        tested: radius + length * 0.499 - tolerance,
        certain: if is_simple { 2.0 * radius + length * 1.0001 + tolerance * 2.0 } else { f32::INFINITY },
        bit: 1 << direction,
    };
    let straight = |direction: usize| pair(steps.straight, frame.cell, direction);
    let diagonal = |direction: usize| pair(steps.diagonal, frame.cell * DIAGONAL, direction);
    let (mut left, mut candidates, mut unsure) = (Vec::new(), Vec::new(), vec![0; columns]);
    for run in runs {
        let (base, end) = (run.start, run.end);
        let j = base / columns;
        let is_first = base == j * columns;
        let row_end = (j + 1) * columns;
        let links = &mut links[base - first..end - first];
        let unsure = &mut unsure[..run.len()];
        unsure.fill(0);
        let here = &field.clearance[base..row_end];
        compare(links, unsure, here, &here[1..], radius, straight(4));
        if j + 1 < frame.rows {
            let below = &field.clearance[base + columns..row_end + columns];
            let skipped = usize::from(is_first);
            let before = &field.clearance[base + columns + skipped - 1..];
            compare(&mut links[skipped..], &mut unsure[skipped..], &here[skipped..], before, radius, diagonal(5));
            compare(links, unsure, here, below, radius, straight(6));
            compare(links, unsure, here, &below[1..], radius, diagonal(7));
        }
        for (block, cells) in unsure.chunks(16).enumerate() {
            if cells.iter().fold(0, |all, directions| all | directions) == 0 {
                continue;
            }
            for (place, directions) in cells.iter().enumerate().filter(|(_, directions)| **directions != 0) {
                let (i, directions) = (block * 16 + place, *directions as u8);
                if is_simple {
                    let (cleared, tested) = field.simple_edges(base + i, directions, radius, &mut candidates);
                    links[i] |= i32::from(cleared) | i32::from(tested) << TESTED;
                } else {
                    left.push(((base + i) as u32, directions));
                }
            }
        }
    }
    left
}

impl Region {
    fn build(&mut self, field: &mut Field) {
        let columns = field.frame.columns;
        let runs = free_runs(&field.clearance, columns, self.radius);
        self.labels.clear();
        self.labels.extend(field.clearance.iter().map(|room| if *room >= self.radius { PASSABLE } else { 0 }));
        self.connect(field, &runs);
        mirror(&mut self.labels, &runs, columns);
        self.edges.clear();
        self.edges.extend(self.labels.iter().map(|links| *links as u8));
        self.spread(field, &runs);
    }

    fn connect(&mut self, field: &mut Field, runs: &[Run]) {
        let (frame, radius) = (field.frame, self.radius);
        let is_large = field.open.is_empty() && runs.iter().map(Run::len).sum::<usize>() >= THREADED;
        let threads = if is_large { available_parallelism().map_or(1, usize::from).min(4) } else { 1 };
        let size = frame.rows.div_ceil(threads) * frame.columns;
        let bands = self.labels.chunks_mut(size).enumerate().map(|(band, links)| {
            let (first, last) = (band * size, (band + 1) * size);
            let near = |place: usize| runs.partition_point(|run| run.start < place);
            (links, first, &runs[near(first)..near(last)])
        });
        let shared = &*field;
        let unsure = if threads == 1 {
            bands.flat_map(|(links, first, runs)| link(shared, links, first, runs, radius)).collect::<Vec<_>>()
        } else {
            let mut parts: Vec<_> = bands.map(|band| (Some(band), Vec::new())).collect();
            share(&mut parts, |(band, found)| {
                if let Some((links, first, runs)) = band.take() {
                    *found = link(shared, links, first, runs, radius);
                }
            });
            parts.into_iter().flat_map(|(_, found)| found).collect()
        };
        for (index, directions) in unsure {
            let (cleared, tested) = field.open_edges(index as usize, directions, radius);
            self.labels[index as usize] |= i32::from(cleared) | i32::from(tested) << TESTED;
        }
        let linked = runs.iter().flat_map(|run| &self.labels[run.clone()]);
        self.edge_work = linked.map(|links| i64::from((links & 0xFF00).count_ones())).sum();
    }

    fn spread(&mut self, field: &mut Field, runs: &[Run]) {
        let offsets = ORDER.map(|direction| field.frame.offsets()[direction]);
        let around = field.frame.offsets();
        let (mut frontier, mut next_frontier) = (Vec::<(u32, i32)>::new(), Vec::new());
        let labels = &mut self.labels[..];
        let mut end = 0;
        for run in runs {
            labels[end..run.start].fill(-1);
            end = run.end;
        }
        labels[end..].fill(-1);
        for seed in runs.iter().flat_map(Run::clone) {
            if labels[seed] >= 0 {
                if field.clearance[seed] < self.radius {
                    labels[seed] = -1;
                }
                continue;
            }
            let label = self.parts.len() as i32;
            let mut part = Part { size: 0, first: seed as u32, last: seed as u32 };
            frontier.push((seed as u32, std::mem::replace(&mut labels[seed], label)));
            while !frontier.is_empty() {
                part.size += frontier.len() as u32;
                for (index, links) in frontier.drain(..) {
                    part.last = part.last.max(index);
                    let index = index as usize;
                    if links as u32 >> TESTED & 0xFF != 0 {
                        for (direction, offset) in around.iter().enumerate() {
                            let is_tested = links >> TESTED >> direction & 1 != 0;
                            field.work += i64::from(is_tested && labels[index.wrapping_add(*offset)] < 0);
                        }
                    }
                    if links & 0xFF == 0xFF {
                        for offset in offsets {
                            let next = index.wrapping_add(offset);
                            if labels[next] < 0 {
                                next_frontier.push((next as u32, std::mem::replace(&mut labels[next], label)));
                            }
                        }
                        continue;
                    }
                    for (direction, offset) in ORDER.into_iter().zip(offsets) {
                        let next = index.wrapping_add(offset);
                        if links >> direction & 1 != 0 && labels[next] < 0 {
                            next_frontier.push((next as u32, std::mem::replace(&mut labels[next], label)));
                        }
                    }
                }
                std::mem::swap(&mut frontier, &mut next_frontier);
            }
            field.work += i64::from(part.size);
            self.parts.push(part);
        }
    }
}

fn mirror(links: &mut [i32], runs: &[Run], columns: usize) {
    for run in runs {
        let (above, here) = links.split_at_mut(run.start / columns * columns);
        let above = &above[above.len().saturating_sub(columns)..];
        let first = run.start % columns;
        let mut start = first;
        let row = &mut here[..columns];
        let mut left = if first > 0 { row[first - 1] } else { 0 };
        while start < first + run.len() {
            let count = MIRRORED.min(first + run.len() - start);
            let mut before = [0; MIRRORED + 1];
            before[0] = left;
            before[1..=count].copy_from_slice(&row[start..start + count]);
            left = before[count];
            let mut over = [0; MIRRORED + 2];
            if !above.is_empty() {
                let (low, high) = (start.max(1) - 1, (start + count + 1).min(columns));
                over[low + 1 - start..high + 1 - start].copy_from_slice(&above[low..high]);
            }
            for (place, links) in row[start..start + count].iter_mut().enumerate() {
                *links |= (before[place] & 0x1010) >> 1
                    | (over[place] & 0x8080) >> 7
                    | (over[place + 1] & 0x4040) >> 5
                    | (over[place + 2] & 0x2020) >> 3;
            }
            start += count;
        }
    }
}
