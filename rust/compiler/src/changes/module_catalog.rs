//! Which screens and shared modules a source folder holds, what each one imports, and which modules are locked
//! because a locked or sensitive screen uses them. `LoomSourceCatalog` asks these questions for the app.
//!
//! The catalog never holds its lock while it reads a file or asks its host, so a callback may ask the catalog
//! itself. Answers computed from an older generation are not kept.

use super::{decoders::is_valid_screen_id, paths::resolved_file};
use std::{
    collections::{BTreeMap, BTreeSet},
    convert::Infallible,
    fs,
    path::{Component, Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard},
};

pub const SOURCE_BYTES: u64 = 1 << 20;
pub const MAX_DEPTH: usize = 32;

pub type Validate = Arc<dyn Fn(&Path, &[u8]) -> Result<(), String> + Send + Sync>;
pub type LockedScreen = Arc<dyn Fn(&str) -> bool + Send + Sync>;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServedSource {
    pub id: String,
    pub text: String,
    pub path: PathBuf,
}

/// Who reads a file of the catalog and knows the locked screens: the app, or the catalog itself.
pub trait Host {
    /// A host that doesn't answer leaves the whole question without an answer, and nothing of it is kept.
    type Silence;

    /// The text of a file, or `None` when it can't be read or isn't allowed.
    fn text(&self, path: &Path) -> Result<Option<String>, Self::Silence>;
    fn is_locked(&self, screen: &str) -> Result<bool, Self::Silence>;
}

struct Files {
    validate: Option<Validate>,
    locked: Option<LockedScreen>,
}

impl Host for Files {
    type Silence = Infallible;

    fn text(&self, path: &Path) -> Result<Option<String>, Infallible> {
        let read = || {
            let file = resolved_file(path);
            fs::metadata(&file).ok().filter(|info| info.is_file() && info.len() <= SOURCE_BYTES)?;
            let data = fs::read(&file).ok()?;
            if let Some(validate) = &self.validate {
                validate(&file, &data).ok()?;
            }
            String::from_utf8(data).ok()
        };
        Ok(read())
    }

    fn is_locked(&self, screen: &str) -> Result<bool, Infallible> {
        Ok(self.locked.as_ref().is_some_and(|locked| locked(screen)))
    }
}

pub type Table<T> = Arc<BTreeMap<String, T>>;

#[derive(Default)]
struct State {
    screens: BTreeMap<String, PathBuf>,
    modules: BTreeMap<String, PathBuf>,
    imports: BTreeMap<String, Vec<String>>,
    arrived: BTreeMap<String, bool>,
    reverse: Option<Table<Vec<String>>>,
    lock_reasons: Option<Table<String>>,
    unread: BTreeSet<String>,
    check: Option<Validate>,
    version: u64,
}

#[derive(Default)]
pub struct SourceCatalog {
    state: Mutex<State>,
}

static LOCKED_SCREEN: Mutex<Option<LockedScreen>> = Mutex::new(None);

/// `LoomSourceCatalog.lockedScreen`.
pub fn locked_screen() -> Option<LockedScreen> {
    LOCKED_SCREEN.lock().unwrap_or_else(|e| e.into_inner()).clone()
}

pub fn set_locked_screen(next: Option<LockedScreen>) {
    *LOCKED_SCREEN.lock().unwrap_or_else(|e| e.into_inner()) = next;
}

/// `URL.standardizedFile`: the path without `.` and `..` parts, links left alone.
fn standardized(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for part in path.components() {
        match part {
            Component::ParentDir => match out.components().next_back() {
                Some(Component::Normal(_)) => {
                    out.pop();
                }
                Some(Component::RootDir) => {}
                None | Some(Component::ParentDir | Component::Prefix(_) | Component::CurDir) => {
                    out.push("..");
                }
            },
            Component::CurDir => {}
            other => out.push(other.as_os_str()),
        }
    }
    out
}

fn directory_of(path: &Path) -> PathBuf {
    path.parent().map(Path::to_path_buf).unwrap_or_default()
}

