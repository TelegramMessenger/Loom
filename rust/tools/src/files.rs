use loom_compiler::ModuleSource;
use std::{
    fs,
    io::Read,
    path::{Path, PathBuf},
};

pub fn bytes(path: &Path, limit: usize, allow_empty: bool) -> Result<Vec<u8>, String> {
    let meta = fs::metadata(path).map_err(|e| e.to_string())?;
    if !meta.is_file() || (!allow_empty && meta.len() == 0) || meta.len() > limit as u64 {
        return Err("Invalid file size or type".into());
    }
    let file = fs::File::open(path).map_err(|e| e.to_string())?;
    let mut data = Vec::with_capacity(meta.len() as usize);
    file.take(limit as u64 + 1)
        .read_to_end(&mut data)
        .map_err(|e| e.to_string())?;
    if data.len() > limit {
        return Err("File exceeds its size limit".into());
    }
    Ok(data)
}

pub fn profile_path(root: &Path, raw: &str) -> Result<PathBuf, String> {
    let fail = || format!("{raw} is outside the profile");
    if raw.is_empty() || raw.starts_with(['/', '\\']) || raw.as_bytes().get(1) == Some(&b':') {
        return Err(fail());
    }
    let root = root.canonicalize().map_err(|e| e.to_string())?;
    let path = root.join(raw).canonicalize().map_err(|e| e.to_string())?;
    if path == root || !path.starts_with(root) {
        return Err(fail());
    }
    Ok(path)
}

pub fn module_root(file: &Path) -> &Path {
    let dir = file.parent().unwrap_or(file);
    dir.ancestors()
        .find(|p| p.file_name().is_some_and(|s| s == "Loom"))
        .unwrap_or(dir)
}

pub fn module(root: &Path, name: &str, importer: Option<&str>) -> Result<ModuleSource, String> {
    let dir = if let Some(importer) = importer {
        let path = Path::new(importer);
        if !path.starts_with(root) {
            return Err("module importer leaves the source directory".into());
        }
        path.parent().unwrap_or(root)
    } else {
        root
    };
    let path = dir.join(name).canonicalize().map_err(|e| e.to_string())?;
    if path == root || !path.starts_with(root) {
        return Err("module path leaves the source directory".into());
    }
    let data = bytes(&path, 1 << 20, true)
        .map_err(|_| "module must be a regular file of at most 1 MiB")?;
    let text = String::from_utf8(data).map_err(|_| "module must be UTF-8 and at most 1 MiB")?;
    Ok(ModuleSource {
        id: path.to_string_lossy().into_owned(),
        text,
    })
}
