#![forbid(unsafe_code)]

mod bucket_queue;
mod grid_path;
mod mesh;
mod nav;
mod number;
mod rows;

pub use grid_path::{BLOCKED, GridPathfinder, MAX_CELLS, line_is_clear};
pub use mesh::{MAX_POLYGON_POINTS, MAX_POLYGONS, NavMesh};
pub use nav::{COORDINATE_LIMIT, NavGrid, NavPath, NavShape, NavShapeKind, SIZE_LIMIT};

pub type Cell = [i32; 2];
pub type Point = [f32; 2];
pub type Point3 = [f32; 3];
