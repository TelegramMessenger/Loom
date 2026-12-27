use super::changes::identical;
use super::*;
use crate::document::Instruction;
use std::cell::RefCell;
use std::sync::Arc;

const ALWAYS: u8 = 1;
const ORDINAL: u8 = 2;

type Checks = Vec<(u32, u8)>;

pub(super) struct RowPlan {
    ordinal: usize,
    keeps: bool,
    shifts: bool,
    checks: HashMap<NodeId, Checks>,
}

#[derive(Default)]
pub(super) struct Plans {
    rows: RefCell<HashMap<NodeId, Arc<RowPlan>>>,
    pub elements: RefCell<kept_elements::Elements>,
    compared: RefCell<Vec<(Value, Value, bool)>>,
}

#[derive(Clone, Copy)]
pub(super) struct Before<'a> {
    pub frame: &'a FrameState,
    pub plans: &'a Plans,
}

impl Plans {
    pub(super) fn before<'a>(&'a self, doc: &Document<'_>, frame: &'a FrameState, written: &[SlotId]) -> Before<'a> {
        self.compared.borrow_mut().clear();
        let mut elements = self.elements.borrow_mut();
        if elements.look(doc, frame, written).is_none() {
            elements.needs.clear();
        }
        Before { frame, plans: self }
    }
}

#[derive(Default)]
struct Uses {
    slots: bool,
    host: bool,
    ordinal: bool,
}

impl Uses {
    fn of(doc: &Document<'_>, value: PropertyValue, ordinal: usize) -> Result<Self> {
        let mut uses = Self::default();
        let mut left = Vec::new();
        match value {
            PropertyValue::Expression(expression) => left.push(expression),
            PropertyValue::Binding(_) => uses.slots = true,
            _ => (),
        }
        let mut seen = std::collections::HashSet::new();
        while let Some(expression) = left.pop() {
            if !seen.insert(expression) {
                continue;
            }
            let code = doc
                .program
                .expressions
                .get(expression.0 as usize)
                .and_then(|range| range.slice(&doc.program.instructions))
                .ok_or(Error::InvalidReference)?;
            for op in code {
                match *op {
                    Instruction::Slot(_) => uses.slots = true,
                    Instruction::Local(at) => uses.ordinal |= at as usize == ordinal,
                    Instruction::Host(..) => uses.host = true,
                    Instruction::Call(call, _) => uses.host |= call == crate::vm::IMAGE_SIZE,
                    Instruction::Apply(next, _) | Instruction::Each(_, next, _) => left.push(next),
                    _ => (),
                }
            }
        }
        Ok(uses)
    }
}

impl RowPlan {
    fn new(doc: &Document<'_>, list: &Node) -> Result<Self> {
        let ordinal = list.locals as usize + 1;
        let mut plan = Self {
            ordinal,
            keeps: true,
            shifts: true,
            checks: HashMap::new(),
        };
        let mut left = list.children.slice(&doc.tree.children).ok_or(Error::InvalidReference)?.to_vec();
        let mut seen = std::collections::HashSet::new();
        while let Some(id) = left.pop() {
            if !seen.insert(id) {
                continue;
            }
            let node = doc.tree.node(id).ok_or(Error::InvalidReference)?;
            left.extend(node.children.slice(&doc.tree.children).ok_or(Error::InvalidReference)?);
            if matches!(node.kind, 16 | 28) && node.locals as usize <= ordinal {
                plan.shifts = false;
            }
            let properties = node.properties.slice(&doc.tree.properties).ok_or(Error::InvalidReference)?;
            let mut checks = Checks::new();
            for (at, property) in properties.iter().enumerate() {
                let uses = Uses::of(doc, property.value, ordinal)?;
                if node.kind == 16 && property.key == 40 {
                    plan.keeps &= !uses.slots && !uses.host;
                    plan.shifts &= !uses.ordinal;
                    continue;
                }
                let strict = is_strict(node.kind, property.key);
                let always = uses.host || strict && uses.slots;
                let bits = if always { ALWAYS } else { 0 } | if uses.ordinal { ORDINAL } else { 0 };
                if bits != 0 {
                    checks.push((at as u32, bits));
                }
            }
            if !checks.is_empty() {
                plan.checks.insert(id, checks);
            }
        }
        Ok(plan)
    }
}

fn is_strict(kind: u8, key: u16) -> bool {
    kind == 28 || matches!(key, 39 | 40 | 276 | 290)
}

pub(crate) struct Kept {
    pub(crate) start: usize,
    pub(crate) from: usize,
    pub(crate) count: usize,
    pub(crate) lists: bool,
}

pub(super) struct Checked {
    instance: u32,
    source: PropertyValue,
    property: usize,
    value: Value,
    reads: Option<Vec<SlotId>>,
}

