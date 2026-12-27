use super::list_ops::{Extractor, Keys, same_item};
use super::row_edit::edit_from_touched;
use super::*;
use crate::document::Instruction;

#[derive(Clone, Copy, Eq, PartialEq)]
pub(super) enum SlotUse {
    Outside,
    OnlyList {
        inside_reads_slot: bool,
        exclusive_list: bool,
    },
}

fn is_prev_field_neq(doc: &Document<'_>, item_local: u8, value: PropertyValue, slot: SlotId) -> bool {
    let PropertyValue::Expression(expr) = value else {
        return false;
    };
    let Some(code) = doc
        .program
        .expressions
        .get(expr.0 as usize)
        .and_then(|r| r.slice(&doc.program.instructions))
    else {
        return false;
    };
    let Some(ord_local) = item_local.checked_add(1) else {
        return false;
    };
    matches!(
        code,
        [
            Instruction::Local(o1),
            Instruction::Push(Value::Int(0)),
            Instruction::Binary(5),
            Instruction::ShortCircuit(12, 13),
            Instruction::Local(m1),
            Instruction::Field(f1),
            Instruction::Slot(s),
            Instruction::Local(o2),
            Instruction::Push(Value::Int(1)),
            Instruction::Binary(1),
            Instruction::Index,
            Instruction::Field(f2),
            Instruction::Binary(6),
        ] if *o1 == ord_local && *o2 == ord_local && *m1 == item_local && *f1 == *f2 && *s == slot
    )
}

fn actions_read_slot(doc: &Document<'_>, slot: SlotId) -> Result<bool> {
    let scan_args = |args: TableRange| -> Result<bool> {
        let list = args
            .slice(&doc.program.arguments)
            .ok_or(Error::InvalidReference)?;
        for &expr in list {
            if expr_reads_slot(doc, expr, slot)? {
                return Ok(true);
            }
        }
        Ok(false)
    };
    for op in &doc.program.operations {
        let touches = match *op {
            ActionOp::Set(s, expr) | ActionOp::Append(s, expr) | ActionOp::Remove(s, expr) => {
                s == slot || expr_reads_slot(doc, expr, slot)?
            }
            ActionOp::SetField(s, idx, _, expr) | ActionOp::SetIndex(s, idx, expr) => {
                s == slot
                    || expr_reads_slot(doc, idx, slot)?
                    || expr_reads_slot(doc, expr, slot)?
            }
            ActionOp::Timer(_, delay, key, _, _) => {
                expr_reads_slot(doc, delay, slot)?
                    || key.is_some_and(|e| expr_reads_slot(doc, e, slot).unwrap_or(true))
            }
            ActionOp::CancelTimer(expr)
            | ActionOp::SetLocal(_, expr)
            | ActionOp::Bind(expr)
            | ActionOp::If(expr, _, _) => expr_reads_slot(doc, expr, slot)?,
            ActionOp::AwaitHost(ref call, _) | ActionOp::Host(ref call) => {
                scan_args(call.arguments)?
            }
            ActionOp::AwaitGroup(_, branches, _) => {
                let calls = branches
                    .slice(&doc.program.branches)
                    .ok_or(Error::InvalidReference)?;
                let mut found = false;
                for call in calls {
                    if scan_args(call.arguments)? {
                        found = true;
                        break;
                    }
                }
                found
            }
            ActionOp::Emit(_, args) => scan_args(args)?,
            ActionOp::Toggle(s) => s == slot,
            ActionOp::Animate(..) | ActionOp::Jump(_) => false,
        };
        if touches {
            return Ok(true);
        }
    }
    Ok(false)
}

fn expr_reads_slot(doc: &Document<'_>, expr: ExprId, slot: SlotId) -> Result<bool> {
    let mut stack = vec![expr];
    let mut seen = Vec::new();
    while let Some(current) = stack.pop() {
        if seen.contains(&current) {
            continue;
        }
        seen.push(current);
        let code = doc
            .program
            .expressions
            .get(current.0 as usize)
            .and_then(|r| r.slice(&doc.program.instructions))
            .ok_or(Error::InvalidReference)?;
        for op in code {
            match *op {
                Instruction::Slot(s) if s == slot => return Ok(true),
                Instruction::Apply(next, _) | Instruction::Each(_, next, _) => stack.push(next),
                _ => {}
            }
        }
    }
    Ok(false)
}

fn prop_reads_slot(doc: &Document<'_>, value: PropertyValue, slot: SlotId) -> Result<bool> {
    match value {
        PropertyValue::Binding(id) => Ok(id == slot),
        PropertyValue::Expression(expr) => expr_reads_slot(doc, expr, slot),
        _ => Ok(false),
    }
}

fn analyze_slot_use(doc: &Document<'_>, list_node: NodeId, slot: SlotId) -> Result<SlotUse> {
    let node = doc.tree.node(list_node).ok_or(Error::InvalidReference)?;
    if node.kind != 16 {
        return Ok(SlotUse::Outside);
    }
    let props = node
        .properties
        .slice(&doc.tree.properties)
        .ok_or(Error::InvalidReference)?;
    let mut direct_items = false;
    for prop in props {
        if prop.key == 39 {
            direct_items = match prop.value {
                PropertyValue::Binding(id) => id == slot,
                PropertyValue::Expression(expr) => {
                    let code = doc
                        .program
                        .expressions
                        .get(expr.0 as usize)
                        .and_then(|r| r.slice(&doc.program.instructions))
                        .ok_or(Error::InvalidReference)?;
                    matches!(code, [Instruction::Slot(id)] if *id == slot)
                }
                _ => false,
            };
        } else if prop_reads_slot(doc, prop.value, slot)? {
            return Ok(SlotUse::Outside);
        }
    }
    if !direct_items {
        return Ok(SlotUse::Outside);
    }
    let count = doc.tree.nodes.len();
    let mut in_row = vec![false; count];
    let mut stack = node
        .children
        .slice(&doc.tree.children)
        .ok_or(Error::InvalidReference)?
        .to_vec();
    while let Some(id) = stack.pop() {
        let Some(flag) = in_row.get_mut(id.0 as usize) else {
            return Err(Error::InvalidReference);
        };
        if std::mem::replace(flag, true) {
            continue;
        }
        let child = doc.tree.node(id).ok_or(Error::InvalidReference)?;
        stack.extend_from_slice(
            child
                .children
                .slice(&doc.tree.children)
                .ok_or(Error::InvalidReference)?,
        );
    }
    let item_local = node.locals;
    let mut inside_reads_slot = false;
    let mut exclusive_list = true;
    for (index, current) in doc.tree.nodes.iter().enumerate() {
        let id = NodeId(index as u32);
        if id == list_node {
            continue;
        }
        let current_props = current
            .properties
            .slice(&doc.tree.properties)
            .ok_or(Error::InvalidReference)?;
        for prop in current_props {
            if !prop_reads_slot(doc, prop.value, slot)? {
                continue;
            }
            if !in_row[index]
                || matches!(current.kind, 16 | 28)
                || matches!(prop.key, 39 | 40 | 276 | 290)
            {
                return Ok(SlotUse::Outside);
            }
            inside_reads_slot = true;
            if !is_prev_field_neq(doc, item_local, prop.value, slot) {
                exclusive_list = false;
            }
        }
    }
    if exclusive_list && actions_read_slot(doc, slot)? {
        exclusive_list = false;
    }
    Ok(SlotUse::OnlyList {
        inside_reads_slot,
        exclusive_list,
    })
}

