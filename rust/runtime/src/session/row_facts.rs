use super::*;
use crate::document::Instruction;

const SECTION: u16 = 198;
const STICKY: u16 = 136;
const CONDITION: u16 = 38;
const KEY: u16 = 40;
const ROW_HEIGHT: u16 = 290;
const TEMPLATE_DEPTH: usize = 128;

#[derive(Debug, Default, PartialEq)]
pub struct RowFacts {
    pub keys: Vec<u64>,
    pub sections: Vec<usize>,
    pub heights: Vec<f64>,
    pub sticky: Vec<usize>,
    pub sticky_nodes: Vec<u32>,
    pub fixed: bool,
    pub linked: bool,
}

impl RowFacts {
    fn follow(&mut self, edit: Edit, news: Self) -> bool {
        let old = edit.start..edit.old_end;
        let moved = edit.old_end != edit.new_end;
        let through = (edit.old_end + 1).min(self.keys.len());
        let (kept, grown) = (self.keys.len() - through, news.keys.len());
        let mut changed = moved
            || self.keys[old.start..through] != news.keys
            || !self.heights.is_empty() && self.heights[old.start..through] != news.heights;
        for (known, news) in [(&mut self.sections, &news.sections), (&mut self.sticky, &news.sticky)] {
            let from = known.partition_point(|&row| row < old.start);
            let to = known.partition_point(|&row| row < through);
            changed |= known[from..to] != news[..];
            if moved {
                for row in &mut known[to..] {
                    *row = *row - through + old.start + grown;
                }
            }
            if known[from..to] != news[..] {
                known.splice(from..to, news.iter().copied());
            }
        }
        self.keys.splice(old.start..through, news.keys);
        if !self.heights.is_empty() || !news.heights.is_empty() {
            self.heights.splice(old.start..through, news.heights);
        }
        debug_assert_eq!(self.keys.len(), old.start + grown + kept);
        changed |= self.fixed != (self.fixed || news.fixed);
        self.fixed |= news.fixed;
        self.linked = news.linked;
        changed
    }
}

#[derive(Clone, Copy)]
enum FastExpr {
    Const(Value),
    Item,
    Ordinal,
    ItemField(StringId, ExprId),
    ItemFieldEq {
        field: StringId,
        expected: Value,
        equal: bool,
        expr: ExprId,
    },
    PrevFieldNeq {
        slot: SlotId,
        field: StringId,
        expr: ExprId,
    },
    General(PropertyValue),
}

impl FastExpr {
    fn classify(doc: &Document<'_>, item_local: Option<u8>, value: PropertyValue) -> Self {
        match value {
            PropertyValue::Constant(v) => Self::Const(v),
            PropertyValue::Expression(expr) => {
                let Some(item_local) = item_local else {
                    return Self::General(value);
                };
                let Some(code) = doc
                    .program
                    .expressions
                    .get(expr.0 as usize)
                    .and_then(|r| r.slice(&doc.program.instructions))
                else {
                    return Self::General(value);
                };
                let ord_local = item_local.checked_add(1);
                match code {
                    [Instruction::Local(slot)] if *slot == item_local => Self::Item,
                    [Instruction::Local(slot)] if Some(*slot) == ord_local => Self::Ordinal,
                    [Instruction::Local(slot), Instruction::Field(field)]
                        if *slot == item_local =>
                    {
                        Self::ItemField(*field, expr)
                    }
                    [
                        Instruction::Local(slot),
                        Instruction::Field(field),
                        Instruction::Push(expected),
                        Instruction::Binary(op @ (5 | 6)),
                    ] if *slot == item_local => Self::ItemFieldEq {
                        field: *field,
                        expected: *expected,
                        equal: *op == 5,
                        expr,
                    },
                    [
                        Instruction::Push(expected),
                        Instruction::Local(slot),
                        Instruction::Field(field),
                        Instruction::Binary(op @ (5 | 6)),
                    ] if *slot == item_local => Self::ItemFieldEq {
                        field: *field,
                        expected: *expected,
                        equal: *op == 5,
                        expr,
                    },
                    [
                        Instruction::Local(o1),
                        Instruction::Push(Value::Int(0)),
                        Instruction::Binary(5),
                        Instruction::ShortCircuit(12, 13),
                        Instruction::Local(m1),
                        Instruction::Field(f1),
                        Instruction::Slot(slot),
                        Instruction::Local(o2),
                        Instruction::Push(Value::Int(1)),
                        Instruction::Binary(1),
                        Instruction::Index,
                        Instruction::Field(f2),
                        Instruction::Binary(6),
                    ] if Some(*o1) == ord_local
                        && Some(*o2) == ord_local
                        && *m1 == item_local
                        && *f1 == *f2 =>
                    {
                        Self::PrevFieldNeq {
                            slot: *slot,
                            field: *f1,
                            expr,
                        }
                    }
                    _ => Self::General(value),
                }
            }
            _ => Self::General(value),
        }
    }

