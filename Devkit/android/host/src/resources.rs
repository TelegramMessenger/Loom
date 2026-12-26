use anyhow::Context as _;
use std::{
    ffi::CStr,
    fs, io,
    path::{Path, PathBuf},
};

const ARCHIVE: &CStr = c"app.tar";
const FOLDER: &str = "app";
const UNPACKING: &str = "app.new";
const STAMP: &str = "app.stamp";

fn remove(folder: &Path) -> io::Result<()> {
    match fs::remove_dir_all(folder) {
        Err(error) if error.kind() != io::ErrorKind::NotFound => Err(error),
        _ => Ok(()),
    }
}

pub fn unpack(files: &Path) -> anyhow::Result<PathBuf> {
    let folder = files.join(FOLDER);
    let stamp = files.join(STAMP);
    let installed = gpui_platform::install_stamp();
    if folder.is_dir() && !installed.is_empty() && fs::read_to_string(&stamp).is_ok_and(|last| last == installed) {
        return Ok(folder);
    }
    let _ = fs::remove_file(&stamp);
    let unpacking = files.join(UNPACKING);
    remove(&unpacking)?;
    fs::create_dir_all(&unpacking)?;
    match gpui_platform::app().asset_manager().open(ARCHIVE) {
        Some(archive) => tar::Archive::new(archive).unpack(&unpacking).context("app.tar")?,
        None => log::warn!("the package has no app.tar"),
    }
    remove(&folder)?;
    fs::rename(&unpacking, &folder)?;
    fs::write(stamp, installed)?;
    Ok(folder)
}
