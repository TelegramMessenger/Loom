#![forbid(unsafe_code)]

mod changes;
mod letters;
mod links;
mod markdown;
mod unicode;

pub use changes::{Kind, Pairs, Run, Window, clusters, is_space_unit, kind, pairs, pairs_in, window};
pub use links::{has_complete_tail, link_batch, links};
pub use markdown::{
    Link, Mark, Markdown, MarkdownSearch, Template, Unit, each_run, marks, needs_parsing, parse, parse_marked,
    parse_marked_text, single_bold,
};