    fn needs_scope(self) -> bool {
        matches!(self, Self::General(_))
    }

    fn ties(self) -> Ties {
        match self {
            Self::Ordinal => Ties { place: true, ..Ties::default() },
            Self::PrevFieldNeq { slot, .. } => Ties { before: Some(slot), ..Ties::default() },
            Self::General(_) => Ties { free: true, ..Ties::default() },
            _ => Ties::default(),
        }
    }
}

#[derive(Clone, Copy, Default)]
struct Ties {
    free: bool,
    place: bool,
    before: Option<SlotId>,
}

impl Ties {
    fn add(&mut self, expr: FastExpr) {
        let more = expr.ties();
        self.free |= more.free || matches!((self.before, more.before), (Some(a), Some(b)) if a != b);
        self.place |= more.place;
        self.before = self.before.or(more.before);
    }
}

enum HeaderStep {
    Skip,
    If {
        cond: FastExpr,
        then_step: Option<u32>,
        else_step: Option<u32>,
    },
    Group {
        children: Range<usize>,
    },
    Let {
        locals: u8,
        props: TableRange,
        children: Range<usize>,
    },
    Leaf {
        sticky: Option<FastExpr>,
        section: Option<FastExpr>,
    },
}

struct HeaderPlan {
    steps: Vec<HeaderStep>,
    links: Vec<u32>,
    roots: Range<usize>,
    has_headed: bool,
    needs_scope: bool,
    ties: Ties,
}

impl HeaderPlan {
    fn compile(doc: &Document<'_>, children: &[NodeId], item_local: Option<u8>) -> Result<Self> {
        let mut plan = Self {
            steps: Vec::new(),
            links: Vec::new(),
            roots: 0..0,
            has_headed: false,
            needs_scope: false,
            ties: Ties::default(),
        };
        let mut root_ids = Vec::with_capacity(children.len());
        let mut any = false;
        for &child in children {
            let (step, headed) = plan.compile_node(doc, child, item_local, 0)?;
            root_ids.push(step);
            any |= headed;
        }
        let start = plan.links.len();
        plan.links.extend(root_ids);
        plan.roots = start..plan.links.len();
        plan.has_headed = any;
        Ok(plan)
    }

    fn compile_node(
        &mut self,
        doc: &Document<'_>,
        id: NodeId,
        item_local: Option<u8>,
        depth: usize,
    ) -> Result<(u32, bool)> {
        if depth > TEMPLATE_DEPTH {
            return Err(Error::Limit("element depth"));
        }
        let node = doc.tree.node(id).ok_or(Error::InvalidReference)?;
        match node.kind {
            15 => {
                let children = node
                    .children
                    .slice(&doc.tree.children)
                    .ok_or(Error::InvalidReference)?;
                let mut child_steps = Vec::with_capacity(children.len());
                let mut headed = false;
                for &child in children {
                    let (step, child_headed) =
                        self.compile_node(doc, child, item_local, depth + 1)?;
                    child_steps.push(step);
                    headed |= child_headed;
                }
                if !headed {
                    let idx = self.steps.len() as u32;
                    self.steps.push(HeaderStep::Skip);
                    return Ok((idx, false));
                }
                let cond_prop = property(doc, node, CONDITION).ok_or(Error::InvalidReference)?;
                let cond = FastExpr::classify(doc, item_local, cond_prop);
                self.needs_scope |= cond.needs_scope();
                self.ties.add(cond);
                let idx = self.steps.len() as u32;
                self.steps.push(HeaderStep::If {
                    cond,
                    then_step: child_steps.first().copied(),
                    else_step: child_steps.get(1).copied(),
                });
                Ok((idx, true))
            }
            19 | 28 => {
                let children = node
                    .children
                    .slice(&doc.tree.children)
                    .ok_or(Error::InvalidReference)?;
                let next_local = if node.kind == 28 { None } else { item_local };
                let mut child_steps = Vec::with_capacity(children.len());
                let mut headed = false;
                for &child in children {
                    let (step, child_headed) =
                        self.compile_node(doc, child, next_local, depth + 1)?;
                    child_steps.push(step);
                    headed |= child_headed;
                }
                if !headed {
                    let idx = self.steps.len() as u32;
                    self.steps.push(HeaderStep::Skip);
                    return Ok((idx, false));
                }
                let start = self.links.len();
                self.links.extend(child_steps);
                let range = start..self.links.len();
                let idx = self.steps.len() as u32;
                if node.kind == 28 {
                    self.needs_scope = true;
                    self.ties.free = true;
                    self.steps.push(HeaderStep::Let {
                        locals: node.locals,
                        props: node.properties,
                        children: range,
                    });
                } else {
                    self.steps.push(HeaderStep::Group { children: range });
                }
                Ok((idx, true))
            }
            _ => {
                let sticky =
                    property(doc, node, STICKY).map(|v| FastExpr::classify(doc, item_local, v));
                let section =
                    property(doc, node, SECTION).map(|v| FastExpr::classify(doc, item_local, v));
                if sticky.is_none() && section.is_none() {
                    let idx = self.steps.len() as u32;
                    self.steps.push(HeaderStep::Skip);
                    return Ok((idx, false));
                }
                self.needs_scope |= sticky.is_some_and(FastExpr::needs_scope)
                    || section.is_some_and(FastExpr::needs_scope);
                for expr in [sticky, section].into_iter().flatten() {
                    self.ties.add(expr);
                }
                let idx = self.steps.len() as u32;
                self.steps.push(HeaderStep::Leaf { sticky, section });
                Ok((idx, true))
            }
        }
    }
}

