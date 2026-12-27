#![forbid(unsafe_code)]

mod changes;
mod letters;
mod links;
mod markdown;
mod unicode;

pub use changes::{Kind, Pairs, Run, Window, clusters, is_space_unit, kind, pairs, pairs_in, window};
pub use links::{has_complete_tail, links};
pub use markdown::{
    Link, Mark, Markdown, MarkdownSearch, Template, Unit, each_mark_with_edges, each_run, marks, needs_parsing, parse,
    parse_marked,
};