impl SourceCatalog {
    pub fn new() -> Self {
        Self::default()
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn generation(&self) -> u64 {
        self.lock().version
    }

    pub fn update(&self, next: BTreeMap<String, PathBuf>, validate: Option<Validate>) {
        let mut found: BTreeMap<String, PathBuf> = BTreeMap::new();
        let mut ambiguous: BTreeSet<String> = BTreeSet::new();
        let folders: BTreeSet<PathBuf> = next.values().map(|path| standardized(&directory_of(path))).collect();
        for folder in folders {
            let mut names: Vec<String> = fs::read_dir(&folder)
                .map(|entries| {
                    entries
                        .flatten()
                        .filter_map(|entry| {
                            let name = entry.file_name().into_string().ok()?;
                            let is_candidate = name.ends_with(".loom")
                                && !name.starts_with('.')
                                && !name.ends_with(".default.loom")
                                && !name.ends_with(".test.loom")
                                && !name.ends_with(".mock.loom");
                            if !is_candidate {
                                return None;
                            }
                            let is_file = entry.file_type().is_ok_and(|kind| {
                                kind.is_file()
                                    || (kind.is_symlink()
                                        && fs::metadata(entry.path()).is_ok_and(|info| info.is_file()))
                            });
                            is_file.then_some(name)
                        })
                        .collect()
                })
                .unwrap_or_default();
            names.sort();
            for name in names {
                let id = &name[..name.len() - ".loom".len()];
                if next.contains_key(id) || !is_valid_screen_id(id) {
                    continue;
                }
                if found.contains_key(id) {
                    ambiguous.insert(id.to_owned());
                }
                found.insert(id.to_owned(), folder.join(&name));
            }
        }
        for id in ambiguous {
            found.remove(&id);
        }
        let mut state = self.lock();
        if state.screens != next || state.modules != found {
            state.screens = next;
            state.modules = found;
            state.imports.clear();
            state.arrived.clear();
            state.reverse = None;
            state.lock_reasons = None;
            state.unread.clear();
            state.version += 1;
        }
        state.check = validate;
    }

    pub fn module_ids(&self) -> Vec<String> {
        self.lock().modules.keys().cloned().collect()
    }

    pub fn has_modules(&self) -> bool {
        !self.lock().modules.is_empty()
    }

    pub fn is_module(&self, id: &str) -> bool {
        self.lock().modules.contains_key(id)
    }

    pub fn path_of(&self, id: &str) -> Option<PathBuf> {
        let state = self.lock();
        state.screens.get(id).or_else(|| state.modules.get(id)).cloned()
    }

    pub fn validate(&self) -> Option<Validate> {
        self.lock().check.clone()
    }

    fn files(&self) -> Files {
        Files { validate: self.validate(), locked: locked_screen() }
    }

    pub fn source_of(&self, id: &str) -> Option<ServedSource> {
        let path = self.path_of(id)?;
        let Ok(text) = self.files().text(&path);
        Some(ServedSource { id: id.to_owned(), text: text?, path: resolved_file(&path) })
    }

    pub fn closure(&self, id: &str) -> BTreeSet<String> {
        let Ok(found) = self.closure_for(id, &self.files());
        found
    }

    pub fn importers_of(&self, module: &str) -> Vec<String> {
        let Ok(table) = self.importers_for(&self.files());
        table.get(module).cloned().unwrap_or_default()
    }

    pub fn lock_reason(&self, module: &str) -> Option<String> {
        let Ok(reasons) = self.lock_reasons_for(&self.files());
        reasons.get(module).cloned()
    }

    fn read<H: Host>(&self, id: &str, host: &H) -> Result<Option<String>, H::Silence> {
        self.path_of(id).map_or(Ok(None), |path| host.text(&path))
    }

    /// Reads a source and keeps what it imports. One that could not be read before ends the answers without it.
    fn learn<H: Host>(&self, id: &str, host: &H) -> Result<Vec<String>, H::Silence> {
        let started = self.generation();
        let text = self.read(id, host)?;
        let listed = text.as_deref().map(local_imports);
        let mut state = self.lock();
        let is_current = state.version == started;
        let (Some(text), Some(mut found)) = (text, listed) else {
            if is_current && (state.screens.contains_key(id) || state.modules.contains_key(id)) {
                state.unread.insert(id.to_owned());
            }
            return Ok(Vec::new());
        };
        found.retain(|found| state.modules.contains_key(found));
        if is_current {
            state.imports.insert(id.to_owned(), found.clone());
            if state.unread.remove(id) {
                state.arrived.insert(id.to_owned(), is_sensitive(&text));
                state.reverse = None;
                state.lock_reasons = None;
                state.version += 1;
            }
        }
        Ok(found)
    }

    fn direct_imports<H: Host>(&self, id: &str, host: &H) -> Result<Vec<String>, H::Silence> {
        let cached = self.lock().imports.get(id).cloned();
        cached.map_or_else(|| self.learn(id, host), Ok)
    }

    pub fn closure_for<H: Host>(&self, id: &str, host: &H) -> Result<BTreeSet<String>, H::Silence> {
        let mut seen = BTreeSet::new();
        let mut queue: std::collections::VecDeque<String> = self.direct_imports(id, host)?.into();
        let mut steps = 0;
        while steps < MAX_DEPTH * 8 {
            let Some(next) = queue.pop_front() else { break };
            steps += 1;
            if !seen.insert(next.clone()) {
                continue;
            }
            queue.extend(self.direct_imports(&next, host)?);
        }
        Ok(seen)
    }

    /// Every module with the screens that import it.
    pub fn importers_for<H: Host>(&self, host: &H) -> Result<Table<Vec<String>>, H::Silence> {
        let unread = self.lock().unread.clone();
        for id in unread {
            self.learn(&id, host)?;
        }
        let (ids, started);
        {
            let state = self.lock();
            if let Some(reverse) = &state.reverse {
                return Ok(reverse.clone());
            }
            ids = state.screens.keys().cloned().collect::<Vec<_>>();
            started = state.version;
        }
        let mut built: BTreeMap<String, Vec<String>> = BTreeMap::new();
        for screen in ids {
            for module in self.closure_for(&screen, host)? {
                built.entry(module).or_default().push(screen.clone());
            }
        }
        let built = Arc::new(built);
        let mut state = self.lock();
        if state.version == started {
            state.reverse = Some(built.clone());
        }
        Ok(built)
    }

    /// Every locked module with the reason.
    pub fn lock_reasons_for<H: Host>(&self, host: &H) -> Result<Table<String>, H::Silence> {
        let table = self.importers_for(host)?;
        let mut sensitive;
        {
            let state = self.lock();
            if let Some(reasons) = &state.lock_reasons {
                return Ok(reasons.clone());
            }
            sensitive = state.arrived.clone();
        }
        let mut missing: BTreeSet<String> = BTreeSet::new();
        let mut kind_of = |screen: &str| {
            if host.is_locked(screen)? {
                return Ok(Some("a locked screen"));
            }
            if !sensitive.contains_key(screen) {
                let Some(text) = self.read(screen, host)? else {
                    missing.insert(screen.to_owned());
                    return Ok(None);
                };
                sensitive.insert(screen.to_owned(), is_sensitive(&text));
            }
            Ok(sensitive[screen].then_some("a sensitive screen"))
        };
        let mut kinds: BTreeMap<&str, Option<&str>> = BTreeMap::new();
        let mut reasons: BTreeMap<String, String> = BTreeMap::new();
        for (id, screens) in table.iter() {
            for screen in screens {
                let kind = match kinds.get(screen.as_str()) {
                    Some(kind) => *kind,
                    None => kind_of(screen)?,
                };
                kinds.insert(screen, kind);
                if let Some(kind) = kind {
                    reasons.insert(id.clone(), format!("{id} is part of {screen}, {kind}, and can't be changed"));
                    break;
                }
            }
        }
        let reasons = Arc::new(reasons);
        let mut state = self.lock();
        if state.reverse.as_ref().is_some_and(|reverse| Arc::ptr_eq(reverse, &table)) {
            state.lock_reasons = Some(reasons.clone());
            state.arrived.clear();
            state.unread.extend(missing);
        }
        Ok(reasons)
    }

    /// Whether an answer since this generation holds until the next update: no source is missing in it.
    pub fn is_settled(&self, started: u64) -> bool {
        let state = self.lock();
        state.version == started && state.unread.is_empty()
    }

    /// `moduleDependents`: the screens among `screens` whose imports reach one of the modules in `ids`.
    pub fn module_dependents(
        ids: &BTreeSet<String>,
        screens: &BTreeSet<String>,
        catalog: Option<&SourceCatalog>,
    ) -> BTreeSet<String> {
        let Some(catalog) = catalog else {
            return BTreeSet::new();
        };
        let modules: BTreeSet<&String> = ids.iter().filter(|id| catalog.is_module(id)).collect();
        if modules.is_empty() {
            return BTreeSet::new();
        }
        screens
            .iter()
            .filter(|screen| catalog.closure(screen).iter().any(|module| modules.contains(module)))
            .cloned()
            .collect()
    }
}

/// The lines of a source that may start with `first`: split on `\n`, `\v`, `\f`, `\r`, then on the other
/// Unicode line ends; a line made only of ASCII is dropped unless its first character is `first`.
fn lines_starting_with(source: &str, first: u8) -> Vec<&str> {
    let mut out = Vec::new();
    for line in source.split(|c: char| ('\n'..='\r').contains(&c)) {
        if line.is_empty() {
            continue;
        }
        let head = line.bytes().find(|&b| b != 32 && b != 9);
        if head != Some(first) && !line.bytes().any(|b| b >= 128) {
            continue;
        }
        out.extend(
            line.split(|c: char| matches!(c, '\u{85}' | '\u{2028}' | '\u{2029}')).filter(|part| !part.is_empty()),
        );
    }
    out
}

/// `CharacterSet.whitespaces` as CoreFoundation has it: tab, the space separators and U+200B.
fn is_whitespace(c: char) -> bool {
    matches!(c, '\t' | ' ' | '\u{A0}' | '\u{1680}' | '\u{2000}'..='\u{200B}' | '\u{202F}' | '\u{205F}' | '\u{3000}')
}

fn has_prefix<'a>(text: &'a str, prefix: &str) -> Option<&'a str> {
    let rest = text.strip_prefix(prefix)?;
    let ends = loom_strings::characters(text).scan(0, |end, character| {
        *end += character.len();
        Some(*end)
    });
    ends.take_while(|end| *end <= prefix.len()).any(|end| end == prefix.len()).then_some(rest)
}

