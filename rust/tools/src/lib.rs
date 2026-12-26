#![forbid(unsafe_code)]

pub mod check;
pub mod cost;
pub mod docs;
pub mod fixture;
pub mod formatter;
pub mod lsp;
pub mod repair;
pub use loom_compiler::{Record, Value};
#[rustfmt::skip]
#[path = "../../compiler/src/date.rs"]
pub mod date;
#[rustfmt::skip]
#[path = "../../compiler/src/json.rs"]
pub mod json;
pub mod arguments;
pub mod budget;
pub mod files;
pub mod profile;
pub mod protocol;
