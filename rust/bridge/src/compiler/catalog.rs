//! The questions of the app about its screens and modules. The app reads and checks the files itself.

use super::Ask;
use crate::{LoomBridgeAnswer, bytes, find, keep};
use loom_compiler::{
    Record, Value,
    changes::{
        module_catalog::{Host, SourceCatalog},
        paths::path_text,
        record::object,
    },
    json,
};
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
};

struct App<'a>(Ask<'a>);

struct Silence;

impl Host for App<'_> {
    type Silence = Silence;

    fn text(&self, path: &Path) -> Result<Option<String>, Silence> {
        let mut answer = (self.0)(1, path_text(path).into_bytes()).ok_or(Silence)?;
        match answer.pop() {
            Some(1) => String::from_utf8(answer).map(Some).map_err(|_| Silence),
            Some(0) if answer.is_empty() => Ok(None),
            _ => Err(Silence),
        }
    }

    fn is_locked(&self, screen: &str) -> Result<bool, Silence> {
        match (self.0)(2, screen.as_bytes().to_vec()).as_deref() {
            Some([1]) => Ok(true),
            Some([0]) => Ok(false),
            _ => Err(Silence),
        }
    }
}

/// Each screen is its id, a zero, its path and a zero.
fn listed(ask: Ask<'_>) -> Option<SourceCatalog> {
    let rows = String::from_utf8(ask(3, Vec::new())?).ok()?;
    let mut fields = rows.split_terminator('\0');
    let mut screens = BTreeMap::new();
    while let Some(id) = fields.next() {
        screens.insert(id.to_owned(), PathBuf::from(fields.next()?));
    }
    let catalog = SourceCatalog::new();
    catalog.update(screens, None);
    Some(catalog)
}

/// What is known about `id`, and about every module when the answer holds until the next list of screens.
fn answer(catalog: &SourceCatalog, question: &str, id: &str, app: &App<'_>) -> Option<Record> {
    let started = catalog.generation();
    let about = |has_every_module: bool, find: &dyn Fn(&str) -> Vec<String>| {
        let is_settled = catalog.is_settled(started);
        let mut ids = if has_every_module && is_settled {
            catalog.module_ids()
        } else {
            Vec::new()
        };
        ids.push(id.to_owned());
        let answers = ids.iter().map(|id| {
            let found = find(id).iter().map(|text| Value::string(text)).collect();
            (id.as_str().into(), Value::list(found))
        });
        let answers = Value::Record(Record::from_pairs(answers));
        object(vec![
            ("answers", answers),
            ("settled", Value::Bool(is_settled)),
        ])
    };
    Some(match question {
        "modules" => about(true, &|id| {
            catalog
                .path_of(id)
                .map(|path| path_text(&path))
                .into_iter()
                .collect()
        }),
        "closure" => {
            let imported = catalog.closure_for(id, app).ok()?;
            about(false, &|_| imported.iter().cloned().collect())
        }
        "importers" => {
            let importers = catalog.importers_for(app).ok()?;
            about(true, &|id| importers.get(id).cloned().unwrap_or_default())
        }
        "locks" => {
            let reasons = catalog.lock_reasons_for(app).ok()?;
            about(true, &|id| reasons.get(id).cloned().into_iter().collect())
        }
        _ => return None,
    })
}