fn rollback_in_place(arena: &mut Arena, list_start: usize, undo: &[(usize, Value)]) {
    for &(idx, old) in undo.iter().rev() {
        arena.set_list_item(list_start, idx, old);
    }
}

fn prop_span(instances: &[Instance], range: &Range<u32>) -> Range<usize> {
    let items = &instances[range.start as usize..range.end as usize];
    let mut used = items.iter().map(|i| i.properties).filter(|r| r.count > 0);
    let Some(first) = used.next() else {
        return 0..0;
    };
    let last = used.next_back().unwrap_or(first);
    first.start as usize..(last.start + last.count) as usize
}

fn overwrite_same_shape_row(
    frame: &mut FrameState,
    constants: &crate::binary::Constants<'_>,
    old_r: &Range<u32>,
    new_r: &Range<u32>,
    remaining: &mut usize,
    out_dirty: &mut Vec<u32>,
) {
    frame.instances[old_r.start as usize].row_key =
        frame.instances[new_r.start as usize].row_key;
    let len = old_r.end - old_r.start;
    for off in 0..len {
        let old_inst = frame.instances[(old_r.start + off) as usize];
        let new_inst = frame.instances[(new_r.start + off) as usize];
        if old_inst.locals.count > 0 {
            let old_l = old_inst.locals.start as usize;
            let new_l = new_inst.locals.start as usize;
            let cnt = old_inst.locals.count as usize;
            for j in 0..cnt {
                frame.locals[old_l + j] = frame.locals[new_l + j];
            }
        }
        if old_inst.properties.count > 0 {
            let old_p = old_inst.properties.start as usize;
            let new_p = new_inst.properties.start as usize;
            let cnt = old_inst.properties.count as usize;
            let mut diff = false;
            for j in 0..cnt {
                let new_val = frame.properties[new_p + j];
                let old_val = frame.properties[old_p + j];
                if !diff {
                    let vals = Values {
                        constants,
                        arena: &frame.arena,
                    };
                    if !changes::same_property(vals, &new_val, &old_val, remaining) {
                        diff = true;
                    }
                }
                frame.properties[old_p + j] = new_val;
            }
            if diff {
                out_dirty.push(old_r.start + off);
            }
        }
    }
}

fn push_order(order: &mut Vec<Range<u32>>, seg: Range<u32>, old_count: u32) {
    if seg.is_empty() {
        return;
    }
    if let Some(last) = order.last_mut()
        && last.end == seg.start
        && (last.start < old_count) == (seg.start < old_count)
    {
        last.end = seg.end;
    } else {
        order.push(seg);
    }
}

fn record_list_edit(
    list: &mut rows::List,
    current: Value,
    new_list: Value,
    in_place_list: bool,
    touched: Vec<u32>,
    edited_in_place: bool,
) {
    let touched_min = touched[0] as usize;
    let touched_max = *touched.last().unwrap() as usize;
    if in_place_list {
        if list.seen.is_some() {
            list.pending_edit = Some(edit_from_touched(list.count as usize, &touched));
            list.pending_touched = Some(touched);
            list.seen = Some((new_list, list.count));
        } else {
            list.pending_edit = None;
            list.pending_touched = None;
        }
        list.patched = None;
    } else if list.seen == Some((current, list.count))
        && list.pending_edit.is_none()
        && list.patched.is_none()
    {
        list.pending_edit = Some(edit_from_touched(list.count as usize, &touched));
        list.pending_touched = Some(touched);
        list.patched = None;
    } else if list.pending_edit.is_some() {
        list.seen = None;
        list.pending_edit = None;
        list.pending_touched = None;
        list.patched = None;
    } else {
        let seen_base = match list.seen {
            Some((base, count)) if count == list.count => Some(base),
            _ => None,
        };
        list.patched = match (seen_base, list.patched.take()) {
            (Some(base), None) if base == current => Some((base, touched_min..touched_max + 1)),
            (Some(base), Some((prev_base, prev_range))) if prev_base == base => Some((
                base,
                prev_range.start.min(touched_min)..prev_range.end.max(touched_max + 1),
            )),
            _ => None,
        };
        list.pending_touched = None;
    }
    list.items = new_list;
    list.is_edited_in_place = edited_in_place;
}

fn find_in_list(
    keys: &mut Keys,
    turn: &mut Turn<'_, '_>,
    list_start: usize,
    list_len: usize,
    key: Value,
    hint: Option<usize>,
    batch: bool,
) -> Result<Option<usize>> {
    if let Some(i) = hint
        && i < list_len
        && keys.matches(turn, turn.state.arena.list_item(list_start, i), i, key)?
    {
        return Ok(Some(i));
    }
    if batch {
        let hash = match key {
            Value::Int(n) => Some(n as u64),
            Value::String(s) => {
                let hashes = keys.hashes.get_or_insert_with(std::hash::RandomState::new);
                Some(std::hash::BuildHasher::hash_one(
                    hashes,
                    turn.values().key(s)?,
                ))
            }
            _ => None,
        };
        if let Some(hash) = hash {
            if keys.index.is_none() {
                let mut index = HashMap::with_capacity(list_len);
                for i in 0..list_len {
                    let row = turn.state.arena.list_item(list_start, i);
                    let item = keys.key(turn, row, i)?;
                    let item_hash = match item {
                        Value::Int(n) => Some(n as u64),
                        Value::String(s) => {
                            let hashes = keys
                                .hashes
                                .get_or_insert_with(std::hash::RandomState::new);
                            Some(std::hash::BuildHasher::hash_one(
                                hashes,
                                turn.values().key(s)?,
                            ))
                        }
                        _ => None,
                    };
                    if let Some(h) = item_hash {
                        index.entry(h).or_insert(i);
                    }
                }
                keys.index = Some(index);
            }
            let Some(&i) = keys.index.as_ref().and_then(|index| index.get(&hash)) else {
                return Ok(None);
            };
            if keys.matches(turn, turn.state.arena.list_item(list_start, i), i, key)? {
                return Ok(Some(i));
            }
        }
    }
    for i in 0..list_len {
        let row = turn.state.arena.list_item(list_start, i);
        if keys.matches(turn, row, i, key)? {
            return Ok(Some(i));
        }
    }
    Ok(None)
}

