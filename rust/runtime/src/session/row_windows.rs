use super::*;

pub struct Rearranged {
    pub before: u32,
    pub order: Vec<Range<u32>>,
    pub lists: Vec<InstanceId>,
}

struct Edit {
    list: u32,
    id: InstanceId,
    window: rows::Window,
    kept: Vec<Range<u32>>,
    dropped: Vec<Range<u32>>,
    added: Vec<(u32, u32)>,
}

struct Placed {
    at: u32,
    edit: usize,
    rows: Range<u32>,
}

impl Edit {
    fn between(frame: &FrameState, list: &rows::List, id: InstanceId, window: rows::Window) -> Self {
        let mut reused = match &frame.rearranged {
            Some(previous) if previous.lists == [id] => frame.reused.as_slice(),
            _ => &[],
        };
        let mut edit = Self {
            list: list.instance,
            id,
            kept: Vec::new(),
            dropped: Vec::new(),
            added: Vec::new(),
            window: rows::Window::default(),
        };
        let mut wanted = window.indices().peekable();
        let mut at = list.instance as usize + 1;
        while let Some(row) = frame.instances.get(at).filter(|row| row.parent == Some(list.instance)) {
            let index = row.row_index.unwrap_or_default();
            let start = at;
            at += 1;
            if let Some((range, rest)) = reused.split_first()
                && range.start as usize == at
            {
                at = range.end as usize;
                reused = rest;
            } else {
                while frame.instances.get(at).is_some_and(|i| i.parent.is_some_and(|p| p > list.instance)) {
                    at += 1;
                }
            }
            let inside = |i: &Instance| i.parent.is_some_and(|p| p > list.instance);
            debug_assert!(frame.instances[start + 1..at].iter().all(inside) && !frame.instances.get(at).is_some_and(inside));
            while let Some(new) = wanted.next_if(|&new| new < index) {
                edit.added.push((start as u32, new));
            }
            let rows = start as u32..at as u32;
            match wanted.next_if_eq(&index) {
                Some(_) => edit.kept.push(rows),
                None => edit.dropped.push(rows),
            }
        }
        edit.added.extend(wanted.map(|new| (at as u32, new)));
        edit.window = window;
        edit
    }

    fn changes(&self) -> bool {
        !self.added.is_empty() || !self.dropped.is_empty()
    }
}

pub(super) struct Marks {
    arena: crate::values::ArenaMark,
    instances: usize,
    properties: usize,
    locals: usize,
    watches: usize,
    consumers: usize,
}

#[derive(Clone, Copy, Default)]
pub(super) struct Piece {
    old_start: u32,
    old_end: u32,
    new_start: u32,
    prop_shift: i64,
}

pub(super) enum PieceMap {
    Inline { items: [Piece; 8], len: usize },
    Heap(Vec<Piece>),
}

impl PieceMap {
    fn from_pieces(mut pieces: Vec<Piece>) -> Self {
        pieces.sort_unstable_by_key(|p| p.old_start);
        if pieces.len() <= 8 {
            let mut items = [Piece::default(); 8];
            let len = pieces.len();
            items[..len].copy_from_slice(&pieces);
            Self::Inline { items, len }
        } else {
            Self::Heap(pieces)
        }
    }

    #[inline]
    fn as_slice(&self) -> &[Piece] {
        match self {
            Self::Inline { items, len } => &items[..*len],
            Self::Heap(items) => items,
        }
    }

    #[inline]
    fn find(&self, at: u32) -> Option<&Piece> {
        let slice = self.as_slice();
        if slice.len() <= 8 {
            for piece in slice {
                if at < piece.old_end {
                    return (at >= piece.old_start).then_some(piece);
                }
            }
            None
        } else {
            let i = slice.partition_point(|p| p.old_end <= at);
            slice.get(i).filter(|p| at >= p.old_start)
        }
    }

    #[inline]
    pub(super) fn place(&self, at: u32) -> Option<u32> {
        let piece = self.find(at)?;
        Some(piece.new_start + (at - piece.old_start))
    }

    #[inline]
    fn follow(&self, instance: u32, property: usize) -> Option<(u32, usize)> {
        let piece = self.find(instance)?;
        let to = piece.new_start + (instance - piece.old_start);
        Some((to, (property as i64 + piece.prop_shift) as usize))
    }
}

