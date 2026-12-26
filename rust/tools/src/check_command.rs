use loom_compiler::{Prelude, Trust, libraries::Library};
use loom_tools::{check::Environment, docs::quote};
use std::{fs, path::Path, process::ExitCode};

fn check(args: &[String], json: bool) -> Result<(bool, String), String> {
    let mut env = Environment::default();
    let mut seen = std::collections::HashSet::new();
    let mut words = Vec::new();
    let mut args = args.iter().filter(|a| *a != "--json");
    let mut fix = false;
    let mut dry = false;
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--fix" => fix = true,
            "--dry-run" => dry = true,
            "--trust" | "--prelude" | "--library" | "--repo" | "--profile" => {
                if arg != "--library" && !seen.insert(arg) {
                    return Err(format!("{arg} requires one value"));
                }
                let value = args
                    .next()
                    .filter(|s| !s.starts_with("--"))
                    .ok_or_else(|| format!("{arg} requires one value"))?;
                match arg.as_str() {
                    "--trust" => {
                        env.trust = match value.as_str() {
                            "app" => Trust::App,
                            "user" => Trust::User,
                            "untrusted" => Trust::Untrusted,
                            _ => return Err("--trust takes untrusted, user or app".into()),
                        }
                    }
                    "--prelude" => {
                        env.prelude = Some(
                            Prelude::parse(
                                &fs::read_to_string(value)
                                    .map_err(|_| format!("{value}: cannot read the prelude"))?,
                            )
                            .map_err(|e| e.to_string())?,
                        )
                    }
                    "--library" => {
                        let lib = Library::from_json(
                            &fs::read_to_string(value).map_err(|e| format!("{value}: {e}"))?,
                        )
                        .map_err(|e| format!("{value}: {e}"))?;
                        if !env.libraries.has_library(&lib.name) {
                            env.libraries.declare(lib)
                        }
                    }
                    _ => return Err(format!("{arg} loading is unavailable in the Rust tools")),
                }
            }
            a if a.starts_with('-') => return Err(format!("unknown option {arg} for loomc check")),
            _ => words.push(arg),
        }
    }
    if words.len() > 1 {
        return Err("wrong number of arguments for loomc check. Run loomc help.".into());
    }
    if dry && !fix {
        return Err("--dry-run needs --fix".into());
    }
    let raw = words.first().map_or(".", |s| s.as_str());
    let path = Path::new(raw)
        .canonicalize()
        .map_err(|_| format!("screen or path not found: {raw}"))?;
    let report = env.check(&path)?;
    Ok((
        report.ok(),
        if json {
            report.json()
        } else {
            report.text(fix, dry)
        },
    ))
}

pub fn run(args: &[String]) -> ExitCode {
    let json = args.iter().any(|s| s == "--json");

    match check(args, json) {
        Ok((ok, text)) => {
            println!("{text}");
            if ok {
                ExitCode::SUCCESS
            } else {
                ExitCode::FAILURE
            }
        }
        Err(error) => {
            if json {
                println!("{{\"error\":{},\"ok\":false}}", quote(&error))
            } else {
                eprintln!("{error}")
            }
            ExitCode::FAILURE
        }
    }
}
