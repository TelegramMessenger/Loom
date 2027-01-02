use super::folder::{MockupFolder, is_valid_name};
use std::fs;
use std::path::PathBuf;

pub const IMAGE_PREFIX: &str = "mockup:";

/// The file of a `mockup:` image name inside the folder, when the name is valid and the file exists.
pub fn image_path(folder: &MockupFolder, name: &str) -> Option<PathBuf> {
    let file = name.strip_prefix(IMAGE_PREFIX)?;
    if !is_valid_name(file) {
        return None;
    }
    let path = folder.directory().join(file);
    path.exists().then_some(path)
}

/// The bytes of the mockup image file, when the name is valid and the file exists.
pub fn image_bytes(folder: &MockupFolder, name: &str) -> Option<Vec<u8>> {
    fs::read(image_path(folder, name)?).ok()
}

/// Whether the source owns the image name: its own prefix, or what the fallback handles.
pub fn image_handled(name: &str, fallback: Option<&dyn Fn(&str) -> bool>) -> bool {
    name.starts_with(IMAGE_PREFIX) || fallback.is_some_and(|handles| handles(name))
}

/// A fingerprint of the image file: its length and a hash of its contents. Swift cached mockup
/// images by APFS generation identifiers; the content hash refreshes an edited file the same way —
/// even an in-place write that keeps size and modification time — with the stamp now built in Rust.
pub fn image_stamp(folder: &MockupFolder, name: &str) -> Option<String> {
    let bytes = image_bytes(folder, name)?;
    Some(format!(
        "{}:{:016x}",
        bytes.len(),
        loom_wire_bytes::xxhash64(&bytes)
    ))
}
