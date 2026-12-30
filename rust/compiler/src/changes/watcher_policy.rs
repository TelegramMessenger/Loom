//! Which screens changed between two looks at the folder.

use super::{record::sha256_hex, rules::screen_id_of_file};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
};

/// The hashes of the files that belong to screens, and the screens whose files differ from the ones `seen` before.
pub fn look(folder: &Path, seen: &BTreeMap<String, String>) -> (BTreeMap<String, String>, BTreeSet<String>) {
    let names = fs::read_dir(folder).into_iter().flatten().flatten();
    let now: BTreeMap<String, String> = names
        .filter_map(|entry| entry.file_name().into_string().ok())
        .filter(|name| screen_id_of_file(name).is_some())
        .filter_map(|name| fs::read(folder.join(&name)).ok().map(|data| (name, sha256_hex(&data))))
        .collect();
    let changed = now.keys().chain(seen.keys()).filter(|name| now.get(*name) != seen.get(*name));
    let changed = changed.filter_map(|name| screen_id_of_file(name)).collect();
    (now, changed)
}
