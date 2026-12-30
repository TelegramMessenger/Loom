//! What the app asks about changed screens. A question is a JSON record with a name (`ask`) and some bytes, the answer
//! a JSON record and some bytes behind its length.
//!
//! The key for the signatures stays with the app: a question that needs it is answered with `{"key": true}` before
//! anything is written, and the app asks again with the key.

use super::{
    copies,
    drafts::{self, Draft, Edit},
    history::{self, History, Move},
    merge,
    policy::Outcome,
    record::{Date, OverrideRecord, State, Versioning, number_date, number_int, object, read_object},
    signing::{OverrideError, Signature, Signer},
    storage::{Folder, HistoryStore},
    waiting::Step,
    watcher_policy,
};
use crate::{Record, Value, json};
use loom_wire_bytes::decode_base64;
use std::{
    cell::Cell,
    collections::BTreeMap,
    path::{Path, PathBuf},
    rc::Rc,
};

type Fields = Vec<(&'static str, Value)>;
type Reply = Result<(Fields, Vec<u8>), OverrideError>;

struct Question<'a> {
    fields: Record,
    body: &'a [u8],
    lacks_key: Rc<Cell<bool>>,
}

fn invalid() -> OverrideError {
    OverrideError::new("invalid question about a changed screen")
}

fn fields(fields: Fields) -> Reply {
    Ok((fields, Vec::new()))
}

fn done() -> Reply {
    fields(Vec::new())
}

fn optional(text: Option<&str>) -> Value {
    text.map_or(Value::Null, Value::string)
}

impl<'a> Question<'a> {
    fn text(&self, name: &str) -> Option<&str> {
        self.fields.get(name).and_then(Value::as_str)
    }

    fn need(&self, name: &str) -> Result<&str, OverrideError> {
        self.text(name).ok_or_else(invalid)
    }

    fn flag(&self, name: &str) -> bool {
        self.fields.get(name) == Some(&Value::Bool(true))
    }

    fn body_text(&self) -> Result<&'a str, OverrideError> {
        str::from_utf8(self.body).map_err(|_| invalid())
    }

    fn date(&self) -> Date {
        number_date(self.fields.get("now")).unwrap_or(0.0)
    }

    /// Whether the shared components are meant: they have to be named as such, a screen can't have their name.
    fn names_components(&self, id: &str) -> Result<bool, OverrideError> {
        match (id == history::COMPONENTS_ID, self.flag("components")) {
            (true, false) => Err(OverrideError::new("bad screen id")),
            (components, _) => Ok(components),
        }
    }

    fn names(&self, value: Option<&Value>) -> Vec<String> {
        let list = value.and_then(Value::as_list).map(|list| list.iter().filter_map(Value::as_str).map(str::to_owned));
        list.into_iter().flatten().collect()
    }

    fn signer(&self) -> Option<Rc<Signer>> {
        let key = self.text("key")?;
        let known = (key != "ask").then(|| decode_base64(key.as_bytes()).unwrap_or_default());
        let lacks_key = self.lacks_key.clone();
        Some(Rc::new(Signer::new(move || {
            lacks_key.set(lacks_key.get() || known.is_none());
            known.clone()
        })))
    }

    fn folder(&self) -> Folder {
        let now = self.date();
        let versioning = self.fields.get("base").and_then(Value::as_record).map(|base| {
            let text = |name: &str| base.get(name).and_then(Value::as_str).unwrap_or_default().to_owned();
            let (revision, screen) = (base.get("revision").and_then(number_int).unwrap_or(0), text("screen"));
            let mut versioning = Versioning::new(&text("flavour"), &text("build"), &text("abi"));
            versioning.revision = Rc::new(move || revision);
            versioning.screen = Rc::new(move |_| screen.clone());
            versioning
        });
        let locked = self.flag("locked");
        Folder {
            directory: self.text("folder").map(PathBuf::from),
            signer: self.signer(),
            require_signatures: self.flag("signed"),
            versioning,
            locked: Some(Rc::new(move |_| locked)),
            now: Some(Rc::new(move || now)),
        }
    }

    fn store(&self) -> HistoryStore {
        let now = self.date();
        HistoryStore::new(self.folder(), move || now)
    }

    fn step(&self) -> Option<Move> {
        let count = self.fields.get("count").and_then(number_int).unwrap_or(1);
        match self.text("move")? {
            "undo" => Some(Move::Undo(count)),
            "redo" => Some(Move::Redo(count)),
            "goto" => Some(Move::Goto(count)),
            _ => None,
        }
    }

    fn draft_key(&self) -> Result<drafts::Key, OverrideError> {
        Ok((self.need("owner")?.into(), self.need("file")?.into()))
    }

    /// The draft that a skin tool works on: the kept one while its text is `original`, else a new one.
    fn draft(&self, original: &str) -> Result<Draft, OverrideError> {
        let kept = self.text("original").and_then(|_| drafts::find(&self.draft_key().ok()?, original));
        Ok(kept.unwrap_or(Draft::new(self.need("id")?, original, self.date())))
    }
}

