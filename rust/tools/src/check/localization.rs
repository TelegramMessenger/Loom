use super::{Issue, Report};
use std::{collections::HashMap, path::Path};

pub(super) fn check(
    source: &str,
    file: &Path,
    strings: &HashMap<String, String>,
    report: &mut Report,
) {
    unknown(source, strings, |text, line| {
        let mut issue = Issue::new(file, "error", text);
        issue.line = Some(line);
        report.issues.push(issue);
    })
}

pub(crate) fn unknown(
    source: &str,
    strings: &HashMap<String, String>,
    mut found: impl FnMut(String, u32),
) {
    if strings.is_empty() || !(source.contains("l10n") || source.contains("tr")) {
        return;
    }
    let _ = loom_compiler::source_index::scan(
        source,
        |key, line| {
            if !strings.contains_key(key) {
                found(format!("unknown localization key {key}{}", advice(key, strings)), line);
            }
        },
        |_| {},
    );
}

fn advice(key: &str, strings: &HashMap<String, String>) -> String {
    if let Some(base) = key.strip_suffix("_other") {
        if strings.contains_key(base) {
            return format!(" ({base} has no plural form; call l10n(\"{base}\") or add {key})");
        }
        if strings.contains_key(&format!("{base}_one")) {
            return format!(" ({base} has no plural form; add {key})");
        }
    }
    if !key.ends_with("_other")
        && !key.ends_with("_one")
        && !key.ends_with("_countable")
        && strings.contains_key(&format!("{key}_other"))
    {
        return format!(" (this key only has plural forms; call l10nPlural(\"{key}\", count))");
    }
    let lowered = key.to_lowercase();
    if let Some(exact) = strings.keys().find(|candidate| candidate.to_lowercase() == lowered) {
        return format!(" (did you mean {exact}?)");
    }
    if lowered.chars().count() < 4 {
        return String::new();
    }
    let mut near = strings.keys().filter(|candidate| one_edit(&lowered, &candidate.to_lowercase()));
    let first = near.next();
    if let Some(first) = first
        && near.next().is_none()
    {
        return format!(" (did you mean {first}?)");
    }
    String::new()
}

fn one_edit(a: &str, b: &str) -> bool {
    let a: Vec<char> = a.chars().collect();
    let b: Vec<char> = b.chars().collect();
    match a.len().abs_diff(b.len()) {
        0 => {
            let diff: Vec<usize> = a.iter().zip(&b).enumerate().filter_map(|(i, (x, y))| (x != y).then_some(i)).collect();
            if diff.len() == 1 {
                return true;
            }
            if diff.len() == 2 && diff[1] == diff[0] + 1 {
                let i = diff[0];
                return a[i] == b[i + 1] && a[i + 1] == b[i];
            }
            false
        }
        1 => {
            let (short, long) = if a.len() < b.len() { (&a, &b) } else { (&b, &a) };
            let mut i = 0;
            while i < short.len() && short[i] == long[i] {
                i += 1;
            }
            short[i..] == long[i + 1..]
        }
        _ => false,
    }
}