fn span(items: &[Instance], of: fn(&Instance) -> TableRange) -> Range<usize> {
    let mut used = items.iter().map(of).filter(|range| range.count > 0);
    let first = used.next().unwrap_or_default();
    let last = used.next_back().unwrap_or(first);
    first.start as usize..(last.start + last.count) as usize
}

impl<'a> Turn<'a, '_> {
    fn row_plan(&self, before: Before<'_>, id: NodeId) -> Result<Arc<RowPlan>> {
        if let Some(plan) = before.plans.rows.borrow().get(&id) {
            return Ok(plan.clone());
        }
        let node = self.doc.tree.node(id).ok_or(Error::InvalidReference)?;
        let plan = Arc::new(RowPlan::new(self.doc, node)?);
        before.plans.rows.borrow_mut().insert(id, plan.clone());
        Ok(plan)
    }

    pub(super) fn keep_row(&mut self, row: u32, scope: &[Value]) -> Result<bool> {
        let (Some(before), Some(from)) = (self.before, self.ids.found()) else {
            return Ok(false);
        };
        let plan = self.row_plan(before, self.state.instances[row as usize].node)?;
        if !plan.keeps {
            return Ok(false);
        }
        let old = before.frame;
        let inside = |i: &&Instance| i.parent.is_some_and(|parent| parent as usize >= from);
        let to = from + 1 + old.instances[from + 1..].iter().take_while(inside).count();
        let known = old.instances[from]
            .locals
            .slice(&old.locals)
            .ok_or(Error::InvalidReference)?;
        if known.len() != scope.len()
            || old.lists.values().any(|list| (from..to).contains(&(list.instance as usize)))
            || old.watches.iter().any(|watch| (from..to).contains(&(watch.instance as usize)))
        {
            return Ok(false);
        }
        let mut moved = None;
        for (at, (&a, &b)) in known.iter().zip(scope).enumerate() {
            if self.same_local(before, at, a, b) {
                continue;
            }
            if at != plan.ordinal || !plan.shifts {
                return Ok(false);
            }
            moved = Some((at, b));
        }
        let mark = self.state.arena.mark();
        let Some(checked) = self.check_row(old, &plan, from..to, moved)? else {
            self.state.arena.rewind(mark);
            return Ok(false);
        };
        self.copy_row(old, from..to, row, moved.as_slice(), checked)?;
        self.ids.skip(from, to);
        Ok(true)
    }

    pub(super) fn same_local(&self, before: Before<'_>, at: usize, old: Value, new: Value) -> bool {
        let mut compared = before.plans.compared.borrow_mut();
        if let Some(&(a, b, same)) = compared.get(at)
            && (a, b) == (old, new)
        {
            return same;
        }
        let mut remaining = crate::values::STRING_BYTES;
        let same = identical(self.values(), old, new, &mut remaining) == Some(true);
        if matches!(new, Value::List(_) | Value::Record(_)) {
            if compared.len() <= at {
                compared.resize(at + 1, (Value::Null, Value::Null, true));
            }
            compared[at] = (old, new, same);
        }
        same
    }

    fn check_row(
        &mut self,
        old: &FrameState,
        plan: &RowPlan,
        rows: Range<usize>,
        moved: Option<(usize, Value)>,
    ) -> Result<Option<Vec<Checked>>> {
        let wanted = ALWAYS | if moved.is_some() { ORDINAL } else { 0 };
        let mut asked: Vec<(usize, u32)> = Vec::new();
        if !plan.checks.is_empty() {
            for (at, instance) in old.instances[rows.clone()].iter().enumerate() {
                let Some(checks) = plan.checks.get(&instance.node).filter(|_| instance.properties.count > 0) else {
                    continue;
                };
                let due = checks.iter().filter(|check| check.1 & wanted != 0);
                asked.extend(due.map(|check| ((instance.properties.start + check.0) as usize, (rows.start + at) as u32)));
            }
        }
        let properties = span(&old.instances[rows.clone()], |i| i.properties);
        if !self.state.written.is_empty() {
            let written = &self.state.written;
            let due = old.dependencies.within(properties).iter().filter(|consumer| consumer.reads_any(written));
            asked.extend(due.map(|consumer| (consumer.property, consumer.instance)));
        }
        asked.sort_unstable();
        asked.dedup();
        let mut checked = Vec::with_capacity(asked.len());
        let mut remaining = crate::values::STRING_BYTES;
        let mut scope = Vec::new();
        for (property, index) in asked {
            let instance = &old.instances[index as usize];
            let node = self.doc.tree.node(instance.node).ok_or(Error::InvalidReference)?;
            let start = instance.properties.start as usize;
            let source = node
                .properties
                .slice(&self.doc.tree.properties)
                .and_then(|all| all.get(property - start))
                .ok_or(Error::InvalidReference)?;
            scope.clear();
            scope.extend_from_slice(instance.locals.slice(&old.locals).ok_or(Error::InvalidReference)?);
            if let Some((at, value)) = moved
                && let Some(local) = scope.get_mut(at)
            {
                *local = value;
            }
            if node.kind == 28 {
                scope.resize(node.locals as usize, Value::Null);
                scope.extend(old.properties[start..property].iter().map(|p| p.value));
            }
            self.budget.charge(1)?;
            self.state.reads.clear();
            let mark = self.state.arena.mark();
            let value = match source.value {
                PropertyValue::Expression(expression) => self.eval(expression, &scope)?,
                PropertyValue::Binding(slot) => {
                    self.state.reads.push(slot);
                    *self.state.slots.get(slot.0 as usize).ok_or(Error::InvalidReference)?
                }
                _ => continue,
            };
            let known = old.properties[property].value;
            let same = identical(self.values(), known, value, &mut remaining) == Some(true);
            let strict = is_strict(node.kind, source.key);
            if !same
                && (strict
                    || source.key == 38 && self.values().truth(known)? != self.values().truth(value)?)
            {
                return Ok(None);
            }
            if same {
                self.state.arena.rewind(mark);
            }
            let reads = if strict {
                self.state.dependencies.require_rebuild(&self.state.reads);
                None
            } else {
                Some(self.state.reads.clone())
            };
            checked.push(Checked {
                instance: index,
                source: source.value,
                property,
                value: if same { known } else { value },
                reads,
            });
        }
        Ok(Some(checked))
    }

    pub(super) fn copy_row(
        &mut self,
        old: &FrameState,
        rows: Range<usize>,
        row: u32,
        moved: &[(usize, Value)],
        checked: Vec<Checked>,
    ) -> Result<()> {
        let inner = &old.instances[rows.start + 1..rows.end];
        self.budget.charge(inner.len())?;
        if self.state.instances.len() + inner.len() > 100_000 + self.state.leaving {
            return Err(Error::Limit("element count"));
        }
        let properties = span(&old.instances[rows.clone()], |i| i.properties);
        let locals = span(inner, |i| i.locals);
        let property_shift = self.state.properties.len() as i64 - properties.start as i64;
        let local_shift = self.state.locals.len() as i64 - locals.start as i64;
        let instance_shift = i64::from(row) - rows.start as i64;
        let shifted = |range: TableRange, by: i64| TableRange {
            start: if range.count == 0 { 0 } else { (i64::from(range.start) + by) as u32 },
            count: range.count,
        };
        self.state.properties.extend_from_slice(&old.properties[properties.clone()]);
        self.state.locals.extend_from_slice(&old.locals[locals]);
        self.state.instances[row as usize].properties = shifted(old.instances[rows.start].properties, property_shift);
        for instance in inner {
            let locals = shifted(instance.locals, local_shift);
            for &(at, value) in moved {
                if at < locals.count as usize {
                    self.state.locals[locals.start as usize + at] = value;
                }
            }
            self.state.instances.push(Instance {
                parent: instance.parent.map(|parent| (i64::from(parent) + instance_shift) as u32),
                properties: shifted(instance.properties, property_shift),
                locals,
                ..*instance
            });
        }
        if !inner.is_empty() && checked.iter().all(|next| old.properties[next.property].value == next.value) {
            self.state.kept.push(Kept {
                start: row as usize + 1,
                from: rows.start + 1,
                count: inner.len(),
                lists: old.instances[rows.clone()].iter().any(|instance| instance.kind == 16),
            });
        }
        let mut checked = checked.into_iter().peekable();
        for consumer in old.dependencies.within(properties) {
            while let Some(next) = checked.next_if(|next| next.property < consumer.property) {
                self.keep_checked(next, instance_shift, property_shift);
            }
            match checked.next_if(|next| next.property == consumer.property) {
                Some(next) => self.keep_checked(next, instance_shift, property_shift),
                None => {
                    let instance = (i64::from(consumer.instance) + instance_shift) as u32;
                    let property = (consumer.property as i64 + property_shift) as usize;
                    self.state.dependencies.copy(consumer, instance, property);
                }
            }
        }
        for next in checked {
            self.keep_checked(next, instance_shift, property_shift);
        }
        Ok(())
    }

    fn keep_checked(&mut self, next: Checked, instance_shift: i64, property_shift: i64) {
        let property = (next.property as i64 + property_shift) as usize;
        self.state.properties[property].value = next.value;
        if let Some(mut reads) = next.reads {
            let instance = (i64::from(next.instance) + instance_shift) as u32;
            self.state.dependencies.add(instance, property, next.source, &mut reads);
        }
    }
}