/// The move that a skin tool stands for.
fn draft_step(method: &str, parameters: Option<&Record>) -> Option<Move> {
    let number = |name: &str| parameters?.get(name)?.as_str()?.parse().ok();
    match method {
        "skin_undo" => Some(Move::Undo(number("steps").unwrap_or(1))),
        "skin_redo" => Some(Move::Redo(number("steps").unwrap_or(1))),
        "skin_goto" => Some(Move::Goto(number("version").unwrap_or(-1))),
        _ => None,
    }
}

fn record_fields(record: Option<OverrideRecord>) -> Fields {
    record.map_or_else(Vec::new, |record| vec![("record", Value::Record(record.json())), ("report", record.report())])
}

fn history_fields(history: &History) -> Fields {
    vec![("history", history.json()), ("report", history.report()), ("cursor", history.cursor())]
}

fn outcome_fields(outcome: Outcome) -> Fields {
    let (name, reason) = match outcome {
        Outcome::Current => ("current", None),
        Outcome::Reapplied => ("reapplied", None),
        Outcome::Pending(reason) => ("pending", Some(reason)),
        Outcome::Failed(reason) => ("failed", Some(reason)),
        Outcome::Skipped(reason) => ("skipped", Some(reason)),
    };
    vec![("outcome", Value::string(name)), ("reason", optional(reason.as_deref()))]
}

fn signature_name(signature: Signature) -> &'static str {
    match signature {
        Signature::Signed => "signed",
        Signature::Unsigned => "unsigned",
        Signature::Mismatch => "mismatch",
        Signature::NoKey => "noKey",
    }
}

/// The first `limit` lines of a diff and how many more there are.
fn shortened(diff: String, limit: Option<usize>) -> String {
    let lines = merge::lines(&diff);
    match limit.filter(|&limit| lines.len() > limit) {
        Some(limit) => format!("{}\n… {} more diff lines", lines[..limit].join("\n"), lines.len() - limit),
        None => diff,
    }
}

