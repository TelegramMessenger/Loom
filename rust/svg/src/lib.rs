#![forbid(unsafe_code)]

mod attributes;
mod build;
mod clips;
mod color;
mod filters;
mod geometry;
mod gradients;
mod markers;
mod masks;
mod numbers;
mod outline;
mod paint;
mod path;
mod patterns;
mod shapes;
mod style;
mod stylesheet;
mod tables;
mod text;
mod transform;
pub mod vector;
mod walk;
mod xml;

use std::fmt;

pub use build::{Compiled, compile, compile_counting};
pub use vector::{Content, Limits};

const WORK_LIMIT: usize = 10_000_000;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Error {
    pub message: String,
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "svg: {}", self.message)
    }
}

impl std::error::Error for Error {}

pub(crate) fn error<T>(message: impl Into<String>) -> Result<T, Error> {
    Err(Error {
        message: message.into(),
    })
}
