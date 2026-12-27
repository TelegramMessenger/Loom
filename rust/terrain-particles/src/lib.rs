#![forbid(unsafe_code)]

mod mesh;
pub mod particles;
pub mod primitives;
pub mod rig;
pub mod rig_math;
pub mod rules;
pub mod skeleton;
pub mod terrain;
pub mod tiles;

pub use mesh::{Mesh, Vertex};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Error {
    InvalidDimensions,
    InvalidData,
    IndexOverflow,
}

impl std::fmt::Display for Error {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(match self {
            Self::InvalidDimensions => "invalid dimensions",
            Self::InvalidData => "invalid data",
            Self::IndexOverflow => "vertex index does not fit in u32",
        })
    }
}

impl std::error::Error for Error {}
