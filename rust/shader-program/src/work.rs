use crate::*;

impl Program {
    pub fn work(&self) -> Result<f64> {
        self.validate()?;
        let mut costs = Vec::with_capacity(self.functions.len());
        for f in &self.functions {
            costs.push(block(&f.body, &costs))
        }
        Ok(costs.last().copied().unwrap_or(1.0).max(1.0))
    }
}
fn block(body: &[Stmt], costs: &[f64]) -> f64 {
    body.iter().fold(0., |sum, s| match s {
        Stmt::Assign(_, path, v) => {
            sum + 1.
                + expr(v, costs)
                + path.iter().fold(0., |sum, k| match k {
                    PathStep::Index(i) => sum + expr(i, costs),
                    _ => sum,
                })
        }
        Stmt::Branch(c, a, b) => sum + 1. + expr(c, costs) + block(a, costs).max(block(b, costs)),
        Stmt::Loop { count, body, .. } => sum + 1. + *count as f64 * (1. + block(body, costs)),
        Stmt::Result(e) => sum + 1. + e.as_ref().map_or(0., |e| expr(e, costs)),
        Stmt::Exit | Stmt::Skip => sum + 1.,
    })
}
fn expr(e: &Expr, costs: &[f64]) -> f64 {
    let cost = |x: &Expr| expr(x, costs);
    let all = |args: &[Expr]| args.iter().fold(1., |sum, e| sum + cost(e));
    match e {
        Expr::Argument(a) | Expr::Unary(_, a) | Expr::Convert(_, a) | Expr::Swizzle(a, _) => 1. + cost(a),
        Expr::Index(a, b) | Expr::Binary(_, a, b) => 1. + cost(a) + cost(b),
        Expr::Select(a, b, c) => 1. + cost(a) + cost(b) + cost(c),
        Expr::Intrinsic(_, args) | Expr::Construct(_, args) => all(args),
        Expr::Call(i, args) => all(args) + costs[*i],
        Expr::Sample(_, uv, lod) => 16. + (1. + cost(uv) + lod.as_deref().map_or(0., cost)),
        _ => 1.,
    }
}