fn reply(question: &Question<'_>) -> Reply {
    let id = || question.need("id");
    let path = || question.need("path").map(Path::new);
    match question.need("ask")? {
        "changes" => fields(vec![(
            "ids",
            Value::list(question.folder().override_ids().iter().map(|id| Value::string(id)).collect()),
        )]),
        "file" => {
            let (folder, path) = (question.folder(), path()?);
            let data = folder.read_source(path)?;
            let problem = folder.rejection(path, &data);
            let outdated = || question.text("id").and_then(|id| folder.version_problem(id, &data));
            match problem.or_else(outdated) {
                Some(problem) => Err(OverrideError::new(problem)),
                None => Ok((Vec::new(), data)),
            }
        }
        "signature" => fields(vec![(
            "signature",
            Value::string(signature_name(question.folder().signature_of(path()?, question.body))),
        )]),
        "rejection" => {
            fields(vec![("problem", optional(question.folder().rejection(path()?, question.body).as_deref()))])
        }
        "sign" => {
            let signature =
                question.signer().and_then(|signer| signer.signature(question.need("name").ok()?, question.body));
            Ok((vec![("made", Value::Bool(signature.is_some()))], signature.unwrap_or_default()))
        }
        "verify" => {
            let sidecar = decode_base64(question.need("sidecar")?.as_bytes()).ok_or_else(invalid)?;
            let signer = question.signer().ok_or_else(invalid)?;
            let signature = signer.verify(question.need("name")?, question.body, &sidecar);
            fields(vec![("signature", Value::string(signature_name(signature)))])
        }
        "record" => fields(record_fields(question.folder().record(id()?))),
        "stale" => fields(vec![("stale", Value::Bool(question.folder().needs_work(id()?)))]),
        "previous" => {
            let source = question.folder().previous_source(id()?);
            Ok((vec![("found", Value::Bool(source.is_some()))], source.unwrap_or_default().into_bytes()))
        }
        "follow" => match question.folder().follow(id()?, question.text("base source"), question.flag("exists")) {
            Step::Done(outcome) => fields(outcome_fields(outcome)),
            Step::Check(source) => Ok((Vec::new(), source.into_bytes())),
        },
        "settle" => {
            let (source, base) = (question.body_text()?, question.need("base source")?);
            fields(outcome_fields(question.folder().settle(id()?, source, base, question.text("problem"))))
        }
        "redo" => {
            question.folder().mark_redo_requested(id()?);
            done()
        }
        "failed" => question.folder().mark_failed(id()?, question.need("reason")?).and_then(|()| done()),
        "retry" => question.folder().retry(id()?).and_then(|()| done()),
        "write" => {
            let (id, source, request) = (id()?, question.body_text()?, question.text("request").unwrap_or_default());
            let base = question.text("base source");
            let store = question.store();
            let prior = question.text("before").map(|_| store.prepare(id));
            if question.names_components(id)? {
                store.folder.write_components(source)?;
            } else {
                store.folder.write_override(id, source, request, base, State::Current)?;
            }
            if let (Some(prior), Some(before)) = (prior, question.text("before")) {
                let _ = store.installed(&prior, source, request, &history::summary(before, source), base);
            }
            done()
        }
        "remove" => {
            question.names_components(id()?)?;
            question.store().remove_shown(id()?).and_then(|()| done())
        }
        "history" => fields(history_fields(&question.store().history(id()?)?)),
        "move" => {
            let (store, id, step) = (question.store(), id()?, question.step().ok_or_else(invalid)?);
            let found = match store.history(id) {
                Ok(found) => found,
                Err(error) if step != Move::Goto(0) => return Err(error),
                Err(_) => return fields(vec![("version", Value::Int(0)), ("ready", Value::Bool(true))]),
            };
            let number = found.target(step)?;
            let candidate = store.candidate(&found, number, question.text("base source"))?;
            let ready = candidate.is_none();
            Ok((
                vec![("version", Value::Int(number)), ("ready", Value::Bool(ready))],
                candidate.unwrap_or_default().into_bytes(),
            ))
        }
        "restore" => {
            let (store, id) = (question.store(), id()?);
            let number = question.fields.get("version").and_then(number_int).ok_or_else(invalid)?;
            let found = match store.history(id) {
                Ok(found) => store.show(found, number, question.body_text()?, question.text("base source"))?,
                Err(error) if number != 0 => return Err(error),
                Err(_) => {
                    store.remove_shown(id)?;
                    let fresh = History::new(id, question.date());
                    store.save(&fresh)?;
                    fresh
                }
            };
            fields(history_fields(&found))
        }
        "diff" => {
            let (old, name) = (question.need("old")?, question.need("name")?);
            let limit = question.fields.get("limit").and_then(number_int).and_then(|limit| usize::try_from(limit).ok());
            let diff = merge::unified_diff(old, question.body_text()?, name, 3).map(|diff| shortened(diff, limit));
            Ok((vec![("made", Value::Bool(diff.is_some()))], diff.unwrap_or_default().into_bytes()))
        }
        "draft" => fields(history_fields(&question.draft(question.need("original")?)?.history)),
        "draft move" => {
            let draft = question.draft(question.need("original")?)?;
            let parameters = question.fields.get("params").and_then(Value::as_record);
            let Some(step) = draft_step(question.need("method")?, parameters) else {
                return done();
            };
            let (source, change) = draft.moved(step)?;
            let (request, title) = change.unzip();
            let fields = vec![("moved", Value::Bool(true)), ("request", optional(request)), ("title", optional(title))];
            Ok((fields, source.as_bytes().to_vec()))
        }
        "draft check" | "draft save" => {
            let (method, source) = (question.need("method")?, question.body_text()?);
            let parameters = question.fields.get("params").and_then(Value::as_record);
            let named = |name: &str| parameters.and_then(|all| all.get(name)).and_then(Value::as_str);
            let title = named("component").or_else(|| named("screen")).unwrap_or("tokens");
            let original = question.text("original");
            let step = draft_step(method, parameters);
            let edit = Edit { request: method, title, date: question.date() };
            let draft = question.draft(original.unwrap_or(source))?.saved(step, source, edit)?;
            let answer = history_fields(&draft.history);
            if question.text("ask") == Some("draft save") {
                drafts::keep(question.draft_key()?, draft);
            }
            fields(answer)
        }
        "draft forget" => {
            drafts::forget(question.need("owner")?, question.text("file"));
            done()
        }
        "look" => {
            let seen = question.fields.get("seen").and_then(Value::as_record);
            let seen: BTreeMap<String, String> = seen
                .into_iter()
                .flat_map(Record::iter)
                .filter_map(|(name, hash)| Some((name.to_string(), hash.as_str()?.to_owned())))
                .collect();
            let (now, changed) = watcher_policy::look(Path::new(question.need("folder")?), &seen);
            fields(vec![
                (
                    "seen",
                    Value::Record(Record::from_pairs(
                        now.iter().map(|(name, hash)| (name.as_str().into(), Value::string(hash))),
                    )),
                ),
                ("changed", Value::list(changed.iter().map(|id| Value::string(id)).collect())),
            ])
        }
        "copy" => {
            let signer = question.signer().ok_or_else(invalid)?;
            match copies::read(path()?, &signer, question.flag("whole")) {
                Some((header, body)) => Ok((vec![("header", Value::Record(header))], body)),
                None => done(),
            }
        }
        "keep" => {
            let signer = question.signer().ok_or_else(invalid)?;
            let length =
                question.fields.get("header").and_then(number_int).and_then(|length| usize::try_from(length).ok());
            let (json, body) = question.body.split_at_checked(length.ok_or_else(invalid)?).ok_or_else(invalid)?;
            fields(vec![("kept", Value::Bool(copies::write(path()?, &signer, json, body)))])
        }
        "prune" => {
            let older = question.fields.get("older").and_then(Value::as_list);
            let older: Vec<_> =
                older.into_iter().flat_map(|list| list.iter()).map(|keys| question.names(Some(keys))).collect();
            let budget = question.fields.get("budget").and_then(number_int).unwrap_or(0);
            let active = question.names(question.fields.get("active"));
            copies::prune(Path::new(question.need("folder")?), &active, &older, budget.max(0) as u64);
            done()
        }
        _ => Err(invalid()),
    }
}

