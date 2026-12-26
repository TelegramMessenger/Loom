#![forbid(unsafe_code)]

mod links;
mod markdown;
mod unicode;

pub use links::{has_complete_tail, links};
pub use markdown::{Link, Mark, Markdown, Template, Unit, each_run, marks, needs_parsing, parse};
