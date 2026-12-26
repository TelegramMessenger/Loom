use std::time::{Duration, Instant};

use crate::builtins;
use crate::document::{Document, Instruction};
use crate::model::{ExprId, SlotId, Trust, Value};
use crate::operations::binary;
use crate::values::{Arena, Error, Result, Values};

pub(crate) struct Budget {
    deadline: Instant,
    work: usize,
    expression: usize,
}

impl Budget {
    pub(crate) fn frame() -> Self {
        Self {
            deadline: Instant::now() + Duration::from_secs(2),
            work: 4_000_000,
            expression: 0,
        }
    }

    pub(crate) fn charge(&mut self, n: usize) -> Result<()> {
        self.work = self.work.checked_sub(n).ok_or(Error::Limit("frame work"))?;
        if self.work % 256 < n && Instant::now() > self.deadline {
            return Err(Error::Limit("evaluation time"));
        }
        Ok(())
    }

    fn instruction(&mut self, n: usize) -> Result<()> {
        self.expression = self
            .expression
            .checked_sub(n)
            .ok_or(Error::Limit("instruction limit"))?;
        self.charge(n)
    }
}

pub(crate) struct Machine<'a, 'input> {
    pub document: &'a Document<'input>,
    pub arena: &'a mut Arena,
    pub trust: Trust,
    pub hosts: &'a crate::host::Hosts<'input>,
    pub slots: &'a [Value],
    pub budget: &'a mut Budget,
    pub reads: &'a mut Vec<SlotId>,
    pub stack: &'a mut Vec<Value>,
}

