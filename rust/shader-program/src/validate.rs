use crate::*;

const BAD: &str = "bad shader expression";

impl Intrinsic {
    pub fn arity(self) -> usize {
        use Intrinsic::*;
        match self {
            Distance | Dot | Cross | Reflect | Pow | Atan2 | Fmod | Mod | Min | Max | Step => 2,
            Refract | Faceforward | Clamp | Mix | Smoothstep | Fma => 3,
            _ => 1,
        }
    }
    pub fn result(self, args: &[Type]) -> Option<Type> {
        use Intrinsic::*;
        if args.len() != self.arity() {
            return None;
        }
        let a = args[0];
        if self == Transpose {
            return a.is_matrix().then_some(a);
        }
        if self == Determinant {
            return a.is_matrix().then_some(Type::FLOAT);
        }
        if a.columns != 1 || a.is_array() {
            return None;
        }
        if self == Refract {
            return (a.is_vector() && a.scalar == Scalar::Float && a == args[1] && args[2] == Type::FLOAT).then_some(a);
        }
        if !args.iter().all(|&t| t == a) {
            return None;
        }
        if a.scalar != Scalar::Float {
            return (a.is_integer() && matches!(self, Abs | Min | Max | Clamp)).then_some(a);
        }
        match self {
            Length | Distance | Dot => Some(Type::FLOAT),
            Cross => (a == Type::FLOAT3).then_some(a),
            Reflect | Faceforward | Normalize => a.is_vector().then_some(a),
            _ => Some(a),
        }
    }
}

impl Binary {
    fn result(self, a: Type, b: Type) -> Option<Type> {
        use Binary::*;
        if a.is_array() || b.is_array() || a.scalar != b.scalar {
            return None;
        }
        let numeric = a.scalar != Scalar::Bool;
        match self {
            Add | Subtract | Multiply | Divide if numeric => {
                if a == b || b.is_scalar() && (a.is_vector() || a.is_matrix() && matches!(self, Multiply | Divide)) {
                    Some(a)
                } else if a.is_scalar() && (b.is_vector() || b.is_matrix() && self == Multiply) {
                    Some(b)
                } else if self == Multiply
                    && a.size == b.size
                    && (a.is_matrix() && b.is_vector() || a.is_vector() && b.is_matrix())
                {
                    Some(Type::vector(Scalar::Float, a.size))
                } else {
                    None
                }
            }
            Remainder | BitAnd | BitOr | BitXor | ShiftLeft | ShiftRight if a.is_integer() && a == b => Some(a),
            Less | LessEqual | Greater | GreaterEqual if numeric && a.is_scalar() && a == b => Some(Type::BOOL),
            Equal | NotEqual if a.is_scalar() && a == b => Some(Type::BOOL),
            And | Or if a == Type::BOOL && b == a => Some(a),
            _ => None,
        }
    }
}

impl Program {
    pub fn validate(&self) -> Result<()> {
        self.check(false)
    }
    pub(crate) fn check(&self, emitting: bool) -> Result<()> {
        if self.functions.is_empty() || self.functions.len() > limits::FUNCTIONS {
            return Err("a shader program needs an entry function".into());
        }
        if self.globals.len() != self.global_values.len() || self.globals.len() > limits::LOCALS {
            return Err("bad shader constants".into());
        }
        let mut check = Checker { program: self, emitting, index: self.functions.len(), nodes: 0, loops: vec![] };
        for (&t, values) in self.globals.iter().zip(&self.global_values) {
            if !t.valid() || t.columns != 1 || values.len() != t.count.max(1) as usize {
                return Err("bad shader constant".into());
            }
            for v in values {
                if !constant(v, 0) || check.ty(v, 0)? != t.element() {
                    return Err("bad shader constant".into());
                }
            }
        }
        for (index, f) in self.functions.iter().enumerate() {
            if f.parameters > f.locals.len()
                || f.locals.len() > limits::LOCALS
                || !f.returns.valid()
                || f.returns.is_array()
            {
                return Err("bad shader function".into());
            }
            for (i, t) in f.locals.iter().enumerate() {
                if !t.valid() || i < f.parameters && t.is_array() {
                    return Err("bad shader local".into());
                }
            }
            if index + 1 == self.functions.len() && (f.parameters != 0 || f.returns != self.kind.returns()) {
                return Err(format!("the shader entry returns {}", self.kind.returns()));
            }
            check.index = index;
            check.block(f, &f.body, 1, 1)?;
        }
        Ok(())
    }
    pub fn type_of(&self, e: &Expr, function: usize) -> Result<Type> {
        Checker { program: self, emitting: false, index: function, nodes: 0, loops: vec![] }.ty(e, 0)
    }
}