fn property(doc: &Document<'_>, node: &Node, key: u16) -> Option<PropertyValue> {
    let props = node.properties.slice(&doc.tree.properties)?;
    props.iter().rev().find(|p| p.key == key).map(|p| p.value)
}

fn sticky_nodes(
    doc: &Document<'_>,
    values: Values<'_>,
    id: NodeId,
    nodes: &mut Vec<u32>,
    depth: usize,
) -> Result<bool> {
    if depth > TEMPLATE_DEPTH {
        return Err(Error::Limit("element depth"));
    }
    let node = doc.tree.node(id).ok_or(Error::InvalidReference)?;
    if !matches!(node.kind, 15 | 19 | 28) {
        let found = property(doc, node, STICKY);
        if let Some(value) = found {
            let never = matches!(value, PropertyValue::Constant(v) if !values.truth(v)?);
            if !never {
                nodes.push(id.0);
            }
        }
        return Ok(found.is_some());
    }
    let children = node
        .children
        .slice(&doc.tree.children)
        .ok_or(Error::InvalidReference)?;
    let mut found = false;
    for &child in children {
        found |= sticky_nodes(doc, values, child, nodes, depth + 1)?;
    }
    Ok(found)
}

struct RowCursor<'a> {
    node_locals: usize,
    index: u32,
    item: Value,
    scope: &'a mut Vec<Value>,
    scope_ready: bool,
    saved_outer: &'a mut Vec<Value>,
}

impl RowCursor<'_> {
    #[inline]
    fn ensure_scope(&mut self) {
        if !self.scope_ready {
            self.scope.resize(self.node_locals, Value::Null);
            self.scope
                .extend_from_slice(&[self.item, Value::Int(i64::from(self.index))]);
            self.scope_ready = true;
        }
    }
}

impl Turn<'_, '_> {
    pub(super) fn resolved(&mut self, value: PropertyValue, scope: &[Value]) -> Result<Value> {
        match value {
            PropertyValue::Constant(value) => Ok(value),
            PropertyValue::Expression(expr) => self.eval(expr, scope),
            PropertyValue::Binding(slot) => self
                .state
                .slots
                .get(slot.0 as usize)
                .copied()
                .ok_or(Error::InvalidReference),
            PropertyValue::Action(_) => Ok(Value::Null),
        }
    }

    #[inline]
    fn fast_equal(&mut self, base_cost: usize, a: Value, b: Value) -> Result<bool> {
        let expr_limit = if self.trust == Trust::App {
            4_000_000
        } else {
            100_000
        };
        match (a, b) {
            (Value::String(x), Value::String(y)) => {
                if x == y {
                    let len = self.values().string(x)?.len();
                    let cost = base_cost.saturating_add((len >> 5) * 2);
                    if cost > expr_limit {
                        return Err(Error::Limit("instruction limit"));
                    }
                    self.budget.charge(cost)?;
                    Ok(true)
                } else {
                    let (extra, decided) = {
                        let v = self.values();
                        let (xs, ys) = (v.string(x)?, v.string(y)?);
                        let extra = (xs.len() >> 5) + (ys.len() >> 5);
                        let decided = if same_bytes(xs.as_bytes(), ys.as_bytes()) {
                            Some(true)
                        } else if xs.is_ascii() && ys.is_ascii() {
                            Some(false)
                        } else {
                            None
                        };
                        (extra, decided)
                    };
                    let cost = base_cost.saturating_add(extra);
                    if cost > expr_limit {
                        return Err(Error::Limit("instruction limit"));
                    }
                    self.budget.charge(cost)?;
                    match decided {
                        Some(eq) => Ok(eq),
                        None => self.values().equivalent(a, b),
                    }
                }
            }
            (Value::Int(x), Value::Int(y)) => {
                self.budget.charge(base_cost)?;
                Ok(x == y)
            }
            (Value::Bool(x), Value::Bool(y)) => {
                self.budget.charge(base_cost)?;
                Ok(x == y)
            }
            (Value::Null, Value::Null) => {
                self.budget.charge(base_cost)?;
                Ok(true)
            }
            _ => {
                let extra = self.fast_value_cost(a)? + self.fast_value_cost(b)?;
                let cost = base_cost.saturating_add(extra);
                if cost > expr_limit {
                    return Err(Error::Limit("instruction limit"));
                }
                self.budget.charge(cost)?;
                self.values().equivalent(a, b)
            }
        }
    }

