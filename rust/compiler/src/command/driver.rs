use crate::{
    ModuleSource, Options, Prelude, SourceMap, dump,
    libraries::{Libraries, Library},
};
use std::{collections::HashMap, fs, io, path::Path};

pub(super) fn open(path: &Path) -> io::Result<fs::File> {
    let mut options = fs::File::options();
    options.read(true);
    #[cfg(any(target_os = "linux", target_os = "macos"))]
    {
        use std::os::unix::fs::OpenOptionsExt;
        #[cfg(target_os = "macos")]
        const O_NONBLOCK: i32 = 4;
        #[cfg(target_os = "linux")]
        const O_NONBLOCK: i32 = 0o4000;
        options.custom_flags(O_NONBLOCK);
    }
    options.open(path)
}

pub(super) fn read(path: &Path, limit: u64) -> Result<String, String> {
    use std::io::Read;
    let mut text = String::new();
    open(path)
        .and_then(|file| {
            if !file.metadata()?.is_file() {
                return Err(io::Error::other("expected a regular file"));
            }
            file.take(limit + 1).read_to_string(&mut text)
        })
        .map_err(|e| format!("{}: {e}", path.display()))?;
    if text.len() as u64 > limit {
        return Err(format!("{}: input too large", path.display()));
    }
    Ok(text)
}

pub(super) fn source_identifier(path: &Path) -> std::borrow::Cow<'_, str> {
    let id = path.to_string_lossy();
    if !cfg!(windows) {
        return id;
    }
    if let Some(rest) = id.strip_prefix(r"\\?\UNC\") {
        return format!("//{}", rest.replace('\\', "/")).into();
    }
    id.strip_prefix(r"\\?\").unwrap_or(&id).replace('\\', "/").into()
}

fn resolve_file(root: &Path, name: &str, importer: Option<&str>) -> Result<ModuleSource, String> {
    use std::io::Read;
    use std::path::Component;
    const UNREADABLE: &str = "module file not found or unreadable";
    const OUTSIDE: &str = "module path leaves the source directory";
    const SIZE: u64 = 1 << 20;
    let contains = |file: &Path| file != root && file.starts_with(root);
    let mut file = root.to_owned();
    if let Some(importer) = importer {
        let identifier = source_identifier(root);
        let parent = Path::new(importer)
            .strip_prefix(Path::new(identifier.as_ref()))
            .ok()
            .and_then(Path::parent)
            .filter(|parent| parent.components().all(|part| matches!(part, Component::Normal(_))))
            .ok_or("module importer leaves the source directory")?;
        file.push(parent);
    }
    for part in Path::new(name).components() {
        match part {
            Component::CurDir => {}
            Component::Normal(value) => file.push(value),
            Component::ParentDir if file != root => {
                file.pop();
            }
            _ => return Err(OUTSIDE.into()),
        }
    }
    let file = file.canonicalize().map_err(|_| UNREADABLE)?;
    if !contains(&file) {
        return Err(OUTSIDE.into());
    }
    let info = file.metadata().map_err(|_| UNREADABLE)?;
    if !info.is_file() || info.len() > SIZE {
        return Err("module must be a regular file of at most 1 MiB".into());
    }
    let mut bytes = Vec::with_capacity(info.len() as usize);
    open(&file).and_then(|file| file.take(SIZE + 1).read_to_end(&mut bytes)).map_err(|_| UNREADABLE)?;
    let text = String::from_utf8(bytes)
        .ok()
        .filter(|text| text.len() as u64 <= SIZE)
        .ok_or("module must be UTF-8 and at most 1 MiB")?;
    Ok(ModuleSource { id: source_identifier(&file).into_owned(), text })
}

pub(super) fn module_root(root: &Path) -> &Path {
    root.ancestors().find(|dir| dir.file_name().is_some_and(|name| name == "Loom")).unwrap_or(root)
}

