use super::{
    links::Links,
    polygon::{distance_squared, flat_distance_squared, orient},
};
use crate::Point3;

const NONE: u32 = u32::MAX;

#[derive(Clone, Copy, Default)]
struct Visit {
    state: u32,
    cost: f32,
    parent: u32,
    place: u32,
}

#[derive(Clone, Copy, Default)]
struct Entry {
    score: f32,
    node: u32,
}

pub(super) struct Searcher {
    visits: Vec<Visit>,
    heap: Vec<Entry>,
    chain: Vec<u32>,
    generation: u32,
}

#[inline(always)]
fn distance(a: Point3, b: Point3) -> f32 {
    distance_squared(a, b).sqrt()
}

#[inline(always)]
fn rise(heap: &mut [Entry], visits: &mut [Visit], mut index: usize, entry: Entry) {
    while index > 0 {
        let parent = (index - 1) / 4;
        let above = heap[parent];
        if entry.score >= above.score {
            break;
        }
        heap[index] = above;
        visits[above.node as usize].place = index as u32;
        index = parent;
    }
    heap[index] = entry;
    visits[entry.node as usize].place = index as u32;
}

#[inline(always)]
fn least_of(children: &[Entry]) -> usize {
    if let Some([a, b, c, d]) = children.first_chunk() {
        let left = usize::from(b.score < a.score);
        let right = 2 + usize::from(d.score < c.score);
        let is_right = c.score.min(d.score) < a.score.min(b.score);
        return left + (right - left) * usize::from(is_right);
    }
    let mut best = 0;
    for place in 1..children.len() {
        best += (place - best) * usize::from(children[place].score < children[best].score);
    }
    best
}

#[inline(always)]
fn sink(heap: &mut [Entry], visits: &mut [Visit], start: usize, entry: Entry) {
    let mut index = start;
    while let Some(children) = heap.get(index * 4 + 1..).filter(|children| !children.is_empty()) {
        let best = index * 4 + 1 + least_of(children);
        let below = heap[best];
        heap[index] = below;
        visits[below.node as usize].place = index as u32;
        index = best;
    }
    while index > start {
        let above = heap[(index - 1) / 4];
        if above.score < entry.score {
            break;
        }
        heap[index] = above;
        visits[above.node as usize].place = index as u32;
        index = (index - 1) / 4;
    }
    heap[index] = entry;
    visits[entry.node as usize].place = index as u32;
}

impl Searcher {
    #[cfg(test)]
    pub fn capacities(&self) -> [usize; 3] {
        [self.visits.capacity(), self.heap.capacity(), self.chain.capacity()]
    }

    pub fn new(count: usize) -> Self {
        Self {
            visits: vec![Visit::default(); count],
            heap: Vec::with_capacity(count),
            chain: Vec::with_capacity(count),
            generation: 0,
        }
    }

    pub fn find(
        &mut self,
        links: &Links,
        start: (usize, Point3),
        goal: (usize, Point3),
        path: &mut Vec<Point3>,
    ) -> bool {
        let is_found = links.components[start.0] == links.components[goal.0] && self.search(links, start, goal);
        if is_found {
            self.funnel(links, start.1, goal.1, path);
        }
        is_found
    }

    fn search(&mut self, links: &Links, start: (usize, Point3), goal: (usize, Point3)) -> bool {
        if self.generation >= u32::MAX - 2 {
            self.visits.fill(Visit::default());
            self.generation = 0;
        }
        self.generation += 2;
        let (open, closed) = (self.generation - 1, self.generation);
        let Self { visits, heap, chain, .. } = self;
        heap.clear();
        chain.clear();
        visits[start.0] = Visit { state: open, cost: 0.0, parent: NONE, place: 0 };
        heap.push(Entry { score: distance(start.1, goal.1), node: start.0 as u32 });
        loop {
            let Some(&Entry { node, .. }) = heap.first() else {
                return false;
            };
            if let Some(last) = heap.pop().filter(|_| !heap.is_empty()) {
                sink(heap, visits, 0, last);
            }
            let node = node as usize;
            visits[node].state = closed;
            if node == goal.0 {
                break;
            }
            let Visit { cost, parent, .. } = visits[node];
            let position = links.links.get(parent as usize).map_or(start.1, |link| link.middle);
            let range = links.of(node);
            for (index, link) in (range.start as u32..).zip(&links.links[range]) {
                let visit = &mut visits[link.target as usize];
                if visit.state == closed {
                    continue;
                }
                let square = distance_squared(position, link.middle);
                if visit.state == open {
                    let gap = visit.cost - cost;
                    if gap <= 0.0 || square > gap * gap {
                        continue;
                    }
                }
                let mut reached = cost + square.sqrt();
                if visit.state == open && reached >= visit.cost {
                    continue;
                }
                let score = reached + distance(link.middle, goal.1);
                if link.target as usize == goal.0 {
                    if visit.state == open && score >= visit.cost {
                        continue;
                    }
                    reached = score;
                }
                let entry = Entry { score, node: link.target };
                let is_known = visit.state == open;
                let place = visit.place as usize;
                *visit = Visit { state: open, cost: reached, parent: index, place: visit.place };
                if !is_known {
                    let place = heap.len();
                    heap.push(entry);
                    rise(heap, visits, place, entry);
                } else if score < heap[place].score {
                    rise(heap, visits, place, entry);
                } else if score > heap[place].score {
                    sink(heap, visits, place, entry);
                }
            }
        }
        let mut polygon = goal.0;
        while polygon != start.0 {
            let link = visits[polygon].parent;
            chain.push(link);
            polygon = links.ends[link as usize].source as usize;
        }
        chain.reverse();
        true
    }

    fn funnel(&self, links: &Links, start: Point3, goal: Point3, path: &mut Vec<Point3>) {
        let sides = |index: usize| match self.chain.get(index.wrapping_sub(1)) {
            Some(link) => [links.ends[*link as usize].left, links.ends[*link as usize].right],
            None => [goal, goal],
        };
        let is_same = |a: Point3, b: Point3| flat_distance_squared(a, b) < 1e-12;
        let count = self.chain.len() + 2;
        let mut last = start;
        path.push(start);
        let (mut apex, mut left, mut right) = (start, start, start);
        let (mut left_index, mut right_index) = (0, 0);
        let mut index = 1;
        let mut budget = count * count + 16;
        while index < count && budget > 0 {
            budget -= 1;
            let [next_left, next_right] = sides(index);
            if orient(apex, right, next_right) >= 0.0 {
                if is_same(apex, right) || orient(apex, left, next_right) < 0.0 {
                    (right, right_index) = (next_right, index);
                } else {
                    if !is_same(last, left) {
                        path.push(left);
                        last = left;
                    }
                    (apex, right, right_index) = (left, left, left_index);
                    index = left_index + 1;
                    continue;
                }
            }
            if orient(apex, left, next_left) <= 0.0 {
                if is_same(apex, left) || orient(apex, right, next_left) > 0.0 {
                    (left, left_index) = (next_left, index);
                } else {
                    if !is_same(last, right) {
                        path.push(right);
                        last = right;
                    }
                    (apex, left, left_index) = (right, right, right_index);
                    index = right_index + 1;
                    continue;
                }
            }
            index += 1;
        }
        if is_same(last, goal) && path.len() > 1 {
            path.pop();
        }
        path.push(goal);
    }
}
