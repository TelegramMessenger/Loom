#![forbid(unsafe_code)]

mod atlas;
mod bucket_queue;
mod grid_path;
mod mesh;
mod nav;
mod number;
mod rows;
mod tiles;

pub use atlas::Frame;
pub use grid_path::{BLOCKED, GridPathfinder, MAX_CELLS, line_is_clear};
pub use mesh::{MAX_POLYGON_POINTS, MAX_POLYGONS, NavMesh};
pub use nav::{COORDINATE_LIMIT, NavGrid, NavPath, NavShape, NavShapeKind, SIZE_LIMIT};
pub use tiles::{
    Ascii, CodeTable, Colliders, Collision, FLIP_DIAGONAL, FLIP_HORIZONTAL, FLIP_VERTICAL, GID_MASK, MAX_LAYERS,
    MAX_OBJECTS, MAX_SIDE, MAX_TILESETS, MapObject, Polygons, TileInfo, TileLayer, TileRect, Tilemap, Tileset, Trigger,
    ascii, decode_gids, encode_gids,
};

pub type Cell = [i32; 2];
pub type Point = [f32; 2];
pub type Point3 = [f32; 3];