impl Machine<'_, '_> {
    fn values(&self) -> Values<'_> {
        Values {
            constants: &self.document.constants,
            arena: self.arena,
        }
    }

    pub(crate) fn eval(&mut self, expr: ExprId, locals: &[Value]) -> Result<Value> {
        self.budget.expression = if self.trust == Trust::App {
            4_000_000
        } else {
            100_000
        };
        self.stack.clear();
        let result = self.run(expr, locals, 0);
        self.stack.clear();
        result
    }

    fn pop(&mut self, base: usize) -> Value {
        if self.stack.len() <= base {
            Value::Null
        } else {
            self.stack.pop().unwrap_or(Value::Null)
        }
    }

    fn run(&mut self, expr: ExprId, outer: &[Value], depth: usize) -> Result<Value> {
        use Instruction::*;
        if depth > 32 {
            return Err(Error::Limit("call depth"));
        }
        let doc = self.document;
        let program = &doc.program;
        let range = program
            .expressions
            .get(expr.0 as usize)
            .ok_or(Error::InvalidReference)?;
        let code = range
            .slice(&program.instructions)
            .ok_or(Error::InvalidReference)?;
        let base = self.stack.len();
        let mut locals = std::borrow::Cow::Borrowed(outer);
        let mut frame = false;
        let mut pc = 0;
        while let Some(instr) = code.get(pc) {
            self.budget.instruction(1)?;
            if self.stack.len() - base > 256 {
                return Err(Error::Limit("stack limit"));
            }
            pc += 1;
            let out = match *instr {
                Push(v) => v,
                Slot(id) => {
                    self.reads.push(id);
                    *self
                        .slots
                        .get(id.0 as usize)
                        .ok_or(Error::InvalidReference)?
                }
                Local(id) => locals.get(id as usize).copied().unwrap_or(Value::Null),
                Field(id) => {
                    let v = self.pop(base);
                    let field = doc.constants.string(id).ok_or(Error::InvalidReference)?;
                    self.values().lookup(v, field)?
                }
                Index => {
                    let index = self.pop(base);
                    let source = self.pop(base);
                    let v = self.values();
                    match source {
                        Value::List(range) => {
                            let items = v.list(range)?;
                            v.integer(index)
                                .and_then(|i| usize::try_from(i).ok())
                                .and_then(|i| items.get(i))
                                .copied()
                                .unwrap_or(Value::Null)
                        }
                        Value::Record(_) => v.lookup(source, &v.text(index)?)?,
                        Value::String(_) => return Err(Error::Unsupported("grapheme index")),
                        _ => Value::Null,
                    }
                }
                Unary(op) => {
                    let v = self.pop(base);
                    match (op, v) {
                        (0, _) => Value::Bool(!self.values().truth(v)?),
                        (_, Value::Int(i)) if i != i64::MIN => Value::Int(-i),
                        _ => Value::Double(-self.values().double(v).unwrap_or(0.0)),
                    }
                }
                Binary(op) => {
                    let b = self.pop(base);
                    let a = self.pop(base);
                    binary(&doc.constants, self.arena, op, a, b)?
                }
                Jump(target) => {
                    pc = target as usize;
                    continue;
                }
                JumpIfFalse(target) => {
                    let v = self.pop(base);
                    if !self.values().truth(v)? {
                        pc = target as usize;
                    }
                    continue;
                }
                ShortCircuit(op, target) => {
                    let v = self.pop(base);
                    if !self.values().decides(op, v)? {
                        continue;
                    }
                    pc = target as usize;
                    v
                }
                Call(op, n) => {
                    let start = base.max(self.stack.len().saturating_sub(n as usize));
                    let args = &self.stack[start..];
                    self.budget
                        .instruction(builtins::cost(self.values(), op, args)?)?;
                    let value = crate::builtin_table::call(&doc.constants, self.arena, op, args)?;
                    self.stack.truncate(start);
                    value
                }
                Concat(n) | List(n) => {
                    let start = base.max(self.stack.len().saturating_sub(n as usize));
                    let args = &self.stack[start..];
                    let value = if matches!(instr, List(_)) {
                        self.arena.list(args)?
                    } else if let Some(text) = builtins::join(self.values(), args, "")? {
                        self.budget.instruction(text.len() >> 5)?;
                        self.arena.string(text)?
                    } else {
                        Value::Null
                    };
                    self.stack.truncate(start);
                    value
                }
                Record(keys) => {
                    let keys = keys
                        .slice(&program.literal_keys)
                        .ok_or(Error::InvalidReference)?;
                    let start = base.max(self.stack.len().saturating_sub(keys.len()));
                    let args = &self.stack[start..];
                    let value = self.arena.record(
                        &doc.constants,
                        &keys[keys.len() - args.len()..],
                        args,
                    )?;
                    self.stack.truncate(start);
                    value
                }
                Host(f, n) => {
                    let start = base.max(self.stack.len().saturating_sub(n as usize));
                    let reply =
                        self.hosts
                            .pure(doc, self.arena, f, &self.stack[start..], self.trust)?;
                    self.stack.truncate(start);
                    reply
                }
                Apply(f, n) => {
                    let start = base.max(self.stack.len().saturating_sub(n as usize));
                    let args = self.stack[start..].to_vec();
                    self.stack.truncate(start);
                    self.run(f, &args, depth + 1)?
                }
                Each(op, f, offset) => {
                    let initial = if op == 11 {
                        self.pop(base)
                    } else {
                        Value::Null
                    };
                    let source = self.pop(base);
                    let mut scope = locals.to_vec();
                    scope.resize(offset as usize, Value::Null);
                    self.each(op, f, source, initial, scope, depth + 1)?
                }
                Frame(size) => {
                    frame = true;
                    let n = locals.len().max(size as usize);
                    locals.to_mut().resize(n, Value::Null);
                    continue;
                }
                Store(index) => {
                    let v = self.pop(base);
                    if frame && let Some(slot) = locals.to_mut().get_mut(index as usize) {
                        *slot = v;
                    }
                    continue;
                }
            };
            self.stack.push(out);
        }
        let v = self.pop(base);
        self.stack.truncate(base);
        Ok(v)
    }

    fn each(
        &mut self,
        op: u8,
        f: ExprId,
        source: Value,
        initial: Value,
        mut scope: Vec<Value>,
        depth: usize,
    ) -> Result<Value> {
        use Value::*;
        let source = if matches!(source, Record(_)) {
            builtins::call(&self.document.constants, self.arena, 111, &[source])?
        } else {
            source
        };
        let count = match source {
            List(range) => self.values().list(range)?.len(),
            _ => 0,
        };
        let mut acc = if op == 2 { Int(0) } else { initial };
        let mut hits = 0;
        let mut out = Vec::new();
        let mut best = None;
        let base = scope.len();
        for i in 0..count {
            self.budget.instruction(1)?;
            let List(range) = source else {
                return Err(Error::InvalidReference);
            };
            let item = self.values().list(range)?[i];
            scope.truncate(base);
            if op == 11 {
                scope.push(acc);
            }
            scope.extend_from_slice(&[item, Int(i as i64)]);
            let result = self.run(f, &scope, depth)?;
            let v = self.values();
            match op {
                0 | 3 => out.push(result),
                12 => {
                    if matches!(result, Null | List(_) | Record(_)) {
                        return Ok(Null);
                    }
                    out.push(result);
                }
                1 => {
                    if v.truth(result)? {
                        out.push(item);
                    }
                }
                2 => acc = binary(&self.document.constants, self.arena, 0, acc, result)?,
                4 => {
                    if v.truth(result)? {
                        return Ok(Bool(true));
                    }
                }
                5 => {
                    if !v.truth(result)? {
                        return Ok(Bool(false));
                    }
                }
                6 => hits += i64::from(v.truth(result)?),
                7 => {
                    if v.truth(result)? {
                        return Ok(item);
                    }
                }
                8 => {
                    if v.truth(result)? {
                        return Ok(Int(i as i64));
                    }
                }
                9 | 10 => {
                    let order = if op == 9 {
                        std::cmp::Ordering::Less
                    } else {
                        std::cmp::Ordering::Greater
                    };
                    if best.is_none() || v.compare(result, best.unwrap_or(Null))? == Some(order) {
                        best = Some(result);
                        acc = item;
                    }
                }
                11 => acc = result,
                _ => return Err(Error::Unsupported("collection operation")),
            }
        }
        Ok(match op {
            0 | 1 => self.arena.list(&out)?,
            2 | 9..=11 => acc,
            3 | 12 => builtins::collection::finish_each(
                &self.document.constants,
                self.arena,
                op,
                source,
                &out,
            )?,

            4 => Bool(false),
            5 => Bool(true),
            6 => Int(hits),
            7 => Null,
            8 => Int(-1),
            _ => return Err(Error::Unsupported("collection operation")),
        })
    }
}
