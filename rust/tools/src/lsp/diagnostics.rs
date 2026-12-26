use super::{
    navigation,
    server::{Open, range},
    text::Text,
};
use crate::{Value, check::Environment, files, fixture, profile};
use loom_compiler::{CompileError, Options, compile};
use std::{collections::BTreeMap, path::Path, rc::Rc};

pub(super) type Found = BTreeMap<String, Vec<Value>>;

fn issue(text: &Text, error: &CompileError, severity: bool) -> Value {
    let mut units = 0;
    for (i, line) in text.as_str().split_inclusive('\n').enumerate() {
        if i == error.line.max(1) as usize - 1 {
            let line = line
                .trim_end_matches('\n')
                .strip_suffix('\r')
                .unwrap_or(line.trim_end_matches('\n'));
            let before = loom_compiler::utf16_column(line, error.column.max(1));
            units += before;
            let mut count = 0;
            let rest = line
                .char_indices()
                .find_map(|(at, c)| {
                    if count == before {
                        Some(&line[at..])
                    } else {
                        count += c.len_utf16();
                        None
                    }
                })
                .unwrap_or("");
            let first = rest.chars().next();
            let is_ident = |c: char| c.is_alphanumeric() || matches!(c, '_' | '@');
            let length = if first.is_some_and(is_ident) {
                rest.chars()
                    .take_while(|&c| is_ident(c))
                    .map(char::len_utf16)
                    .sum()
            } else {
                loom_compiler::utf16_column(rest, 2).max(1)
            };
            return super::server::diagnostic(
                range(text, units, units + length),
                severity,
                &error.message,
            );
        }
        units += line.encode_utf16().count();
    }
    super::server::diagnostic(range(text, units, units + 1), severity, &error.message)
}

pub(super) fn check(
    uri: &str,
    doc: &Open,
    docs: &BTreeMap<String, Rc<Open>>,
    env: &Environment,
) -> (Found, bool) {
    let file = navigation::file(uri);
    let name = file
        .as_deref()
        .and_then(Path::file_name)
        .and_then(|n| n.to_str())
        .unwrap_or("");
    let source = doc.text.as_str();
    let mut errors = Vec::new();
    let mut stops = false;
    let mut local = None;
    let manifest = file.as_ref().map(|f| f.with_extension("libraries.json"));
    let mut manifest_error = None;
    if let Some(m) = manifest.as_ref().filter(|p| p.exists()) {
        match profile::library(m) {
            Ok(lib) if !env.libraries.has_library(&lib.name) => {
                let mut libs = env.libraries.clone();
                libs.declare(lib);
                local = Some(libs)
            }
            Err(e) => {
                manifest_error = Some((
                    true,
                    CompileError::new(
                        format!(
                            "{}: {e}",
                            m.file_name().unwrap_or_default().to_string_lossy()
                        ),
                        1,
                        1,
                    ),
                ))
            }
            _ => {}
        }
    }
    if name.ends_with(".test.loom") || name.ends_with(".mock.loom") {
        let test = name.ends_with(".test.loom");
        match fixture::parse(source, if test { "test" } else { "scenario" }) {
            Err(e) => {
                stops = true;
                errors.push((true, e))
            }
            Ok(blocks) if test => errors.extend(
                blocks
                    .iter()
                    .flat_map(fixture::check)
                    .map(|(row, s)| (true, CompileError::new(s, row, 1))),
            ),
            _ => {}
        }
    } else {
        let resolve = |name: &str, from: Option<&str>| {
            let root = files::module_root(file.as_ref().unwrap());
            let mut module = files::module(root, name, from)?;
            if let Some((_, open)) = docs
                .iter()
                .find(|(u, _)| navigation::file(u).as_deref() == Some(Path::new(&module.id)))
            {
                module.text = open.text.as_str().into();
            }
            Ok(module)
        };
        let options = Options {
            trust: env.trust,
            prelude: env.prelude.as_ref(),
            libraries: local.as_ref().unwrap_or(&env.libraries),
            source_id: file.as_deref().and_then(Path::to_str),
            resolver: if file.is_some() { Some(&resolve) } else { None },
            lints: true,
            pixels: false,
        };
        match compile(source, &options) {
            Err(e) if e.message == "no views" && e.file.is_none() && files::is_module(source) => {}
            Err(e) => {
                stops = e.file.is_none() || e.file.as_deref() == options.source_id;
                errors.push((true, e))
            }
            Ok(c) => errors.extend(c.warnings.into_iter().map(|e| (e.strict, e))),
        }
    }
    if let Some(e) = manifest_error {
        errors.insert(0, e)
    }
    let mut found = BTreeMap::from([(uri.into(), vec![])]);
    let mut closed: BTreeMap<String, Text> = BTreeMap::new();
    for (severity, e) in errors.into_iter().take(500) {
        let target = e
            .file
            .as_deref()
            .filter(|&f| Some(Path::new(f)) != file.as_deref() && f != name);
        let (uri, text) = if let Some(target) = target {
            let target = Path::new(target);
            if let Some((u, d)) = docs
                .iter()
                .find(|(u, _)| navigation::file(u).as_deref() == Some(target))
            {
                (u.to_owned(), &d.text)
            } else {
                let u = navigation::uri(target);
                let text = closed.entry(u.clone()).or_insert_with(|| {
                    let body = files::bytes(target, 1 << 20, true)
                        .ok()
                        .and_then(|b| String::from_utf8(b).ok())
                        .unwrap_or_else(|| source.into());
                    Text::new(body)
                });
                (u, &*text)
            }
        } else {
            (uri.into(), &doc.text)
        };
        found
            .entry(uri)
            .or_default()
            .push(issue(text, &e, severity))
    }
    (found, stops)
}