fn compact_spans<T: Copy>(buf: &mut WindowTable<T>, spans: &[(u32, u32)], new_len: usize) {
    let mut prefix_spans = 0;
    let mut prefix_dst = 0usize;
    for &(start, end) in spans {
        if start as usize == prefix_dst {
            prefix_dst += (end - start) as usize;
            prefix_spans += 1;
        } else {
            break;
        }
    }
    let tail = &spans[prefix_spans..];
    if tail.is_empty() {
        buf.truncate(new_len);
        return;
    }

    if buf.slide(prefix_dst, tail, new_len) {
        return;
    }
    let buf = buf.packed();
    let mut left_count = 0;
    let mut dst_after_left = prefix_dst;
    let mut prev_end = 0u32;
    for &(start, end) in tail {
        if (start as usize) >= dst_after_left && (left_count == 0 || start >= prev_end) {
            dst_after_left += (end - start) as usize;
            prev_end = end;
            left_count += 1;
        } else {
            break;
        }
    }
    let tail_total = new_len - prefix_dst;
    let saved_tail_len = new_len - dst_after_left;
    if left_count > 0 && saved_tail_len * 2 <= tail_total {
        let mut saved = Vec::with_capacity(saved_tail_len);
        for &(start, end) in &tail[left_count..] {
            saved.extend_from_slice(&buf[start as usize..end as usize]);
        }
        let mut dst = prefix_dst;
        for &(start, end) in &tail[..left_count] {
            let len = (end - start) as usize;
            if start as usize != dst {
                buf.copy_within(start as usize..end as usize, dst);
            }
            dst += len;
        }
        if !saved.is_empty() {
            if new_len > buf.len() {
                buf.resize(new_len, saved[0]);
            }
            buf[dst_after_left..new_len].copy_from_slice(&saved);
        }
        buf.truncate(new_len);
        return;
    }

    let mut head_end = 0;
    let mut dst = prefix_dst;
    while head_end < tail.len() && dst < tail[head_end].0 as usize {
        dst += (tail[head_end].1 - tail[head_end].0) as usize;
        head_end += 1;
    }
    let mut mid_end = head_end;
    let mut mid_dst = dst;
    let mut prev_src_end = 0u32;
    while mid_end < tail.len() {
        let (start, end) = tail[mid_end];
        if mid_dst >= start as usize && (mid_end == head_end || start >= prev_src_end) {
            mid_dst += (end - start) as usize;
            prev_src_end = end;
            mid_end += 1;
        } else {
            break;
        }
    }
    let shifted_len = mid_dst - dst;
    let saved_len = tail_total - shifted_len;
    if shifted_len > saved_len && shifted_len > 0 {
        let saved_head_len = dst - prefix_dst;
        let saved_back_len = new_len - mid_dst;
        let mut saved_head = Vec::with_capacity(saved_head_len);
        for &(start, end) in &tail[..head_end] {
            saved_head.extend_from_slice(&buf[start as usize..end as usize]);
        }
        let mut saved_back = Vec::with_capacity(saved_back_len);
        for &(start, end) in &tail[mid_end..] {
            saved_back.extend_from_slice(&buf[start as usize..end as usize]);
        }
        if new_len > buf.len() {
            let fill = buf[0];
            buf.resize(new_len, fill);
        }
        let mut cur_dst = mid_dst;
        for &(start, end) in tail[head_end..mid_end].iter().rev() {
            let len = (end - start) as usize;
            cur_dst -= len;
            if start as usize != cur_dst {
                buf.copy_within(start as usize..end as usize, cur_dst);
            }
        }
        if !saved_head.is_empty() {
            buf[prefix_dst..dst].copy_from_slice(&saved_head);
        }
        if !saved_back.is_empty() {
            buf[mid_dst..new_len].copy_from_slice(&saved_back);
        }
        buf.truncate(new_len);
        return;
    }

    let mut tmp = Vec::with_capacity(tail_total);
    for &(start, end) in tail {
        tmp.extend_from_slice(&buf[start as usize..end as usize]);
    }
    if new_len > buf.len() {
        buf.resize(new_len, tmp[0]);
    }
    buf[prefix_dst..new_len].copy_from_slice(&tmp);
    buf.truncate(new_len);
}