fn closing_quote(text: &str) -> Option<usize> {
    let mut end = 0;
    loom_strings::characters(text).find_map(|character| {
        end += character.len();
        (character == "\"").then_some(end - 1)
    })
}

pub fn local_imports(source: &str) -> Vec<String> {
    let mut found: Vec<String> = Vec::new();
    for line in lines_starting_with(source, b'i') {
        let trimmed = line.trim_matches(is_whitespace);
        if has_prefix(trimmed, "import ").is_none() {
            continue;
        }
        let mut opens = trimmed.match_indices("\"./").map(|(at, _)| at);
        let Some(open) = opens.find(|&at| has_prefix(&trimmed[at..], "\"./").is_some()) else {
            continue;
        };
        let rest = &trimmed[open + 3..];
        let Some(close) = closing_quote(rest) else {
            continue;
        };
        let path = &rest[..close];
        if !path.ends_with(".loom") || path.contains('/') {
            continue;
        }
        let id = path[..path.len() - ".loom".len()].to_owned();
        if !found.contains(&id) {
            found.push(id);
        }
    }
    found
}

pub fn is_sensitive(source: &str) -> bool {
    lines_starting_with(source, b'm').into_iter().any(|line| {
        let without = |space: fn(&str) -> bool| loom_strings::characters(line).filter(|c| !space(c)).collect::<String>();
        let is_open = without(|c| c == " ").strip_prefix("metasensitive=false").is_some_and(|rest| {
            let rest = rest.trim_start();
            rest.is_empty() || rest.starts_with("//")
        });
        without(|c| c.starts_with(' ')).starts_with("metasensitive=") && !is_open
    })
}

