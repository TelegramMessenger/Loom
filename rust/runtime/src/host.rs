use crate::document::Document;
use crate::model::{SlotId, StringId, Trust, Value};
use crate::session::Input;
use crate::values::{Arena, Error, Result, Values};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Pure,
    Action,
    Source,
    Async,
}

#[derive(Clone, Copy, Debug)]
pub struct Reply<'a> {
    pub arguments: &'a [Input<'a>],
    pub value: Input<'a>,
}

#[derive(Clone, Copy, Debug)]
pub struct Binding<'a> {
    pub name: &'a str,
    pub kind: Kind,
    pub access: Trust,
    pub min_arguments: u8,
    pub max_arguments: u8,
    pub replies: &'a [Reply<'a>],
}

pub(crate) struct Hosts<'a>(Vec<Option<Binding<'a>>>);

impl<'a> Hosts<'a> {
    pub(crate) fn resolve(document: &Document<'_>, bindings: &[Binding<'a>]) -> Result<Self> {
        let mut names = std::collections::HashMap::new();
        for &binding in bindings {
            if binding.min_arguments > binding.max_arguments
                || binding.max_arguments > 16
                || names.insert(binding.name, binding).is_some()
            {
                return Err(Error::InvalidReference);
            }
        }
        Ok(Self(
            document
                .functions
                .iter()
                .map(|&id| {
                    document
                        .constants
                        .string(id)
                        .and_then(|name| names.get(name).copied())
                })
                .collect(),
        ))
    }

    pub(crate) fn get(
        &self,
        function: u32,
        kind: Kind,
        arity: usize,
        trust: Trust,
    ) -> Result<Binding<'a>> {
        let b = self
            .0
            .get(function as usize)
            .copied()
            .flatten()
            .ok_or(Error::UnboundFunction(function))?;
        if b.access > trust || b.kind != kind {
            return Err(Error::AccessDenied);
        }
        if !(b.min_arguments as usize..=b.max_arguments as usize).contains(&arity) {
            return Err(Error::InvalidReference);
        }
        Ok(b)
    }

    pub(crate) fn pure(
        &self,
        doc: &Document<'_>,
        arena: &mut Arena,
        function: u32,
        args: &[Value],
        trust: Trust,
    ) -> Result<Value> {
        let b = self.get(function, Kind::Pure, args.len(), trust)?;
        for reply in b.replies {
            if reply.arguments.len() != args.len() {
                continue;
            }
            let mark = arena.mark();
            let matched = (|| {
                for (&expected, &actual) in reply.arguments.iter().zip(args) {
                    let expected = expected.value(&doc.constants, arena)?;
                    if !(Values {
                        constants: &doc.constants,
                        arena,
                    })
                    .equal(expected, actual)?
                    {
                        return Ok(false);
                    }
                }
                Ok(true)
            })();
            arena.rewind(mark);
            if matched? {
                return reply.value.value(&doc.constants, arena);
            }
        }
        Err(Error::MissingReply(function))
    }
}

#[derive(Debug)]
pub enum Effect {
    Await {
        request: u64,
        branch: u8,
        function: u32,
        args: Vec<Value>,
        deadline: f64,
    },
    CancelAwait {
        request: u64,
        branch: u8,
    },
    Action {
        function: u32,
        args: Vec<Value>,
    },
    Emit {
        name: StringId,
        args: Vec<Value>,
    },
    Subscribe {
        slot: SlotId,
        function: u32,
        args: Vec<Value>,
        generation: u64,
    },
}

#[derive(Debug)]
pub(crate) struct Subscription {
    pub args: Vec<Value>,
    pub generation: u64,
}
