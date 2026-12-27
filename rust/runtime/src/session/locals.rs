use super::*;
use crate::document::Instruction;

#[derive(Clone, Copy)]
struct Read {
    instance: u32,
    property: usize,
    expression: ExprId,
    local: usize,
}

pub(super) struct Plan {
    pub owner: u32,
    captures: Vec<usize>,
    reads: Vec<Read>,
}

pub(super) struct Update {
    plan: Option<Plan>,
    value: Value,
    properties: Vec<(u32, usize, Value)>,
}

impl Plan {
    fn build(turn: &mut Turn<'_, '_>, tree: &FrameState, owner: u32) -> Result<Option<Self>> {
        let doc = turn.doc;
        let source = &tree.instances[owner as usize];
        let position = doc
            .tree
            .node(source.node)
            .ok_or(Error::InvalidReference)?
            .locals;
        let mut plan = Self {
            owner,
            captures: Vec::new(),
            reads: Vec::new(),
        };
        for (index, item) in tree.instances.iter().enumerate().skip(owner as usize + 1) {
            if item.parent.is_none_or(|p| p < owner) {
                break;
            }
            if item.locals.count <= u32::from(position) {
                return Ok(None);
            }
            turn.budget.charge(1)?;
            let local = item.locals.start as usize + position as usize;
            plan.captures.push(local);
            if item.properties.count == 0 {
                continue;
            }
            let node = doc.tree.node(item.node).ok_or(Error::InvalidReference)?;
            if matches!(node.kind, 16 | 28) && node.locals <= position {
                return Ok(None);
            }
            let props = node
                .properties
                .slice(&doc.tree.properties)
                .ok_or(Error::InvalidReference)?;
            for (offset, p) in props.iter().enumerate() {
                let PropertyValue::Expression(expression) = p.value else {
                    continue;
                };
                let code = doc
                    .program
                    .expressions
                    .get(expression.0 as usize)
                    .and_then(|r| r.slice(&doc.program.instructions))
                    .ok_or(Error::InvalidReference)?;
                turn.budget.charge(code.len())?;
                let mut uses = false;
                let mut independent = true;
                for op in code {
                    match *op {
                        Instruction::Each(..) => return Ok(None),
                        Instruction::Local(i) if i == position => uses = true,
                        Instruction::Apply(..) | Instruction::Host(..) | Instruction::Slot(_) => {
                            independent = false
                        }
                        _ => (),
                    }
                }
                if !uses {
                    continue;
                }
                if !independent || node.kind == 28 || matches!(p.key, 39 | 40 | 276 | 290) {
                    return Ok(None);
                }
                plan.reads.push(Read {
                    instance: index as u32,
                    property: item.properties.start as usize + offset,
                    expression,
                    local,
                });
            }
        }
        Ok(Some(plan))
    }

    pub(super) fn stage(
        turn: &mut Turn<'_, '_>,
        tree: &FrameState,
        owner: u32,
        value: Value,
    ) -> Result<Option<Update>> {
        let known = tree.local_plan.as_ref().filter(|p| p.owner == owner);
        let built = match known {
            Some(_) => None,
            None => Self::build(turn, tree, owner)?,
        };
        let Some(plan) = known.or(built.as_ref()) else {
            return Ok(None);
        };
        turn.budget.charge(plan.captures.len())?;
        let mut properties = Vec::with_capacity(plan.reads.len());
        let mut scope = Vec::new();
        for read in &plan.reads {
            let locals = tree.instances[read.instance as usize].locals;
            scope.clear();
            scope.extend_from_slice(locals.slice(&tree.locals).ok_or(Error::InvalidReference)?);
            scope[read.local - locals.start as usize] = value;
            turn.state.reads.clear();
            let next = turn.eval(read.expression, &scope)?;
            let prior = tree.properties[read.property];
            if !turn.state.reads.is_empty()
                || prior.key == 38
                    && turn.values().truth(prior.value)? != turn.values().truth(next)?
            {
                return Ok(None);
            }
            if prior.value != next {
                properties.push((read.instance, read.property, next));
            }
        }
        Ok(Some(Update {
            plan: built,
            value,
            properties,
        }))
    }
}

impl Update {
    pub(super) fn apply(
        self,
        plan: &mut Option<Plan>,
        locals: &mut [Value],
        properties: &mut [EvaluatedProperty],
        changed: &mut Vec<u32>,
    ) {
        if self.plan.is_some() {
            *plan = self.plan;
        }
        for &at in plan.iter().flat_map(|plan| &plan.captures) {
            locals[at] = self.value;
        }
        for (instance, at, value) in self.properties {
            properties[at].value = value;
            changed.push(instance);
        }
    }
}
