use loom_asset_values::{Limits, Refusal, decode, save, save_blob, store};
use std::io::{Error, Read, Write, stdin, stdout};

const VALUE: u32 = u32::MAX;
const QUOTA: u32 = u32::MAX - 1;
const NOT_A_VALUE: u32 = u32::MAX - 2;

fn refused(refusal: Refusal) -> u32 {
    match refusal {
        Refusal::Value => VALUE,
        Refusal::Quota => QUOTA,
    }
}

fn text(rest: &mut &[u8]) -> Vec<u8> {
    let (size, after) = rest.split_first_chunk().expect("a size");
    let (text, after) = after.split_at(u32::from_le_bytes(*size) as usize);
    *rest = after;
    text.to_vec()
}

fn answer(operation: u8, mut input: &[u8]) -> Result<Vec<u8>, u32> {
    match operation {
        0 => {
            let (limit, payload) = input.split_first_chunk().expect("a limit");
            let values = decode(payload, Limits::STORE_BLOB).ok_or(NOT_A_VALUE)?;
            let saved = save(values, u64::from_le_bytes(*limit) as usize).map_err(refused)?;
            if saved.len() <= Limits::STORE_BLOB.reply_bytes() && saved.len() <= 4 << 20 {
                assert!(store(&saved, false, Limits::STORE_REGISTRY).is_some(), "the reader refuses {saved:?}");
            }
            Ok(saved)
        }
        1 => {
            let mut entries = Vec::new();
            while !input.is_empty() {
                entries.push((String::from_utf8(text(&mut input)).expect("a key"), text(&mut input)));
            }
            let entries: Vec<_> = entries.iter().map(|(key, value)| (key.as_str(), &value[..])).collect();
            let blob = save_blob(&entries).ok_or(VALUE)?;
            if entries.iter().all(|(_, value)| store(value, false, Limits::STORE_REGISTRY).is_some()) {
                assert!(store(&blob, true, Limits::STORE_BLOB).is_some(), "the reader refuses {blob:?}");
            }
            Ok(blob)
        }
        _ => store(input, operation == 3, Limits::STORE_BLOB).map(|_| Vec::new()).ok_or(VALUE),
    }
}

fn main() -> Result<(), Error> {
    let mut cases = Vec::new();
    stdin().read_to_end(&mut cases)?;
    let mut rest = &cases[..];
    let mut output = Vec::new();
    while let Some((&operation, after)) = rest.split_first() {
        rest = after;
        match answer(operation, &text(&mut rest)) {
            Ok(bytes) => {
                output.extend((bytes.len() as u32).to_le_bytes());
                output.extend(bytes);
            }
            Err(code) => output.extend(code.to_le_bytes()),
        }
    }
    stdout().write_all(&output)
}
