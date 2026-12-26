#![forbid(unsafe_code)]

use loom_model_payload::{Error, Limits, decode_v1};
use std::io::{self, BufRead, BufWriter, Write};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut output = BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        let line = line?;
        let mut input = Vec::with_capacity(line.len() / 2);
        let (pairs, rest) = line.as_bytes().as_chunks::<2>();
        if !rest.is_empty() {
            return Err("incomplete hex byte".into());
        }
        for pair in pairs {
            input.push(u8::from_str_radix(std::str::from_utf8(pair)?, 16)?);
        }
        for limits in [Limits::UNTRUSTED, Limits::PLUGIN, Limits::STANDARD] {
            match decode_v1(&input, limits) {
                Ok(model) => {
                    for byte in model.encoded() {
                        write!(output, "{byte:02x}")?;
                    }
                }
                Err(err) => {
                    let name = match err {
                        Error::Malformed => "malformed",
                        Error::LimitExceeded => "limitExceeded",
                        Error::Empty => "empty",
                    };
                    write!(output, "!{name}")?;
                }
            }
            writeln!(output)?;
        }
    }
    Ok(())
}
