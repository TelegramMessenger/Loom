use crate::math::{Aabb, V3};

#[derive(Clone, Copy, Debug)]
pub struct BoxTreeNode {
    pub bounds: Aabb,
    pub parent: i32,
    pub child1: i32,
    pub child2: i32,
    pub height: i32,
    pub data: i32,
    pub enlarged: bool,
}

impl BoxTreeNode {
    #[inline(always)]
    pub const fn new(
        bounds: Aabb,
        parent: i32,
        child1: i32,
        child2: i32,
        height: i32,
        data: i32,
    ) -> Self {
        Self {
            bounds,
            parent,
            child1,
            child2,
            height,
            data,
            enlarged: false,
        }
    }

    #[inline(always)]
    pub const fn is_leaf(&self) -> bool {
        self.child1 == -1
    }

    #[inline(always)]
    fn fit(&mut self, first: Self, second: Self) {
        self.bounds = first.bounds.union(second.bounds);
        self.height = 1 + first.height.max(second.height);
    }

    #[inline(always)]
    fn replace_child(&mut self, old: i32, new: i32) {
        if self.child1 == old {
            self.child1 = new;
        } else {
            self.child2 = new;
        }
    }
}

#[derive(Clone, Copy, Debug)]
struct TreeUnit {
    node: i32,
    center: V3,
}

#[derive(Clone, Debug)]
pub struct BoxTree {
    pub nodes: Vec<BoxTreeNode>,
    pub root: i32,
    pub leaf_count: usize,
    free_list: i32,
    stack: Vec<i32>,
    units: Vec<TreeUnit>,
}

impl Default for BoxTree {
    fn default() -> Self {
        Self::new()
    }
}

impl BoxTree {
    pub const fn new() -> Self {
        Self {
            nodes: Vec::new(),
            root: -1,
            leaf_count: 0,
            free_list: -1,
            stack: Vec::new(),
            units: Vec::new(),
        }
    }

    #[inline(always)]
    pub fn bytes(&self) -> usize {
        self.nodes.capacity() * core::mem::size_of::<BoxTreeNode>()
            + self.stack.capacity() * core::mem::size_of::<i32>()
            + self.units.capacity() * core::mem::size_of::<TreeUnit>()
    }

    #[inline(always)]
    fn allocate(&mut self) -> i32 {
        if self.free_list != -1 {
            let i = self.free_list;
            self.free_list = self.nodes[i as usize].parent;
            return i;
        }
        self.nodes
            .push(BoxTreeNode::new(Aabb::ZERO, -1, -1, -1, 0, -1));
        (self.nodes.len() - 1) as i32
    }

    #[inline(always)]
    fn release(&mut self, i: i32) {
        self.nodes[i as usize] = BoxTreeNode::new(Aabb::ZERO, self.free_list, -1, -1, -1, -1);
        self.free_list = i;
    }

    pub fn insert(&mut self, bounds: Aabb, data: i32) -> i32 {
        let leaf = self.allocate();
        self.insert_leaf(leaf, bounds, data);
        self.leaf_count += 1;
        leaf
    }

    pub fn remove(&mut self, leaf: i32) {
        self.remove_leaf(leaf);
        self.release(leaf);
        self.leaf_count -= 1;
    }

    pub fn move_leaf(&mut self, leaf: i32, bounds: Aabb) {
        let data = self.nodes[leaf as usize].data;
        self.remove_leaf(leaf);
        self.insert_leaf(leaf, bounds, data);
    }

    pub fn enlarge(&mut self, leaf: i32, bounds: Aabb) {
        self.nodes[leaf as usize].bounds = bounds;
        let mut p = self.nodes[leaf as usize].parent;
        while p != -1 {
            let mut node = self.nodes[p as usize];
            if !node.bounds.contains(bounds) {
                node.bounds = node.bounds.union(bounds);
            } else if node.enlarged {
                break;
            }
            node.enlarged = true;
            self.nodes[p as usize] = node;
            p = node.parent;
        }
    }

