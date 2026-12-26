#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes};

pub(crate) fn words(text: Option<&[u16]>) -> LoomBridgeAnswer {
    bytes(|| {
        let text = text.filter(|text| u32::try_from(text.len()).is_ok())?;
        let places = loom_spelling::words(text, 0..text.len())
            .into_iter()
            .map(|word| word.range);
        let ends = places.flat_map(|place| [place.start, place.end]);
        Some(ends.flat_map(|end| (end as u32).to_le_bytes()).collect())
    })
}