struct RangeMove {
    old_start: u32,
    old_end: u32,
    new_start: u32,
    new_end: u32,
    prop_shift: i64,
    local_shift: i64,
}

impl FrameState {
    pub(super) fn marks(&self) -> Marks {
        Marks {
            arena: self.arena.mark(),
            instances: self.instances.len(),
            properties: self.properties.len(),
            locals: self.locals.len(),
            watches: self.watches.len(),
            consumers: self.dependencies.len(),
        }
    }

    pub(super) fn return_to(&mut self, marks: Marks) {
        self.arena.rewind(marks.arena);
        self.instances.truncate(marks.instances);
        self.properties.truncate(marks.properties);
        self.locals.truncate(marks.locals);
        self.watches.truncate(marks.watches);
        self.dependencies.truncate(marks.consumers);
        self.lists
            .retain(|_, list| (list.instance as usize) < marks.instances);
    }

    pub(super) fn arrange(&mut self, order: &[Range<u32>], count: usize) -> PieceMap {
        let mut inst_spans = Vec::with_capacity(order.len());
        let mut prop_spans = Vec::with_capacity(order.len());
        let mut local_spans = Vec::with_capacity(order.len());
        let mut pieces = Vec::with_capacity(order.len());
        let mut moves = Vec::with_capacity(order.len());

        let mut next_inst = 0u32;
        let mut next_prop = 0usize;
        let mut next_local = 0usize;

        for range in order {
            let items = &self.instances[range.start as usize..range.end as usize];
            let span = |of: fn(&Instance) -> TableRange| {
                let mut used = items.iter().map(of).filter(|r| r.count > 0);
                let first = used.next().unwrap_or_default();
                let last = used.next_back().unwrap_or(first);
                first.start..last.start + last.count
            };
            let (used, scopes) = (span(|i| i.properties), span(|i| i.locals));
            let prop_shift = if used.start < used.end {
                prop_spans.push((used.start, used.end));
                let shift = next_prop as i64 - i64::from(used.start);
                next_prop += (used.end - used.start) as usize;
                shift
            } else {
                0
            };
            let local_shift = if scopes.start < scopes.end {
                local_spans.push((scopes.start, scopes.end));
                let shift = next_local as i64 - i64::from(scopes.start);
                next_local += (scopes.end - scopes.start) as usize;
                shift
            } else {
                0
            };
            let len = range.end - range.start;
            let new_start = next_inst;
            next_inst += len;
            inst_spans.push((range.start, range.end));
            pieces.push(Piece {
                old_start: range.start,
                old_end: range.end,
                new_start,
                prop_shift,
            });
            moves.push(RangeMove {
                old_start: range.start,
                old_end: range.end,
                new_start,
                new_end: next_inst,
                prop_shift,
                local_shift,
            });
        }

        let map = PieceMap::from_pieces(pieces);

        compact_spans(&mut self.instances, &inst_spans, count);
        compact_spans(&mut self.properties, &prop_spans, next_prop);
        compact_spans(&mut self.locals, &local_spans, next_local);

        let mut untouched_prefix = 0u32;
        for m in &moves {
            if m.old_start == untouched_prefix
                && m.new_start == untouched_prefix
                && m.prop_shift == 0
                && m.local_shift == 0
            {
                untouched_prefix = m.new_end;
            } else {
                break;
            }
        }

        for m in &moves {
            if m.new_end <= untouched_prefix {
                continue;
            }
            let inst_delta = i64::from(m.new_start) - i64::from(m.old_start);
            for item in &mut self.instances[m.new_start as usize..m.new_end as usize] {
                if let Some(parent) = item.parent {
                    item.parent = if parent < untouched_prefix {
                        Some(parent)
                    } else if parent >= m.old_start && parent < m.old_end {
                        Some((i64::from(parent) + inst_delta) as u32)
                    } else {
                        map.place(parent)
                    };
                }
                if item.properties.count == 0 {
                    item.properties.start = 0;
                } else if m.prop_shift != 0 {
                    item.properties.start =
                        (i64::from(item.properties.start) + m.prop_shift) as u32;
                }
                if item.locals.count == 0 {
                    item.locals.start = 0;
                } else if m.local_shift != 0 {
                    item.locals.start = (i64::from(item.locals.start) + m.local_shift) as u32;
                }
            }
        }

        self.dependencies
            .follow(|instance, property| map.follow(instance, property));
        if !self.watches.is_empty() {
            let mut prev = 0;
            let mut sorted = true;
            self.watches.retain_mut(|watch| {
                if let Some((instance, property)) = map.follow(watch.instance, watch.property) {
                    if property < prev {
                        sorted = false;
                    }
                    prev = property;
                    watch.instance = instance;
                    watch.property = property;
                    true
                } else {
                    false
                }
            });
            if !sorted {
                self.watches.sort_by_key(|watch| watch.property);
            }
        }
        self.lists.retain(|_, list| {
            let to = map.place(list.instance);
            list.instance = to.unwrap_or_default();
            to.is_some()
        });
        map
    }
}