/// Questions that write signed files: they start only when the key is known.
fn writes(ask: &str) -> bool {
    matches!(ask, "follow" | "settle" | "redo" | "failed" | "retry" | "write" | "restore" | "keep" | "sign")
}

/// The answer to a question: the length of a JSON record (four bytes, little-endian), the record and the bytes.
pub fn answer(question: &[u8], body: &[u8]) -> Option<Vec<u8>> {
    let question = Question { fields: read_object(question)?, body, lacks_key: Rc::default() };
    let lacks_key = question.lacks_key.clone();
    let asks_first = question.text("key") == Some("ask") && question.text("ask").is_some_and(writes);
    let (fields, body) = if asks_first { done() } else { reply(&question) }
        .unwrap_or_else(|error| (vec![("error", Value::string(&error.0))], Vec::new()));
    let (fields, body) =
        if asks_first || lacks_key.get() { (vec![("key", Value::Bool(true))], Vec::new()) } else { (fields, body) };
    let mut text = String::new();
    json::write_value(&Value::Record(object(fields)), &mut text);
    let mut out = Vec::with_capacity(4 + text.len() + body.len());
    out.extend_from_slice(&u32::try_from(text.len()).ok()?.to_le_bytes());
    out.extend_from_slice(text.as_bytes());
    out.extend_from_slice(&body);
    Some(out)
}