    #[inline]
    fn eval_fast(&mut self, expr: FastExpr, row: &mut RowCursor<'_>) -> Result<Value> {
        match expr {
            FastExpr::Const(v) => Ok(v),
            FastExpr::Item => {
                self.budget.charge(1)?;
                Ok(row.item)
            }
            FastExpr::Ordinal => {
                self.budget.charge(1)?;
                Ok(Value::Int(i64::from(row.index)))
            }
            FastExpr::ItemField(field, fallback) => {
                if let Value::Record(rec_id) = row.item {
                    self.budget.charge(2)?;
                    return self.state.arena.lookup_record_field(
                        &self.doc.constants,
                        rec_id,
                        field,
                    );
                }
                row.ensure_scope();
                self.eval(fallback, row.scope)
            }
            FastExpr::ItemFieldEq {
                field,
                expected,
                equal,
                expr,
            } => {
                if let Value::Record(rec_id) = row.item {
                    let val =
                        self.state
                            .arena
                            .lookup_record_field(&self.doc.constants, rec_id, field)?;
                    let eq = self.fast_equal(4, val, expected)?;
                    return Ok(Value::Bool(if equal { eq } else { !eq }));
                }
                row.ensure_scope();
                self.eval(expr, row.scope)
            }
            FastExpr::PrevFieldNeq { slot, field, expr } => {
                if row.index == 0 {
                    self.budget.charge(4)?;
                    return Ok(Value::Bool(true));
                }
                let list_val = *self
                    .state
                    .slots
                    .get(slot.0 as usize)
                    .ok_or(Error::InvalidReference)?;
                if let (Value::Record(cur_rec), Value::List(list_range)) = (row.item, list_val)
                    && let Some(&Value::Record(prev_rec)) = self
                        .values()
                        .list(list_range)?
                        .get((row.index - 1) as usize)
                {
                    let cur = self.state.arena.lookup_record_field(
                        &self.doc.constants,
                        cur_rec,
                        field,
                    )?;
                    let prev = self.state.arena.lookup_record_field(
                        &self.doc.constants,
                        prev_rec,
                        field,
                    )?;
                    let eq = self.fast_equal(13, cur, prev)?;
                    return Ok(Value::Bool(!eq));
                }
                row.ensure_scope();
                self.eval(expr, row.scope)
            }
            FastExpr::General(prop) => {
                row.ensure_scope();
                self.resolved(prop, row.scope)
            }
        }
    }

    #[inline]
    fn fast_value_cost(&self, value: Value) -> Result<usize> {
        let v = self.values();
        Ok(match value {
            Value::List(items) => (items.count as usize) >> 4,
            Value::Record(id) => v.record(id)?.0.len() >> 4,
            Value::String(id) => v.string(id)?.len() >> 5,
            Value::Spans(id) => {
                let spans = v.spans(id)?;
                if spans.plain {
                    usize::from(!v.string(spans.text)?.is_empty()) >> 4
                } else {
                    spans.runs.len() >> 4
                }
            }
            _ => 0,
        })
    }

