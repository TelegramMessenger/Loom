#![forbid(unsafe_code)]
use loom_runtime::{binary::DecodeProfile, document::decode};
use std::{
    fs::File,
    io::{self, BufRead, Read},
    process::ExitCode,
};

fn run() -> io::Result<bool> {
    let mut success = true;
    let mut bytes = Vec::new();
    for path in io::stdin().lock().lines() {
        let path = path?;
        bytes.clear();
        File::open(&path)?
            .take((16 << 20) + 1)
            .read_to_end(&mut bytes)?;
        match decode(&bytes, DecodeProfile::Bundled) {
            Ok(d) => println!(
                "{}\t{}\t{}\t{}\t{}\t{}\t{}",
                path,
                d.slots.len(),
                d.functions.len(),
                d.program.expressions.len(),
                d.program.actions.len(),
                d.tree.nodes.len(),
                d.root.0
            ),
            Err(e) => {
                eprintln!("{path}\t{e}");
                success = false;
            }
        }
    }
    Ok(success)
}

fn main() -> ExitCode {
    match run() {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::FAILURE,
        Err(e) => {
            eprintln!("{e}");
            ExitCode::FAILURE
        }
    }
}