/// `LoomFile.source`: the text of a source file, when it is a `.loom` file of at most 1 MiB in UTF-8.
pub fn source_text(data: &[u8], file_name: &str) -> Result<String, String> {
    if !file_name.to_lowercase().ends_with(".loom") {
        return Err("only .loom source files are accepted".into());
    }
    const EXPECTED: &str = "expected UTF-8 Loom source of at most 1 MiB";
    if data.len() as u64 > SOURCE_BYTES {
        return Err(EXPECTED.into());
    }
    String::from_utf8(data.to_vec()).map_err(|_| EXPECTED.into())
}

#[cfg(test)]
mod tests {
    use super::{Host, SourceCatalog, State, is_sensitive, local_imports, standardized};
    use std::cell::{Cell, RefCell};
    use std::collections::BTreeMap;
    use std::fs;
    use std::path::{Path, PathBuf};
    use std::sync::Mutex;

    /// An app with its sources in memory: `None` can't be read, and a source that isn't there gets no answer.
    #[derive(Default)]
    struct App {
        sources: RefCell<BTreeMap<String, Option<String>>>,
        locked: Cell<Option<&'static str>>,
        is_silent: Cell<bool>,
        reads: RefCell<Vec<String>>,
        asked: RefCell<Vec<String>>,
        while_reading: RefCell<Option<Box<dyn Fn()>>>,
    }