impl Turn<'_, '_> {
    fn add_window(&mut self, edit: usize, plan: &Edit, placed: &mut Vec<Placed>) -> Result<()> {
        let list = self.state.lists.get(&plan.id).ok_or(Error::InvalidReference)?;
        let items = list.items;
        let owner = self.state.instances[plan.list as usize];
        let node = *self
            .doc
            .tree
            .node(owner.node)
            .ok_or(Error::InvalidReference)?;
        let mut scope = owner
            .locals
            .slice(&self.state.locals)
            .ok_or(Error::InvalidReference)?
            .to_vec();
        let mut depth = 0;
        let mut above = owner.parent;
        while let Some(at) = above {
            let instance = &self.state.instances[at as usize];
            depth += usize::from(instance.row_index.is_none());
            above = instance.parent;
        }
        for run in plan.added.chunk_by(|a, b| a.0 == b.0) {
            let start = self.state.instances.len() as u32;
            let rows = run.iter().map(|&(_, row)| row);
            self.add_rows(plan.list, node, items, &mut scope, depth, rows)?;
            placed.push(Placed {
                at: run[0].0,
                edit,
                rows: start..self.state.instances.len() as u32,
            });
        }
        Ok(())
    }
}

fn ordered(count: u32, edits: &[Edit], mut placed: Vec<Placed>) -> Vec<Range<u32>> {
    placed.sort_by_key(|p| (p.at, std::cmp::Reverse(p.edit)));
    let mut dropped: Vec<_> = edits.iter().flat_map(|e| e.dropped.iter().cloned()).collect();
    dropped.sort_unstable_by_key(|range| range.start);
    dropped.push(count..count);
    let mut order: Vec<Range<u32>> = Vec::with_capacity(2 * (placed.len() + dropped.len()));
    let mut from = 0;
    let mut placed = placed.into_iter().peekable();
    for gap in dropped {
        while let Some(block) = placed.next_if(|block| block.at <= gap.start) {
            order.extend([from..block.at, block.rows]);
            from = block.at;
        }
        order.push(from..gap.start);
        from = gap.end;
    }
    order.retain(|range| !range.is_empty());
    order
}