    fn run_header_step(
        &mut self,
        plan: &HeaderPlan,
        step_idx: u32,
        row: &mut RowCursor<'_>,
        found: &mut Header,
    ) -> Result<()> {
        self.budget.charge(1)?;
        match &plan.steps[step_idx as usize] {
            HeaderStep::Skip => Ok(()),
            HeaderStep::If {
                cond,
                then_step,
                else_step,
            } => {
                let value = self.eval_fast(*cond, row)?;
                let target = if self.values().truth(value)? {
                    *then_step
                } else {
                    *else_step
                };
                if let Some(child) = target {
                    self.run_header_step(plan, child, row, found)?;
                }
                Ok(())
            }
            HeaderStep::Group { children } => {
                self.run_header_children(plan, children.clone(), row, found)
            }
            HeaderStep::Let {
                locals,
                props,
                children,
            } => {
                row.ensure_scope();
                let base = row.scope.len();
                let keep = *locals as usize;
                let saved_start = row.saved_outer.len();
                if keep < base {
                    row.saved_outer.extend_from_slice(&row.scope[keep..]);
                }
                row.scope.resize(keep, Value::Null);
                let props = props
                    .slice(&self.doc.tree.properties)
                    .ok_or(Error::InvalidReference)?;
                for prop in props {
                    let value = self.resolved(prop.value, row.scope)?;
                    row.scope.push(value);
                }
                let result = self.run_header_children(plan, children.clone(), row, found);
                let saved_len = row.saved_outer.len() - saved_start;
                row.scope.resize(base - saved_len, Value::Null);
                row.scope.extend_from_slice(&row.saved_outer[saved_start..]);
                row.saved_outer.truncate(saved_start);
                result
            }
            HeaderStep::Leaf { sticky, section } => {
                if found.sticky.is_none()
                    && let Some(expr) = *sticky
                {
                    let value = self.eval_fast(expr, row)?;
                    found.sticky = Some(value);
                    found.sticks = self.values().truth(value)?;
                }
                if !found.sticks
                    && found.section.is_none()
                    && let Some(expr) = *section
                {
                    found.section = Some(self.eval_fast(expr, row)?);
                }
                Ok(())
            }
        }
    }

    fn run_header_children(
        &mut self,
        plan: &HeaderPlan,
        range: Range<usize>,
        row: &mut RowCursor<'_>,
        found: &mut Header,
    ) -> Result<()> {
        for link_idx in range {
            if found.sticks || found.sticky.is_some() && found.section.is_some() {
                break;
            }
            let child = plan.links[link_idx];
            self.run_header_step(plan, child, row, found)?;
        }
        Ok(())
    }
}

#[derive(Default)]
struct Header {
    sticky: Option<Value>,
    section: Option<Value>,
    sticks: bool,
}

