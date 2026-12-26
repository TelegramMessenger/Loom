#![forbid(unsafe_code)]

mod bucket_queue;
mod grid_path;
mod nav;

pub use grid_path::{BLOCKED, GridPathfinder, MAX_CELLS, line_is_clear};
pub use nav::{COORDINATE_LIMIT, NavGrid, NavPath, NavShape, NavShapeKind, SIZE_LIMIT};

pub type Cell = [i32; 2];
pub type Point = [f32; 2];
