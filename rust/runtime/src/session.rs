use crate::document::{ActionOp, Document};
use crate::model::*;
use crate::values::{Arena, Error, Result, Values};
use crate::vm::{Budget, Machine};

#[derive(Clone, Copy, Debug)]
pub enum Input<'a> {
    Null,
    Bool(bool),
    Int(i64),
    Double(f64),
    Text(&'a str),
    List(&'a [Input<'a>]),
    Record(&'a [(&'a str, Input<'a>)]),
}

impl Input<'_> {
    fn value(self, constants: &crate::binary::Constants<'_>, arena: &mut Arena) -> Result<Value> {
        self.import(constants, arena, &mut crate::values::STATE_BYTES.clone(), 0)
    }

    fn import(
        self,
        constants: &crate::binary::Constants<'_>,
        arena: &mut Arena,
        left: &mut usize,
        depth: usize,
    ) -> Result<Value> {
        let limit = Error::Limit("input value");
        if depth > 32 {
            return Err(limit);
        }
        *left = left.checked_sub(16).ok_or(limit.clone())?;
        Ok(match self {
            Self::Null => Value::Null,
            Self::Bool(v) => Value::Bool(v),
            Self::Int(v) => Value::Int(v),
            Self::Double(v) => Value::Double(v),
            Self::Text(v) => {
                if v.len() > crate::values::STRING_BYTES {
                    return Err(Error::Limit("input string"));
                }
                *left = left.checked_sub(v.len()).ok_or(limit)?;
                arena.string(v.to_owned())?
            }
            Self::List(items) => {
                if items.len() > crate::values::COLLECTION_LIMIT {
                    return Err(limit);
                }
                let mut values = Vec::new();
                for &item in items {
                    values.push(item.import(constants, arena, left, depth + 1)?);
                }
                arena.list(&values)?
            }
            Self::Record(fields) => {
                if fields.len() > crate::values::COLLECTION_LIMIT {
                    return Err(limit);
                }
                let mut keys = Vec::new();
                let mut values = Vec::new();
                for &(name, item) in fields {
                    if name.len() > crate::values::STRING_BYTES {
                        return Err(limit);
                    }
                    *left = left.checked_sub(name.len()).ok_or(limit.clone())?;
                    let Value::String(key) = arena.string(name.to_owned())? else {
                        return Err(limit);
                    };
                    keys.push(key);
                    values.push(item.import(constants, arena, left, depth + 1)?);
                }
                arena.record(constants, &keys, &values)?
            }
        })
    }
}