fn constant(e: &Expr, d: usize) -> bool {
    d <= limits::DEPTH * 4
        && match e {
            Expr::Float(_) | Expr::Int(_) | Expr::Uint(_) | Expr::Bool(_) => true,
            Expr::Construct(_, args) => args.len() <= 16 && args.iter().all(|a| constant(a, d + 1)),
            Expr::Unary(Unary::Negate, a) => constant(a, d + 1),
            _ => false,
        }
}

struct Checker<'a> {
    program: &'a Program,
    emitting: bool,
    index: usize,
    nodes: usize,
    loops: Vec<usize>,
}

impl Checker<'_> {
    fn count(&mut self) -> Result<()> {
        self.nodes += 1;
        if self.nodes > limits::NODES {
            return Err("shader program is too large".into());
        }
        Ok(())
    }
    fn block(&mut self, f: &Function, body: &[Stmt], iterations: usize, depth: usize) -> Result<()> {
        for s in body {
            self.count()?;
            if depth > limits::DEPTH {
                return Err("bad shader statement".into());
            }
            let d = depth + 1;
            match s {
                Stmt::Assign(slot, path, e) => {
                    let bad = "bad shader assignment";
                    let mut t = *f.locals.get(*slot).ok_or(bad)?;
                    if path.len() > 4 || self.loops.contains(slot) {
                        return Err(bad.into());
                    }
                    for (i, step) in path.iter().enumerate() {
                        match step {
                            PathStep::Swizzle(c) => {
                                if !t.is_vector()
                                    || i + 1 != path.len()
                                    || c.is_empty()
                                    || c.len() > 4
                                    || c.iter().enumerate().any(|(i, &k)| k >= t.size || c[..i].contains(&k))
                                {
                                    return Err(bad.into());
                                }
                                t = Type::vector(t.scalar, c.len() as u8)
                            }
                            PathStep::Index(e) => {
                                if !matches!(self.ty(e, d)?, Type::INT | Type::UINT) || t.is_scalar() {
                                    return Err(bad.into());
                                }
                                t = t.element()
                            }
                        }
                    }
                    if self.ty(e, d)? != t || t.is_array() {
                        return Err(format!("assigned value does not match {t}"));
                    }
                }
                Stmt::Branch(c, a, b) => {
                    if self.ty(c, d)? != Type::BOOL {
                        return Err("a condition is a bool".into());
                    }
                    self.block(f, a, iterations, d)?;
                    self.block(f, b, iterations, d)?;
                }
                Stmt::Loop { slot, start, count, step, body } => {
                    if !matches!(f.locals.get(*slot).copied(), Some(Type::INT | Type::UINT))
                        || self.loops.contains(slot)
                        || *count > limits::LOOP_ITERATIONS
                        || *step == 0
                        || i32::try_from(*start as i64 + *count as i64 * *step as i64).is_err()
                    {
                        return Err("bad shader loop".into());
                    }
                    let total = iterations * (*count).max(1);
                    if total > limits::NESTED_ITERATIONS {
                        return Err(format!("nested shader loops run at most {} times", limits::NESTED_ITERATIONS));
                    }
                    self.loops.push(*slot);
                    self.block(f, body, total, d)?;
                    self.loops.pop();
                }
                Stmt::Result(None) if self.emitting => {}
                Stmt::Result(e) => {
                    if e.as_ref().map(|e| self.ty(e, d)).transpose()? != Some(f.returns) {
                        return Err(format!("a return value must be {}", f.returns));
                    }
                }
                Stmt::Exit | Stmt::Skip => {
                    if self.loops.is_empty() {
                        return Err("break and continue belong in a loop".into());
                    }
                }
            }
        }
        Ok(())
    }

    fn ty(&mut self, e: &Expr, depth: usize) -> Result<Type> {
        self.count()?;
        if depth > limits::DEPTH * 4 {
            return Err(BAD.into());
        }
        let d = depth + 1;
        let p = self.program;
        let kind = p.kind;
        match e {
            Expr::Float(_) => Ok(Type::FLOAT),
            Expr::Int(_) => Ok(Type::INT),
            Expr::Uint(_) => Ok(Type::UINT),
            Expr::Bool(_) => Ok(Type::BOOL),
            Expr::Local(i) => {
                p.functions.get(self.index).and_then(|f| f.locals.get(*i)).copied().ok_or_else(|| BAD.into())
            }
            Expr::Global(i) => p.globals.get(*i).copied().ok_or_else(|| BAD.into()),
            Expr::Input(i) => {
                if !i.available(kind)
                    || matches!(i, Input::Position | Input::Color)
                        && self.index.checked_add(1) != Some(p.functions.len())
                {
                    return Err(format!("{} is not available in a {} shader", i.name(), kind.name()));
                }
                Ok(i.ty())
            }
            Expr::Argument(i) => {
                if matches!(self.ty(i, d)?, Type::INT | Type::UINT) {
                    Ok(Type::FLOAT4)
                } else {
                    Err(BAD.into())
                }
            }
            Expr::Unary(op, a) => {
                let a = self.ty(a, d)?;
                let valid = match op {
                    Unary::Negate => !a.is_array() && matches!(a.scalar, Scalar::Float | Scalar::Int),
                    Unary::Not => a == Type::BOOL,
                    Unary::BitNot => a.is_integer(),
                };
                valid.then_some(a).ok_or_else(|| BAD.into())
            }
            Expr::Binary(op, a, b) => op.result(self.ty(a, d)?, self.ty(b, d)?).ok_or_else(|| BAD.into()),
            Expr::Select(c, a, b) => {
                let t = self.ty(a, d)?;
                if self.ty(c, d)? != Type::BOOL || self.ty(b, d)? != t || t.is_array() {
                    return Err(BAD.into());
                }
                Ok(t)
            }
            Expr::Call(i, args) => {
                if *i >= self.index {
                    return Err("shader functions call only functions declared before them".into());
                }
                let f = p.functions.get(*i).ok_or(BAD)?;
                if args.len() > 16 || args.len() != f.parameters || args.len() > f.locals.len() {
                    return Err(BAD.into());
                }
                for (arg, &t) in args.iter().zip(&f.locals) {
                    if self.ty(arg, d)? != t {
                        return Err(BAD.into());
                    }
                }
                Ok(f.returns)
            }
            Expr::Intrinsic(k, args) => {
                let ts = self.types(args, d)?;
                k.result(&ts[..args.len()]).ok_or_else(|| format!("bad arguments to {}", k.name()))
            }
            Expr::Construct(t, args) => {
                if !t.valid() || t.is_array() || args.is_empty() {
                    return Err(BAD.into());
                }
                let ts = self.types(args, d)?;
                let ts = &ts[..args.len()];
                if ts.iter().any(|a| a.is_array() || a.scalar != t.scalar) {
                    return Err(format!("constructor arguments must be {}", t.scalar.name()));
                }
                let valid = if t.is_matrix() {
                    self.emitting && ts == [Type::FLOAT]
                        || ts.len() == t.columns as usize
                            && ts.iter().all(|a| *a == Type::vector(Scalar::Float, t.size))
                        || ts.len() == t.components() && ts.iter().all(|a| a.is_scalar())
                } else {
                    ts.len() == 1 && ts[0].is_scalar()
                        || ts.iter().all(|a| !a.is_matrix())
                            && ts.iter().map(|a| a.size as usize).sum::<usize>() == t.size as usize
                };
                valid.then_some(*t).ok_or_else(|| BAD.into())
            }
            Expr::Convert(s, a) => {
                let a = self.ty(a, d)?;
                if a.is_array() || a.is_matrix() || *s == Scalar::Bool || a.scalar == Scalar::Bool {
                    return Err(BAD.into());
                }
                Ok(Type { scalar: *s, ..a })
            }
            Expr::Swizzle(a, c) => {
                let a = self.ty(a, d)?;
                if !a.is_vector() || c.is_empty() || c.len() > 4 || c.iter().any(|&k| k >= a.size) {
                    return Err(BAD.into());
                }
                Ok(Type::vector(a.scalar, c.len() as u8))
            }
            Expr::Index(a, i) => {
                let a = self.ty(a, d)?;
                if !matches!(self.ty(i, d)?, Type::INT | Type::UINT) || a.is_scalar() {
                    return Err(BAD.into());
                }
                Ok(a.element())
            }
            Expr::Sample(tex, uv, lod) => {
                if !tex.available(kind)
                    || self.ty(uv, d)? != Type::FLOAT2
                    || lod.as_ref().map(|v| self.ty(v, d)).transpose()?.unwrap_or(Type::FLOAT) != Type::FLOAT
                {
                    return Err(format!("this texture is not available in a {} shader", kind.name()));
                }
                if matches!(tex, Image::Layer | Image::Source) && lod.is_some() {
                    return Err(BAD.into());
                }
                Ok(Type::FLOAT4)
            }
        }
    }
    fn types(&mut self, args: &[Expr], d: usize) -> Result<[Type; 16]> {
        if args.len() > 16 {
            return Err(BAD.into());
        }
        let mut ts = [Type::FLOAT; 16];
        for (slot, e) in ts.iter_mut().zip(args) {
            *slot = self.ty(e, d)?
        }
        Ok(ts)
    }
}
