#![forbid(unsafe_code)]

use std::{
    env, fs,
    io::{self, Write},
    process::ExitCode,
};

fn main() -> ExitCode {
    let args: Vec<_> = env::args().skip(1).collect();
    match args.as_slice() {
        [cmd, path] if cmd == "fmt" => match fs::read_to_string(path).and_then(|source| {
            io::stdout().lock().write_all(
                loom_tools::formatter::format(&source, "    ", 1)
                    .0
                    .as_bytes(),
            )
        }) {
            Ok(()) => ExitCode::SUCCESS,
            Err(error) => {
                eprintln!("{path}: {error}");
                ExitCode::FAILURE
            }
        },
        _ => {
            eprintln!("usage: loom-tools fmt <file>");
            ExitCode::from(2)
        }
    }
}
