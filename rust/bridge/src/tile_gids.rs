#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes};
use loom_game::{decode_gids_into, encode_gids};

pub(crate) fn encode(gids: Option<&[u32]>) -> LoomBridgeAnswer {
    bytes(|| Some(encode_gids(gids?).into_bytes()))
}

pub(crate) fn decode(text: &[u8], gids: &mut [u32]) -> bool {
    decode_gids_into(text, gids)
}
