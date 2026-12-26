#![forbid(unsafe_code)]
mod driver;

use std::{env, fs, io::Write, path::Path};

fn write_output(path: &Path, data: &[u8]) -> std::io::Result<()> {
    let tmp = path.with_file_name(format!(".loomc-{}.tmp", std::process::id()));
    let mut file = fs::File::create_new(&tmp)?;
    let result = file.write_all(data);
    drop(file);
    if let Err(e) = result.and_then(|_| fs::rename(&tmp, path)) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    Ok(())
}

fn run() -> Result<u8, Box<dyn std::error::Error>> {
    let args: Vec<_> = env::args().skip(1).collect();
    let Some((input, args)) = args.split_first() else {
        eprintln!(
            "usage: loomc input.loom [-o output.loomb] [--profile <dir>] [--prelude <file.loom>] [--library <manifest.json>]... [--dump] [--skip-modules]"
        );
        return Ok(2);
    };
    let mut output = None;
    let mut profile = None;
    let mut prelude = None;
    let mut modules = None;
    let mut libraries = Vec::new();
    let mut dump = false;
    let mut skip = false;
    let mut args = args.iter();
    while let Some(flag) = args.next() {
        match flag.as_str() {
            "--dump" => dump = true,
            "--skip-modules" => skip = true,
            "-o" | "--profile" | "--prelude" | "--library" | "--modules" => {
                let path = args.next().filter(|s| !s.is_empty() && !s.starts_with('-')).map(Path::new);
                if flag == "-o" && (path.is_none() || output.is_some()) {
                    eprintln!("-o requires exactly one output path");
                    return Ok(2);
                }
                let Some(path) = path else {
                    eprintln!("{flag} requires a path");
                    return Ok(2);
                };
                match flag.as_str() {
                    "-o" => output = Some(path),
                    "--profile" => profile = Some(path),
                    "--prelude" => prelude = Some(path),
                    "--modules" => modules = Some(path),
                    _ => libraries.push(path),
                }
            }
            _ => {
                eprintln!("unknown option {flag}");
                return Ok(2);
            }
        }
    }
    let profile = driver::Profile::load(profile, modules, prelude, &libraries)?;
    let out = profile.document(input, dump, skip)?;
    eprint!("{}", out.stderr);
    if let (Some(path), Some(bytes)) = (output, out.bytes) {
        if path.canonicalize().ok() == Some(fs::canonicalize(input)?) {
            eprintln!("the output path would overwrite the input source");
            return Ok(2);
        }
        write_output(path, &bytes)?;
    }
    print!("{}", out.stdout);
    Ok(out.status)
}

fn main() -> std::process::ExitCode {
    driver::start(run)
}