    impl App {
        fn new(sources: &[(&str, Option<&str>)]) -> Self {
            let app = Self::default();
            sources.iter().for_each(|(id, text)| app.says(id, *text));
            app
        }

        fn says(&self, id: &str, text: Option<&str>) {
            self.sources.borrow_mut().insert(id.to_owned(), text.map(str::to_owned));
        }
    }

    impl Host for App {
        type Silence = ();

        fn text(&self, path: &Path) -> Result<Option<String>, ()> {
            let id = path.file_stem().unwrap().to_str().unwrap();
            self.reads.borrow_mut().push(id.to_owned());
            if let Some(change) = self.while_reading.take() {
                change();
            }
            self.sources.borrow().get(id).cloned().ok_or(())
        }

        fn is_locked(&self, screen: &str) -> Result<bool, ()> {
            self.asked.borrow_mut().push(screen.to_owned());
            if self.is_silent.get() { Err(()) } else { Ok(self.locked.get() == Some(screen)) }
        }
    }

    fn catalog(screens: &[&str], modules: &[&str]) -> SourceCatalog {
        let listed =
            |ids: &[&str]| ids.iter().map(|id| (id.to_string(), PathBuf::from(format!("{id}.loom")))).collect();
        let state = State { screens: listed(screens), modules: listed(modules), ..State::default() };
        SourceCatalog { state: Mutex::new(state) }
    }

    #[test]
    fn a_question_without_an_answer_is_asked_again() {
        let catalog = catalog(&["news", "vault"], &["row", "safe"]);
        let app = App::new(&[("news", Some("import \"./row.loom\"")), ("row", Some("")), ("safe", Some(""))]);
        for _ in 0..3 {
            assert!(catalog.closure_for("vault", &app).is_err());
            assert!(catalog.importers_for(&app).is_err());
            assert!(catalog.lock_reasons_for(&app).is_err());
        }
        assert_eq!(catalog.generation(), 0);
        let count = |id: &str| app.reads.take().iter().filter(|read| *read == id).count();
        assert_eq!(count("vault"), 9);
        app.says("vault", Some("import \"./safe.loom\"\nmeta sensitive = true"));
        assert_eq!(catalog.importers_for(&app).unwrap()["safe"], ["vault"]);
        app.is_silent.set(true);
        for _ in 0..3 {
            assert!(catalog.lock_reasons_for(&app).is_err());
        }
        app.is_silent.set(false);
        assert_eq!(
            catalog.lock_reasons_for(&app).unwrap()["safe"],
            "safe is part of vault, a sensitive screen, and can't be changed"
        );
        assert!(catalog.is_settled(0));
        app.reads.take();
        assert_eq!(catalog.lock_reasons_for(&app).unwrap().len(), 1);
        assert!(app.reads.take().is_empty());
    }