pub(super) fn request(config: &Record, ask: Ask<'_>) -> LoomBridgeAnswer {
    let Some(kept) = config.get("catalog") else {
        return keep(|_: &SourceCatalog| 1, || listed(ask));
    };
    let text = |name| config.get(name).and_then(Value::as_str);
    bytes(|| {
        let Value::Int(kept) = kept else { return None };
        let catalog = find::<SourceCatalog>(u64::try_from(*kept).ok()?)?;
        let answer = answer(&catalog, text("question")?, text("id")?, &App(ask))?;
        let mut out = String::new();
        json::write_value(&Value::Record(answer), &mut out);
        Some(out.into_bytes())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{DONE, LoomBridgeAnswer, REFUSED_ANSWER, compiler::request};
    use std::{cell::Cell, fs};

    fn said(answer: LoomBridgeAnswer) -> Value {
        assert_eq!(answer.state, DONE);
        let said = json::read(&find::<Vec<u8>>(answer.id).unwrap(), usize::MAX, 8, true).unwrap();
        assert!(crate::free(answer.id));
        said
    }

    fn about(kept: u64, question: &str, id: &str, app: Ask<'_>) -> LoomBridgeAnswer {
        let input = format!(
            r#"{{"operation":"catalog","catalog":{kept},"question":"{question}","id":"{id}"}}"#
        );
        request(input.as_bytes(), app)
    }

    fn listing(folder: &Path, screens: impl IntoIterator<Item = String>) -> u64 {
        let row = |id: String| {
            let path = path_text(&folder.join(format!("{id}.loom")));
            format!("{id}\0{path}\0")
        };
        let rows: String = screens.into_iter().map(row).collect();
        let listed = request(br#"{"operation":"catalog"}"#, &|kind, _| {
            (kind == 3).then(|| rows.clone().into_bytes())
        });
        assert_eq!(listed.state, DONE);
        listed.id
    }

    fn folder(name: &str, modules: &[&str]) -> PathBuf {
        let folder =
            std::env::temp_dir().join(format!("loom-catalog-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&folder);
        fs::create_dir_all(&folder).unwrap();
        modules
            .iter()
            .for_each(|id| fs::write(folder.join(format!("{id}.loom")), "").unwrap());
        folder
    }

    fn record(pairs: &[(&str, &[&str])], is_settled: bool) -> Value {
        let list =
            |texts: &[&str]| Value::list(texts.iter().map(|text| Value::string(text)).collect());
        let answers = object(pairs.iter().map(|(id, texts)| (*id, list(texts))).collect());
        Value::Record(object(vec![
            ("answers", Value::Record(answers)),
            ("settled", Value::Bool(is_settled)),
        ]))
    }

    fn source(path: &[u8]) -> &'static str {
        match Path::new(std::str::from_utf8(path).unwrap())
            .file_stem()
            .unwrap()
            .to_str()
            .unwrap()
        {
            "news" => "import \"./row.loom\"",
            "vault" => "import \"./safe.loom\"\nmeta sensitive = true",
            _ => "",
        }
    }

    #[test]
    fn the_app_lists_its_screens_and_asks_about_them() {
        let folder = folder("asked", &["row", "safe"]);
        let kept = listing(&folder, ["news", "vault"].map(str::to_owned));
        let can_read = Cell::new(false);
        let app = |kind: u32, asked: Vec<u8>| match kind {
            1 if can_read.get() || !asked.ends_with(b"news.loom") => {
                Some([source(&asked).as_bytes(), &[1]].concat())
            }
            1 => Some(vec![0]),
            2 => Some(vec![(asked == b"news").into()]),
            _ => None,
        };
        let row = path_text(&folder.join("row.loom"));
        let safe = path_text(&folder.join("safe.loom"));
        let modules = said(about(kept, "modules", "", &app));
        assert_eq!(
            modules,
            record(&[("", &[]), ("row", &[&row]), ("safe", &[&safe])], true)
        );
        assert_eq!(
            said(about(kept, "importers", "row", &app)),
            record(&[("row", &[])], false)
        );
        can_read.set(true);
        assert_eq!(
            said(about(kept, "closure", "news", &app)),
            record(&[("news", &["row"])], false)
        );
        assert_eq!(
            said(about(kept, "closure", "news", &app)),
            record(&[("news", &["row"])], true)
        );
        let importers = said(about(kept, "importers", "row", &app));
        assert_eq!(
            importers,
            record(&[("row", &["news"]), ("safe", &["vault"])], true)
        );
        let reasons = [
            "row is part of news, a locked screen, and can't be changed",
            "safe is part of vault, a sensitive screen, and can't be changed",
        ];
        let locks = said(about(kept, "locks", "news", &app));
        assert_eq!(
            locks,
            record(
                &[
                    ("news", &[]),
                    ("row", &[reasons[0]]),
                    ("safe", &[reasons[1]])
                ],
                true
            )
        );
        assert_eq!(
            said(about(kept, "locks", "row", &|_, _| None)),
            record(&[("row", &[reasons[0]]), ("safe", &[reasons[1]])], true)
        );
        assert!(crate::free(kept) && !crate::free(kept));
        assert_eq!(about(kept, "closure", "news", &app), REFUSED_ANSWER);
        fs::remove_dir_all(&folder).unwrap();
    }

    #[test]
    fn a_question_that_the_app_does_not_answer_has_no_answer() {
        let folder = folder("silent", &["row", "safe"]);
        let kept = listing(&folder, ["news", "vault"].map(str::to_owned));
        for rows in [None, Some(b"news\0".to_vec()), Some(vec![0xFF, 0, b'a', 0])] {
            let list = request(br#"{"operation":"catalog"}"#, &|_, _| rows.clone());
            assert_eq!(list, REFUSED_ANSWER);
        }
        let wrong = [
            None,
            Some(vec![]),
            Some(vec![2]),
            Some(vec![b'a', 0]),
            Some(vec![0xFF, 1]),
        ];
        for wrong in &wrong {
            for question in ["closure", "importers", "locks"] {
                assert_eq!(
                    about(kept, question, "news", &|_, _| wrong.clone()),
                    REFUSED_ANSWER
                );
            }
        }
        for wrong in &wrong {
            let app = |kind: u32, asked: Vec<u8>| match kind {
                1 => Some([source(&asked).as_bytes(), &[1]].concat()),
                _ => wrong.clone(),
            };
            assert_eq!(about(kept, "locks", "row", &app), REFUSED_ANSWER);
        }
        assert_eq!(about(kept, "others", "row", &|_, _| None), REFUSED_ANSWER);
        assert!(crate::free(kept));
        fs::remove_dir_all(&folder).unwrap();
    }

    #[test]
    fn ten_thousand_screens_are_listed_at_once() {
        let folder = folder("many", &["row"]);
        let kept = listing(&folder, (0..10_000).map(|n| format!("screen{n}")));
        let app = |kind: u32, asked: Vec<u8>| {
            let imports = if asked.ends_with(b"screen9999.loom") {
                "import \"./row.loom\""
            } else {
                ""
            };
            (kind == 1).then(|| [imports.as_bytes(), &[1]].concat())
        };
        let importers = said(about(kept, "importers", "row", &app));
        assert_eq!(importers, record(&[("row", &["screen9999"])], true));
        assert!(crate::free(kept));
        fs::remove_dir_all(&folder).unwrap();
    }
}
