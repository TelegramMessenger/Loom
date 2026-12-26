use super::{cluster_prefix, heading, lines, page, topics};
use std::borrow::Cow;

pub fn names(heading: &str) -> impl Iterator<Item = &str> {
    heading.split(", ").filter_map(|part| {
        let name = part.trim_matches([' ', '`', '.']);
        let stop = name
            .find(|c: char| !(c.is_alphanumeric() || c == '_' || c == '.'))
            .unwrap_or(name.len());
        (stop > 0 && (stop == name.len() || name[stop..].starts_with(" (")))
            .then_some(&name[..stop])
    })
}

pub struct Section<'a> {
    pub level: usize,
    pub heading: &'a str,
    pub body: Vec<&'a str>,
}

impl Section<'_> {
    pub fn text(&self) -> String {
        format!(
            "{} {}\n\n{}",
            "#".repeat(self.level),
            self.heading,
            self.body.join("\n")
        )
        .trim()
        .into()
    }
}

pub fn sections(text: &str) -> Vec<Section<'_>> {
    let mut sections = Vec::new();
    let mut fence = false;
    for line in lines(text) {
        if line.starts_with("```") {
            fence = !fence
        }
        if !fence && let Some((level @ 2..=4, name)) = heading(line) {
            sections.push(Section {
                level,
                heading: name.trim(),
                body: Vec::new(),
            })
        } else if let Some(last) = sections.last_mut() {
            last.body.push(line)
        }
    }
    sections
}

pub fn clip(text: &str, limit: usize) -> String {
    if limit == 0 {
        return String::new();
    }
    if text.len() <= limit {
        return text.into();
    }
    let suffix =
        format!("\n\n… cut at {limit} bytes; read the whole topic with `loomc docs <topic>`");
    let suffix = if suffix.len() < limit {
        suffix.as_str()
    } else {
        ""
    };
    let cut = cluster_prefix(text, limit - suffix.len(), false);
    let end = cut
        .rfind([
            '\n', '\r', '\u{b}', '\u{c}', '\u{85}', '\u{2028}', '\u{2029}',
        ])
        .map_or(cut.len(), |i| {
            if cut[..i].ends_with('\r') && cut.as_bytes()[i] == b'\n' {
                i - 1
            } else {
                i
            }
        });
    format!("{}{suffix}", &cut[..end])
}

pub fn section(text: &str, query: &str) -> Option<String> {
    let all = sections(text);
    let lower = query.to_lowercase();
    let mut found: Vec<_> = all
        .iter()
        .enumerate()
        .filter(|(_, s)| {
            names(s.heading).any(|name| name == query) || s.heading.to_lowercase() == lower
        })
        .map(|(i, _)| i)
        .collect();
    if found.is_empty() {
        found.extend(
            all.iter()
                .enumerate()
                .filter(|(_, s)| s.heading.to_lowercase().contains(&lower))
                .map(|(i, _)| i),
        )
    }
    if found.is_empty() {
        return None;
    }
    let mut end = 0;
    let mut out = Vec::new();
    for i in found {
        if i < end {
            continue;
        }
        out.push(all[i].text());
        end = i + 1;
        while end < all.len() && all[end].level > all[i].level {
            out.push(all[end].text());
            end += 1
        }
    }
    Some(clip(&out.join("\n\n"), 4000))
}

fn excerpt<'a>(line: &'a str, needle: &str) -> Cow<'a, str> {
    let trimmed = line.trim();
    let length = trimmed.chars().count();
    if length <= 150 {
        return Cow::Borrowed(trimmed);
    }
    let lower = trimmed.to_lowercase();
    let Some(at) = lower.find(needle) else {
        return Cow::Borrowed(trimmed);
    };
    let start = lower[..at]
        .chars()
        .count()
        .saturating_sub(50)
        .min(length - 150);
    let piece = trimmed.chars().skip(start).take(150).collect::<String>();
    Cow::Owned(format!(
        "{}{piece}{}",
        if start > 0 { "…" } else { "" },
        if start + 150 < length { "…" } else { "" }
    ))
}

pub fn grep(query: &str, libraries: &str) -> Option<String> {
    let query = query.to_lowercase();
    let words: Vec<_> = query.split_whitespace().collect();
    let first = *words.first()?;
    let topics = topics();
    let search: Vec<_> = topics
        .iter()
        .filter_map(|&id| page(id).map(|text| (id, text)))
        .chain([("libraries", libraries)])
        .collect();
    let mut hits = Vec::new();
    let mut total = 0;
    let mut counts = vec![0usize; words.len()];
    for &(id, text) in &search {
        let mut head = "";
        let mut fence = false;
        for line in lines(text) {
            if line.starts_with("```") {
                fence = !fence
            }
            if !fence && let Some((_, name)) = heading(line) {
                head = name
            }
            let lower = line.to_lowercase();
            let mut all = true;
            for (i, w) in words.iter().enumerate() {
                if lower.contains(w) {
                    counts[i] += 1
                } else {
                    all = false
                }
            }
            if all {
                total += 1;
                if hits.len() < 40 {
                    hits.push(format!("{id} › {head}: {}", excerpt(line, first)))
                }
            }
        }
    }
    if total == 0 && words.len() > 1 {
        for &(id, text) in &search {
            for s in sections(text) {
                let lower = s.text().to_lowercase();
                if words.iter().all(|w| lower.contains(w)) {
                    total += 1;
                    if hits.len() < 40 {
                        hits.push(format!("{id} › {}: every word is in this section, not on one line; read it with `loomc docs {id} {}`",s.heading,s.heading));
                    }
                }
            }
        }
    }
    if total == 0 {
        hits.push(format!(
            "No line or section of the docs mentions {}{}.",
            if words.len() == 1 { "" } else { "all of " },
            words.join(", ")
        ));
        if words.len() > 1 {
            for (word, n) in words.iter().zip(counts) {
                hits.push(format!(
                    "- {word}: {}",
                    if n == 0 {
                        "no lines".into()
                    } else {
                        format!("{n} lines; `loomc docs search {word}`")
                    }
                ))
            }
        }
        hits.push(format!("Try fewer or other words in English, a view or modifier name (`loomc docs ScrollView`), or a topic: {}.",topics.join(", ")));
        return Some(hits.join("\n"));
    }
    if total > hits.len() {
        hits.push(format!(
            "… {} more; add a word or read a topic",
            total - hits.len()
        ))
    }
    Some(clip(&hits.join("\n"), 4000))
}