pub(super) fn resolve_import(module_root: &Path, name: &str, importer: Option<&str>) -> Result<ModuleSource, String> {
    let asset = Path::new(name)
        .extension()
        .and_then(|ext| ext.to_str())
        .is_some_and(|ext| matches!(ext.to_ascii_lowercase().as_str(), "tmj" | "json" | "ase" | "aseprite"));
    if !(asset || name.starts_with("./") || name.starts_with("../")) {
        return Err("expected a relative .loom module path or a built-in loom: module".into());
    }
    resolve_file(module_root, name, importer)
}

pub(super) fn resource(root: &Path, name: &str) -> Option<String> {
    let file = root.join(name).canonicalize().ok()?;
    if !file.starts_with(root) || !file.is_file() {
        return None;
    }
    read(&file, (8 << 20) + 1).ok()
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
    pub performance_checks: bool,
    pub(super) libraries: Libraries,
    pub(super) prelude: Option<Prelude>,
    pub(super) host: HashMap<String, ModuleSource>,
}

#[derive(Default)]
pub struct Output {
    pub symbols: Option<crate::DebugSymbols>,
    pub document_functions: std::collections::BTreeMap<String, crate::DocumentFunction>,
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
            libraries.declare_if_absent(library);
        }
        Ok(Self { libraries, prelude, host, performance_checks: false })
    }

    pub fn document(
        &self,
        input: &str,
        show_dump: bool,
        skip_modules: bool,
        trust: crate::Trust,
        embed: bool,
    ) -> ResultOf<Output> {
        self.document_with_map(input, show_dump, skip_modules, trust, embed, None)
    }

    pub fn document_with_map(
        &self,
        input: &str,
        show_dump: bool,
        skip_modules: bool,
        trust: crate::Trust,
        embed: bool,
        source_map: Option<&mut SourceMap>,
    ) -> ResultOf<Output> {
        let unreadable = || format!("{input}: cannot read the source");
        let path = Path::new(input).canonicalize().map_err(|_| unreadable())?;
        let root = path.parent().ok_or_else(unreadable)?;
        let source = read(&path, 16 << 20).map_err(|_| unreadable())?;
        let module_root = module_root(root);
        let resolve = |name: &str, importer: Option<&str>| {
            if let Some(module) = self.host.get(name) {
                return Ok(module.clone());
            }
            resolve_import(module_root, name, importer)
        };
        let source_id = source_identifier(&path);
        let options = Options {
            trust,
            prelude: self.prelude.as_ref(),
            libraries: &self.libraries,
            resolver: Some(&resolve),
            source_id: Some(&source_id),
            lints: true,
            pixels: false,
        };

        let mut out = Output::default();
        let resources = |name: &str| resource(root, name);
        let capture = source_map.map_or(crate::codegen::Capture::Document, crate::codegen::Capture::SourceMap);
        match crate::codegen::compile(&source, &options, self.performance_checks, None, Some(&resources), None, capture) {
            Ok(mut result) => {
                for warning in &result.warnings {
                    out.stderr += &format!("{}:{warning} (warning)\n", warning.file.as_deref().unwrap_or(input));
                }
                out.symbols = result.symbols;
                out.document_functions = result.document_functions;
                let doc = &mut result.document;
                if embed
                    && trust == crate::Trust::App
                    && let Err(e) = crate::shader::embed_library(doc, input)
                {
                    out.status = 1;
                    out.stderr += &format!("{input}:{e}\n");
                    return Ok(out);
                }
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
            Err(error) => {
                if let Some(warnings) = &error.module_warnings {
                    for warning in warnings {
                        out.stderr += &format!("{}:{warning} (warning)\n", warning.file.as_deref().unwrap_or(input));
                    }
                    if skip_modules {
                        out.stdout = format!("{input}: module\n");
                        return Ok(out);
                    }
                }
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

pub fn start(run: impl FnOnce() -> ResultOf<u8> + Send + 'static) -> std::process::ExitCode {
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

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn source_identifiers_match_foundation_paths() {
        assert_eq!(source_identifier(Path::new(r"\\?\C:\pages\one.loom")), "C:/pages/one.loom");
        assert_eq!(source_identifier(Path::new(r"\\?\UNC\server\pages\one.loom")), "//server/pages/one.loom");
    }
}