    pub fn rebuild(&mut self) {
        if self.root == -1 || !self.nodes[self.root as usize].enlarged {
            return;
        }
        self.units.clear();
        let mut i = self.root;
        loop {
            let node = self.nodes[i as usize];
            if !node.is_leaf() && node.enlarged {
                self.stack.push(node.child1);
                self.release(i);
                i = node.child2;
                continue;
            }
            self.units.push(TreeUnit {
                node: i,
                center: node.bounds.lower + node.bounds.upper,
            });
            match self.stack.pop() {
                Some(waiting) => i = waiting,
                None => break,
            }
        }
        let count = self.units.len();
        self.root = self.build(0, count, -1);
    }

    #[allow(clippy::neg_cmp_op_on_partial_ord)]
    fn build(&mut self, lo: usize, hi: usize, parent: i32) -> i32 {
        let first = self.units[lo];
        if hi - lo == 1 {
            self.nodes[first.node as usize].parent = parent;
            return first.node;
        }
        let mut lower = first.center;
        let mut upper = lower;
        for k in (lo + 1)..hi {
            let center = self.units[k].center;
            if center.x < lower.x {
                lower.x = center.x;
            }
            if center.y < lower.y {
                lower.y = center.y;
            }
            if center.z < lower.z {
                lower.z = center.z;
            }
            if center.x > upper.x {
                upper.x = center.x;
            }
            if center.y > upper.y {
                upper.y = center.y;
            }
            if center.z > upper.z {
                upper.z = center.z;
            }
        }
        let d = upper - lower;
        let mut axis = 0usize;
        for other in 1..3 {
            if !(d.axis(axis) >= d.axis(other)) {
                axis = other;
            }
        }
        let split = (lower.axis(axis) + upper.axis(axis)) * 0.5;
        let mut i = lo;
        let mut j = hi - 1;
        self.units[lo] = first;
        while i <= j {
            if self.units[i].center.axis(axis) < split {
                i += 1;
            } else {
                self.units.swap(i, j);
                if j == 0 {
                    break;
                }
                j -= 1;
            }
        }
        let n = hi - lo;
        let least = 1usize.max(n / 8);
        let mid = if i - lo < least || hi - i < least {
            lo + n / 2
        } else {
            i
        };
        let index = self.allocate();
        let c1 = self.build(lo, mid, index);
        let c2 = self.build(mid, hi, index);
        let mut node = BoxTreeNode::new(Aabb::new(lower, upper), parent, c1, c2, 0, -1);
        let first_child = self.nodes[c1 as usize];
        let second_child = self.nodes[c2 as usize];
        node.fit(first_child, second_child);
        self.nodes[index as usize] = node;
        index
    }

    fn insert_leaf(&mut self, leaf: i32, bounds: Aabb, data: i32) {
        if self.root == -1 {
            self.root = leaf;
            self.nodes[leaf as usize] = BoxTreeNode::new(bounds, -1, -1, -1, 0, data);
            return;
        }
        let mut index = self.root;
        let root_node = self.nodes[self.root as usize];
        let mut child1 = root_node.child1;
        let mut child2 = root_node.child2;
        let mut area = root_node.bounds.cost();
        let mut combined = root_node.bounds.union(bounds).cost();
        while child1 != -1 {
            let first = self.nodes[child1 as usize];
            let second = self.nodes[child2 as usize];
            let area1 = first.bounds.cost();
            let area2 = second.bounds.cost();
            let combined1 = bounds.union(first.bounds).cost();
            let combined2 = bounds.union(second.bounds).cost();
            let cost = 2.0 * combined;
            let inheritance = 2.0 * (combined - area);
            let cost1 = if first.is_leaf() {
                combined1
            } else {
                combined1 - area1
            } + inheritance;
            let cost2 = if second.is_leaf() {
                combined2
            } else {
                combined2 - area2
            } + inheritance;
            if cost < cost1 && cost < cost2 {
                break;
            }
            let goes_first = cost1 < cost2;
            index = if goes_first { child1 } else { child2 };
            area = if goes_first { area1 } else { area2 };
            combined = if goes_first { combined1 } else { combined2 };
            child1 = if goes_first {
                first.child1
            } else {
                second.child1
            };
            child2 = if goes_first {
                first.child2
            } else {
                second.child2
            };
        }
        let node = self.nodes[index as usize];
        let parent = self.allocate();
        self.nodes[parent as usize] = BoxTreeNode::new(
            bounds.union(node.bounds),
            node.parent,
            index,
            leaf,
            node.height + 1,
            -1,
        );
        self.replace_child(node.parent, index, parent);
        self.nodes[index as usize].parent = parent;
        self.nodes[leaf as usize] = BoxTreeNode::new(bounds, parent, -1, -1, 0, data);
        self.refit(parent);
    }

