#![forbid(unsafe_code)]

use std::{env, fs, path::PathBuf};

fn main() {
    let root = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap())
        .join("../../Sources/LoomCompiler/Docs");
    println!("cargo:rerun-if-changed={}", root.display());
    let mut names: Vec<_> = fs::read_dir(&root)
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|p| p.extension().is_some_and(|s| s == "md"))
        .collect();
    names.sort_by(|a, b| a.file_stem().cmp(&b.file_stem()));
    let mut catalog = String::from("&[\n");
    for path in names {
        let name = path.file_stem().unwrap().to_str().unwrap();
        catalog.push_str(&format!("({name:?}, include_str!({path:?})),\n"));
    }
    catalog.push_str("]");
    fs::write(
        PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("pages.rs"),
        catalog,
    )
    .unwrap();
}
