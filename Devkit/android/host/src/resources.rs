use anyhow::Context as _;
use std::{
    ffi::CStr,
    fs, io,
    path::{Path, PathBuf},
    thread,
};

const ARCHIVE: &CStr = c"app.tar";
const FOLDER: &str = "app";
const UNPACKING: &str = "app.new";
const REPLACED: &str = "app.old";
const STAMP: &str = "app.stamp";

fn remove(folder: &Path) -> io::Result<()> {
    match fs::remove_dir_all(folder) {
        Err(error) if error.kind() != io::ErrorKind::NotFound => Err(error),
        _ => Ok(()),
    }
}

fn keep(files: &Path, installed: &str) -> io::Result<()> {
    rustix::fs::syncfs(fs::File::open(files)?)?;
    fs::write(files.join(STAMP), installed)
}

pub fn unpack(files: &Path) -> anyhow::Result<PathBuf> {
    let [folder, stamp, unpacking, replaced] = [FOLDER, STAMP, UNPACKING, REPLACED].map(|name| files.join(name));
    let installed = gpui_platform::install_stamp();
    let is_kept = folder.is_dir() && !installed.is_empty() && fs::read_to_string(&stamp).is_ok_and(|last| last == installed);
    if !is_kept {
        let _ = fs::remove_file(&stamp);
        remove(&unpacking)?;
        fs::create_dir_all(&unpacking)?;
        match gpui_platform::app().asset_manager().open(ARCHIVE) {
            Some(mut archive) => crate::unpacking::unpack(archive.buffer()?, &unpacking).context("app.tar")?,
            None => log::warn!("the package has no app.tar"),
        }
        if folder.is_dir() {
            remove(&replaced)?;
            fs::rename(&folder, &replaced)?;
        }
        fs::rename(&unpacking, &folder)?;
    }
    if !is_kept || replaced.is_dir() {
        let files = files.to_owned();
        thread::Builder::new().name("Files".into()).spawn(move || {
            let kept = if is_kept { Ok(()) } else { keep(&files, &installed) };
            if let Err(error) = kept.and_then(|()| remove(&replaced)) {
                log::warn!("files: {error}");
            }
        })?;
    }
    Ok(folder)
}