    fn remove_leaf(&mut self, leaf: i32) {
        if leaf == self.root {
            self.root = -1;
            return;
        }
        let parent = self.nodes[leaf as usize].parent;
        let node = self.nodes[parent as usize];
        let sibling = if node.child1 == leaf {
            node.child2
        } else {
            node.child1
        };
        self.replace_child(node.parent, parent, sibling);
        self.nodes[sibling as usize].parent = node.parent;
        self.release(parent);
        self.refit(node.parent);
    }

    #[inline(always)]
    fn replace_child(&mut self, parent: i32, old: i32, new: i32) {
        if parent == -1 {
            self.root = new;
        } else {
            self.nodes[parent as usize].replace_child(old, new);
        }
    }

    fn refit(&mut self, start: i32) {
        let mut uneven = self.fit_until_uneven(start);
        while uneven != -1 {
            let above = self.rotate(uneven);
            uneven = self.fit_until_uneven(above);
        }
    }

    fn fit_until_uneven(&mut self, start: i32) -> i32 {
        let mut index = start;
        while index != -1 {
            let node = self.nodes[index as usize];
            let first = self.nodes[node.child1 as usize];
            let second = self.nodes[node.child2 as usize];
            if node.height >= 2 && (second.height - first.height).abs() > 1 {
                break;
            }
            self.nodes[index as usize].fit(first, second);
            index = node.parent;
        }
        index
    }

    fn rotate(&mut self, index: i32) -> i32 {
        let old = self.nodes[index as usize];
        let first = self.nodes[old.child1 as usize];
        let second = self.nodes[old.child2 as usize];
        let second_rises = second.height > first.height;
        let raised = if second_rises { old.child2 } else { old.child1 };
        let stays = if second_rises { first } else { second };
        let mut node = old;
        let mut top = if second_rises { second } else { first };
        let first_is_taller =
            self.nodes[top.child1 as usize].height > self.nodes[top.child2 as usize].height;
        let high = if first_is_taller {
            top.child1
        } else {
            top.child2
        };
        let low = if first_is_taller {
            top.child2
        } else {
            top.child1
        };
        let low_node = self.nodes[low as usize];
        let high_node = self.nodes[high as usize];
        node.replace_child(raised, low);
        node.parent = raised;
        node.fit(stays, low_node);
        top.child1 = index;
        top.child2 = high;
        top.parent = old.parent;
        top.fit(node, high_node);
        self.nodes[index as usize] = node;
        self.nodes[raised as usize] = top;
        self.nodes[low as usize].parent = index;
        self.replace_child(old.parent, index, raised);
        old.parent
    }

    #[inline(always)]
    fn following(&self, node: i32, start: i32) -> i32 {
        let mut i = node;
        let mut parent = start;
        while parent != -1 {
            let above = self.nodes[parent as usize];
            if above.child2 == i {
                return above.child1;
            }
            i = parent;
            parent = above.parent;
        }
        -1
    }

