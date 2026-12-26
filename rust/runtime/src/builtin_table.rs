use crate::{
    binary::Constants,
    model::Value,
    values::{Arena, Error, Result},
};

pub(crate) type BuiltinFn = fn(&Constants<'_>, &mut Arena, u8, &[Value]) -> Result<Value>;

pub(crate) const FUNCTIONS: [BuiltinFn; 113] = [crate::builtins::call; 113];

pub(crate) fn call(
    constants: &Constants<'_>,
    arena: &mut Arena,
    op: u8,
    args: &[Value],
) -> Result<Value> {
    FUNCTIONS.get(op as usize).ok_or(Error::Builtin(op))?(constants, arena, op, args)
}
