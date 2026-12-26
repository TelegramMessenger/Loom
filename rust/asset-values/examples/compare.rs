use loom_asset_values::{Limits, decode, json, store};
use std::io::{Error, Read, Write, stdin, stdout};
use std::time::Instant;

const LIMITS: [Limits; 7] = [
    Limits::JSON,
    Limits::PLUGIN_METADATA,
    Limits::STORE_REGISTRY,
    Limits::STORE_BLOB,
    Limits::WIDGET_STATE,
    Limits::WIDGET_CALLBACK,
    Limits::WIDGET_RENDER_MESSAGE,
];

fn answer(operation: u8, input: &[u8]) -> Option<Vec<u8>> {
    let limits = LIMITS[usize::from(operation & 7)];
    match operation >> 3 {
        kind @ 0..4 => json(input, limits, kind & 1 != 0, kind & 2 != 0),
        kind @ 4..6 => store(input, kind == 5, limits),
        _ => decode(input, limits).map(|values| values.encoded()),
    }
}

fn main() -> Result<(), Error> {
    let arguments: Vec<String> = std::env::args().collect();
    if let [_, operation, path, runs] = &arguments[..] {
        let operation: u8 = operation.parse().map_err(Error::other)?;
        let input = std::fs::read(path)?;
        let limits = LIMITS[usize::from(operation & 7)];
        for _ in 0..runs.parse().map_err(Error::other)? {
            let start = Instant::now();
            let is_accepted = if operation >> 3 == 6 {
                decode(&input, limits).is_some()
            } else {
                answer(operation, &input).is_some()
            };
            println!("{} {}", start.elapsed().as_nanos(), u8::from(is_accepted));
        }
        return Ok(());
    }
    let mut cases = Vec::new();
    stdin().read_to_end(&mut cases)?;
    let mut rest = &cases[..];
    let mut output = Vec::new();
    while let Some((&[operation, a, b, c, d], after)) = rest.split_first_chunk() {
        let (input, after) = after.split_at(u32::from_le_bytes([a, b, c, d]) as usize);
        let answer = answer(operation, input);
        output.extend(answer.as_ref().map_or(u32::MAX, |bytes| bytes.len() as u32).to_le_bytes());
        output.extend(answer.unwrap_or_default());
        rest = after;
    }
    stdout().write_all(&output)
}
