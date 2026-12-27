use super::*;
use crate::document::Instruction;
use crate::vm::IMAGE_SIZE;

const LOCALS: u8 = 63;

struct Reads {
    slots: Vec<SlotId>,
    locals: u64,
    shortest: u8,
    outside: bool,
}

#[derive(Clone, Copy)]
pub(super) struct Needs {
    locals: u64,
    shortest: u8,
    changed: bool,
}

#[derive(Default)]
pub(super) struct Elements {
    reads: Vec<Option<Box<Reads>>>,
    pub needs: Vec<Needs>,
}

impl Reads {
    fn of(doc: &Document<'_>, node: &Node) -> Option<Self> {
        let mut reads = Self {
            slots: Vec::new(),
            locals: 0,
            shortest: if matches!(node.kind, 16 | 28) { node.locals } else { u8::MAX },
            outside: false,
        };
        let mut code = Vec::new();
        for property in node.properties.slice(&doc.tree.properties)? {
            match property.value {
                PropertyValue::Binding(slot) => reads.slots.push(slot),
                PropertyValue::Expression(expression) => code.push((expression, true)),
                _ => (),
            }
        }
        let mut at = 0;
        while let Some(&(expression, own)) = code.get(at) {
            at += 1;
            let range = doc.program.expressions.get(expression.0 as usize)?;
            for op in range.slice(&doc.program.instructions)? {
                let next = match *op {
                    Instruction::Apply(expression, _) => (expression, false),
                    Instruction::Each(_, expression, _) => (expression, own),
                    Instruction::Slot(slot) => {
                        reads.slots.push(slot);
                        continue;
                    }
                    Instruction::Local(at) if own => {
                        reads.locals |= 1 << at.min(LOCALS);
                        continue;
                    }
                    Instruction::Host(..) | Instruction::Call(IMAGE_SIZE, _) => {
                        reads.outside = true;
                        continue;
                    }
                    _ => continue,
                };
                if !code.contains(&next) {
                    code.push(next);
                }
            }
        }
        reads.slots.sort_unstable_by_key(|slot| slot.0);
        reads.slots.dedup();
        Some(reads)
    }
}

impl Elements {
    pub(super) fn look(&mut self, doc: &Document<'_>, old: &FrameState, written: &[SlotId]) -> Option<()> {
        self.needs.clear();
        if !old.orders.is_empty() {
            return None;
        }
        let none = Needs { locals: 0, shortest: u8::MAX, changed: false };
        self.reads.resize_with(doc.tree.nodes.len(), || None);
        self.needs.resize(old.instances.len(), none);
        let lists = old.lists.values().map(|list| list.instance);
        for instance in lists.chain(old.watches.iter().map(|watch| watch.instance)) {
            self.needs[instance as usize].changed = true;
        }
        for (at, instance) in old.instances.iter().enumerate().rev() {
            let known = self.reads.get_mut(instance.node.0 as usize)?;
            if known.is_none() {
                *known = Some(Box::new(Reads::of(doc, doc.tree.node(instance.node)?)?));
            }
            let reads = known.as_ref()?;
            let needs = &mut self.needs[at];
            needs.locals |= reads.locals;
            needs.shortest = needs.shortest.min(reads.shortest);
            needs.changed |= reads.outside || reads.slots.iter().any(|slot| written.contains(slot));
            let inner = *needs;
            if let Some(parent) = instance.parent {
                let outer = &mut self.needs[parent as usize];
                outer.locals |= inner.locals;
                outer.shortest = outer.shortest.min(inner.shortest);
                outer.changed |= inner.changed;
            }
        }
        Some(())
    }
}

impl Turn<'_, '_> {
    pub(super) fn keep_element(&mut self, id: u32, scope: &[Value]) -> Result<bool> {
        let (Some(before), Some(from)) = (self.before, self.ids.found()) else {
            return Ok(false);
        };
        let old = before.frame;
        let elements = before.plans.elements.borrow();
        let locals = old.instances[from].locals.slice(&old.locals).ok_or(Error::InvalidReference)?;
        let Some(needs) = elements.needs.get(from).filter(|needs| {
            !needs.changed && scope.len() <= LOCALS.min(needs.shortest).into() && scope.len() == locals.len()
        }) else {
            return Ok(false);
        };
        let mut moved = Vec::new();
        for (at, (&a, &b)) in locals.iter().zip(scope).enumerate() {
            if !self.same_local(before, at, a, b) {
                if needs.locals >> at & 1 != 0 {
                    return Ok(false);
                }
                moved.push((at, b));
            }
        }
        let inside = |i: &&Instance| i.parent.is_some_and(|parent| parent as usize >= from);
        let to = from + 1 + old.instances[from + 1..].iter().take_while(inside).count();
        for instance in &old.instances[from..to] {
            let reads = elements.reads[instance.node.0 as usize].iter().flat_map(|reads| &reads.slots);
            for &slot in reads.filter(|&&slot| old.dependencies.rebuilds(slot)) {
                self.state.dependencies.require_rebuild(&[slot]);
            }
        }
        self.copy_row(old, from..to, id, &moved, Vec::new())?;
        self.ids.skip(from, to);
        Ok(true)
    }
}