pub enum Event<'a> {
    Set(SlotId, Input<'a>),
    Handler(&'a str, &'a [Input<'a>]),
    Activate { instance: u32, property: u16 },
}

#[derive(Debug)]
pub struct Instance {
    pub identity: crate::identity::InstanceId,
    pub row_key: Option<Value>,
    pub node: NodeId,
    pub kind: u8,
    pub parent: Option<u32>,
    pub properties: TableRange,
    pub locals: TableRange,
}

#[derive(Clone, Copy, Debug)]
pub struct EvaluatedProperty {
    pub key: u16,
    pub value: Value,
    pub action: Option<ActionId>,
    pub binding: Option<SlotId>,
}

#[derive(Default)]
struct FrameState {
    dependencies: crate::dependencies::Dependencies,
    structural: bool,
    arena: Arena,
    slots: Vec<Value>,
    instances: Vec<Instance>,
    properties: Vec<EvaluatedProperty>,
    locals: Vec<Value>,
    reads: Vec<SlotId>,
    stack: Vec<Value>,
}

pub struct Session<'a> {
    document: Document<'a>,
    trust: Trust,
    frame: FrameState,
    revision: u64,
    next_identity: u64,
}

struct Turn<'a, 'd> {
    doc: &'a Document<'d>,
    trust: Trust,
    state: &'a mut FrameState,
    budget: Budget,
}

impl Turn<'_, '_> {
    fn values(&self) -> Values<'_> {
        Values {
            constants: &self.doc.constants,
            arena: &self.state.arena,
        }
    }

    fn eval(&mut self, expr: ExprId, locals: &[Value]) -> Result<Value> {
        Machine {
            document: self.doc,
            arena: &mut self.state.arena,
            trust: self.trust,
            slots: &self.state.slots,
            budget: &mut self.budget,
            reads: &mut self.state.reads,
            stack: &mut self.state.stack,
        }
        .eval(expr, locals)
    }

    fn add(
        &mut self,
        node: NodeId,
        kind: u8,
        parent: Option<u32>,
        locals: &[Value],
    ) -> Result<u32> {
        self.budget.charge(1 + locals.len())?;
        if self.state.instances.len() >= 100_000 {
            return Err(Error::Limit("element count"));
        }
        let id = self.state.instances.len() as u32;
        let range = TableRange {
            start: self.state.locals.len() as u32,
            count: locals.len() as u32,
        };
        self.state.locals.extend_from_slice(locals);
        self.state.instances.push(Instance {
            identity: Default::default(),
            row_key: None,
            node,
            kind,
            parent,
            properties: TableRange::default(),
            locals: range,
        });
        Ok(id)
    }

    fn build(
        &mut self,
        index: NodeId,
        parent: Option<u32>,
        scope: &[Value],
        depth: usize,
    ) -> Result<()> {
        if depth > 128 {
            return Err(Error::Limit("element depth"));
        }
        let node = *self.doc.tree.node(index).ok_or(Error::InvalidReference)?;
        self.state.structural |= matches!(node.kind, 15 | 16 | 28);
        let mut locals = std::borrow::Cow::Borrowed(scope);
        if node.kind == 28 {
            locals.to_mut().resize(node.locals as usize, Value::Null);
        }
        let id = self.add(index, node.kind, parent, scope)?;
        let start = self.state.properties.len() as u32;
        let props = node
            .properties
            .slice(&self.doc.tree.properties)
            .ok_or(Error::InvalidReference)?;
        let mut condition = Value::Null;
        let mut items = Value::Null;
        for prop in props {
            self.state.reads.clear();
            self.budget.charge(1)?;
            let mut action = None;
            let mut binding = None;
            let value = match prop.value {
                PropertyValue::Constant(v) => v,
                PropertyValue::Expression(expr) => self.eval(expr, &locals)?,
                PropertyValue::Binding(slot) => {
                    binding = Some(slot);
                    self.state.reads.push(slot);
                    *self
                        .state
                        .slots
                        .get(slot.0 as usize)
                        .ok_or(Error::InvalidReference)?
                }
                PropertyValue::Action(a) => {
                    action = Some(a);
                    Value::Null
                }
            };
            if node.kind == 28 {
                locals.to_mut().push(value);
            }
            if prop.key == 38 {
                condition = value;
            }
            if prop.key == 39 {
                items = value;
            }
            if !self.state.structural {
                self.state.dependencies.add(
                    self.state.properties.len(),
                    prop.value,
                    &mut self.state.reads,
                );
            }
            self.state.properties.push(EvaluatedProperty {
                key: prop.key,
                value,
                action,
                binding,
            });
        }
        self.state.instances[id as usize].properties = TableRange {
            start,
            count: props.len() as u32,
        };
        let children = node
            .children
            .slice(&self.doc.tree.children)
            .ok_or(Error::InvalidReference)?;
        match node.kind {
            15 => {
                let branch = usize::from(!self.values().truth(condition)?);
                if let Some(&child) = children.get(branch) {
                    let child_node = self.doc.tree.node(child).ok_or(Error::InvalidReference)?;
                    if child_node.kind == 19 {
                        let members = child_node
                            .children
                            .slice(&self.doc.tree.children)
                            .ok_or(Error::InvalidReference)?;
                        for &member in members {
                            self.build(member, Some(id), &locals, depth + 1)?;
                        }
                    } else {
                        self.build(child, Some(id), &locals, depth + 1)?;
                    }
                }
            }
            16 => {
                if let Some(parent) = parent
                    && matches!(self.state.instances[parent as usize].kind, 13 | 33)
                {
                    return Err(Error::Unsupported("lazy rows"));
                }
                if matches!(items, Value::Record(_)) {
                    return Err(Error::Unsupported("record iteration"));
                }
                if let Value::List(range) = items {
                    let mut scope = locals.into_owned();
                    let base = node.locals as usize;
                    for i in 0..range.count {
                        let item = *self
                            .values()
                            .list(range)?
                            .get(i as usize)
                            .ok_or(Error::InvalidReference)?;
                        scope.resize(base, Value::Null);
                        scope.extend_from_slice(&[item, Value::Int(i64::from(i))]);
                        let key = match props.iter().find(|p| p.key == 40).map(|p| p.value) {
                            Some(PropertyValue::Expression(expr)) => self.eval(expr, &scope)?,
                            Some(PropertyValue::Constant(value)) => value,
                            _ => item,
                        };
                        let row = self.add(index, 19, Some(id), &scope)?;
                        self.state.instances[row as usize].row_key = Some(key);
                        for &child in children {
                            self.build(child, Some(row), &scope, depth + 1)?;
                        }
                    }
                }
            }
            _ => {
                for &child in children {
                    self.build(child, Some(id), &locals, depth + 1)?;
                }
            }
        }
        Ok(())
    }

    fn action(&mut self, id: ActionId, locals: &mut Vec<Value>, depth: usize) -> Result<()> {
        let action = self
            .doc
            .program
            .actions
            .get(id.0 as usize)
            .ok_or(Error::InvalidReference)?;
        self.ops(action.ops, locals, depth)
    }

    fn ops(&mut self, range: TableRange, locals: &mut Vec<Value>, depth: usize) -> Result<()> {
        if depth >= 64 {
            return Err(Error::Limit("action depth"));
        }
        let ops = range
            .slice(&self.doc.program.operations)
            .ok_or(Error::InvalidReference)?;
        for op in ops {
            self.budget.charge(1)?;
            match *op {
                ActionOp::Set(id, expr) => {
                    let value = self.eval(expr, locals)?;
                    *self
                        .state
                        .slots
                        .get_mut(id.0 as usize)
                        .ok_or(Error::InvalidReference)? = value;
                }
                ActionOp::Toggle(id) => {
                    let value = *self
                        .state
                        .slots
                        .get(id.0 as usize)
                        .ok_or(Error::InvalidReference)?;
                    self.state.slots[id.0 as usize] = Value::Bool(!self.values().truth(value)?);
                }
                ActionOp::SetLocal(index, expr) => {
                    let value = self.eval(expr, locals)?;
                    let index = index as usize;
                    if locals.len() <= index {
                        locals.resize(index + 1, Value::Null);
                    }
                    locals[index] = value;
                }
                ActionOp::Bind(expr) => {
                    let v = self.eval(expr, locals)?;
                    locals.push(v);
                }
                ActionOp::If(expr, yes, no) => {
                    let value = self.eval(expr, locals)?;
                    let branch = if self.values().truth(value)? { yes } else { no };
                    let scope = locals.len();
                    self.ops(branch, locals, depth + 1)?;
                    locals.truncate(scope);
                }
                ActionOp::Jump(action) => {
                    self.action(action, locals, depth + 1)?;
                    return Ok(());
                }
                _ => return Err(Error::Unsupported("action operation")),
            }
        }
        Ok(())
    }
}

