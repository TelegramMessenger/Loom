#![forbid(unsafe_code)]
use loom_compiler::formatter::format;
use std::{
    env, fs,
    io::{self, BufRead},
    path::PathBuf,
};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut arguments = env::args().skip(1);
    let directory = PathBuf::from(arguments.next().ok_or("expected an output directory")?);
    let indent = arguments.next().unwrap_or_else(|| "    ".to_owned());
    fs::create_dir(&directory)?;
    for (index, path) in io::stdin().lock().lines().enumerate() {
        let source = fs::read_to_string(path?)?;
        fs::write(directory.join(index.to_string()), format(&source, &indent, 1).0)?;
    }
    Ok(())
}
