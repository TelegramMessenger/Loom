use loom_compiler::{
    ModuleSource, Options, Prelude, compile, dump,
    libraries::{Libraries, Library},
};
use std::{collections::HashMap, fs, io, path::Path};

fn read(path: &Path, limit: u64) -> Result<String, String> {
    use std::io::Read;
    let mut text = String::new();
    fs::File::open(path)
        .and_then(|file| file.take(limit + 1).read_to_string(&mut text))
        .map_err(|e| format!("{}: {e}", path.display()))?;
    if text.len() as u64 > limit {
        return Err(format!("{}: input too large", path.display()));
    }
    Ok(text)
}

fn files(dir: &Path, extension: &str) -> io::Result<Vec<std::path::PathBuf>> {
    let mut paths = Vec::new();
    for entry in fs::read_dir(dir)? {
        let path = entry?.path();
        if path.extension().and_then(|s| s.to_str()) == Some(extension) {
            paths.push(path);
        }
    }
    paths.sort();
    Ok(paths)
}

type ResultOf<T> = std::result::Result<T, Box<dyn std::error::Error>>;

pub struct Profile {
    libraries: Libraries,
    prelude: Option<Prelude>,
    host: HashMap<String, ModuleSource>,
}

#[derive(Default)]
pub struct Output {
    pub bytes: Option<Vec<u8>>,
    pub stdout: String,
    pub stderr: String,
    pub status: u8,
}

impl Profile {
    pub fn load(
        profile: Option<&Path>,
        modules: Option<&Path>,
        prelude_file: Option<&Path>,
        declarations: &[&Path],
    ) -> ResultOf<Self> {
        let mut libraries = Libraries::standard();
        let mut host = HashMap::new();
        let prelude = if let Some(dir) = profile {
            for path in files(&dir.join("libraries"), "json")? {
                let library =
                    Library::from_json(&read(&path, 1 << 20)?).map_err(|e| format!("{}: {e}", path.display()))?;
                libraries.declare(library);
            }
            let text = read(&dir.join("prelude.loom"), 16 << 20)?;
            Some(Prelude::parse(&text).map_err(|e| format!("prelude.loom:{e}"))?)
        } else {
            None
        };
        if let Some(modules) = modules {
            for path in files(Path::new(modules), "loom")? {
                let name = path.file_stem().and_then(|s| s.to_str()).ok_or("invalid module name")?;
                if !name.ends_with(".test") {
                    let id = format!("telegram:{name}");
                    host.insert(id.clone(), ModuleSource { id, text: read(&path, 1 << 20)? });
                }
            }
        }

        let prelude = if let Some(path) = prelude_file {
            Some(Prelude::parse(&read(path, 16 << 20)?).map_err(|e| format!("{}:{e}", path.display()))?)
        } else {
            prelude
        };
        for path in declarations {
            let library = Library::from_json(&read(path, 1 << 20)?).map_err(|e| format!("{}: {e}", path.display()))?;
            libraries.declare(library);
        }
        Ok(Self { libraries, prelude, host })
    }

    pub fn document(&self, input: &str, show_dump: bool, skip_modules: bool) -> ResultOf<Output> {
        let path = Path::new(input).canonicalize()?;
        let root = path.parent().ok_or("missing directory")?;
        let source = read(&path, 16 << 20)?;
        let resolve = |name: &str, importer: Option<&str>| -> Result<ModuleSource, String> {
            if let Some(module) = self.host.get(name) {
                return Ok(module.clone());
            }
            if !(name.starts_with("./") || name.starts_with("../")) {
                return Err(format!("unknown module {name}"));
            }
            let base = importer.and_then(|s| Path::new(s).parent()).unwrap_or(root);
            let file = base.join(name).canonicalize().map_err(|e| e.to_string())?;
            if !file.starts_with(root) {
                return Err("module path leaves the source directory".into());
            }
            Ok(ModuleSource { id: file.to_string_lossy().into_owned(), text: read(&file, 1 << 20)? })
        };
        let options = Options {
            trust: loom_compiler::Trust::App,
            prelude: self.prelude.as_ref(),
            libraries: &self.libraries,
            resolver: Some(&resolve),
            source_id: path.to_str(),
            lints: true,
            pixels: false,
        };

        let mut out = Output::default();
        match compile(&source, &options) {
            Ok(result) => {
                for warning in &result.warnings {
                    out.stderr += &format!("{}:{warning} (warning)\n", warning.file.as_deref().unwrap_or(input));
                }
                let doc = &result.document;
                match doc.encoded() {
                    Ok(bytes) => {
                        if show_dump {
                            out.stdout = dump::dump(doc);
                        }
                        out.stdout += &format!(
                            "{input}: {} nodes, {} exprs, {} actions, {} bytes\n",
                            doc.nodes.len(),
                            doc.exprs.len(),
                            doc.actions.len(),
                            bytes.len()
                        );
                        out.bytes = Some(bytes);
                    }
                    Err(message) => {
                        out.status = 1;
                        out.stderr += &format!("{input}: {message}\n");
                    }
                }
            }
            Err(error) if skip_modules && error.message == "no views" && error.line == 0 => {
                out.stdout = format!("{input}: module\n");
            }
            Err(error) => {
                out.status = 1;
                out.stderr += &format!("{}:{error}\n", error.file.as_deref().unwrap_or(input));
                if error.file.is_none()
                    && let Some(excerpt) = error.excerpt(&source, 96)
                {
                    out.stderr += &format!("{excerpt}\n");
                }
            }
        }
        Ok(out)
    }
}

pub fn start(run: fn() -> ResultOf<u8>) -> std::process::ExitCode {
    match std::thread::Builder::new().stack_size(16 << 20).spawn(move || run().map_err(|e| e.to_string())) {
        Ok(worker) => match worker.join() {
            Ok(Ok(status)) => return status.into(),
            Ok(Err(error)) => eprintln!("{error}"),
            Err(_) => eprintln!("compiler thread failed"),
        },
        Err(error) => eprintln!("{error}"),
    }
    std::process::ExitCode::FAILURE
}