impl Session<'_> {
    pub(super) fn update_windows(&mut self, events: &[Event<'_>]) -> Result<()> {
        let revision = self
            .revision
            .checked_add(1)
            .ok_or(Error::Limit("revision"))?;
        let mut budget = Budget::for_trust(self.trust);
        let mut edits: Vec<Edit>;
        if let [event] = events {
            let (id, range, retained) = match event {
                Event::Rows(id, range) => (*id, range, &[][..]),
                Event::RowsWith(id, range, retained) => (*id, range, *retained),
                _ => return Err(Error::InvalidReference),
            };
            budget.charge(1 + retained.len())?;
            let list = self.frame.lists.get(&id).ok_or(Error::InvalidReference)?;
            let window = rows::Window::checked(list.count, range.clone(), retained)?;
            budget.charge(window.range.len() + window.retained.len())?;
            edits = Vec::with_capacity(1);
            edits.push(Edit::between(&self.frame, list, id, window));
        } else {
            let mut windows = HashMap::new();
            for event in events {
                let (id, range, retained) = match event {
                    Event::Rows(id, range) => (*id, range, &[][..]),
                    Event::RowsWith(id, range, retained) => (*id, range, *retained),
                    _ => return Err(Error::InvalidReference),
                };
                budget.charge(1 + retained.len())?;
                let list = self.frame.lists.get(&id).ok_or(Error::InvalidReference)?;
                let window = rows::Window::checked(list.count, range.clone(), retained)?;
                windows.insert(id, (list.instance, window));
            }
            let mut windows: Vec<_> = windows.into_iter().collect();
            windows.sort_unstable_by_key(|(_, (at, _))| *at);
            edits = Vec::with_capacity(windows.len());
            for (id, (at, window)) in windows {
                if edits
                    .iter()
                    .any(|e| e.dropped.iter().any(|rows| rows.contains(&at)))
                {
                    continue;
                }
                let list = &self.frame.lists[&id];
                budget.charge(window.range.len() + window.retained.len())?;
                edits.push(Edit::between(&self.frame, list, id, window));
            }
        }
        let count = self.frame.instances.len();
        let leaving = edits.iter().flat_map(|e| &e.dropped).map(|r| r.len()).sum();
        let marks = self.frame.marks();
        self.frame.leaving = leaving;
        let mut turn = Turn {
            ids: Identities::new(self.next_identity),
            windows: HashMap::new(),
            budget,
            animation_ms: 0,
            action_steps: 0,
            handler_depth: 0,
            exclusive: None,
            prior: None,
            target: None,
            before: None,
            doc: &self.document,
            hosts: &self.hosts,
            trust: self.trust,
            state: &mut self.frame,
        };
        let built = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let mut placed = Vec::new();
            for (at, edit) in edits.iter().enumerate() {
                turn.add_window(at, edit, &mut placed)?;
            }
            turn.budget.check_time()?;
            Ok((placed, turn.ids.next()))
        }))
        .unwrap_or(Err(Error::PageFault));
        self.frame.leaving = 0;
        let (placed, next_identity) = match built {
            Ok(built) => built,
            Err(error) => {
                self.frame.return_to(marks);
                return Err(error);
            }
        };
        self.next_identity = next_identity;
        self.frame.reused.clear();
        let mut news = Rearranged {
            before: count as u32,
            order: std::iter::once(0..count as u32).collect(),
            lists: edits
                .iter()
                .filter(|edit| edit.changes())
                .map(|edit| edit.id)
                .collect(),
        };
        if !news.lists.is_empty() {
            let order = ordered(count as u32, &edits, placed);
            let left = self.frame.instances.len() - leaving;
            let moved = self.frame.arrange(&order, left);
            for rows in edits.iter().flat_map(|e| &e.kept).filter(|rows| rows.len() > 1) {
                if let Some(start) = moved.place(rows.start) {
                    let end = moved.place(rows.end - 1).unwrap_or(start);
                    self.frame.reused.push(start + 1..end + 1);
                }
            }
            self.frame.local_plan = None;
            news.order = order;
        }
        for edit in edits {
            if let Some(list) = self.frame.lists.get_mut(&edit.id) {
                list.window = edit.window;
            }
        }
        self.frame.changed = None;
        self.frame.altered = None;
        self.frame.rearranged = Some(news);
        if !self.projecting {
            self.frame.effects.clear();
            self.frame.animation_ms = 0;
        }
        self.revision = revision;
        Ok(())
    }
}

#[test]
fn row_windows_preserve_table_order_across_direction_changes() {
    let mut table = WindowTable::default();
    let mut expected: Vec<u32> = (0..80).collect();
    table.extend_from_slice(&expected);
    let mut next = 80;
    for round in 0..400 {
        let size = 1 + round % 9;
        let end = expected.len() as u32;
        for _ in 0..size {
            table.push(next);
            expected.push(next);
            next += 1;
        }
        let spans = match (round / 20) % 3 {
            0 => vec![(0, 5), (5 + size, end), (end, end + size)],
            1 => vec![(0, 5), (end, end + size), (5, end - size - 3), (end - 3, end)],
            _ => vec![(0, 5), (end, end + size), (5, end - size)],
        };
        expected = spans.iter().flat_map(|&(a, b)| expected[a as usize..b as usize].iter().copied()).collect();
        compact_spans(&mut table, &spans, expected.len());
        assert_eq!(&*table, expected.as_slice());
    }
    table.clear();
    table.extend_from_slice(&[1, 2, 3]);
    compact_spans(&mut table, &[(1, 3)], 2);
    assert_eq!(&*table, &[2, 3]);
    compact_spans(&mut table, &[], 0);
    assert!(table.is_empty());
}