impl<'a> Session<'a> {
    pub fn open(document: Document<'a>, trust: Trust) -> Result<Self> {
        Self::open_with_state(document, trust, &[])
    }

    pub fn open_with_state(
        document: Document<'a>,
        trust: Trust,
        initial: &[(SlotId, Input<'_>)],
    ) -> Result<Self> {
        if trust != Trust::App {
            return Err(Error::AccessDenied);
        }
        if document
            .sources
            .iter()
            .any(|s| !initial.iter().any(|(id, _)| *id == s.slot))
        {
            return Err(Error::Unsupported("source bindings"));
        }
        let mut frame = FrameState {
            slots: document.slots.iter().map(|s| s.initial).collect(),
            ..Default::default()
        };
        for &(slot, input) in initial {
            let value = input.value(&document.constants, &mut frame.arena)?;
            *frame
                .slots
                .get_mut(slot.0 as usize)
                .ok_or(Error::InvalidReference)? = value;
        }
        let mut turn = Turn {
            doc: &document,
            trust,
            state: &mut frame,
            budget: Budget::frame(),
        };
        turn.build(document.root, None, &[], 0)?;
        let next_identity = crate::identity::assign(
            None,
            &mut frame.instances,
            Values {
                arena: &frame.arena,
                constants: &document.constants,
            },
            1,
        )?;
        Ok(Self {
            next_identity,
            document,
            trust,
            frame,
            revision: 1,
        })
    }

    pub fn document(&self) -> &Document<'a> {
        &self.document
    }
    pub fn values(&self) -> Values<'_> {
        Values {
            constants: &self.document.constants,
            arena: &self.frame.arena,
        }
    }
    pub fn state(&self) -> &[Value] {
        &self.frame.slots
    }
    pub fn instances(&self) -> &[Instance] {
        &self.frame.instances
    }
    pub fn properties(&self) -> &[EvaluatedProperty] {
        &self.frame.properties
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }

