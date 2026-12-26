#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes};

pub(crate) fn verify(
    signature: Option<&[u8]>,
    digest: Option<&[u8]>,
    certificate: Option<&[u8]>,
) -> bool {
    match (signature, digest, certificate) {
        (Some(signature), Some(digest), Some(certificate)) => {
            loom_signatures::verify(signature, digest, certificate)
        }
        _ => false,
    }
}

pub(crate) fn record(message: Option<&[u8]>) -> LoomBridgeAnswer {
    bytes(|| Some(loom_signatures::record(message?)?.encoded()))
}
