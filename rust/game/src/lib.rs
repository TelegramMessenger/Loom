#![forbid(unsafe_code)]

mod bucket_queue;
mod grid_path;

pub use grid_path::{BLOCKED, GridPathfinder, MAX_CELLS, line_is_clear};

pub type Cell = [i32; 2];
