#![forbid(unsafe_code)]

use std::{
    env, fs,
    io::{self, Write},
};

fn main() -> io::Result<()> {
    let file = env::args_os()
        .nth(1)
        .ok_or_else(|| io::Error::other("expected a path manifest"))?;
    let paths = fs::read_to_string(file)?;
    let mut output = io::stdout().lock();
    for path in paths.lines() {
        let source = fs::read_to_string(path)?;
        output.write_all(
            loom_tools::formatter::format(&source, "    ", 1)
                .0
                .as_bytes(),
        )?;
    }
    Ok(())
}
