use super::*;
use crate::document::Instruction;
use crate::vm::IMAGE_SIZE;

const LOCALS: u8 = 63;

#[derive(Clone, Copy)]
struct Needs {
    locals: u64,
    shortest: u8,
    outside: bool,
}

pub(super) struct Reads {
    words: usize,
    slots: Vec<u64>,
    needs: Vec<Needs>,
}

impl Reads {
    pub(super) fn of(doc: &Document<'_>) -> Result<Self> {
        let words = doc.slots.len().div_ceil(64);
        let count = doc.tree.nodes.len();
        let mut all = Self {
            words,
            slots: vec![0; words * count],
            needs: Vec::with_capacity(count),
        };
        let mut code = Vec::new();
        for (id, node) in doc.tree.nodes.iter().enumerate() {
            let mut needs = Needs {
                locals: 0,
                shortest: if matches!(node.kind, 16 | 28) { node.locals } else { u8::MAX },
                outside: false,
            };
            let (before, rest) = all.slots.split_at_mut(words * id);
            let slots = &mut rest[..words];
            for child in node.children.slice(&doc.tree.children).ok_or(Error::InvalidReference)? {
                let child = child.0 as usize;
                let Some(inner) = all.needs.get(child) else {
                    needs.outside = true;
                    continue;
                };
                let inner_slots = &before[words * child..][..words];
                slots.iter_mut().zip(inner_slots).for_each(|(all, inner)| *all |= inner);
                needs.locals |= inner.locals;
                needs.shortest = needs.shortest.min(inner.shortest);
                needs.outside |= inner.outside;
            }
            code.clear();
            for property in node.properties.slice(&doc.tree.properties).ok_or(Error::InvalidReference)? {
                match property.value {
                    PropertyValue::Binding(slot) => mark(slots, slot)?,
                    PropertyValue::Expression(expression) => code.push((expression, true)),
                    _ => (),
                }
            }
            let mut at = 0;
            while let Some(&(expression, own)) = code.get(at) {
                at += 1;
                let range = doc.program.expressions.get(expression.0 as usize);
                let ops = range.and_then(|range| range.slice(&doc.program.instructions));
                for op in ops.ok_or(Error::InvalidReference)? {
                    let next = match *op {
                        Instruction::Apply(expression, _) => (expression, false),
                        Instruction::Each(_, expression, _) => (expression, own),
                        Instruction::Slot(slot) => {
                            mark(slots, slot)?;
                            continue;
                        }
                        Instruction::Local(at) if own => {
                            needs.locals |= 1 << at.min(LOCALS);
                            continue;
                        }
                        Instruction::Host(..) | Instruction::Call(IMAGE_SIZE, _) => {
                            needs.outside = true;
                            continue;
                        }
                        _ => continue,
                    };
                    if !code.contains(&next) {
                        code.push(next);
                    }
                }
            }
            all.needs.push(needs);
        }
        Ok(all)
    }

    fn slots(&self, node: NodeId) -> impl Iterator<Item = SlotId> + '_ {
        let words = &self.slots[self.words * node.0 as usize..][..self.words];
        words.iter().enumerate().flat_map(|(at, &word)| {
            let bits = (0..64).filter(move |bit| word >> bit & 1 != 0);
            bits.map(move |bit| SlotId((at * 64 + bit) as u32))
        })
    }

    fn reads(&self, node: NodeId, slot: SlotId) -> bool {
        let word = self.slots[self.words * node.0 as usize..][slot.0 as usize / 64];
        word >> (slot.0 % 64) & 1 != 0
    }
}

fn mark(slots: &mut [u64], slot: SlotId) -> Result<()> {
    let word = slots.get_mut(slot.0 as usize / 64).ok_or(Error::InvalidReference)?;
    *word |= 1 << (slot.0 % 64);
    Ok(())
}

impl Turn<'_, '_> {
    pub(super) fn keep_element(&mut self, id: u32, scope: &[Value]) -> Result<bool> {
        let (Some(before), Some(from)) = (self.before, self.ids.found()) else {
            return Ok(false);
        };
        let old = before.frame;
        let node = self.state.instances[id as usize].node;
        let reads = match before.plans.reads.get() {
            Some(reads) => reads,
            None => {
                let reads = Reads::of(self.doc)?;
                before.plans.reads.get_or_init(|| reads)
            }
        };
        let needs = reads.needs[node.0 as usize];
        let locals = old.instances[from].locals.slice(&old.locals).ok_or(Error::InvalidReference)?;
        if needs.outside
            || !old.orders.is_empty()
            || scope.len() > LOCALS.min(needs.shortest).into()
            || locals.len() != scope.len()
            || self.state.written.iter().any(|&slot| reads.reads(node, slot))
        {
            return Ok(false);
        }
        let mut moved = Vec::new();
        for (at, (&a, &b)) in locals.iter().zip(scope).enumerate() {
            if !self.same_local(before, at, a, b) {
                if needs.locals >> at & 1 != 0 {
                    return Ok(false);
                }
                moved.push((at, b));
            }
        }
        let Some(range) = old.kept_range(from) else {
            return Ok(false);
        };
        let strict: Vec<_> = reads.slots(node).filter(|&slot| old.dependencies.rebuilds(slot)).collect();
        self.state.dependencies.require_rebuild(&strict);
        self.copy_row(old, range.clone(), id, &moved, Vec::new())?;
        self.ids.skip(range.start, range.end);
        Ok(true)
    }
}
