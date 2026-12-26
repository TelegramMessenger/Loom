use loom_shader_program::Program;
use std::io::{self, BufRead, BufWriter, Write};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut out = BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        let line = line?;
        let mut bytes = Vec::with_capacity(line.len() / 2);
        for pair in line.as_bytes().as_chunks::<2>().0 {
            bytes.push(u8::from_str_radix(std::str::from_utf8(pair)?, 16)?)
        }
        match Program::decode(&bytes) {
            Err(e) => writeln!(out, "!{e}")?,
            Ok(p) => {
                write!(out, "{} ", p.work()?.to_bits())?;
                for byte in p.encode()? {
                    write!(out, "{byte:02x}")?
                }
                writeln!(out)?;
            }
        }
    }
    Ok(())
}