    #[test]
    fn a_source_that_arrives_is_read_once() {
        let catalog = catalog(&["late", "news"], &["row"]);
        let app = App::new(&[("late", None), ("news", Some("import \"./row.loom\"")), ("row", Some(""))]);
        for _ in 0..3 {
            assert!(catalog.lock_reasons_for(&app).unwrap().is_empty());
        }
        assert_eq!(app.reads.take(), ["late", "news", "row", "news", "late", "late"]);
        assert!(!catalog.is_settled(0) && catalog.generation() == 0);
        app.says("late", Some("import \"./row.loom\"\nmeta sensitive = true"));
        assert!(catalog.lock_reasons_for(&app).unwrap()["row"].contains("late, a sensitive screen"));
        assert_eq!(catalog.importers_for(&app).unwrap()["row"], ["late", "news"]);
        assert_eq!(catalog.closure_for("late", &app).unwrap(), ["row".to_owned()].into());
        assert_eq!(app.reads.take(), ["late"]);
        assert!(catalog.is_settled(1));
    }

    #[test]
    fn a_closure_that_reads_a_source_again_ends_the_answers_without_it() {
        let catalog = catalog(&["late", "news"], &["row"]);
        let app = App::new(&[("late", None), ("news", Some("import \"./row.loom\"")), ("row", Some(""))]);
        assert_eq!(catalog.importers_for(&app).unwrap()["row"], ["news"]);
        app.says("late", Some("import \"./row.loom\""));
        app.reads.take();
        assert_eq!(catalog.closure_for("late", &app).unwrap(), ["row".to_owned()].into());
        assert_eq!(catalog.importers_for(&app).unwrap()["row"], ["late", "news"]);
        assert_eq!(app.reads.take(), ["late"]);
        assert!(catalog.is_settled(1));
    }

    #[test]
    fn the_app_says_once_for_each_screen_whether_it_is_locked() {
        let catalog = catalog(&["login", "news"], &["cell", "row"]);
        let both = Some("import \"./row.loom\"\nimport \"./cell.loom\"");
        let app = App::new(&[("login", both), ("news", both), ("row", Some("")), ("cell", Some(""))]);
        app.locked.set(Some("news"));
        let reasons = catalog.lock_reasons_for(&app).unwrap();
        for id in ["cell", "row"] {
            assert_eq!(reasons[id], format!("{id} is part of news, a locked screen, and can't be changed"));
        }
        assert_eq!(app.asked.take(), ["login", "news"]);
    }

    #[test]
    fn the_catalog_answers_others_while_the_app_reads() {
        let sources = [("news", Some("import \"./row.loom\"")), ("row", Some(""))];
        let catalog = std::sync::Arc::new(catalog(&["news"], &["row"]));
        let app = App::new(&sources);
        let asked = catalog.clone();
        app.while_reading.replace(Some(Box::new(move || {
            let (catalog, other) = (asked.clone(), App::new(&sources));
            assert_eq!(catalog.importers_for(&other).unwrap()["row"], ["news"]);
            let thread = std::thread::spawn(move || catalog.importers_for(&App::new(&sources)).unwrap()["row"].clone());
            assert_eq!(thread.join().unwrap(), ["news"]);
        })));
        assert_eq!(catalog.importers_for(&app).unwrap()["row"], ["news"]);
    }

    #[test]
    fn standardized_preserves_root_and_leading_parent_components() {
        for (input, expected) in [
            ("../../modules", "../../modules"),
            ("../../../a/b", "../../../a/b"),
            ("a/../b", "b"),
            ("a/../../b", "../b"),
            ("a/../../../b", "../../b"),
            ("/..", "/"),
            ("/../..", "/"),
            ("/a/../../b", "/b"),
            ("/a/../../../b", "/b"),
            ("/a/./b/../c", "/a/c"),
        ] {
            assert_eq!(standardized(Path::new(input)), Path::new(expected), "{input}");
        }
    }

