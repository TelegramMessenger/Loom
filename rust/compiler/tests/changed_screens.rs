//! The questions about changed screens, asked as the app asks them: a JSON record, some bytes, and the key only when
//! it is wanted.

use loom_compiler::{
    Record, Value,
    changes::{questions, record::base64},
    json,
};
use std::{
    fs,
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
};

const KEY: [u8; 32] = [7; 32];
const BASE: &str = "Text(\"one\")\nText(\"two\")\nText(\"three\")\nText(\"four\")\nText(\"five\")\n";

struct Folder(PathBuf);

impl Folder {
    fn new() -> Self {
        static NUMBER: AtomicU64 = AtomicU64::new(0);
        let name = format!("changed-screens-{}-{}", std::process::id(), NUMBER.fetch_add(1, Ordering::Relaxed));
        let path = std::env::temp_dir().join(name);
        fs::create_dir_all(&path).unwrap();
        Self(path)
    }

    fn path(&self, name: &str) -> String {
        self.0.join(name).to_string_lossy().into_owned()
    }

    fn names(&self) -> Vec<String> {
        let entries = fs::read_dir(&self.0).unwrap().flatten();
        let mut names: Vec<_> = entries.map(|entry| entry.file_name().into_string().unwrap()).collect();
        names.sort();
        names
    }

    fn fields(&self) -> Vec<(&'static str, Value)> {
        vec![
            ("folder", Value::string(&self.path(""))),
            ("signed", Value::Bool(true)),
            ("key", Value::string(&base64(&KEY))),
            ("now", Value::Double(1_700_000_000.25)),
        ]
    }