    fn set_scalar_tree(&mut self, slot: SlotId, input: Input<'_>) -> Result<()> {
        let index = slot.0 as usize;
        let old = *self.frame.slots.get(index).ok_or(Error::InvalidReference)?;
        let revision = self
            .revision
            .checked_add(1)
            .ok_or(Error::Limit("revision"))?;
        let mark = self.frame.arena.mark();
        let result = (|| {
            let value = input.value(&self.document.constants, &mut self.frame.arena)?;
            if std::mem::discriminant(&old) == std::mem::discriminant(&value)
                && self.values().equal(old, value)?
            {
                return Ok(None);
            }
            self.frame.slots[index] = value;
            let mut turn = Turn {
                doc: &self.document,
                trust: self.trust,
                state: &mut self.frame,
                budget: Budget::frame(),
            };
            let mut patches = Vec::new();
            for n in 0..turn.state.dependencies.affected(slot).len() {
                let id = turn.state.dependencies.affected(slot)[n];
                let consumer = turn.state.dependencies.consumer(id);
                let property = consumer.property;
                turn.state.reads.clear();
                let value = match consumer.source {
                    PropertyValue::Expression(expr) => turn.eval(expr, &[])?,
                    PropertyValue::Binding(slot) => {
                        turn.state.reads.push(slot);
                        turn.state.slots[slot.0 as usize]
                    }
                    _ => return Err(Error::InvalidReference),
                };
                patches.push((id, property, value, turn.state.reads.clone()));
            }
            Ok(Some(patches))
        })();
        match result {
            Ok(Some(patches)) => {
                for (id, property, value, reads) in patches {
                    self.frame.properties[property].value = value;
                    self.frame.dependencies.replace(id, reads);
                }
                self.revision = revision;
                Ok(())
            }
            other => {
                self.frame.slots[index] = old;
                self.frame.arena.rewind(mark);
                other.map(|_| ())
            }
        }
    }

    pub fn step(&mut self, events: &[Event<'_>]) -> Result<()> {
        if events.is_empty() {
            return Ok(());
        }
        if let [Event::Set(slot, input)] = events
            && !self.frame.structural
            && self.frame.arena.used_bytes() < crate::values::STATE_BYTES / 4
        {
            return self.set_scalar_tree(*slot, *input);
        }
        let mut next = FrameState::default();
        let mut remaining = crate::values::STATE_BYTES;
        for &v in self.state() {
            self.values().charge_state(v, &mut remaining, 0)?;
            next.slots
                .push(self.values().transfer(v, &mut next.arena, 0)?);
        }
        let mut turn = Turn {
            doc: &self.document,
            trust: self.trust,
            state: &mut next,
            budget: Budget::frame(),
        };
        for event in events {
            turn.budget.charge(1)?;
            match *event {
                Event::Set(slot, input) => {
                    let value = input.value(&self.document.constants, &mut turn.state.arena)?;
                    *turn
                        .state
                        .slots
                        .get_mut(slot.0 as usize)
                        .ok_or(Error::InvalidReference)? = value;
                }
                Event::Handler(name, args) => {
                    let Some(h) = self
                        .document
                        .handlers
                        .iter()
                        .find(|h| self.document.constants.string(h.name) == Some(name))
                    else {
                        continue;
                    };
                    let mut locals = args
                        .iter()
                        .take(h.parameters as usize)
                        .map(|a| a.value(&self.document.constants, &mut turn.state.arena))
                        .collect::<Result<Vec<_>>>()?;
                    locals.resize(h.parameters as usize, Value::Null);
                    turn.action(h.action, &mut locals, 0)?;
                }
                Event::Activate { instance, property } => {
                    let instance = self
                        .instances()
                        .get(instance as usize)
                        .ok_or(Error::InvalidReference)?;
                    let props = instance
                        .properties
                        .slice(self.properties())
                        .ok_or(Error::InvalidReference)?;
                    let action = props
                        .iter()
                        .find(|p| p.key == property)
                        .and_then(|p| p.action)
                        .ok_or(Error::InvalidReference)?;
                    let locals = instance
                        .locals
                        .slice(&self.frame.locals)
                        .ok_or(Error::InvalidReference)?;
                    let mut locals = locals
                        .iter()
                        .map(|&v| self.values().transfer(v, &mut turn.state.arena, 0))
                        .collect::<Result<Vec<_>>>()?;
                    turn.action(action, &mut locals, 0)?;
                }
            }
        }
        turn.state.reads.clear();
        turn.build(self.document.root, None, &[], 0)?;
        self.next_identity = crate::identity::assign(
            Some((self.instances(), self.values())),
            &mut next.instances,
            Values {
                arena: &next.arena,
                constants: &self.document.constants,
            },
            self.next_identity,
        )?;
        self.frame = next;
        self.revision = self
            .revision
            .checked_add(1)
            .ok_or(Error::Limit("revision"))?;
        Ok(())
    }
}
