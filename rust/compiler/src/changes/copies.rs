//! Compiled screens kept on disk: four bytes with the length of a JSON header (big-endian), the header, the document.
//! The signature covers the header, and the header holds the size and the hash of the document.

use super::{
    record::{number_int, read_object, sha256_hex},
    signing::{self, Signature, Signer},
    storage::{file_name_of, regular_size, signature_path, write_atomically},
};
use crate::{Record, Value};
use std::{
    collections::BTreeSet,
    fs::{self, File},
    io::Read,
    path::Path,
};

pub const MAX_FILE: usize = 16 << 20;
pub const MAX_HEADER: usize = 256 << 10;
const EXTENSION: &str = ".loomc";

fn has_room(header: usize, body: usize) -> bool {
    (1..=MAX_HEADER).contains(&header) && body.checked_add(header + 4).is_some_and(|size| size <= MAX_FILE)
}

fn header_length(prefix: [u8; 4], file: usize) -> Option<usize> {
    let length = u32::from_be_bytes(prefix) as usize;
    (has_room(length, 0) && length + 4 <= file).then_some(length)
}

/// Whether a copy has a document behind its header: a failure and a screen that stays as served have none.
fn has_body(header: &Record) -> bool {
    header.get("failure").is_none() && header.get("unchanged").is_none()
}

/// The header of a signed copy, and its document when `whole`.
pub fn read(path: &Path, signer: &Signer, whole: bool) -> Option<(Record, Vec<u8>)> {
    let size = usize::try_from(regular_size(path)?).ok().filter(|size| (4..=MAX_FILE).contains(size))?;
    let mut file = File::open(path).ok()?;
    let mut prefix = [0; 4];
    file.read_exact(&mut prefix).ok()?;
    let mut json = vec![0; header_length(prefix, size)?];
    file.read_exact(&mut json).ok()?;
    let sidecar = fs::read(signature_path(path)).ok()?;
    if signer.verify(&file_name_of(path), &json, &sidecar) != Signature::Signed {
        return None;
    }
    let header = read_object(&json)?;
    let bytes = if has_body(&header) { number_int(header.get("bytes")?)? } else { 0 };
    if usize::try_from(bytes).ok()?.checked_add(4 + json.len())? != size {
        return None;
    }
    let mut body = Vec::new();
    if whole {
        file.take(MAX_FILE as u64).read_to_end(&mut body).ok()?;
        let hash = || header.get("body").and_then(Value::as_str) == Some(sha256_hex(&body).as_str());
        if body.len() + 4 + json.len() != size || has_body(&header) && !hash() {
            return None;
        }
    }
    Some((header, body))
}

/// Writes a signed copy; false when it is over the limits, can't be signed or can't be written.
pub fn write(path: &Path, signer: &Signer, json: &[u8], body: &[u8]) -> bool {
    if !has_room(json.len(), body.len()) {
        return false;
    }
    let Some(signature) = signer.signature(&file_name_of(path), json) else {
        return false;
    };
    let mut payload = Vec::with_capacity(4 + json.len() + body.len());
    payload.extend_from_slice(&(json.len() as u32).to_be_bytes());
    payload.extend_from_slice(json);
    payload.extend_from_slice(body);
    write_atomically(path, &payload).is_ok()
        && write_atomically(&signature_path(path), &signing::encode(&signature)).is_ok()
}

/// The key in the name of a copy or of its signature.
fn key_of(name: &str) -> Option<&str> {
    name.strip_suffix(".sig").unwrap_or(name).strip_suffix(EXTENSION)
}

/// Removes the copies of a folder, except the `active` ones and as many `older` ones, in order, as fit into `budget`.
pub fn prune(folder: &Path, active: &[String], older: &[Vec<String>], budget: u64) {
    let mut keep: BTreeSet<&str> = active.iter().map(String::as_str).collect();
    let mut budget = budget;
    for key in older.iter().flatten() {
        if keep.contains(key.as_str()) {
            continue;
        }
        let size = regular_size(&folder.join(format!("{key}{EXTENSION}"))).filter(|&size| size > 0 && size <= budget);
        if let Some(size) = size {
            keep.insert(key);
            budget -= size;
        }
    }
    let names = fs::read_dir(folder).into_iter().flatten().flatten();
    for name in names.filter_map(|entry| entry.file_name().into_string().ok()) {
        if key_of(&name).is_some_and(|key| !keep.contains(key)) {
            let _ = fs::remove_file(folder.join(&name));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_exact_fit_includes_the_length_prefix() {
        assert!(has_room(2, MAX_FILE - 6));
        assert!(!has_room(2, MAX_FILE - 5));
        assert!(!has_room(2, usize::MAX));
        assert!(!has_room(0, 0));
        assert!(!has_room(usize::MAX, 0));
        assert!(has_room(MAX_HEADER, 0));
        assert!(!has_room(MAX_HEADER + 1, 0));
    }

    #[test]
    fn a_header_is_a_bounded_big_endian_length_inside_the_file() {
        assert_eq!(header_length([0, 1, 2, 3], 66055), Some(66051));
        assert_eq!(header_length([0, 1, 2, 3], 66054), None);
        assert_eq!(header_length([0; 4], 1024), None);
        assert_eq!(header_length([0, 4, 0, 0], 1 << 20), Some(MAX_HEADER));
        assert_eq!(header_length([0, 4, 0, 1], 1 << 20), None);
        assert_eq!(header_length([255; 4], usize::MAX), None);
    }

    #[test]
    fn only_a_copy_or_its_sidecar_has_a_key() {
        assert_eq!(key_of("0af.loomc"), Some("0af"));
        assert_eq!(key_of(".loomc"), Some(""));
        assert_eq!(key_of("0af.loomc.sig"), Some("0af"));
        assert_eq!(key_of("a.b.loomc.loomc.sig"), Some("a.b.loomc"));
        for name in [
            "launch.index",
            "launch.index.sig",
            "0af.sig",
            "0af.loomc.tmp",
            "loomc",
            ".DS_Store",
            "x.loomc.sig.sig",
            "a.loomc\0",
        ] {
            assert_eq!(key_of(name), None);
        }
    }
}
