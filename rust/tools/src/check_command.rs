use loom_compiler::{Prelude, Trust};
use loom_tools::{check::Environment, docs::quote};
use std::{fs, path::Path, process::ExitCode};

fn check(args: &[String], json: bool) -> Result<(bool, String), String> {
    let mut env = Environment::default();
    let mut repo = None;
    let mut profile = None;
    let mut prelude = None;
    let mut libraries = Vec::new();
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
                    "--prelude" => prelude = Some(value),
                    "--profile" => profile = Some(value),
                    "--repo" => repo = Some(Path::new(value)),
                    "--library" => libraries.push(value),
                    _ => unreachable!(),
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
    if let Some(dir) = profile {
        loom_tools::profile::Profile::load(Path::new(dir))
            .and_then(|p| p.configure(&mut env))
            .map_err(|e| format!("{dir}: {e}"))?
    }
    if let Some(path) = prelude {
        env.prelude = Some(
            Prelude::parse(
                &fs::read_to_string(path)
                    .map_err(|_| format!("{path}: cannot read the prelude"))?,
            )
            .map_err(|e| e.to_string())?,
        )
    }
    for path in libraries {
        let lib =
            loom_tools::profile::library(Path::new(path)).map_err(|e| format!("{path}: {e}"))?;
        if !env.libraries.has_library(&lib.name) {
            env.libraries.declare(lib)
        }
    }
    let raw = words.first().map_or(".", |s| s.as_str());
    if let Some(root) = repo
        && (words.is_empty() || !Path::new(raw).exists())
    {
        return repository(
            &env,
            root,
            words.first().map(|s| s.as_str()),
            fix,
            dry,
            json,
        );
    }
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

fn repository(
    env: &Environment,
    root: &Path,
    id: Option<&str>,
    fix: bool,
    dry: bool,
    json: bool,
) -> Result<(bool, String), String> {
    let mut screens = std::collections::BTreeMap::new();
    if let Ok(packages) = fs::read_dir(root.join("packages")) {
        for package in packages.flatten() {
            if let Ok(targets) = fs::read_dir(package.path().join("Sources")) {
                for target in targets.flatten() {
                    if let Ok(items) = fs::read_dir(target.path().join("Loom")) {
                        for file in items.flatten() {
                            let path = file.path();
                            if path.extension().is_some_and(|e| e == "loom")
                                && let Some(stem) = path.file_stem().and_then(|n| n.to_str())
                                && !stem.ends_with(".test")
                                && !stem.ends_with(".mock")
                            {
                                screens.insert(stem.to_owned(), path);
                            }
                        }
                    }
                }
            }
        }
    }
    if let Some(id) = id {
        let path = screens
            .get(id)
            .ok_or_else(|| format!("screen or path not found: {id}"))?;
        let report = env.check(&path.canonicalize().map_err(|e| e.to_string())?)?;
        return Ok((
            report.ok(),
            if json {
                report.json()
            } else {
                report.text(fix, dry)
            },
        ));
    }
    if screens.is_empty() {
        return Err(format!("no Loom screens in {}", root.display()));
    }
    let mut files = Vec::new();
    for file in screens.into_values() {
        files.extend(loom_tools::check::input_files(
            &file.canonicalize().map_err(|e| e.to_string())?,
        )?)
    }
    files.sort();
    let report = env.check_files(&files)?;
    Ok((
        report.ok(),
        if json {
            report.json()
        } else {
            report.text(fix, dry)
        },
    ))
}
