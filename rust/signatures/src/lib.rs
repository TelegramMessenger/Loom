#![forbid(unsafe_code)]

mod certificate;
mod curve;
mod der;
mod field;
mod message;
mod number;
mod rsa;
#[cfg(test)]
mod tests;

pub use curve::Curve;
pub use message::{Algorithm, Record, record, verify};
pub use rsa::verify_rsa;

pub const MAX_SIGNATURE_BYTES: usize = 32 << 10;
pub const MAX_CERTIFICATE_BYTES: usize = 16 << 10;

pub fn integers(bytes: &[u8]) -> Option<(&[u8], &[u8])> {
    der::integers(bytes)
}