impl Session<'_> {
    pub fn row_facts(&mut self, id: InstanceId) -> Result<RowFacts> {
        let mut facts = RowFacts::default();
        self.follow_facts(id, &mut facts, None)?;
        Ok(facts)
    }

    pub(crate) fn follow_facts(
        &mut self,
        id: InstanceId,
        known: &mut RowFacts,
        edit: Option<Edit>,
    ) -> Result<bool> {
        let list = self.frame.lists.get(&id).ok_or(Error::InvalidReference)?;
        let (count, items) = (list.count, list.items);
        let instance = &self.frame.instances[list.instance as usize];
        let node = *self
            .document
            .tree
            .node(instance.node)
            .ok_or(Error::InvalidReference)?;
        let item_local = Some(node.locals);
        let height = property(&self.document, &node, ROW_HEIGHT)
            .map(|v| FastExpr::classify(&self.document, item_local, v));
        let key_prop = node
            .properties
            .slice(&self.document.tree.properties)
            .ok_or(Error::InvalidReference)?
            .iter()
            .find(|p| p.key == KEY)
            .map(|p| p.value);
        let key_plan = match key_prop {
            Some(PropertyValue::Expression(expr)) => {
                FastExpr::classify(&self.document, item_local, PropertyValue::Expression(expr))
            }
            Some(PropertyValue::Constant(value)) => FastExpr::Const(value),
            _ => FastExpr::Item,
        };
        let key_uses_item_directly = !matches!(
            key_prop,
            Some(PropertyValue::Expression(_) | PropertyValue::Constant(_))
        );
        let children = node
            .children
            .slice(&self.document.tree.children)
            .ok_or(Error::InvalidReference)?
            .to_vec();
        let mut facts = RowFacts::default();
        for &child in &children {
            sticky_nodes(
                &self.document,
                self.values(),
                child,
                &mut facts.sticky_nodes,
                0,
            )?;
        }
        let header_plan = HeaderPlan::compile(&self.document, &children, item_local)?;
        let mut ties = header_plan.ties;
        for expr in [Some(key_plan), height].into_iter().flatten() {
            ties.add(expr);
        }
        facts.linked = ties.before.is_none_or(|slot| self.frame.slots.get(slot.0 as usize) == Some(&items));
        let edit = edit.filter(|edit| {
            let sticks = known.sticky.partition_point(|&row| row < edit.start)
                != known.sticky.partition_point(|&row| row <= edit.old_end);
            !ties.free
                && known.linked
                && facts.linked
                && (!ties.place || edit.old_end == edit.new_end)
                && !(known.fixed && sticks)
                && known.keys.len() + edit.new_end == count as usize + edit.old_end
        });
        let rows = match edit {
            Some(edit) if edit.is_nothing() => return Ok(false),
            Some(edit) => edit.start as u32..(edit.new_end as u32 + 1).min(count),
            None => 0..count,
        };
        facts.keys.reserve_exact(rows.len());
        if height.is_some() {
            facts.heights.reserve_exact(rows.len());
        }
        let needs_scope = header_plan.needs_scope
            || key_plan.needs_scope()
            || height.is_some_and(FastExpr::needs_scope);
        let mut scope = instance
            .locals
            .slice(&self.frame.locals)
            .ok_or(Error::InvalidReference)?
            .to_vec();
        let mut saved_outer = Vec::new();
        let mark = self.frame.arena.mark();
        let result = self.with_turn(|turn| {
            for index in rows {
                turn.state.reads.clear();
                turn.budget.charge(1)?;
                let item = if let Value::List(range) = items {
                    *turn
                        .values()
                        .list(range)?
                        .get(index as usize)
                        .ok_or(Error::InvalidReference)?
                } else {
                    Value::Int(i64::from(index))
                };
                let mut row = RowCursor {
                    node_locals: node.locals as usize,
                    index,
                    item,
                    scope: &mut scope,
                    scope_ready: false,
                    saved_outer: &mut saved_outer,
                };
                if needs_scope {
                    row.ensure_scope();
                }
                let key = if key_uses_item_directly {
                    item
                } else {
                    turn.eval_fast(key_plan, &mut row)?
                };
                facts
                    .keys
                    .push(crate::layout::page::fingerprint(turn.values(), key)?);
                if let Some(height) = height {
                    let value = turn.eval_fast(height, &mut row)?;
                    let height = turn.values().double(value).unwrap_or(0.0);
                    let known = (0.0..=i32::MAX as f64).contains(&height);
                    facts.heights.push(if known { height } else { 0.0 });
                }
                if !header_plan.has_headed {
                    continue;
                }
                let mut found = Header::default();
                turn.run_header_children(
                    &header_plan,
                    header_plan.roots.clone(),
                    &mut row,
                    &mut found,
                )?;
                if let Some(value) = found.sticky.filter(|_| found.sticks) {
                    facts.fixed |=
                        matches!(value, Value::String(id) if turn.values().string(id)? == "fixed");
                    facts.sticky.push(index as usize);
                    facts.sections.push(index as usize);
                } else if let Some(value) = found.section
                    && turn.values().truth(value)?
                {
                    facts.sections.push(index as usize);
                }
            }
            Ok(())
        });
        self.frame.arena.rewind(mark);
        result?;
        Ok(match edit {
            Some(edit) => known.follow(edit, facts),
            None => {
                known.linked = facts.linked;
                let changed = *known != facts;
                *known = facts;
                changed
            }
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::binary::{Constants, StateSlot};
    use crate::document::{Document, Instruction, Program};
    use crate::model::{
        Node, NodeId, NodeTable, Property, PropertyValue, SlotId, StringId, TableRange, Trust,
        Value,
    };
    use crate::session::{Event, Input, Session};

    fn push_expr(program: &mut Program, code: &[Instruction]) -> ExprId {
        let start = program.instructions.len() as u32;
        for instr in code {
            let copied = match *instr {
                Instruction::Push(v) => Instruction::Push(v),
                Instruction::Slot(s) => Instruction::Slot(s),
                Instruction::Local(l) => Instruction::Local(l),
                Instruction::Field(f) => Instruction::Field(f),
                Instruction::Index => Instruction::Index,
                Instruction::Binary(op) => Instruction::Binary(op),
                Instruction::ShortCircuit(op, target) => Instruction::ShortCircuit(op, target),
                _ => unreachable!(),
            };
            program.instructions.push(copied);
        }
        let id = ExprId(program.expressions.len() as u32);
        program.expressions.push(TableRange {
            start,
            count: code.len() as u32,
        });
        id
    }

    fn push_node(
        tree: &mut NodeTable,
        kind: u8,
        locals: u8,
        props: &[Property],
        children: &[NodeId],
    ) -> NodeId {
        let p_start = tree.properties.len() as u32;
        tree.properties.extend_from_slice(props);
        let c_start = tree.children.len() as u32;
        tree.children.extend_from_slice(children);
        let id = NodeId(tree.nodes.len() as u32);
        tree.nodes.push(Node {
            kind,
            locals,
            properties: TableRange {
                start: p_start,
                count: props.len() as u32,
            },
            children: TableRange {
                start: c_start,
                count: children.len() as u32,
            },
        });
        id
    }

    fn base_doc(
        strings: Vec<&'static str>,
        program: Program,
        tree: NodeTable,
        root: NodeId,
    ) -> Document<'static> {
        Document {
            title: StringId(0),
            slots: vec![StateSlot {
                name: StringId(0),
                initial: Value::Null,
            }],
            functions: Vec::new(),
            constants: Constants::from_strings(strings),
            program,
            tree,
            root,
            handlers: Vec::new(),
            sources: Vec::new(),
            meta: None,
        }
    }

    #[test]
    fn prev_field_neq_handles_ascii_unicode_and_non_record_fallback() {
        let strings = vec!["items", "id", "day", "fixed"];
        let mut program = Program::default();
        let key_expr = push_expr(
            &mut program,
            &[Instruction::Local(0), Instruction::Field(StringId(1))],
        );
        let cond_expr = push_expr(
            &mut program,
            &[
                Instruction::Local(1),
                Instruction::Push(Value::Int(0)),
                Instruction::Binary(5),
                Instruction::ShortCircuit(12, 13),
                Instruction::Local(0),
                Instruction::Field(StringId(2)),
                Instruction::Slot(SlotId(0)),
                Instruction::Local(1),
                Instruction::Push(Value::Int(1)),
                Instruction::Binary(1),
                Instruction::Index,
                Instruction::Field(StringId(2)),
                Instruction::Binary(6),
            ],
        );

        let mut tree = NodeTable::default();
        let leaf = push_node(
            &mut tree,
            1,
            0,
            &[Property {
                key: STICKY,
                value: PropertyValue::Constant(Value::Bool(true)),
            }],
            &[],
        );
        let cond_node = push_node(
            &mut tree,
            15,
            0,
            &[Property {
                key: CONDITION,
                value: PropertyValue::Expression(cond_expr),
            }],
            &[leaf],
        );
        let skip_leaf = push_node(&mut tree, 1, 0, &[], &[]);
        let each = push_node(
            &mut tree,
            16,
            0,
            &[
                Property {
                    key: 39,
                    value: PropertyValue::Binding(SlotId(0)),
                },
                Property {
                    key: KEY,
                    value: PropertyValue::Expression(key_expr),
                },
            ],
            &[cond_node, skip_leaf],
        );
        let list = push_node(&mut tree, 13, 0, &[], &[each]);
        let doc = base_doc(strings, program, tree, list);

        assert!(matches!(
            FastExpr::classify(&doc, Some(0), PropertyValue::Expression(key_expr)),
            FastExpr::ItemField(StringId(1), _)
        ));
        assert!(matches!(
            FastExpr::classify(&doc, Some(0), PropertyValue::Expression(cond_expr)),
            FastExpr::PrevFieldNeq {
                slot: SlotId(0),
                field: StringId(2),
                ..
            }
        ));

        let mut session = Session::open(doc, Trust::App).unwrap();
        let rows = [
            Input::Record(&[("id", Input::Int(1)), ("day", Input::Text("Mon"))]),
            Input::Record(&[("id", Input::Int(2)), ("day", Input::Text("Mon"))]),
            Input::Record(&[("id", Input::Int(3)), ("day", Input::Text("Tue"))]),
            Input::Record(&[("id", Input::Int(4)), ("day", Input::Text("cafe\u{0301}"))]),
            Input::Record(&[("id", Input::Int(5)), ("day", Input::Text("caf\u{00e9}"))]),
            Input::Record(&[("id", Input::Int(6)), ("day", Input::Text("th\u{00e9}"))]),
            Input::Int(7),
        ];
        session
            .step(&[Event::Set(SlotId(0), Input::List(&rows))])
            .unwrap();
        let list_id = session.instances()[1].identity;
        let facts = session.row_facts(list_id).unwrap();

        assert_eq!(facts.keys.len(), 7);
        assert_eq!(facts.sticky, vec![0, 2, 3, 5, 6]);
        assert_eq!(facts.sections, vec![0, 2, 3, 5, 6]);
        assert_eq!(facts.sticky_nodes, vec![leaf.0]);
        assert!(!facts.fixed);
    }

    #[test]
    fn item_field_eq_handles_both_orders_and_fixed_sticky_precedence() {
        let strings = vec!["items", "id", "kind", "head", "sec", "fixed"];
        let mut program = Program::default();
        let key_expr = push_expr(
            &mut program,
            &[Instruction::Local(0), Instruction::Field(StringId(1))],
        );
        let eq_head = push_expr(
            &mut program,
            &[
                Instruction::Local(0),
                Instruction::Field(StringId(2)),
                Instruction::Push(Value::String(StringId(3))),
                Instruction::Binary(5),
            ],
        );
        let eq_sec = push_expr(
            &mut program,
            &[
                Instruction::Push(Value::String(StringId(4))),
                Instruction::Local(0),
                Instruction::Field(StringId(2)),
                Instruction::Binary(5),
            ],
        );

        let mut tree = NodeTable::default();
        let sticky_leaf = push_node(
            &mut tree,
            1,
            0,
            &[
                Property {
                    key: STICKY,
                    value: PropertyValue::Constant(Value::String(StringId(5))),
                },
                Property {
                    key: SECTION,
                    value: PropertyValue::Constant(Value::Bool(true)),
                },
            ],
            &[],
        );
        let sec_leaf = push_node(
            &mut tree,
            1,
            0,
            &[Property {
                key: SECTION,
                value: PropertyValue::Constant(Value::Bool(true)),
            }],
            &[],
        );
        let if_head = push_node(
            &mut tree,
            15,
            0,
            &[Property {
                key: CONDITION,
                value: PropertyValue::Expression(eq_head),
            }],
            &[sticky_leaf],
        );
        let if_sec = push_node(
            &mut tree,
            15,
            0,
            &[Property {
                key: CONDITION,
                value: PropertyValue::Expression(eq_sec),
            }],
            &[sec_leaf],
        );
        let each = push_node(
            &mut tree,
            16,
            0,
            &[
                Property {
                    key: 39,
                    value: PropertyValue::Binding(SlotId(0)),
                },
                Property {
                    key: KEY,
                    value: PropertyValue::Expression(key_expr),
                },
            ],
            &[if_head, if_sec],
        );
        let list = push_node(&mut tree, 13, 0, &[], &[each]);
        let doc = base_doc(strings, program, tree, list);

        assert!(matches!(
            FastExpr::classify(&doc, Some(0), PropertyValue::Expression(eq_head)),
            FastExpr::ItemFieldEq {
                field: StringId(2),
                equal: true,
                ..
            }
        ));
        assert!(matches!(
            FastExpr::classify(&doc, Some(0), PropertyValue::Expression(eq_sec)),
            FastExpr::ItemFieldEq {
                field: StringId(2),
                equal: true,
                ..
            }
        ));

        let mut session = Session::open(doc, Trust::App).unwrap();
        let rows = [
            Input::Record(&[("id", Input::Int(10)), ("kind", Input::Text("head"))]),
            Input::Record(&[("id", Input::Int(11)), ("kind", Input::Text("row"))]),
            Input::Record(&[("id", Input::Int(12)), ("kind", Input::Text("sec"))]),
        ];
        session
            .step(&[Event::Set(SlotId(0), Input::List(&rows))])
            .unwrap();
        let list_id = session.instances()[1].identity;
        let facts = session.row_facts(list_id).unwrap();

        assert!(facts.fixed);
        assert_eq!(facts.sticky, vec![0]);
        assert_eq!(facts.sections, vec![0, 2]);
    }

    #[test]
    fn let_step_restores_outer_scope_for_sibling_header_checks() {
        let strings = vec!["items", "flag"];
        let mut program = Program::default();
        let let_cond = push_expr(&mut program, &[Instruction::Local(0)]);
        let sibling_cond = push_expr(
            &mut program,
            &[Instruction::Local(0), Instruction::Field(StringId(1))],
        );

        let mut tree = NodeTable::default();
        let let_leaf = push_node(
            &mut tree,
            1,
            0,
            &[Property {
                key: STICKY,
                value: PropertyValue::Expression(let_cond),
            }],
            &[],
        );
        let let_node = push_node(
            &mut tree,
            28,
            0,
            &[Property {
                key: 0,
                value: PropertyValue::Constant(Value::Bool(false)),
            }],
            &[let_leaf],
        );
        let sibling_leaf = push_node(
            &mut tree,
            1,
            0,
            &[Property {
                key: SECTION,
                value: PropertyValue::Expression(sibling_cond),
            }],
            &[],
        );
        let group = push_node(&mut tree, 19, 0, &[], &[let_node, sibling_leaf]);
        let each = push_node(
            &mut tree,
            16,
            0,
            &[Property {
                key: 39,
                value: PropertyValue::Binding(SlotId(0)),
            }],
            &[group],
        );
        let list = push_node(&mut tree, 13, 0, &[], &[each]);
        let doc = base_doc(strings, program, tree, list);

        let mut session = Session::open(doc, Trust::App).unwrap();
        let rows = [
            Input::Record(&[("flag", Input::Bool(false))]),
            Input::Record(&[("flag", Input::Bool(true))]),
            Input::Record(&[("flag", Input::Bool(false))]),
        ];
        session
            .step(&[Event::Set(SlotId(0), Input::List(&rows))])
            .unwrap();
        let list_id = session.instances()[1].identity;
        let facts = session.row_facts(list_id).unwrap();

        assert!(facts.sticky.is_empty());
        assert_eq!(facts.sections, vec![1]);
    }
}
