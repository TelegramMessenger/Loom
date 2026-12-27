use super::*;
use std::collections::HashMap;

const TOO_BIG: &str = "shader program does not fit the CPU evaluator";

pub(super) fn compile<const N: usize>(p: &Program) -> Result<Machine<N>> {
    let reserved = 32 + Input::ALL.iter().filter(|i| i.available(p.kind)).map(|i| i.ty().components()).sum::<usize>();
    let mut b = Builder {
        p,
        code: vec![],
        prepare: vec![],
        calls: vec![vec![]; p.functions.len()],
        owner: None,
        idle: false,
        frames: vec![],
        registers: vec![],
        stable: vec![],
        literals: HashMap::new(),
        inputs: [None; Input::ALL.len()],
        arguments: [None; 8],
        dynamic_arguments: None,
        widths: vec![],
        globals: vec![],
        locals: vec![],
        result: 0,
        charged: reserved,
        cost: 0.,
        deepest: 0,
        read: vec![],
        writes: vec![],
    };
    for (&t, values) in p.globals.iter().zip(&p.global_values) {
        let at = b.alloc(t.components())?;
        b.globals.push(at);
        let n = t.element().components();
        for (k, v) in values.iter().enumerate() {
            let src = b.expr(v, 1)?;
            b.copy(at + k * n, src, n);
        }
    }
    let constants = std::mem::take(&mut b.prepare);
    for (i, f) in p.functions.iter().enumerate() {
        b.owner = Some(i);
        b.cost = 0.;
        b.deepest = 0;
        b.locals = f.locals.iter().map(|t| b.alloc(t.components())).collect::<Result<_>>()?;
        b.result = b.alloc(f.returns.components())?;
        b.read = vec![false; f.locals.len()];
        b.writes = vec![0; f.locals.len()];
        writes(&f.body, &mut b.writes);
        let start = b.code.len();
        b.block(&f.body, 1)?;
        if b.deepest > Machine::<N>::MAX_LEVELS {
            return Err(TOO_BIG.into());
        }
        let clear = b.locals.get(f.parameters).copied().unwrap_or(b.result);
        b.frames.push(Frame {
            locals: std::mem::take(&mut b.locals),
            clear,
            result: b.result,
            width: f.returns.components(),
            body: start..b.code.len(),
            depth: b.deepest,
            cost: b.cost,
        });
    }
    let mut used = vec![false; p.functions.len()];
    if let Some(entry) = used.last_mut() {
        *entry = true
    }
    for i in (0..used.len()).rev() {
        if used[i] {
            for &callee in &b.calls[i] {
                used[callee] = true
            }
        }
    }
    let settled = constants.len();
    let mut prepare: Vec<Op> = constants
        .into_iter()
        .chain(b.prepare)
        .filter(|(owner, _)| owner.is_none_or(|i| used[i]))
        .map(|(_, op)| op)
        .collect();
    pack::pack(
        &b.widths,
        &mut b.registers,
        (&mut prepare, settled),
        &mut b.code,
        &mut b.frames,
        (&mut b.inputs, b.literals.get(&0).copied()),
        &mut b.arguments,
    );
    let mut registers: Vec<_> = b.registers.into_iter().map(|v| [v; N]).collect();
    let mut flow = Flow { active: u32::MAX, ..Flow::default() };
    run(&prepare, 0..settled, &b.frames, &mut registers, &mut flow, &mut |_, _, _| [0.; 4]);
    prepare.drain(..settled);
    Ok(Machine {
        kind: p.kind,
        code: b.code.into(),
        prepare: prepare.into(),
        frames: b.frames.into(),
        registers,
        inputs: b.inputs,
        arguments: b.arguments,
        dirty: true,
        slopes: false,
    })
}

fn writes(body: &[Stmt], counts: &mut [usize]) {
    for s in body {
        match s {
            Stmt::Assign(i, _, _) => counts[*i] += 1,
            Stmt::Branch(_, a, b) => {
                writes(a, counts);
                writes(b, counts)
            }
            Stmt::Loop { slot, body, .. } => {
                counts[*slot] += 1;
                writes(body, counts)
            }
            _ => {}
        }
    }
}

