use loom_signatures::{Curve, integers, record, verify, verify_rsa};
use std::io::{self, BufRead, BufWriter, Write};
use std::time::Instant;

fn main() -> io::Result<()> {
    let repeats: u32 = std::env::args()
        .nth(1)
        .map_or(1, |count| count.parse().unwrap());
    let mut output = BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        let line = line?;
        let fields: Vec<&str> = line.split(' ').collect();
        let bytes: Vec<Vec<u8>> = fields[1..].iter().map(|field| decode(field)).collect();
        let start = Instant::now();
        let mut answer = String::new();
        for _ in 0..repeats {
            answer = check(fields[0], &bytes);
        }
        if repeats > 1 {
            answer = format!(
                "{:.2}",
                start.elapsed().as_secs_f64() * 1e6 / f64::from(repeats)
            );
        }
        writeln!(output, "{answer}")?;
    }
    output.flush()
}

fn check(kind: &str, bytes: &[Vec<u8>]) -> String {
    let [first, second, third] = bytes else {
        panic!("three fields")
    };
    let is_valid = match kind {
        "message" => {
            let is_valid = verify(first, second, third);
            let record = record(first).map(|record| encode(&record.encoded()));
            return format!("{is_valid} {}", record.unwrap_or_default());
        }
        "rsa" => integers(third).is_some_and(|(modulus, exponent)| {
            second[..]
                .try_into()
                .is_ok_and(|digest| verify_rsa(first, digest, modulus, exponent))
        }),
        _ => {
            let curve = match kind {
                "p256" => Curve::P256,
                "p384" => Curve::P384,
                _ => Curve::P521,
            };
            integers(first).is_some_and(|(r, s)| curve.verify(r, s, second, third))
        }
    };
    format!("{is_valid} ")
}

fn decode(text: &str) -> Vec<u8> {
    let digit = |byte: u8| (byte as char).to_digit(16).unwrap() as u8;
    text.as_bytes()
        .as_chunks::<2>()
        .0
        .iter()
        .map(|pair| digit(pair[0]) << 4 | digit(pair[1]))
        .collect()
}

fn encode(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}
