use crate::{
    check::Environment,
    profile::{Profile, library},
};
use loom_compiler::{Prelude, Trust};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::{Path, PathBuf},
};

#[derive(Default)]
pub struct Arguments<'a> {
    pub words: Vec<&'a str>,
    pub values: BTreeMap<&'a str, &'a str>,
    pub libraries: Vec<&'a str>,
    pub flags: BTreeSet<&'a str>,
    pub json: bool,
}

impl<'a> Arguments<'a> {
    pub fn parse(
        command: &str,
        args: &'a [String],
        allowed: &[&str],
        flags: &[&str],
    ) -> Result<Self, String> {
        let mut parsed = Self::default();
        parsed.json = args.iter().any(|s| s == "--json");
        let mut words = args.iter().map(String::as_str).filter(|s| *s != "--json");
        while let Some(word) = words.next() {
            if flags.contains(&word) {
                parsed.flags.insert(word);
            } else if allowed.contains(&word) {
                let value = words
                    .next()
                    .filter(|w| !w.starts_with("--"))
                    .ok_or_else(|| format!("{word} requires one value"))?;
                if word == "--library" {
                    parsed.libraries.push(value)
                } else if parsed.values.insert(word, value).is_some() {
                    return Err(format!("{word} requires one value"));
                }
            } else if word.starts_with('-') {
                return Err(format!("unknown option {word} for loomc {command}"));
            } else {
                parsed.words.push(word)
            }
        }
        Ok(parsed)
    }
    pub fn require(
        &self,
        command: &str,
        range: std::ops::RangeInclusive<usize>,
    ) -> Result<(), String> {
        if range.contains(&self.words.len()) {
            Ok(())
        } else {
            Err(format!(
                "wrong number of arguments for loomc {command}. Run loomc help."
            ))
        }
    }
    pub fn environment(&self) -> Result<Configured, String> {
        let trust = match self.values.get("--trust").copied().unwrap_or("app") {
            "app" => Trust::App,
            "user" => Trust::User,
            "untrusted" => Trust::Untrusted,
            _ => return Err("--trust takes untrusted, user or app".into()),
        };
        let mut env = Environment {
            trust,
            ..Environment::default()
        };
        let mut profile = None;
        let mut prelude = None;
        if let Some(&dir) = self.values.get("--profile") {
            let p = Profile::load(Path::new(dir)).map_err(|e| format!("{dir}: {e}"))?;
            if let Some(source) = &p.prelude {
                prelude = Some((p.prelude_path.clone(), source.clone()));
            }
            env.libraries = loom_compiler::libraries::Libraries::standard();
            for lib in &p.libraries {
                env.libraries.declare(lib.clone())
            }
            profile = Some(p);
        }
        if let Some(&path) = self.values.get("--prelude") {
            let text =
                fs::read_to_string(path).map_err(|_| format!("{path}: cannot read the prelude"))?;
            prelude = Some((
                Some(Path::new(path).canonicalize().map_err(|e| e.to_string())?),
                text,
            ));
        }
        if let Some((_, source)) = &prelude {
            env.prelude = Some(Prelude::parse(source).map_err(|e| e.to_string())?)
        }
        for &path in &self.libraries {
            let lib = library(Path::new(path)).map_err(|e| format!("{path}: {e}"))?;
            if !env.libraries.has_library(&lib.name) {
                env.libraries.declare(lib)
            }
        }
        Ok(Configured {
            env,
            profile,
            prelude,
            root: self.values.get("--repo").map(PathBuf::from),
        })
    }
}

pub struct Configured {
    pub env: Environment,
    pub profile: Option<Profile>,
    pub prelude: Option<(Option<PathBuf>, String)>,
    pub root: Option<PathBuf>,
}

pub const OPTIONS: &[&str] = &["--repo", "--profile", "--prelude", "--library", "--trust"];