    fn ask(&self, ask: &str, more: &[(&'static str, Value)], body: &[u8]) -> (Record, Vec<u8>) {
        let mut fields = self.fields();
        fields.retain(|(name, _)| more.iter().all(|(other, _)| other != name));
        fields.extend(more.iter().cloned());
        fields.push(("ask", Value::string(ask)));
        send(fields, body)
    }

    fn write(&self, id: &str, source: &str, more: &[(&'static str, Value)]) -> Record {
        let mut fields = vec![("id", Value::string(id))];
        fields.extend(more.iter().cloned());
        self.ask("write", &fields, source.as_bytes()).0
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn send(fields: Vec<(&'static str, Value)>, body: &[u8]) -> (Record, Vec<u8>) {
    let record = Record::from_pairs(fields.into_iter().map(|(name, value)| (name.into(), value)));
    let mut question = String::new();
    json::write_value(&Value::Record(record), &mut question);
    let answer = questions::answer(question.as_bytes(), body).unwrap();
    let (length, rest) = answer.split_first_chunk::<4>().unwrap();
    let (fields, body) = rest.split_at(u32::from_le_bytes(*length) as usize);
    (json::read(fields, 1 << 20, 64, true).unwrap().as_record().unwrap().clone(), body.to_vec())
}

fn text(value: &str) -> Value {
    Value::string(value)
}

fn error(answer: &Record) -> Option<&str> {
    answer.get("error").and_then(Value::as_str)
}

fn field<'a>(answer: &'a Record, path: &[&str]) -> &'a Value {
    let (last, path) = path.split_last().unwrap();
    path.iter().fold(answer, |record, name| record.get(name).unwrap().as_record().unwrap()).get(last).unwrap()
}

fn base(build: &str) -> (&'static str, Value) {
    let fields = [("flavour", "app"), ("build", build), ("abi", "a"), ("screen", "")];
    let mut record = Record::from_pairs(fields.map(|(name, value)| (name.into(), text(value))));
    record.set("revision", Value::Int(3));
    ("base", Value::Record(record))
}

fn read(folder: &Folder, id: &str, more: &[(&'static str, Value)]) -> (Record, Vec<u8>) {
    let mut fields = vec![("id", text(id)), ("path", text(&folder.path(&format!("{id}.loom"))))];
    fields.extend(more.iter().cloned());
    folder.ask("file", &fields, b"")
}

#[test]
fn a_change_is_signed_recorded_and_read_back() {
    let folder = Folder::new();
    let changed = BASE.replace("one", "uno");
    let tracked = [base("100")];
    folder.write("home", &changed, &[base("100"), ("request", text("shorter")), ("base source", text(BASE))]);
    assert_eq!(folder.names(), ["home.loom", "home.loom.record", "home.loom.record.sig", "home.loom.sig"]);
    assert_eq!(read(&folder, "home", &tracked).1, changed.as_bytes());
    let answer = folder.ask("record", &[("id", text("home"))], b"").0;
    assert_eq!(field(&answer, &["record", "request"]), &text("shorter"));
    assert_eq!(field(&answer, &["record", "base", "revision"]), &Value::Int(3));
    assert_eq!(field(&answer, &["record", "created"]), &Value::Double(1_700_000_000.25));
    assert_eq!(field(&answer, &["report", "state"]), &text("current"));
    let outdated = read(&folder, "home", &[base("101")]).0;
    assert_eq!(
        error(&outdated),
        Some("outdated: the change was made for app 100, Loom r3, ABI a; the screen is now app 101, Loom r3, ABI a")
    );
    fs::write(folder.path("home.loom"), "Text(\"injected\")").unwrap();
    assert_eq!(error(&read(&folder, "home", &tracked).0), Some("signature does not match"));
    fs::remove_file(folder.path("home.loom.sig")).unwrap();
    assert_eq!(error(&read(&folder, "home", &tracked).0), Some("not signed"));
    folder.ask("remove", &[("id", text("home"))], b"");
    assert_eq!(folder.names(), [""; 0]);
}

#[test]
fn the_key_is_asked_for_only_when_a_signature_is_checked_or_made() {
    let folder = Folder::new();
    let ask = ("key", text("ask"));
    fs::write(folder.path("home.loom"), BASE).unwrap();
    let lenient = [ask.clone(), ("signed", Value::Bool(false))];
    assert_eq!(read(&folder, "home", &lenient).1, BASE.as_bytes());
    assert_eq!(error(&read(&folder, "home", std::slice::from_ref(&ask)).0), Some("not signed"));
    assert_eq!(folder.ask("changes", std::slice::from_ref(&ask), b"").0.get("key"), None);
    assert_eq!(folder.ask("record", &[("id", text("home")), ask.clone()], b"").0.get("key"), None);

    let wanted = |answer: (Record, Vec<u8>)| {
        assert_eq!(answer.0.get("key"), Some(&Value::Bool(true)));
        assert_eq!((answer.0.len(), answer.1.len()), (1, 0));
    };
    wanted((folder.write("news", BASE, std::slice::from_ref(&ask)), Vec::new()));
    assert_eq!(folder.names(), ["home.loom"], "nothing is written before the key is known");
    folder.write("home", BASE, &[]);
    wanted(read(&folder, "home", std::slice::from_ref(&ask)));
    let follow = [("id", text("home")), base("100"), ("signed", Value::Bool(false))];
    wanted(folder.ask("follow", &[&follow[..], &[ask]].concat(), b""));
    folder.ask("follow", &follow, b"");
    assert!(folder.names().contains(&"home.loom.record.sig".to_owned()), "a change that waits is signed too");
}

#[test]
fn without_a_key_a_strict_folder_writes_nothing() {
    let folder = Folder::new();
    for key in [Value::Null, text(""), text(&base64(&[1; 31]))] {
        assert_eq!(error(&folder.write("home", BASE, &[("key", key.clone())])), Some("no signing key"));
        assert_eq!(folder.names(), [""; 0]);
    }
    folder.write("home", BASE, &[]);
    for key in [Value::Null, text(""), text(&base64(&[1; 31]))] {
        assert_eq!(error(&read(&folder, "home", &[("key", key)]).0), Some("no signing key"));
    }
}

#[test]
fn a_bad_name_or_a_locked_screen_is_refused() {
    let folder = Folder::new();
    for name in ["../home", "components", "home.default", ""] {
        assert_eq!(error(&folder.write(name, BASE, &[])), Some("bad screen id"));
        assert_eq!(error(&folder.ask("remove", &[("id", text(name))], b"").0), Some("bad screen id"));
    }
    assert_eq!(
        error(&folder.write("home", BASE, &[("locked", Value::Bool(true))])),
        Some("home is a locked screen and can't be changed")
    );
    assert_eq!(folder.names(), [""; 0]);
    let large = " ".repeat((1 << 20) + 1);
    folder.write("home", &large, &[]);
    assert_eq!(error(&read(&folder, "home", &[]).0), Some("expected a regular Loom source file of at most 1 MiB"));
}

#[cfg(unix)]
#[test]
fn a_link_is_not_a_change_and_the_permissions_of_a_file_stay() {
    use std::os::unix::fs::{PermissionsExt, symlink};
    let folder = Folder::new();
    folder.write("home", BASE, &[]);
    let mode = |name: &str| fs::metadata(folder.path(name)).unwrap().permissions().mode() & 0o777;
    fs::set_permissions(folder.path("home.loom"), fs::Permissions::from_mode(0o600)).unwrap();
    folder.write("home", "Text(\"new\")", &[]);
    assert_eq!(mode("home.loom"), 0o600);

    fs::rename(folder.path("home.loom"), folder.path("elsewhere")).unwrap();
    symlink(folder.path("elsewhere"), folder.path("home.loom")).unwrap();
    assert_eq!(error(&read(&folder, "home", &[]).0), Some("expected a regular Loom source file of at most 1 MiB"));
    folder.write("home", BASE, &[]);
    assert_eq!(fs::read_to_string(folder.path("elsewhere")).unwrap(), "Text(\"new\")");
    assert_eq!(read(&folder, "home", &[]).1, BASE.as_bytes());
}

#[test]
fn an_agent_edit_joins_the_history_and_moves_wait_for_the_check() {
    let folder = Folder::new();
    let (one, two) = (BASE.replace("one", "1"), BASE.replace("one", "1").replace("two", "2"));
    let edit = |source: &str, before: &str, request: &str| {
        let fields = [("request", text(request)), ("before", text(before)), ("base source", text(BASE))];
        assert_eq!(error(&folder.write("home", source, &fields)), None);
    };
    edit(&one, BASE, "first");
    edit(&two, &one, "second");
    let id = ("id", text("home"));
    let history = folder.ask("history", std::slice::from_ref(&id), b"").0;
    assert_eq!(field(&history, &["cursor", "version"]), &Value::Int(2));
    let versions = field(&history, &["report", "versions"]).as_list().unwrap();
    let summaries: Vec<_> =
        versions.iter().map(|version| version.as_record().unwrap().get("summary").unwrap()).collect();
    assert_eq!(summaries, [&text("Original"), &text("Changed 1 line"), &text("Changed 1 line")]);

    let base_source = ("base source", text(BASE));
    let undo = [id.clone(), ("move", text("undo")), base_source.clone()];
    let (answer, candidate) = folder.ask("move", &undo, b"");
    assert_eq!((answer.get("version"), answer.get("ready")), (Some(&Value::Int(1)), Some(&Value::Bool(false))));
    assert_eq!(candidate, one.as_bytes());
    assert_eq!(read(&folder, "home", &[]).1, two.as_bytes(), "asking changes nothing");
    let restore = [id.clone(), ("version", Value::Int(1)), base_source];
    let moved = folder.ask("restore", &restore, &candidate).0;
    assert_eq!(field(&moved, &["cursor", "canRedo"]), &Value::Bool(true));
    assert_eq!(read(&folder, "home", &[]).1, one.as_bytes());

    let goto = |number: i64| [id.clone(), ("move", text("goto")), ("count", Value::Int(number))];
    assert_eq!(error(&folder.ask("move", &goto(9), b"").0), Some("home has no version 9; versions: 0, 1, 2"));
    let same = folder.ask("move", &goto(1), b"").0;
    assert_eq!((same.get("version"), same.get("ready")), (Some(&Value::Int(1)), Some(&Value::Bool(true))));
    folder.ask("restore", &[id.clone(), ("version", Value::Int(1))], b"");
    assert_eq!(read(&folder, "home", &[]).1, one.as_bytes(), "the version that is shown stays as it is");
    let original = folder.ask("move", &goto(0), b"").0;
    assert_eq!(original.get("ready"), Some(&Value::Bool(true)));
    folder.ask("restore", &[id.clone(), ("version", Value::Int(0))], b"");
    assert_eq!(folder.names(), ["home.loom.history", "home.loom.history.sig"]);
}

#[test]
fn the_components_are_written_only_by_that_name_and_keep_a_history() {
    let folder = Folder::new();
    let (first, second) = ("let pad = 1", "let pad = 2");
    let shared = [("components", Value::Bool(true)), base("100")];
    let before = |text: &str| [&shared[..], &[("before", Value::string(text))]].concat();
    assert_eq!(error(&folder.write("components", first, &before(""))), None);
    assert_eq!(error(&folder.write("components", second, &before(first))), None);
    let names = ["components.loom", "components.loom.history", "components.loom.history.sig", "components.loom.sig"];
    assert_eq!(folder.names(), names, "components have no record");
    let id = ("id", text("components"));
    let (_, candidate) = folder.ask("move", &[id.clone(), ("move", text("undo"))], b"");
    assert_eq!(candidate, first.as_bytes());
    folder.ask("restore", &[id.clone(), ("version", Value::Int(1))], &candidate);
    assert_eq!(fs::read_to_string(folder.path("components.loom")).unwrap(), first);
    folder.ask("remove", &[id, shared[0].clone()], b"");
    assert_eq!(folder.names(), names[1..3]);
}

#[test]
fn a_damaged_history_still_goes_back_to_the_original() {
    let folder = Folder::new();
    let id = ("id", text("home"));
    folder.write("home", "Text(\"new\")", &[("before", text(BASE))]);
    fs::write(folder.path("home.loom.history"), "{}").unwrap();
    let step = |name: &str, count: i64| {
        folder.ask("move", &[id.clone(), ("move", text(name)), ("count", Value::Int(count))], b"").0
    };
    assert_eq!(error(&step("undo", 1)), Some("the change history of home failed its signature check"));
    assert_eq!(step("goto", 0).get("ready"), Some(&Value::Bool(true)));
    let refused = folder.ask("restore", &[id.clone(), ("version", Value::Int(1))], b"").0;
    assert_eq!(error(&refused), Some("the change history of home failed its signature check"));
    let fresh = folder.ask("restore", &[id.clone(), ("version", Value::Int(0))], b"").0;
    assert_eq!(field(&fresh, &["cursor", "versions"]), &Value::Int(1));
    assert_eq!(folder.names(), ["home.loom.history", "home.loom.history.sig"]);
}

#[test]
fn a_change_follows_its_screen_through_the_check() {
    let folder = Folder::new();
    let id = ("id", text("home"));
    folder.write("home", &BASE.replace("one", "uno"), &[base("100"), ("base source", text(BASE))]);
    let new = BASE.replace("five", "cinque");
    let merged = new.replace("one", "uno");
    let stale = |build: &str| folder.ask("stale", &[id.clone(), base(build)], b"").0.get("stale").cloned();
    assert_eq!((stale("100"), stale("101")), (Some(Value::Bool(false)), Some(Value::Bool(true))));
    let follow = |source: Option<&str>, exists: bool| {
        let source = ("base source", source.map_or(Value::Null, text));
        folder.ask("follow", &[id.clone(), base("101"), source, ("exists", Value::Bool(exists))], b"")
    };
    let settle = |problem: Value| {
        let fields = [id.clone(), base("101"), ("base source", text(&new)), ("problem", problem)];
        folder.ask("settle", &fields, merged.as_bytes()).0
    };
    let pending = |answer: &Record, reason: &str| {
        assert_eq!((answer.get("outcome"), answer.get("reason")), (Some(&text("pending")), Some(&text(reason))));
        let record = folder.ask("record", std::slice::from_ref(&id), b"").0;
        assert_eq!(field(&record, &["record", "reason"]), &text(reason));
    };
    pending(&follow(None, true).0, "the new screen's source is not available yet");
    pending(&follow(Some(&new), false).0, "this app has no screen home");
    let (answer, candidate) = follow(Some(&new), true);
    assert_eq!((answer.get("outcome"), candidate.as_slice()), (None, merged.as_bytes()));
    pending(&settle(text("no state")), "the merged screen fails the checks: no state");
    assert_eq!(settle(Value::Null).get("outcome"), Some(&text("reapplied")));
    assert_eq!(read(&folder, "home", &[base("101")]).1, merged.as_bytes());
    assert_eq!(follow(Some(&new), true).0.get("outcome"), Some(&text("current")));

    pending(&follow_conflict(&folder), "the change conflicts with 1 part of the new screen");
    let failed = |reason: &str| folder.ask("failed", &[id.clone(), ("reason", text(reason))], b"").0;
    folder.ask("redo", std::slice::from_ref(&id), b"");
    let record = folder.ask("record", std::slice::from_ref(&id), b"").0;
    assert_eq!(field(&record, &["record", "redoRequested"]), &Value::Double(1_700_000_000.25));
    assert_eq!(field(&record, &["report", "redoAttempts"]), &Value::Int(1));
    assert_eq!(error(&failed("")), None);
    let record = folder.ask("record", std::slice::from_ref(&id), b"").0;
    assert_eq!(field(&record, &["record", "reason"]), &text("the redo did not succeed"));
    assert_eq!(error(&folder.ask("retry", std::slice::from_ref(&id), b"").0), None);
    assert_eq!(error(&folder.ask("retry", &[id], b"").0), Some("home has no failed change to retry"));
}

fn follow_conflict(folder: &Folder) -> Record {
    let fields = [
        ("id", text("home")),
        base("102"),
        ("base source", text(&BASE.replace("one", "eins"))),
        ("exists", Value::Bool(true)),
    ];
    folder.ask("follow", &fields, b"").0
}

fn copy(folder: &Folder, name: &str, header: &str, body: &[u8]) -> bool {
    let length = Value::Int(header.len() as i64);
    let fields = [("path", text(&folder.path(name))), ("header", length)];
    folder.ask("keep", &fields, &[header.as_bytes(), body].concat()).0.get("kept") == Some(&Value::Bool(true))
}

#[test]
fn a_compiled_copy_is_read_back_only_as_it_was_written() {
    let folder = Folder::new();
    let body = b"compiled\0\xff";
    let hash = loom_compiler::changes::record::sha256_hex(body);
    let header = format!(r#"{{"body":"{hash}","bytes":{},"id":"home"}}"#, body.len());
    let open = |name: &str, whole: bool| {
        folder.ask("copy", &[("path", text(&folder.path(name))), ("whole", Value::Bool(whole))], b"")
    };
    assert!(copy(&folder, "a.loomc", &header, body));
    let file = fs::read(folder.path("a.loomc")).unwrap();
    assert_eq!(file, [&(header.len() as u32).to_be_bytes()[..], header.as_bytes(), body].concat());
    let (answer, found) = open("a.loomc", true);
    assert_eq!((field(&answer, &["header", "id"]), found.as_slice()), (&text("home"), &body[..]));
    assert_eq!(open("a.loomc", false).1, b"");
    assert!(open("a.loomc", false).0.get("header").is_some());

    let refused = |name: &str, whole: bool| assert_eq!(open(name, whole).0.get("header"), None, "{name}");
    let mut other = file.clone();
    *other.last_mut().unwrap() ^= 1;
    fs::write(folder.path("a.loomc"), &other).unwrap();
    assert!(open("a.loomc", false).0.get("header").is_some(), "the header is still as signed");
    refused("a.loomc", true);
    fs::write(folder.path("a.loomc"), [&file[..], b"x"].concat()).unwrap();
    refused("a.loomc", false);
    fs::write(folder.path("a.loomc"), &file).unwrap();
    fs::copy(folder.path("a.loomc"), folder.path("b.loomc")).unwrap();
    refused("b.loomc", false);
    fs::copy(folder.path("a.loomc.sig"), folder.path("b.loomc.sig")).unwrap();
    refused("b.loomc", false);
    fs::write(folder.path("a.loomc"), &file[..3]).unwrap();
    refused("a.loomc", false);
    refused("none.loomc", true);
}

#[test]
fn copies_over_the_limits_are_not_written() {
    let folder = Folder::new();
    assert!(!copy(&folder, "a.loomc", &format!("\"{}\"", "x".repeat(256 << 10)), b""));
    assert!(!copy(&folder, "a.loomc", "{}", &vec![0; 16 << 20]));
    assert!(!copy(&folder, "none/a.loomc", "{}", b""));
    assert_eq!(folder.names(), [""; 0]);
    assert!(copy(&folder, "a.loomc", "{}", &vec![0; (16 << 20) - 6]));
    assert!(copy(&folder, "b.loomc", r#"{"failure":"unknown name"}"#, b""));
    let fields = [("path", text(&folder.path("b.loomc"))), ("whole", Value::Bool(true))];
    assert_eq!(field(&folder.ask("copy", &fields, b"").0, &["header", "failure"]), &text("unknown name"));
}

#[test]
fn older_copies_fill_the_budget_and_active_ones_always_stay() {
    let folder = Folder::new();
    let sizes = [("old", 60), ("older", 50), ("small", 40), ("empty", 0), ("active", 1000), ("other", 1)];
    for (name, size) in sizes {
        fs::write(folder.path(&format!("{name}.loomc")), vec![0; size]).unwrap();
        fs::write(folder.path(&format!("{name}.loomc.sig")), "").unwrap();
    }
    for name in ["launch.index", "launch.index.sig", "notes.txt"] {
        fs::write(folder.path(name), "").unwrap();
    }
    let list = |names: &[&str]| Value::list(names.iter().map(|name| text(name)).collect());
    let older = [&["old", "active"][..], &["older"], &["old"], &["empty"], &["gone"], &["small"]].map(list);
    let fields = [("active", list(&["active"])), ("older", Value::list(older.into())), ("budget", Value::Int(100))];
    folder.ask("prune", &fields, b"");
    let kept: Vec<_> = folder.names().into_iter().filter(|name| !name.ends_with(".sig")).collect();
    assert_eq!(kept, ["active.loomc", "launch.index", "notes.txt", "old.loomc", "small.loomc"]);
    assert_eq!(folder.names().len(), 9);

    let older = [&["small"][..], &["small"], &["old"]].map(list);
    let fields = [("active", list(&[])), ("older", Value::list(older.into())), ("budget", Value::Int(100))];
    folder.ask("prune", &fields, b"");
    let kept: Vec<_> = folder.names().into_iter().filter(|name| name.ends_with(".loomc")).collect();
    assert_eq!(kept, ["old.loomc", "small.loomc"], "a copy counts once");
}

/// A folder as the Swift code wrote it that did all of this until December 2026: two edits of a screen, components, a
/// change that waits, and a compiled copy, signed with the bytes 0 to 31.
#[test]
fn a_folder_written_by_the_swift_code_still_opens() {
    let files = json::read(include_bytes!("fixtures/changed_screens.json"), 1 << 10, 4, true).unwrap();
    let folder = Folder::new();
    for (name, data) in files.as_record().unwrap().iter() {
        let data = loom_wire_bytes::decode_base64(data.as_str().unwrap().as_bytes()).unwrap();
        fs::write(folder.path(name), data).unwrap();
    }
    let key: Vec<u8> = (0..32).collect();
    let key = ("key", text(&base64(&key)));
    let mut build = base("100").1.as_record().unwrap().clone();
    for (name, value) in [("flavour", "beta"), ("abi", &*"a".repeat(64)), ("screen", "s1")] {
        build.set(name, text(value));
    }
    let build = ("base", Value::Record(build));
    let shown = read(&folder, "home.main", &[key.clone(), build.clone()]);
    assert_eq!(error(&shown.0), None);
    assert!(String::from_utf8(shown.1.clone()).unwrap().contains("uno/é \"quoted\"\\ \u{1F600}"));

    let id = ("id", text("home.main"));
    let history = folder.ask("history", &[id.clone(), key.clone()], b"").0;
    assert_eq!(field(&history, &["cursor", "version"]), &Value::Int(2));
    let versions = field(&history, &["history", "versions"]).as_list().unwrap();
    let version = |index: usize, name: &str| versions[index].as_record().unwrap().get(name).unwrap().clone();
    assert_eq!(version(0, "request"), text("translate one\tplease"));
    assert_eq!(version(1, "request"), text("and two \u{2028} too"));
    assert_eq!(version(1, "source").as_str().unwrap().as_bytes(), shown.1);
    assert_eq!(version(1, "date"), Value::Double(1_767_060_000.123));
    let undo = [id.clone(), key.clone(), build, ("move", text("undo"))];
    assert_eq!(folder.ask("move", &undo, b"").1, version(0, "source").as_str().unwrap().as_bytes());

    let components = [("id", text("components")), key.clone()];
    let history = folder.ask("history", &components, b"").0;
    assert_eq!(field(&history, &["report", "current"]), &Value::Int(1));
    let news = folder.ask("record", &[("id", text("news")), key.clone()], b"").0;
    assert_eq!(field(&news, &["record", "state"]), &text("pending"));
    assert_eq!(field(&news, &["record", "attempts"]), &Value::Int(1));
    assert_eq!(field(&news, &["record", "base", "revision"]), &Value::Int(7));
    let copy = [("path", text(&folder.path("k1.loomc"))), ("whole", Value::Bool(true)), key];
    let (answer, body) = folder.ask("copy", &copy, b"");
    assert_eq!((field(&answer, &["header", "id"]), body), (&text("home.main"), vec![0, 1, 2, 255, 254]));

    let wrong = ("key", text(&base64(&[9; 32])));
    let refused = folder.ask("history", &[id.clone(), wrong.clone()], b"").0;
    assert_eq!(error(&refused), Some("the change history of home.main failed its signature check"));
    assert!(folder.ask("record", &[id, wrong], b"").0.is_empty());
}

fn draft(ask: &str, original: Option<&str>, method: &str, params: &[(&str, &str)], body: &str) -> (Record, Vec<u8>) {
    let params = Record::from_pairs(params.iter().map(|&(name, value)| (name.into(), text(value))));
    let fields = vec![
        ("ask", text(ask)),
        ("owner", text("drafts of this test")),
        ("file", text("/drafts/draft.tgskin")),
        ("id", text("draft")),
        ("original", original.map_or(Value::Null, text)),
        ("method", text(method)),
        ("params", Value::Record(params)),
    ];
    send(fields, body.as_bytes())
}

#[test]
fn a_draft_moves_only_after_it_was_written() {
    let label = [("component", "Label")];
    let current =
        |original: &str| field(&draft("draft", Some(original), "", &[], "").0, &["report", "current"]).clone();
    let version = |answer: Record| field(&answer, &["cursor", "version"]).clone();
    assert_eq!(version(draft("draft check", Some("a"), "skin_override", &label, "b").0), Value::Int(1));
    assert_eq!(current("a"), Value::Int(0), "a check keeps nothing");
    assert_eq!(version(draft("draft save", Some("a"), "skin_override", &label, "b").0), Value::Int(1));
    let (answer, source) = draft("draft move", Some("b"), "skin_undo", &[], "");
    assert_eq!((answer.get("request"), answer.get("title")), (Some(&text("skin_override")), Some(&text("Label"))));
    assert_eq!(source, b"a");
    let changed = draft("draft check", Some("b"), "skin_undo", &[], "b").0;
    assert_eq!(error(&changed), Some("Draft history changed during validation"));
    draft("draft save", Some("b"), "skin_undo", &[], "a");
    assert_eq!(draft("draft move", Some("a"), "skin_redo", &[], "").1, b"b");
    assert_eq!(draft("draft move", Some("a"), "skin_override", &label, "").0.get("moved"), None);
    let external = draft("draft move", Some("external"), "skin_goto", &[("version", "1")], "").0;
    assert_eq!(error(&external), Some("draft has no version 1; versions: 0"));
    draft("draft forget", None, "", &[], "");
    let forgotten = draft("draft move", Some("a"), "skin_redo", &[], "").0;
    assert_eq!(error(&forgotten), Some("draft is already the newest version; nothing to redo"));
}

#[test]
fn a_long_diff_is_cut_with_the_number_of_lines_left_out() {
    let ask = |new: &str, limit: i64| {
        let fields =
            vec![("ask", text("diff")), ("old", text("")), ("name", text("x.loom")), ("limit", Value::Int(limit))];
        String::from_utf8(send(fields, new.as_bytes()).1).unwrap()
    };
    let long: String = (0..200).map(|line| format!("line {line}\n")).collect();
    let short = ask(&long, 80);
    let lines: Vec<_> = short.split('\n').collect();
    assert_eq!(lines.len(), 81);
    assert!(lines[80].starts_with("… ") && lines[80].ends_with(" more diff lines"), "{}", lines[80]);
    assert!(!ask("a\n", 80).contains('…'));
}

#[test]
fn a_question_nobody_knows_is_refused() {
    let folder = Folder::new();
    assert!(error(&folder.ask("something else", &[], b"").0).is_some());
    assert!(error(&folder.ask("write", &[], b"").0).is_some());
    assert!(error(&folder.ask("write", &[("id", text("home"))], &[0xff]).0).is_some());
    assert_eq!(questions::answer(b"[]", b""), None);
    assert!(Path::new(&folder.path("")).read_dir().unwrap().next().is_none());
}