impl Session<'_> {
    fn slot_use(&self, list_node: NodeId, slot: SlotId) -> Result<SlotUse> {
        if let Some(&cached) = self.plans.slot_uses.borrow().get(&(list_node, slot)) {
            return Ok(cached);
        }
        let use_kind = analyze_slot_use(&self.document, list_node, slot)?;
        self.plans
            .slot_uses
            .borrow_mut()
            .insert((list_node, slot), use_kind);
        Ok(use_kind)
    }

    pub(super) fn patch_lazy_list(&mut self, events: &[Event<'_>]) -> Result<bool> {
        let &[
            Event::ListOps {
                slot,
                field: None,
                generation,
                ops,
            },
        ] = events
        else {
            return Ok(false);
        };
        if ops.is_empty()
            || !ops.iter().all(|op| match op {
                ListOp::Patch { .. } | ListOp::Update { .. } => true,
                ListOp::Splice { count, records, .. } => *count == records.len(),
                _ => false,
            })
        {
            return Ok(false);
        }
        if !self.frame.orders.is_empty()
            || !self.frame.watches.is_empty()
            || !self.frame.views.is_empty()
            || self.frame.lists.len() != 1
        {
            return Ok(false);
        }
        if let Some(expected) = generation {
            if !self.accepts_source(slot, expected) {
                if !self.projecting {
                    self.frame.effects.clear();
                    self.frame.animation_ms = 0;
                }
                return Ok(true);
            }
            if self
                .document
                .handlers
                .iter()
                .any(|h| self.document.constants.string(h.name) == Some("change"))
            {
                return Ok(false);
            }
        }
        if self
            .frame
            .subscriptions
            .iter()
            .any(|sub| sub.reads.binary_search_by_key(&slot.0, |id| id.0).is_ok())
        {
            return Ok(false);
        }
        let Some(&current) = self.frame.slots.get(slot.0 as usize) else {
            return Ok(false);
        };
        let Value::List(old_range) = current else {
            return Ok(false);
        };
        let Some((&list_id, list)) = self.frame.lists.iter().next() else {
            return Ok(false);
        };
        if list.items != current || list.count != old_range.count {
            return Ok(false);
        }
        let list_instance = list.instance;
        let list_node = self.frame.instances[list_instance as usize].node;
        let SlotUse::OnlyList {
            inside_reads_slot,
            exclusive_list,
        } = self.slot_use(list_node, slot)?
        else {
            return Ok(false);
        };
        let extractor = Extractor::for_slot(&self.document, slot, None)?;
        if !extractor.reads_only_the_row(&self.document) {
            return Ok(false);
        }
        let revision = self
            .revision
            .checked_add(1)
            .ok_or(Error::Limit("revision"))?;

        let frame_quiet = !self.projecting
            && self.frame.views.is_empty()
            && self.frame.pending.is_empty()
            && self.frame.timers.is_empty()
            && self.frame.effects.is_empty();
        let aliased_slot = self
            .frame
            .slots
            .iter()
            .enumerate()
            .any(|(i, &v)| i != slot.0 as usize && v == current);
        let in_place_list = frame_quiet
            && exclusive_list
            && !aliased_slot
            && self.frame.arena.is_young_list(old_range, self.settled.mark())
            && list.pending_edit.is_none()
            && list.patched.is_none()
            && list.seen.is_none_or(|(s, c)| s == current && c == list.count);

        let old_len = old_range.count as usize;
        let marks = self.frame.marks();
        let old_moved = self.frame.moved.clone();
        let follows = !self.frame.moved.is_replaced(slot)
            && (ops.len() <= 64 || ops.len() * 2 <= old_len);
        let mut moved_places = self.frame.moved.take_places(slot, None);
        let (new_list, list_start) = if in_place_list {
            (current, (old_range.start - crate::values::DYNAMIC) as usize)
        } else {
            match self
                .frame
                .arena
                .clone_list(&self.document.constants, old_range)
            {
                Ok(cloned) => cloned,
                Err(error) => {
                    self.frame.return_to(marks);
                    self.frame.moved = old_moved;
                    return Err(error);
                }
            }
        };

        let mut budget = Budget::for_trust(self.trust);
        budget.swap_calls_with(&mut self.calls);
        let mut keys = Keys {
            extractor,
            scope: Vec::new(),
            hashes: None,
            index: None,
        };
        let mut touched: Vec<u32> = Vec::with_capacity(ops.len());
        let mut undo: Vec<(usize, Value)> = Vec::new();
        let mut key_changed = false;

        let applied = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| -> Result<()> {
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
            let result = (|| -> Result<()> {
                turn.budget.charge(ops.len())?;
                turn.budget.charge(old_len)?;
                for &op in ops {
                    if let ListOp::Splice { at, count, records } = op {
                        let end = at
                            .checked_add(count)
                            .filter(|&end| end <= old_len)
                            .ok_or(Error::InvalidReference)?;
                        moved_places.retain(|row| !(at..end).contains(row));
                        for (offset, record) in records.iter().enumerate() {
                            let i = at + offset;
                            let before = turn.state.arena.list_item(list_start, i);
                            let after = record.value(&turn.doc.constants, &mut turn.state.arena)?;
                            if !same_item(turn.values(), before, after)? {
                                let old_key = keys.key(&mut turn, before, i)?;
                                let new_key = keys.key(&mut turn, after, i)?;
                                if std::mem::discriminant(&old_key) != std::mem::discriminant(&new_key)
                                    || !turn.values().equivalent(old_key, new_key)?
                                {
                                    key_changed = true;
                                    break;
                                }
                                if in_place_list {
                                    undo.push((i, before));
                                }
                                turn.state.arena.set_list_item(list_start, i, after);
                                touched.push(i as u32);
                            }
                        }
                        if key_changed {
                            break;
                        }
                        continue;
                    }
                    let (key, hint) = match op {
                        ListOp::Patch { key, at, .. } | ListOp::Update { key, at, .. } => {
                            (key, at)
                        }
                        _ => return Err(Error::InvalidReference),
                    };
                    let key = key.value(&turn.doc.constants, &mut turn.state.arena)?;
                    let Some(i) =
                        find_in_list(&mut keys, &mut turn, list_start, old_len, key, hint, ops.len() > 1)?
                    else {
                        continue;
                    };
                    let before = turn.state.arena.list_item(list_start, i);
                    let after = match op {
                        ListOp::Update { record, .. } => {
                            record.value(&turn.doc.constants, &mut turn.state.arena)?
                        }
                        ListOp::Patch { fields, .. } => {
                            turn.budget.charge(fields.len())?;
                            let mut current_row = before;
                            for &(field, value) in fields {
                                let Value::Record(id) = current_row else {
                                    break;
                                };
                                let Value::String(name) = turn.state.arena.push_text(field)? else {
                                    return Err(Error::Limit("input string"));
                                };
                                let value =
                                    value.value(&turn.doc.constants, &mut turn.state.arena)?;
                                current_row = turn.write_record(id, name, value)?;
                            }
                            current_row
                        }
                        _ => return Err(Error::InvalidReference),
                    };
                    if !same_item(turn.values(), before, after)? {
                        if !keys.matches(&mut turn, after, i, key)? {
                            key_changed = true;
                            break;
                        }
                        if in_place_list {
                            undo.push((i, before));
                        }
                        turn.state.arena.set_list_item(list_start, i, after);
                        touched.push(i as u32);
                    }
                }
                Ok(())
            })();
            turn.budget.swap_calls_with(&mut self.calls);
            result
        }))
        .unwrap_or(Err(Error::PageFault));

        if let Err(error) = applied {
            self.calls.clear();
            rollback_in_place(&mut self.frame.arena, list_start, &undo);
            self.frame.return_to(marks);
            self.frame.moved = old_moved;
            return Err(error);
        }
        if key_changed {
            rollback_in_place(&mut self.frame.arena, list_start, &undo);
            self.frame.return_to(marks);
            self.frame.moved = old_moved;
            return Ok(false);
        }
        touched.sort_unstable();
        touched.dedup();
        if ops.len() > 1 && !touched.is_empty() {
            let mut truly_changed = Vec::with_capacity(touched.len());
            let values = self.values();
            for &idx in &touched {
                let i = idx as usize;
                let orig = if in_place_list {
                    undo.iter()
                        .find_map(|&(at, old)| (at == i).then_some(old))
                } else {
                    values.list(old_range).ok().and_then(|s| s.get(i).copied())
                };
                if let Some(old) = orig
                    && !same_item(values, old, self.frame.arena.list_item(list_start, i))?
                {
                    truly_changed.push(idx);
                }
            }
            touched = truly_changed;
        }
        if touched.is_empty() {
            rollback_in_place(&mut self.frame.arena, list_start, &undo);
            self.frame.return_to(marks);
            self.frame.moved = old_moved;
            if !self.projecting {
                self.frame.effects.clear();
                self.frame.animation_ms = 0;
            }
            return Ok(true);
        }

        let mut affected_in_window: Vec<u32> = {
            let window = &self.frame.lists[&list_id].window;
            touched
                .iter()
                .copied()
                .filter(|i| {
                    window.range.contains(i) || window.retained.binary_search(i).is_ok()
                })
                .collect()
        };

        if inside_reads_slot {
            let consumers: Vec<usize> = self.frame.dependencies.affected_by(&[slot]).to_vec();
            if !consumers.is_empty() {
                let item_local = self
                    .document
                    .tree
                    .node(list_node)
                    .ok_or(Error::InvalidReference)?
                    .locals;
                self.frame.slots[slot.0 as usize] = new_list;
                let mut extra_rows = Vec::new();
                let mut outside_row = false;
                let mut eval_budget = Budget::for_trust(self.trust);
                eval_budget.swap_calls_with(&mut self.calls);
                let checked = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| -> Result<()> {
                    let mut turn = Turn {
                        ids: Identities::new(self.next_identity),
                        windows: HashMap::new(),
                        budget: eval_budget,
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
                    let mut remaining = crate::values::STRING_BYTES;
                    let result = (|| -> Result<()> {
                        for id in consumers {
                            let (inst_idx, prop_idx, source) = {
                                let c = turn.state.dependencies.consumer(id);
                                (c.instance, c.property, c.source)
                            };
                            let mut row_at = inst_idx;
                            let mut found_row = None;
                            while let Some(parent) = turn.state.instances[row_at as usize].parent {
                                if parent == list_instance {
                                    found_row = turn.state.instances[row_at as usize].row_index;
                                    break;
                                }
                                row_at = parent;
                            }
                            let Some(row_index) = found_row else {
                                outside_row = true;
                                break;
                            };
                            if affected_in_window.binary_search(&row_index).is_ok() {
                                continue;
                            }
                            if is_prev_field_neq(turn.doc, item_local, source, slot)
                                && (row_index == 0 || touched.binary_search(&(row_index - 1)).is_err())
                            {
                                continue;
                            }
                            let locals_range = turn.state.instances[inst_idx as usize].locals;
                            turn.state.reads.clear();
                            let eval_mark = turn.state.arena.mark();
                            let value = match source {
                                PropertyValue::Expression(expr) => {
                                    turn.eval_scope(expr, &[], Some(locals_range))?
                                }
                                PropertyValue::Binding(s) => {
                                    turn.state.reads.push(s);
                                    turn.state.slots[s.0 as usize]
                                }
                                _ => return Err(Error::InvalidReference),
                            };
                            let prior = turn.state.properties[prop_idx].value;
                            let same =
                                changes::identical(turn.values(), prior, value, &mut remaining)
                                    == Some(true);
                            let reads_changed = turn
                                .state
                                .dependencies
                                .consumer(id)
                                .updated_reads(&mut turn.state.reads)
                                .is_some();
                            if same && !reads_changed {
                                turn.state.arena.rewind(eval_mark);
                            } else {
                                extra_rows.push(row_index);
                            }
                        }
                        Ok(())
                    })();
                    turn.budget.swap_calls_with(&mut self.calls);
                    result
                }))
                .unwrap_or(Err(Error::PageFault));
                self.frame.slots[slot.0 as usize] = current;
                if let Err(error) = checked {
                    self.calls.clear();
                    rollback_in_place(&mut self.frame.arena, list_start, &undo);
                    self.frame.return_to(marks);
                    self.frame.moved = old_moved;
                    return Err(error);
                }
                if outside_row {
                    rollback_in_place(&mut self.frame.arena, list_start, &undo);
                    self.frame.return_to(marks);
                    self.frame.moved = old_moved;
                    return Ok(false);
                }
                if !extra_rows.is_empty() {
                    affected_in_window.extend(extra_rows);
                    affected_in_window.sort_unstable();
                    affected_in_window.dedup();
                }
            }
        }

        let mut realized_rows: Vec<(u32, Range<u32>)> = Vec::new();
        let mut at = list_instance as usize + 1;
        while let Some(row) = self
            .frame
            .instances
            .get(at)
            .filter(|row| row.parent == Some(list_instance))
        {
            let index = row.row_index.unwrap_or_default();
            let start = at as u32;
            at += 1;
            while self
                .frame
                .instances
                .get(at)
                .is_some_and(|i| i.parent.is_some_and(|p| p > list_instance))
            {
                at += 1;
            }
            realized_rows.push((index, start..at as u32));
        }

        let update_list_prop = |instances: &[Instance], properties: &mut [EvaluatedProperty], list_inst: u32, value: Value| {
            let range = instances[list_inst as usize].properties;
            let start = range.start as usize;
            let end = start + range.count as usize;
            for prop in &mut properties[start..end] {
                if prop.key == 39 {
                    prop.value = value;
                    break;
                }
            }
        };

        if affected_in_window.is_empty() {
            self.frame.slots[slot.0 as usize] = new_list;
            if !in_place_list {
                update_list_prop(&self.frame.instances, &mut self.frame.properties, list_instance, new_list);
            }
            if follows {
                self.frame.moved.put_places(slot, None, moved_places);
            } else {
                self.frame.moved.replace(slot);
            }
            let edited_in_place = self
                .frame
                .is_edited_in_place(&self.document.constants, new_list)?;
            self.frame.kept.clear();
            for (_, range) in &realized_rows {
                let len = (range.end - range.start) as usize;
                if len > 1 {
                    let start = range.start as usize + 1;
                    let lists = self.frame.instances[range.start as usize..range.end as usize]
                        .iter()
                        .any(|i| i.kind == 16);
                    self.frame.kept.push(Kept {
                        start,
                        from: start,
                        count: len - 1,
                        lists,
                    });
                }
            }
            if let Some(list) = self.frame.lists.get_mut(&list_id) {
                record_list_edit(list, current, new_list, in_place_list, touched, edited_in_place);
            }
            self.frame.changed = Some(Vec::new());
            self.frame.altered = None;
            self.frame.rearranged = None;
            self.frame.reused.clear();
            if !self.projecting {
                self.frame.effects.clear();
                self.frame.animation_ms = 0;
            }
            self.slot_revisions[slot.0 as usize] = revision;
            self.revision = revision;
            return Ok(true);
        }

        let mut patched_rows: Vec<(u32, Range<u32>)> = Vec::with_capacity(affected_in_window.len());
        let mut untouched_rows: Vec<Range<u32>> = Vec::with_capacity(realized_rows.len());
        for (idx, range) in realized_rows {
            if affected_in_window.binary_search(&idx).is_ok() {
                patched_rows.push((idx, range));
            } else {
                untouched_rows.push(range);
            }
        }
        if patched_rows.is_empty() {
            rollback_in_place(&mut self.frame.arena, list_start, &undo);
            self.frame.return_to(marks);
            self.frame.moved = old_moved;
            return Ok(false);
        }

        let patched_old_ranges: Vec<Range<u32>> =
            patched_rows.iter().map(|(_, r)| r.clone()).collect();
        let ids = Identities::resume_ranges(
            self.next_identity,
            &self.frame.instances,
            &patched_old_ranges,
            self.values(),
            self.identities.take(),
        )?;

        let old_next_identity = self.next_identity;
        let old_count = self.frame.instances.len();
        let leaving: usize = patched_old_ranges.iter().map(|r| r.len()).sum();
        let owner = self.frame.instances[list_instance as usize];
        let node = *self
            .document
            .tree
            .node(owner.node)
            .ok_or(Error::InvalidReference)?;
        let mut scope = owner
            .locals
            .slice(&self.frame.locals)
            .ok_or(Error::InvalidReference)?
            .to_vec();
        let mut depth = 0;
        let mut above = owner.parent;
        while let Some(p) = above {
            let instance = &self.frame.instances[p as usize];
            depth += usize::from(instance.row_index.is_none());
            above = instance.parent;
        }

        self.frame.slots[slot.0 as usize] = new_list;
        self.frame.leaving = leaving;
        let mut build_budget = Budget::for_trust(self.trust);
        build_budget.swap_calls_with(&mut self.calls);
        let mut new_ranges: Vec<Range<u32>> = Vec::with_capacity(patched_rows.len());

        let built = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            let mut turn = Turn {
                ids,
                windows: HashMap::new(),
                budget: build_budget,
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
            let res = (|| -> Result<()> {
                for &(row_idx, _) in &patched_rows {
                    let start = turn.state.instances.len() as u32;
                    turn.add_rows(
                        list_instance,
                        node,
                        new_list,
                        &mut scope,
                        depth,
                        std::iter::once(row_idx),
                    )?;
                    new_ranges.push(start..turn.state.instances.len() as u32);
                }
                turn.budget.check_time()?;
                Ok(())
            })();
            turn.budget.swap_calls_with(&mut self.calls);
            let next_id = turn.ids.next();
            let recycled = turn.ids.recycle();
            res.map(|()| (next_id, recycled))
        }))
        .unwrap_or(Err(Error::PageFault));
        self.frame.leaving = 0;

        let (new_next_identity, recycled_ids) = match built {
            Ok(ok) => ok,
            Err(error) => {
                self.calls.clear();
                self.frame.slots[slot.0 as usize] = current;
                rollback_in_place(&mut self.frame.arena, list_start, &undo);
                self.frame.return_to(marks);
                self.frame.moved = old_moved;
                return Err(error);
            }
        };

        if !self.frame.watches.is_empty()
            || !self.frame.views.is_empty()
            || !self.frame.orders.is_empty()
            || self.frame.lists.len() != 1
        {
            self.identities.set(recycled_ids);
            self.frame.slots[slot.0 as usize] = current;
            rollback_in_place(&mut self.frame.arena, list_start, &undo);
            self.frame.return_to(marks);
            self.frame.moved = old_moved;
            return Ok(false);
        }

        let mut same_shape = Vec::with_capacity(patched_rows.len());
        let mut all_same_shape = true;
        for ((_, old_r), new_r) in patched_rows.iter().zip(&new_ranges) {
            let old_len_r = (old_r.end - old_r.start) as usize;
            let new_len_r = (new_r.end - new_r.start) as usize;
            let mut row_same = old_len_r == new_len_r;
            if row_same {
                for off in 0..old_len_r {
                    let old_i = &self.frame.instances[old_r.start as usize + off];
                    let new_i = &self.frame.instances[new_r.start as usize + off];
                    let same_parent = if off == 0 {
                        old_i.parent == new_i.parent
                    } else {
                        old_i.parent.map(|p| p - old_r.start)
                            == new_i.parent.map(|p| p - new_r.start)
                    };
                    if old_i.identity != new_i.identity
                        || old_i.node != new_i.node
                        || old_i.kind != new_i.kind
                        || old_i.properties.count != new_i.properties.count
                        || old_i.locals.count != new_i.locals.count
                        || old_i.row_index != new_i.row_index
                        || !same_parent
                    {
                        row_same = false;
                        break;
                    }
                }
            }
            all_same_shape &= row_same;
            same_shape.push(row_same);
        }

        if all_same_shape {
            let mut remaining = crate::values::STRING_BYTES;
            let mut dirty = Vec::new();
            let has_new_deps = self.frame.dependencies.len() > marks.consumers;
            let has_old_deps = patched_rows.iter().any(|(_, old_r)| {
                let span = prop_span(&self.frame.instances, old_r);
                !span.is_empty() && !self.frame.dependencies.within(span).is_empty()
            });
            if has_new_deps || has_old_deps {
                let instances = &self.frame.instances;
                let old_consumers = marks.consumers;
                self.frame.dependencies.remap(|index, inst, prop| {
                    if index < old_consumers {
                        if patched_rows.iter().any(|(_, old_r)| old_r.contains(&inst)) {
                            None
                        } else {
                            Some((inst, prop))
                        }
                    } else {
                        for ((_, old_r), new_r) in patched_rows.iter().zip(&new_ranges) {
                            if new_r.contains(&inst) {
                                let off = inst - new_r.start;
                                let old_inst = old_r.start + off;
                                let old_start = instances[old_inst as usize].properties.start as usize;
                                let new_start = instances[inst as usize].properties.start as usize;
                                return Some((old_inst, old_start + (prop - new_start)));
                            }
                        }
                        None
                    }
                });
            }
            for ((_, old_r), new_r) in patched_rows.iter().zip(&new_ranges) {
                overwrite_same_shape_row(
                    &mut self.frame,
                    &self.document.constants,
                    old_r,
                    new_r,
                    &mut remaining,
                    &mut dirty,
                );
            }
            self.frame.instances.truncate(old_count);
            self.frame.properties.truncate(marks.properties);
            self.frame.locals.truncate(marks.locals);
            if !in_place_list {
                update_list_prop(&self.frame.instances, &mut self.frame.properties, list_instance, new_list);
            }
            self.frame.kept.clear();
            for old_r in untouched_rows {
                let len = (old_r.end - old_r.start) as usize;
                if len > 1 {
                    let start = old_r.start as usize + 1;
                    let lists = self.frame.instances[old_r.start as usize..old_r.end as usize]
                        .iter()
                        .any(|i| i.kind == 16);
                    self.frame.kept.push(Kept {
                        start,
                        from: start,
                        count: len - 1,
                        lists,
                    });
                }
            }
            if follows {
                self.frame.moved.put_places(slot, None, moved_places);
            } else {
                self.frame.moved.replace(slot);
            }
            let edited_in_place = self
                .frame
                .is_edited_in_place(&self.document.constants, new_list)?;
            if let Some(list) = self.frame.lists.get_mut(&list_id) {
                record_list_edit(list, current, new_list, in_place_list, touched, edited_in_place);
            }
            self.frame.changed = Some(dirty);
            self.frame.altered = None;
            self.frame.rearranged = None;
            self.frame.reused.clear();
            self.frame.local_plan = None;
            self.next_identity = new_next_identity;
            self.identities.set(recycled_ids);
            if !self.projecting {
                self.frame.effects.clear();
                self.frame.animation_ms = 0;
            }
            self.slot_revisions[slot.0 as usize] = revision;
            self.revision = revision;
            return Ok(true);
        }

        let mut remaining = crate::values::STRING_BYTES;
        let mut can_diff = true;
        let mut in_place_dirty: Vec<u32> = Vec::new();
        let mut raw_altered: Vec<u32> = Vec::new();
        let mut in_place_row = vec![false; patched_rows.len()];

        for (r_idx, ((_, old_r), new_r)) in patched_rows.iter().zip(&new_ranges).enumerate() {
            if same_shape[r_idx] {
                let old_span = prop_span(&self.frame.instances, old_r);
                let new_span = prop_span(&self.frame.instances, new_r);
                let old_free = old_span.is_empty()
                    || self.frame.dependencies.within(old_span).is_empty();
                let new_free = new_span.is_empty()
                    || self.frame.dependencies.within(new_span).is_empty();
                if old_free && new_free {
                    overwrite_same_shape_row(
                        &mut self.frame,
                        &self.document.constants,
                        old_r,
                        new_r,
                        &mut remaining,
                        &mut in_place_dirty,
                    );
                    in_place_row[r_idx] = true;
                    continue;
                }
            }
            let new_len_r = (new_r.end - new_r.start) as usize;
            let values = self.values();
            for off in 0..new_len_r {
                let new_i = &self.frame.instances[new_r.start as usize + off];
                if new_i.identity.0 >= old_next_identity {
                    continue;
                }
                let Some(old_i) = self.frame.instances[old_r.start as usize..old_r.end as usize]
                    .iter()
                    .find(|o| o.identity == new_i.identity)
                else {
                    can_diff = false;
                    raw_altered.push(new_r.start + off as u32);
                    continue;
                };
                if old_i.node != new_i.node
                    || old_i.kind != new_i.kind
                    || old_i.properties.count != new_i.properties.count
                {
                    can_diff = false;
                    raw_altered.push(new_r.start + off as u32);
                    continue;
                }
                if new_i.properties.count == 0 {
                    continue;
                }
                let (Some(a), Some(b)) = (
                    new_i.properties.slice(&self.frame.properties),
                    old_i.properties.slice(&self.frame.properties),
                ) else {
                    can_diff = false;
                    raw_altered.push(new_r.start + off as u32);
                    continue;
                };
                if !a
                    .iter()
                    .zip(b)
                    .all(|(x, y)| changes::same_property(values, x, y, &mut remaining))
                {
                    raw_altered.push(new_r.start + off as u32);
                }
            }
        }

        let mut order: Vec<Range<u32>> = Vec::with_capacity(patched_rows.len() * 2 + 1);
        let mut cursor = 0u32;
        for (r_idx, ((_, old_r), new_r)) in patched_rows.iter().zip(&new_ranges).enumerate() {
            if in_place_row[r_idx] {
                continue;
            }
            if cursor < old_r.start {
                push_order(&mut order, cursor..old_r.start, old_count as u32);
            }
            push_order(&mut order, new_r.clone(), old_count as u32);
            cursor = old_r.end;
        }
        if cursor < old_count as u32 {
            push_order(&mut order, cursor..old_count as u32, old_count as u32);
        }

        let new_count: usize = order.iter().map(|r| (r.end - r.start) as usize).sum();
        let moved_map = self.frame.arrange(&order, new_count);
        if !in_place_list
            && let Some(new_list_inst) = moved_map.place(list_instance)
        {
            update_list_prop(&self.frame.instances, &mut self.frame.properties, new_list_inst, new_list);
        }

        self.frame.kept.clear();
        for old_r in untouched_rows {
            let len = (old_r.end - old_r.start) as usize;
            if len > 1
                && let Some(new_start) = moved_map.place(old_r.start)
            {
                let start = new_start as usize + 1;
                let lists = self.frame.instances[new_start as usize..new_start as usize + len]
                    .iter()
                    .any(|i| i.kind == 16);
                self.frame.kept.push(Kept {
                    start,
                    from: old_r.start as usize + 1,
                    count: len - 1,
                    lists,
                });
            }
        }

        if follows {
            self.frame.moved.put_places(slot, None, moved_places);
        } else {
            self.frame.moved.replace(slot);
        }
        let edited_in_place = self
            .frame
            .is_edited_in_place(&self.document.constants, new_list)?;
        if let Some(list) = self.frame.lists.get_mut(&list_id) {
            record_list_edit(list, current, new_list, in_place_list, touched, edited_in_place);
        }

        let mut mapped_dirty: Vec<u32> = in_place_dirty
            .into_iter()
            .chain(raw_altered)
            .filter_map(|idx| moved_map.place(idx))
            .collect();
        mapped_dirty.sort_unstable();
        mapped_dirty.dedup();

        self.frame.rearranged = Some(Rearranged {
            before: old_count as u32,
            order,
            lists: vec![list_id],
            dirty: mapped_dirty.clone(),
            reused_in_fresh: true,
            from_list_ops: true,
        });
        self.frame.reused.clear();
        self.frame.local_plan = None;
        self.frame.changed = None;
        self.frame.altered = if can_diff { Some(mapped_dirty) } else { None };
        self.next_identity = new_next_identity;
        self.identities.set(recycled_ids);
        if !self.projecting {
            self.frame.effects.clear();
            self.frame.animation_ms = 0;
        }
        self.slot_revisions[slot.0 as usize] = revision;
        self.revision = revision;
        Ok(true)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::layout::box_model::Size;
    use crate::layout::engine::TextAnswer;
    use crate::layout::page::{PageLayout, TextHost, TextItem};
    use crate::layout::tree::Kind;

    struct Cells;
    impl TextHost for Cells {
        fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
            TextAnswer {
                size: Size {
                    width: item.text.len() as f64 * 8.0,
                    height: 16.0,
                },
                reusable: true,
            }
        }
        fn image(&mut self, _: &str) -> Size {
            Size::default()
        }
    }

    fn dump_session(session: &Session<'_>) -> Vec<(InstanceId, NodeId, u8, Option<u32>, Option<u32>, Vec<(u16, String)>)> {
        let values = session.values();
        session
            .instances()
            .iter()
            .map(|i| {
                let props = i
                    .properties
                    .slice(session.properties())
                    .unwrap()
                    .iter()
                    .map(|p| {
                        let rendered = match p.value {
                            Value::String(s) => format!("S:{:?}", values.string(s).unwrap()),
                            Value::List(range) => format!("L:{}", range.count),
                            other => format!("{other:?}"),
                        };
                        (p.key, rendered)
                    })
                    .collect();
                (i.identity, i.node, i.kind, i.parent, i.row_index, props)
            })
            .collect()
    }

    fn list_doc(cross_row: bool) -> Document<'static> {
        use crate::binary::{Constants, StateSlot};
        use crate::document::{Instruction, Program};
        let r = |start: u32, count: u32| TableRange { start, count };
        let constants = Constants::from_strings(vec![
            "items", "id", "text", "flag", "group", "badge", "day",
        ]);
        let mut instructions = Vec::new();
        let mut expressions = Vec::new();
        let mut push_expr = |code: Vec<Instruction>| -> ExprId {
            let start = instructions.len() as u32;
            let len = code.len() as u32;
            instructions.extend(code);
            let id = ExprId(expressions.len() as u32);
            expressions.push(r(start, len));
            id
        };
        let e_items = push_expr(vec![Instruction::Slot(SlotId(0))]);
        let e_key = push_expr(vec![Instruction::Local(0), Instruction::Field(StringId(1))]);
        let e_text = push_expr(vec![Instruction::Local(0), Instruction::Field(StringId(2))]);
        let e_flag = push_expr(vec![Instruction::Local(0), Instruction::Field(StringId(3))]);
        let e_cross = push_expr(vec![
            Instruction::Local(1),
            Instruction::JumpIfFalse(12),
            Instruction::Local(0),
            Instruction::Field(StringId(4)),
            Instruction::Slot(SlotId(0)),
            Instruction::Local(1),
            Instruction::Push(Value::Int(1)),
            Instruction::Binary(1),
            Instruction::Index,
            Instruction::Field(StringId(4)),
            Instruction::Binary(1),
            Instruction::Jump(13),
            Instruction::Push(Value::Bool(true)),
        ]);

        let mut properties = Vec::new();
        let mut children = Vec::new();
        let mut nodes = Vec::new();
        let mut add_node = |kind: u8, locals: u8, props: &[Property], kids: &[NodeId]| -> NodeId {
            let p_start = properties.len() as u32;
            properties.extend_from_slice(props);
            let c_start = children.len() as u32;
            children.extend_from_slice(kids);
            let id = NodeId(nodes.len() as u32);
            nodes.push(Node {
                kind,
                locals,
                properties: r(p_start, props.len() as u32),
                children: r(c_start, kids.len() as u32),
            });
            id
        };
        let text_node = add_node(
            4,
            2,
            &[Property { key: 26, value: PropertyValue::Expression(e_text) }],
            &[],
        );
        let badge_text = add_node(
            4,
            2,
            &[Property { key: 26, value: PropertyValue::Constant(Value::String(StringId(5))) }],
            &[],
        );
        let cond_badge = add_node(
            15,
            2,
            &[Property { key: 38, value: PropertyValue::Expression(e_flag) }],
            &[badge_text],
        );
        let mut row_kids = vec![text_node, cond_badge];
        if cross_row {
            let day_text = add_node(
                4,
                2,
                &[Property { key: 26, value: PropertyValue::Constant(Value::String(StringId(6))) }],
                &[],
            );
            let cond_day = add_node(
                15,
                2,
                &[Property { key: 38, value: PropertyValue::Expression(e_cross) }],
                &[day_text],
            );
            row_kids.push(cond_day);
        }
        let row_box = add_node(
            1,
            2,
            &[Property { key: 11, value: PropertyValue::Constant(Value::Int(40)) }],
            &row_kids,
        );
        let foreach = add_node(
            16,
            0,
            &[
                Property { key: 39, value: PropertyValue::Expression(e_items) },
                Property { key: 40, value: PropertyValue::Expression(e_key) },
            ],
            &[row_box],
        );
        let list = add_node(13, 0, &[], &[foreach]);
        let scroll = add_node(12, 0, &[], &[list]);

        Document {
            title: StringId(0),
            slots: vec![StateSlot {
                name: StringId(0),
                initial: Value::Null,
            }],
            functions: Vec::new(),
            constants,
            program: Program {
                expressions,
                instructions,
                ..Default::default()
            },
            tree: NodeTable {
                nodes,
                children,
                properties,
            },
            sources: Vec::new(),
            handlers: Vec::new(),
            root: scroll,
            meta: Default::default(),
        }
    }

    fn run_equivalence(cross_row: bool) {
        let viewport = Size { width: 300.0, height: 240.0 };
        let count = 60usize;
        let labels: Vec<String> = (0..count).map(|i| format!("row-{i}")).collect();
        let initial_records: Vec<[(&str, Input<'_>); 4]> = (0..count)
            .map(|i| {
                [
                    ("id", Input::Int(i as i64)),
                    ("text", Input::Text(&labels[i])),
                    ("flag", Input::Bool(i % 2 == 0)),
                    ("group", Input::Int((i / 5) as i64)),
                ]
            })
            .collect();
        let initial_inputs: Vec<Input<'_>> = initial_records
            .iter()
            .map(|fields| Input::Record(fields))
            .collect();
        let initial = [(SlotId(0), Input::List(&initial_inputs))];
        let mut fast = Session::open_with_host(list_doc(cross_row), Trust::App, &initial, &[]).unwrap();
        let mut full = Session::open_with_host(list_doc(cross_row), Trust::App, &initial, &[]).unwrap();
        let mut fast_page = PageLayout::default();
        let mut full_page = PageLayout::default();
        fast_page.layout.scale = 2.0;
        full_page.layout.scale = 2.0;
        fast_page.show(&mut fast, &mut Cells, viewport).unwrap();
        full_page.show(&mut full, &mut Cells, viewport).unwrap();

        let mut seed = if cross_row { 0xabcd_ef01_2345_6789_u64 } else { 0x1234_5678_9abc_def0_u64 };
        let mut next = || {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };

        for step in 0..80 {
            let mode = next() % 5;
            match mode {
                0 | 1 => {
                    let i1 = if mode == 0 {
                        (next() as usize) % 12
                    } else {
                        count - 15 + ((next() as usize) % 15)
                    };
                    let i2 = (i1 + 2).min(count - 1);
                    let text1 = format!("msg-{step}-{i1}");
                    let text2 = format!("alt-{step}-{i2}");
                    let fields1 = [
                        ("text", Input::Text(&text1)),
                        ("flag", Input::Bool(step % 2 == 0)),
                        ("group", Input::Int(((i1 / 5) + usize::from(step % 7 == 0)) as i64)),
                    ];
                    let fields2 = [
                        ("text", Input::Text(&text2)),
                        ("flag", Input::Bool(step % 3 == 0)),
                    ];
                    let ops = [
                        ListOp::Patch { key: Input::Int(i1 as i64), fields: &fields1, at: Some(i1) },
                        ListOp::Patch { key: Input::Int(i2 as i64), fields: &fields2, at: Some(i2) },
                    ];
                    let ev = Event::ListOps { slot: SlotId(0), field: None, generation: None, ops: &ops };
                    fast.step(&[ev.clone()]).unwrap();
                    full.step(&[ev, Event::Refresh]).unwrap();
                }
                2 => {
                    let i = (next() as usize) % 12;
                    let title = format!("splice-{step}");
                    let fields = [
                        ("id", Input::Int(i as i64)),
                        ("text", Input::Text(&title)),
                        ("flag", Input::Bool(step % 2 == 1)),
                        ("group", Input::Int((i / 5) as i64)),
                    ];
                    let recs = [Input::Record(&fields)];
                    let ops = [ListOp::Splice { at: i, count: 1, records: &recs }];
                    let ev = Event::ListOps { slot: SlotId(0), field: None, generation: None, ops: &ops };
                    fast.step(&[ev.clone()]).unwrap();
                    full.step(&[ev, Event::Refresh]).unwrap();
                }
                3 => {
                    let i = (next() as usize) % 10;
                    let title = format!("update-{step}");
                    let fields = [
                        ("id", Input::Int(i as i64)),
                        ("text", Input::Text(&title)),
                        ("flag", Input::Bool(step % 3 == 1)),
                        ("group", Input::Int((i / 5) as i64)),
                    ];
                    let ops = [ListOp::Update { key: Input::Int(i as i64), record: Input::Record(&fields), at: Some(i) }];
                    let ev = Event::ListOps { slot: SlotId(0), field: None, generation: None, ops: &ops };
                    fast.step(&[ev.clone()]).unwrap();
                    full.step(&[ev, Event::Refresh]).unwrap();
                }
                _ => {
                    let scroll_of = |page: &PageLayout, session: &Session<'_>| {
                        (0..session.instances().len())
                            .map(|at| page.element(at).unwrap())
                            .find(|&e| page.layout.tree.n(e).kind == Kind::Scroll)
                            .unwrap()
                    };
                    let delta = if step % 2 == 0 { 120.0 } else { -60.0 };
                    let fs = scroll_of(&fast_page, &fast);
                    let us = scroll_of(&full_page, &full);
                    fast_page.follow_scroll(fs, delta);
                    full_page.follow_scroll(us, delta);
                }
            }
            fast_page.show(&mut fast, &mut Cells, viewport).unwrap();
            full_page.show(&mut full, &mut Cells, viewport).unwrap();
            assert_eq!(dump_session(&fast), dump_session(&full), "cross_row={cross_row} step {step} mode {mode}");
            let frames = |page: &PageLayout, session: &Session<'_>| -> Vec<_> {
                (0..session.instances().len())
                    .map(|at| page.layout.tree.n(page.element(at).unwrap()).frame)
                    .collect()
            };
            assert_eq!(frames(&fast_page, &fast), frames(&full_page, &full), "frames cross_row={cross_row} step {step} mode {mode}");
        }
    }

    #[test]
    fn in_place_list_ops_match_full_rebuild_across_patches_splices_and_scrolls() {
        run_equivalence(false);
        run_equivalence(true);
    }

    #[test]
    fn young_gen_in_place_mutation_survives_sweep_and_handles_rollback() {
        let viewport = Size { width: 300.0, height: 240.0 };
        let labels: Vec<String> = (0..40).map(|i| format!("row-{i}")).collect();
        let initial_records: Vec<[(&str, Input<'_>); 4]> = (0..40)
            .map(|i| {
                [
                    ("id", Input::Int(i as i64)),
                    ("text", Input::Text(&labels[i])),
                    ("flag", Input::Bool(i % 2 == 0)),
                    ("group", Input::Int((i / 5) as i64)),
                ]
            })
            .collect();
        let initial_inputs: Vec<Input<'_>> = initial_records
            .iter()
            .map(|fields| Input::Record(fields))
            .collect();
        let initial = [(SlotId(0), Input::List(&initial_inputs))];
        let mut fast = Session::open_with_host(list_doc(false), Trust::App, &initial, &[]).unwrap();
        let mut full = Session::open_with_host(list_doc(false), Trust::App, &initial, &[]).unwrap();
        let mut fast_page = PageLayout::default();
        let mut full_page = PageLayout::default();
        fast_page.show(&mut fast, &mut Cells, viewport).unwrap();
        full_page.show(&mut full, &mut Cells, viewport).unwrap();

        let p1 = [ListOp::Patch {
            key: Input::Int(1),
            fields: &[("text", Input::Text("first-edit"))],
            at: Some(1),
        }];
        let ev1 = Event::ListOps { slot: SlotId(0), field: None, generation: None, ops: &p1 };
        fast.step(&[ev1.clone()]).unwrap();
        full.step(&[ev1, Event::Refresh]).unwrap();
        fast_page.show(&mut fast, &mut Cells, viewport).unwrap();
        full_page.show(&mut full, &mut Cells, viewport).unwrap();
        let young_list = fast.frame.slots[0];

        let p2 = [ListOp::Patch {
            key: Input::Int(2),
            fields: &[("text", Input::Text("second-edit"))],
            at: Some(2),
        }];
        let ev2 = Event::ListOps { slot: SlotId(0), field: None, generation: None, ops: &p2 };
        fast.step(&[ev2.clone()]).unwrap();
        full.step(&[ev2, Event::Refresh]).unwrap();
        assert_eq!(fast.frame.slots[0], young_list);
        fast_page.show(&mut fast, &mut Cells, viewport).unwrap();
        full_page.show(&mut full, &mut Cells, viewport).unwrap();
        assert_eq!(dump_session(&fast), dump_session(&full));

        let rev_before = fast.revision();
        let cancel_ops = [
            ListOp::Patch {
                key: Input::Int(2),
                fields: &[("text", Input::Text("temporary"))],
                at: Some(2),
            },
            ListOp::Patch {
                key: Input::Int(2),
                fields: &[("text", Input::Text("second-edit"))],
                at: Some(2),
            },
        ];
        fast.step(&[Event::ListOps {
            slot: SlotId(0),
            field: None,
            generation: None,
            ops: &cancel_ops,
        }])
        .unwrap();
        assert_eq!(fast.revision(), rev_before);
        assert_eq!(dump_session(&fast), dump_session(&full));

        let key_change_ops = [
            ListOp::Patch {
                key: Input::Int(0),
                fields: &[("text", Input::Text("before-fallback"))],
                at: Some(0),
            },
            ListOp::Patch {
                key: Input::Int(1),
                fields: &[("id", Input::Int(999))],
                at: Some(1),
            },
        ];
        let ev_fb = Event::ListOps {
            slot: SlotId(0),
            field: None,
            generation: None,
            ops: &key_change_ops,
        };
        fast.step(&[ev_fb.clone()]).unwrap();
        full.step(&[ev_fb, Event::Refresh]).unwrap();
        fast_page.show(&mut fast, &mut Cells, viewport).unwrap();
        full_page.show(&mut full, &mut Cells, viewport).unwrap();
        assert_eq!(dump_session(&fast), dump_session(&full));
    }
}
