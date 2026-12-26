#![forbid(unsafe_code)]
use loom_runtime::{binary::DecodeProfile, document::decode, model::Trust, session::Session};
use std::{
    fs::File,
    io::{self, BufRead, Read},
    process::ExitCode,
};

fn run() -> io::Result<bool> {
    let mut bytes = Vec::new();
    let mut complete = true;
    for line in io::stdin().lock().lines() {
        let path = line?;
        bytes.clear();
        File::open(&path)?
            .take((16 << 20) + 1)
            .read_to_end(&mut bytes)?;
        match decode(&bytes, DecodeProfile::Bundled) {
            Ok(doc) => match Session::open(doc, Trust::App) {
                Ok(session) => println!("{path}\topen\t{}", session.instances().len()),
                Err(error) => {
                    println!("{path}\truntime\t{error:?}");
                    complete = false;
                }
            },
            Err(error) => {
                println!("{path}\tdecode\t{error}");
                complete = false;
            }
        }
    }
    Ok(complete)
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
