use loom_tools::arguments::{Arguments, OPTIONS};
use loom_tools::{check::Environment, docs::quote};
use std::{fs, path::Path, process::ExitCode};

fn check(args: &[String], json: bool) -> Result<(bool, String), String> {
    let parsed = Arguments::parse("check", args, OPTIONS, &["--fix", "--dry-run"])?;
    parsed.require("check", 0..=1)?;
    let fix = parsed.flags.contains("--fix");
    let dry = parsed.flags.contains("--dry-run");
    if dry && !fix {
        return Err("--dry-run needs --fix".into());
    }
    let config = parsed.environment()?;
    let env = config.env;
    let repo = config.root.as_deref();
    let words = parsed.words;
    let raw = words.first().copied().unwrap_or(".");
    if let Some(root) = repo
        && (words.is_empty() || !Path::new(raw).exists())
    {
        return repository(&env, root, words.first().copied(), fix, dry, json);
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
                                if !path.with_extension("loomb").exists()
                                    && fs::read_to_string(&path)
                                        .is_ok_and(|s| loom_tools::files::is_module(&s))
                                {
                                    continue;
                                }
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
