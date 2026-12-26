#![forbid(unsafe_code)]

mod base64;
mod checksum;
mod copy;
mod inflate;
pub mod json;
pub mod sha256;
mod xxhash64;
mod zstandard;

pub use base64::decode as decode_base64;
pub use checksum::{adler32, crc32};
pub use inflate::{raw as inflate_raw, zlib as inflate_zlib};
pub use xxhash64::digest as xxhash64;
pub use zstandard::frames as decode_zstandard;