struct Builder<'a> {
    p: &'a Program,
    code: Vec<Op>,
    prepare: Vec<(Option<usize>, Op)>,
    calls: Vec<Vec<usize>>,
    owner: Option<usize>,
    idle: bool,
    frames: Vec<Frame>,
    registers: Vec<f32>,
    stable: Vec<bool>,
    literals: HashMap<u32, usize>,
    inputs: [Option<usize>; Input::ALL.len()],
    arguments: [Option<usize>; 8],
    dynamic_arguments: Option<usize>,
    widths: Vec<usize>,
    globals: Vec<usize>,
    locals: Vec<usize>,
    result: usize,
    charged: usize,
    cost: f64,
    deepest: usize,
    read: Vec<bool>,
    writes: Vec<usize>,
}

impl Builder<'_> {
    fn reserve(&mut self, n: usize, stable: bool) -> usize {
        self.widths.push(n);
        let at = self.registers.len();
        self.registers.resize(at + n, 0.);
        self.stable.resize(at + n, stable);
        at
    }
    fn charge(&mut self, n: usize) -> Result<()> {
        self.charged += n;
        if self.charged > Machine::<4>::MAX_REGISTERS {
            return Err(TOO_BIG.into());
        }
        self.cost += n as f64;
        Ok(())
    }
    fn alloc(&mut self, n: usize) -> Result<usize> {
        self.charge(n)?;
        Ok(self.reserve(n, false))
    }
    fn literal(&mut self, x: f32) -> Result<usize> {
        self.charge(1)?;
        if let Some(&at) = self.literals.get(&x.to_bits()) {
            return Ok(at);
        }
        let at = self.reserve(1, true);
        self.registers[at] = x;
        self.literals.insert(x.to_bits(), at);
        Ok(at)
    }
    fn ty(&self, e: &Expr) -> Result<Type> {
        self.p.type_of(e, self.frames.len())
    }
    fn emit(&mut self, op: Op, dst: usize, n: usize, stable: bool) {
        if stable {
            self.stable[dst..dst + n].fill(true);
            if !self.idle {
                self.prepare.push((self.owner, op))
            }
        } else {
            self.code.push(op)
        }
    }
    fn eval(&mut self, k: Kernel, dst: usize, args: [usize; 3], arity: usize) {
        let stable = !k.active_only() && args[..arity].iter().all(|&a| self.stable[a]);
        self.emit(Op::Eval(k, dst, args), dst, 1, stable)
    }
    fn copy(&mut self, dst: usize, src: usize, n: usize) {
        for i in 0..n {
            self.eval(Kernel::Copy, dst + i, [src + i, 0, 0], 1)
        }
    }
    fn block(&mut self, body: &[Stmt], d: usize) -> Result<()> {
        self.deepest = self.deepest.max(d);
        for s in body {
            match s {
                Stmt::Assign(slot, path, e) => {
                    let dst = self.locals[*slot];
                    let n = self.ty(e)?.components();
                    let start = self.code.len();
                    let mut steps = Vec::new();
                    let mut t = self.p.functions[self.frames.len()].locals[*slot];
                    for step in path {
                        if let PathStep::Index(i) = step {
                            steps.push(Index {
                                at: self.expr(i, d + 1)?,
                                last: t.len_for_index() - 1,
                                width: t.element().components(),
                                unsigned: self.ty(i)?.scalar == Scalar::Uint,
                            });
                            t = t.element();
                        }
                    }
                    let index_ops = self.code.len() - start;
                    let src = self.expr(e, d + 1)?;
                    if index_ops != 0 {
                        self.code[start..].rotate_left(index_ops);
                    }
                    self.cost += (1 + n) as f64;
                    if path.is_empty() {
                        let invariant = d == 1
                            && self.frames.len() + 1 == self.p.functions.len()
                            && !self.read[*slot]
                            && self.writes[*slot] == 1
                            && self.stable[src..src + n].iter().all(|&v| v);
                        self.emit(Op::Store(dst, src, n), dst, n, invariant);
                    } else {
                        let map = if let Some(PathStep::Swizzle(c)) = path.last() {
                            if n > 1 && src == dst {
                                let known = self.cost;
                                self.charge(n)?;
                                self.cost = known;
                            }
                            c.clone()
                        } else {
                            (0..n as u8).collect()
                        };
                        if steps.is_empty() && n == 1 {
                            self.code.push(Op::Store(dst + map[0] as usize, src, 1))
                        } else {
                            self.code.push(Op::Scatter(Box::new(Assignment { dst, src, steps, map })))
                        }
                    }
                }
                Stmt::Branch(c, a, b) => {
                    self.cost += 1.;
                    let cond = self.expr(c, d + 1)?;
                    let pc = self.code.len();
                    self.code.push(Op::Result);
                    self.block(a, d + 1)?;
                    let no = self.code.len();
                    self.block(b, d + 1)?;
                    self.code[pc] = Op::Branch { cond, no, end: self.code.len() };
                }
                Stmt::Loop { slot, start, count, step, body } => {
                    let outside = std::mem::take(&mut self.cost);
                    let pc = self.code.len();
                    self.code.push(Op::Result);
                    let idle = self.idle;
                    self.idle |= *count == 0;
                    self.block(body, d + 1)?;
                    self.idle = idle;
                    self.cost = outside + if *count == 0 { 0. } else { (self.cost + 1.) * *count as f64 };
                    self.code[pc] = Op::Loop {
                        at: self.locals[*slot],
                        start: *start,
                        count: *count,
                        step: *step,
                        end: self.code.len(),
                    };
                }
                Stmt::Result(e) => {
                    let width = self.p.functions[self.frames.len()].returns.components();
                    self.cost += (1 + width) as f64;
                    if let Some(e) = e {
                        let src = self.expr(e, d + 1)?;
                        self.code.push(Op::Store(self.result, src, width))
                    }
                    self.code.push(Op::Result);
                }
                Stmt::Exit => self.code.push(Op::Exit),
                Stmt::Skip => self.code.push(Op::Skip),
            }
        }
        Ok(())
    }
    fn gated(&mut self, cond: usize, yes: bool, e: &Expr, d: usize) -> Result<usize> {
        let pc = self.code.len();
        self.code.push(Op::Result);
        let at = self.expr(e, d)?;
        if self.code.len() == pc + 1 {
            self.code.pop();
        } else {
            self.code[pc] = Op::Gate { cond, yes, skip: self.code.len() - pc - 1 }
        }
        Ok(at)
    }
    fn expr(&mut self, e: &Expr, depth: usize) -> Result<usize> {
        self.deepest = self.deepest.max(depth);
        let d = depth + 1;
        match e {
            Expr::Float(v) => self.literal(*v),
            Expr::Int(i) => self.literal(f32::from_bits(*i as u32)),
            Expr::Uint(i) => self.literal(f32::from_bits(*i)),
            Expr::Bool(b) => self.literal(*b as u8 as f32),
            Expr::Local(i) => {
                self.read[*i] = true;
                Ok(self.locals[*i])
            }
            Expr::Global(i) => Ok(self.globals[*i]),
            Expr::Input(i) => {
                let id = *i as usize;
                if let Some(at) = self.inputs[id] {
                    return Ok(at);
                }
                let at = self.reserve(i.ty().components(), !varying(*i));
                self.inputs[id] = Some(at);
                Ok(at)
            }
            Expr::Argument(i) => {
                let constant = match **i {
                    Expr::Int(k) => Some(k.clamp(0, 7) as usize),
                    Expr::Uint(k) => Some(k.min(7) as usize),
                    _ => None,
                };
                if let Some(k) = constant {
                    self.deepest = self.deepest.max(d);
                    self.charge(5)?;
                    if let Some(at) = self.arguments[k] {
                        return Ok(at);
                    }
                    let at = self.reserve(4, true);
                    self.arguments[k] = Some(at);
                    return Ok(at);
                }
                let base = if let Some(at) = self.dynamic_arguments {
                    at
                } else {
                    let at = self.reserve(32, true);
                    let prior = std::mem::take(&mut self.prepare);
                    let (owner, idle) = (self.owner.take(), std::mem::take(&mut self.idle));
                    for k in 0..8 {
                        if let Some(old) = self.arguments[k] {
                            self.copy(old, at + k * 4, 4)
                        }
                        self.arguments[k] = Some(at + k * 4);
                    }
                    self.prepare.extend(prior);
                    (self.owner, self.idle) = (owner, idle);
                    self.dynamic_arguments = Some(at);
                    at
                };
                let at = self.expr(i, d)?;
                let index = Index { at, last: 7, width: 4, unsigned: self.ty(i)?.scalar == Scalar::Uint };
                let dst = self.alloc(4)?;
                self.emit(Op::Gather { dst, base, index }, dst, 4, self.stable[at]);
                Ok(dst)
            }
            Expr::Unary(_, a) | Expr::Convert(_, a) => {
                let t = self.ty(a)?;
                let k = match e {
                    Expr::Unary(op, _) => Kernel::Unary(*op, t.scalar),
                    _ => Kernel::Convert(t.scalar, self.ty(e)?.scalar),
                };
                let at = self.expr(a, d)?;
                let dst = self.alloc(t.components())?;
                for j in 0..t.components() {
                    self.eval(k, dst + j, [at + j, 0, 0], 1)
                }
                Ok(dst)
            }
            Expr::Binary(op, a, b) => {
                let (x, y, t) = (self.ty(a)?, self.ty(b)?, self.ty(e)?);
                let aa = self.expr(a, d)?;
                let ba = if matches!(op, Binary::And | Binary::Or) {
                    self.gated(aa, *op == Binary::And, b, d)?
                } else {
                    self.expr(b, d)?
                };
                let dst = self.alloc(t.components())?;
                if *op == Binary::Multiply && (x.is_matrix() || y.is_matrix()) && !x.is_scalar() && !y.is_scalar() {
                    let size = y.size as usize;
                    self.cost += ((size - 1) * t.components()) as f64;
                    let stable = self.stable[aa..aa + x.components()]
                        .iter()
                        .chain(&self.stable[ba..ba + y.components()])
                        .all(|&v| v);
                    self.emit(
                        Op::Product {
                            dst,
                            a: aa,
                            b: ba,
                            size,
                            rows: if x.is_vector() { 1 } else { size },
                            cols: y.columns as usize,
                        },
                        dst,
                        t.components(),
                        stable,
                    )
                } else {
                    for j in 0..t.components() {
                        let right = b;
                        let a = aa + if x.is_scalar() { 0 } else { j };
                        let b = ba + if y.is_scalar() { 0 } else { j };
                        let args = if !t.is_scalar()
                            && t.scalar == Scalar::Float
                            && matches!(op, Binary::Add | Binary::Multiply)
                        {
                            [b, a, 0]
                        } else {
                            [a, b, 0]
                        };
                        if let (Binary::Remainder, Expr::Int(divisor)) = (op, &**right)
                            && divisor.unsigned_abs().is_power_of_two()
                        {
                            self.eval(Kernel::RemainderMask(divisor.unsigned_abs() - 1), dst + j, args, 1);
                        } else {
                            self.eval(Kernel::Binary(*op, x.scalar), dst + j, args, 2)
                        }
                    }
                }
                Ok(dst)
            }
            Expr::Select(c, a, b) => {
                let cond = self.expr(c, d)?;
                let x = self.gated(cond, true, a, d)?;
                let y = self.gated(cond, false, b, d)?;
                let n = self.ty(a)?.components();
                let dst = self.alloc(n)?;
                for k in 0..n {
                    self.eval(Kernel::Select, dst + k, [cond, x + k, y + k], 3)
                }
                Ok(dst)
            }
            Expr::Call(i, args) => {
                if !self.idle {
                    self.calls[self.frames.len()].push(*i)
                }
                let f = &self.frames[*i];
                let n = f.width;
                self.deepest = self.deepest.max(depth + f.depth);
                self.cost += f.cost + (1 + n) as f64;
                let mut params = vec![];
                for (j, a) in args.iter().enumerate() {
                    let at = self.expr(a, d)?;
                    params.push((self.frames[*i].locals[j], at, self.p.functions[*i].locals[j].components()))
                }
                let dst = self.alloc(n)?;
                self.cost += params.iter().map(|p| p.2).sum::<usize>() as f64;
                for (to, from, n) in params {
                    self.code.push(Op::Store(to, from, n))
                }
                self.code.push(Op::Call { function: *i, dst });
                Ok(dst)
            }
            Expr::Intrinsic(k, args) => self.intrinsic(*k, args, d),
            Expr::Construct(t, args) => {
                let n = t.components();
                let dst = self.alloc(n)?;
                let mut offset = 0;
                for a in args {
                    let at = self.expr(a, d)?;
                    let width = self.ty(a)?.components();
                    if width == 1 && args.len() == 1 {
                        for k in 0..n {
                            self.copy(dst + k, at, 1)
                        }
                    } else {
                        self.copy(dst + offset, at, width)
                    }
                    offset += width;
                }
                Ok(dst)
            }
            Expr::Swizzle(a, c) => {
                let at = self.expr(a, d)?;
                if c.len() == 1 {
                    self.charge(1)?;
                    return Ok(at + c[0] as usize);
                }
                let dst = self.alloc(c.len())?;
                for (j, &k) in c.iter().enumerate() {
                    self.copy(dst + j, at + k as usize, 1)
                }
                Ok(dst)
            }
            Expr::Index(a, i) => {
                let t = self.ty(a)?;
                let base = self.expr(a, d)?;
                let at = self.expr(i, d)?;
                let width = t.element().components();
                let index =
                    Index { at, last: t.len_for_index() - 1, width, unsigned: self.ty(i)?.scalar == Scalar::Uint };
                let dst = self.alloc(width)?;
                let stable = self.stable[at] && self.stable[base..base + t.components()].iter().all(|&v| v);
                self.emit(Op::Gather { dst, base, index }, dst, width, stable);
                Ok(dst)
            }
            Expr::Sample(tex, uv, lod) => {
                let at = self.expr(uv, d)?;
                let lod = lod.as_deref().map(|e| self.expr(e, d)).transpose()?;
                let dst = self.alloc(4)?;
                self.code.push(Op::Sample(*tex, dst, at, lod));
                Ok(dst)
            }
        }
    }

    fn intrinsic(&mut self, k: Intrinsic, args: &[Expr], d: usize) -> Result<usize> {
        use Intrinsic::*;
        let mut bases = [0; 3];
        let mut types = [Type::FLOAT; 3];
        for (j, a) in args.iter().enumerate() {
            bases[j] = self.expr(a, d)?;
            types[j] = self.ty(a)?
        }
        let ty = types[0];
        let n = ty.components();
        let width = k.result(&types[..args.len()]).ok_or(TOO_BIG)?.components();
        let dst = self.alloc(width)?;
        match k {
            Exp | Exp2 | Log | Log2 | Sin | Cos | Tan | Asin | Acos | Atan | Sinh | Cosh | Tanh | Pow | Atan2 => {
                self.cost += (15 * n) as f64
            }
            Determinant => {
                self.cost += match ty.size {
                    2 => 7.,
                    3 => 14.,
                    _ => 100.,
                }
            }
            _ => {}
        }
        if matches!(
            k,
            Length | Dot | Distance | Cross | Normalize | Reflect | Refract | Faceforward | Transpose | Determinant
        ) {
            let stable =
                (0..args.len()).all(|j| self.stable[bases[j]..bases[j] + types[j].components()].iter().all(|&v| v));
            self.emit(Op::Geometry(k, dst, bases, ty.size as usize), dst, width, stable);
        } else {
            for j in 0..n {
                self.eval(Kernel::Intrinsic(k, ty.scalar), dst + j, bases.map(|base| base + j), args.len())
            }
        }
        Ok(dst)
    }
}