    #[inline(always)]
    pub fn next<F>(&self, cursor: &mut i32, mut crosses: F) -> Option<i32>
    where
        F: FnMut(Aabb) -> bool,
    {
        while *cursor != -1 {
            let node = self.nodes[*cursor as usize];
            if !crosses(node.bounds) {
                *cursor = self.following(*cursor, node.parent);
            } else if node.is_leaf() {
                *cursor = self.following(*cursor, node.parent);
                return Some(node.data);
            } else {
                *cursor = node.child2;
            }
        }
        None
    }

    #[inline(always)]
    pub fn next_crossing(&self, cursor: &mut i32, path: &TreePath, limit: f32) -> Option<i32> {
        self.next(cursor, |bounds| path.crosses(bounds, limit))
    }

    #[inline(always)]
    pub fn visit<F>(&self, bounds: Aabb, mut body: F)
    where
        F: FnMut(i32),
    {
        let root = self.root;
        if root == -1 {
            return;
        }
        let nodes = &self.nodes;
        let mut stack = [0i32; 64];
        let mut top = 0usize;
        let mut overflow = Vec::new();
        let mut i = root;
        loop {
            let node = &nodes[i as usize];
            if node.bounds.overlaps(bounds) {
                if node.is_leaf() {
                    body(node.data);
                } else {
                    if top < stack.len() {
                        stack[top] = node.child1;
                        top += 1;
                    } else {
                        overflow.push(node.child1);
                    }
                    i = node.child2;
                    continue;
                }
            }
            if let Some(next) = overflow.pop() {
                i = next;
            } else if top > 0 {
                top -= 1;
                i = stack[top];
            } else {
                break;
            }
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct TreePath {
    front: [f32; 3],
    back: [f32; 3],
    inverse: [f32; 3],
    parallel: [bool; 3],
    level: bool,
}

impl TreePath {
    #[inline(always)]
    pub fn new(start: V3, end: V3, extents: V3) -> Self {
        let front = (start + extents).to_array();
        let back = (start - extents).to_array();
        let d = (end - start).to_array();
        let least = f32::MIN_POSITIVE;
        let parallel = [
            d[0] < least && d[0] > -least,
            d[1] < least && d[1] > -least,
            d[2] < least && d[2] > -least,
        ];
        let level = parallel[0] || parallel[1] || parallel[2];
        let inverse = [
            1.0 / if parallel[0] { 1.0 } else { d[0] },
            1.0 / if parallel[1] { 1.0 } else { d[1] },
            1.0 / if parallel[2] { 1.0 } else { d[2] },
        ];
        Self {
            front,
            back,
            inverse,
            parallel,
            level,
        }
    }

    #[inline(always)]
    pub fn ray(start: V3, end: V3) -> Self {
        Self::new(start, end, V3::ZERO)
    }

    #[inline(always)]
    #[allow(clippy::neg_cmp_op_on_partial_ord)]
    pub fn crosses(&self, bounds: Aabb, limit: f32) -> bool {
        let lower = bounds.lower.to_array();
        let upper = bounds.upper.to_array();
        if self.level {
            for k in 0..3 {
                if self.parallel[k] && (self.front[k] < lower[k] || self.back[k] > upper[k]) {
                    return false;
                }
            }
        }
        let mut enter = [0.0f32; 3];
        let mut exit = [0.0f32; 3];
        for k in 0..3 {
            let t1 = (lower[k] - self.front[k]) * self.inverse[k];
            let t2 = (upper[k] - self.back[k]) * self.inverse[k];
            let backward = t2 < t1;
            enter[k] = if backward { t2 } else { t1 };
            exit[k] = if backward { t1 } else { t2 };
        }
        if self.level {
            for k in 0..3 {
                if self.parallel[k] {
                    enter[k] = f32::NEG_INFINITY;
                    exit[k] = f32::INFINITY;
                }
            }
        }
        let last = enter[0].max(enter[1]).max(enter[2]).max(0.0);
        let first = exit[0].min(exit[1]).min(exit[2]).min(limit);
        !(last > first)
    }
}