    #[test]
    fn update_deduplicates_root_parent_aliases_of_same_folder() {
        let dir = std::env::temp_dir().join(format!("loom-module-catalog-std-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("main.loom"), "import \"./shared.loom\"\n").unwrap();
        fs::write(dir.join("other.loom"), "").unwrap();
        fs::write(dir.join("shared.loom"), "").unwrap();
        let alias = if cfg!(unix) {
            PathBuf::from(format!("/x/../..{}", dir.display()))
        } else {
            dir.clone()
        };
        let mut screens = BTreeMap::new();
        screens.insert("main".to_owned(), alias.join("main.loom"));
        screens.insert("other".to_owned(), dir.join("other.loom"));
        let catalog = SourceCatalog::new();
        catalog.update(screens, None);
        let ids = catalog.module_ids();
        let _ = fs::remove_dir_all(&dir);
        assert_eq!(ids, vec!["shared".to_owned()]);
    }

    #[test]
    fn only_an_import_of_a_file_names_a_module() {
        assert_eq!(local_imports("import \"./a.loom\"\r\nimport ui\r\nimport \"./b.loom\""), ["a", "b"]);
        assert!(local_imports("meta sensitive = false\nText(1)").is_empty());
    }

    #[test]
    fn a_quote_with_a_mark_does_not_close_an_import() {
        for mark in ["\u{301}", "\u{308}", "\u{200D}", "\u{FE0F}", "\u{1F3FB}", "\u{E33}", "\u{93E}"] {
            let name = format!("{mark:?}");
            assert!(local_imports(&format!("import \"./a.loom\"{mark}")).is_empty(), "{name}");
            assert!(local_imports(&format!("import \"./a.loom\"{mark} x \"")).is_empty(), "{name}");
            assert_eq!(local_imports(&format!("import \"./a.loom\"{mark}\nimport \"./b.loom\"")), ["b"], "{name}");
        }
        assert_eq!(local_imports("import \"./a.loom\" \"./b.loom\""), ["a"]);
        assert_eq!(local_imports("import \"./e\u{301}.loom\""), ["e\u{301}"]);
        assert_eq!(local_imports("import \"./a.loom\"\r\n\u{301}"), ["a"]);
    }
    #[test]
    fn a_mark_leaves_a_screen_sensitive() {
        for mark in ["\u{301}", "\u{3099}", "\u{200D}", "\u{FE0F}", "\u{E33}", "\u{93E}"] {
            for line in ["={m} true", "= {m}true", "={m} false", "= {m}false", "= false{m}", "= false {m}"] {
                let line = format!("meta sensitive {}", line.replace("{m}", mark));
                assert!(is_sensitive(&line), "{line:?}");
            }
            assert!(is_sensitive(&format!("meta {mark}sensitive = true")), "{mark:?}");
            let imports = local_imports(&format!("import \"./{mark}x\" \"./a.loom\""));
            assert_eq!(imports, ["a"], "{mark:?}");
        }
        assert!(is_sensitive("meta sensitive = false || true"));
        assert!(!is_sensitive("meta sensitive = false // no"));
        assert!(!is_sensitive("meta sensitive = false"));
    }

    #[test]
    fn update_skips_non_files_and_keeps_real_modules_in_other_folders() {
        let base = std::env::temp_dir().join(format!("loom-module-catalog-files-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let first = base.join("first");
        let second = base.join("second");
        fs::create_dir_all(&first).unwrap();
        fs::create_dir_all(&second).unwrap();
        fs::write(first.join("home.loom"), "import \"./shared.loom\"\n").unwrap();
        fs::write(first.join("shared.loom"), "").unwrap();
        fs::write(first.join("real.txt"), "").unwrap();
        fs::create_dir_all(first.join("dirmod.loom")).unwrap();
        fs::write(second.join("other.loom"), "").unwrap();
        fs::create_dir_all(second.join("shared.loom")).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::symlink;
            symlink(first.join("real.txt"), first.join("linked.loom")).unwrap();
            symlink(first.join("dirmod.loom"), first.join("dirlink.loom")).unwrap();
            symlink(first.join("missing.loom"), first.join("broken.loom")).unwrap();
        }
        let mut screens = BTreeMap::new();
        screens.insert("home".to_owned(), first.join("home.loom"));
        screens.insert("other".to_owned(), second.join("other.loom"));
        let catalog = SourceCatalog::new();
        catalog.update(screens, None);
        let ids = catalog.module_ids();
        let is_dirmod = catalog.is_module("dirmod");
        let shared_path = catalog.path_of("shared");
        let _ = fs::remove_dir_all(&base);
        let expected = if cfg!(unix) {
            vec!["linked".to_owned(), "shared".to_owned()]
        } else {
            vec!["shared".to_owned()]
        };
        assert_eq!(ids, expected);
        assert!(!is_dirmod);
        assert_eq!(shared_path, Some(first.join("shared.loom")));
    }
}
