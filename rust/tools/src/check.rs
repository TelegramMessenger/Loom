use crate::{cost::Cost, docs::quote, fixture};
use loom_compiler::{
    CompileError, Options, Prelude, Trust, compile,
    libraries::{Libraries, Library},
};
use std::{
    collections::{BTreeMap, HashSet},
    fs,
    path::{Path, PathBuf},
};

#[derive(Debug)]
struct Issue {
    file: PathBuf,
    severity: &'static str,
    message: String,
    line: Option<u32>,
    column: Option<u32>,
}

impl Issue {
    fn new(file: &Path, severity: &'static str, message: impl Into<String>) -> Self {
        Self {
            file: file.into(),
            severity,
            message: message.into(),
            line: None,
            column: None,
        }
    }

    fn compiler(file: &Path, severity: &'static str, error: CompileError) -> Self {
        Self {
            file: error.file.map(PathBuf::from).unwrap_or_else(|| file.into()),
            severity,
            message: error.message,
            line: Some(error.line),
            column: Some(error.column),
        }
    }

    fn place(&self) -> String {
        let mut place = self.file.display().to_string();
        if let Some(line) = self.line {
            place.push_str(&format!(":{line}"));
            if let Some(column) = self.column.filter(|&c| c > 0) {
                place.push_str(&format!(":{column}"))
            }
        }
        format!("{place} {}", self.message)
    }

    fn json(&self) -> String {
        let mut fields = Vec::new();
        if let Some(column) = self.column {
            fields.push(format!("\"column\":{column}"))
        }
        fields.push(format!("\"file\":{}", quote(&self.file.to_string_lossy())));
        if let Some(line) = self.line {
            fields.push(format!("\"line\":{line}"))
        }
        fields.push(format!("\"message\":{}", quote(&self.message)));
        fields.push(format!("\"severity\":{}", quote(self.severity)));
        format!("{{{}}}", fields.join(","))
    }
}

#[derive(Default)]
pub struct Report {
    files: usize,
    checked: usize,
    sidecars: usize,
    nodes: usize,
    issues: Vec<Issue>,
    costs: BTreeMap<PathBuf, Cost>,
    budgets: BTreeMap<PathBuf, crate::budget::Budget>,
    regressions: BTreeMap<PathBuf, Vec<String>>,
}

impl Report {
    pub fn ok(&self) -> bool {
        self.issues.iter().all(|i| i.severity != "error")
    }

    pub fn json(&self) -> String {
        let cost = match self.costs.len() {
            0 => String::new(),
            1 => format!(
                ",\"cost\":{}",
                self.costs.values().next().unwrap().json(true)
            ),
            _ => format!(
                ",\"cost\":{{{}}}",
                self.costs
                    .iter()
                    .map(|(path, cost)| format!(
                        "{}:{}",
                        quote(&path.to_string_lossy()),
                        cost.json(self.regressions.contains_key(path))
                    ))
                    .collect::<Vec<_>>()
                    .join(",")
            ),
        };
        let extra = |key: &str, values: Vec<(&PathBuf, String)>| {
            if values.is_empty() {
                return String::new();
            }
            let body = if self.costs.len() == 1 {
                values[0].1.clone()
            } else {
                format!(
                    "{{{}}}",
                    values
                        .into_iter()
                        .map(|(file, v)| format!("{}:{v}", quote(&file.to_string_lossy())))
                        .collect::<Vec<_>>()
                        .join(",")
                )
            };
            format!(",{}:{body}", quote(key))
        };
        let limits = extra(
            "costLimit",
            self.budgets
                .iter()
                .map(|(f, b)| (f, b.cost_json()))
                .collect(),
        );
        let sources = extra(
            "costLimitSource",
            self.budgets
                .keys()
                .map(|f| {
                    (
                        f,
                        quote(
                            &f.with_extension("budget.json")
                                .file_name()
                                .unwrap_or_default()
                                .to_string_lossy(),
                        ),
                    )
                })
                .collect(),
        );
        let regressions = extra(
            "costRegressions",
            self.regressions
                .iter()
                .map(|(f, items)| {
                    (
                        f,
                        format!(
                            "[{}]",
                            items.iter().map(|s| quote(s)).collect::<Vec<_>>().join(",")
                        ),
                    )
                })
                .collect(),
        );
        format!(
            "{{\"checked\":{}{cost}{limits}{sources}{regressions},\"files\":{},\"issues\":[{}],\"nodes\":{},\"ok\":{}}}",
            self.checked,
            self.files,
            self.issues
                .iter()
                .map(Issue::json)
                .collect::<Vec<_>>()
                .join(","),
            self.nodes,
            self.ok()
        )
    }

    pub fn text(&self, fix: bool, dry: bool) -> String {
        let mut lines = Vec::new();
        if fix {
            lines.push(format!(
                "{} 0 findings in 0 files",
                if dry {
                    "--fix would repair"
                } else {
                    "Repaired"
                }
            ));
        }
        let errors = self.issues.iter().filter(|i| i.severity == "error").count();
        let skipped = self
            .issues
            .iter()
            .filter(|i| i.severity == "skipped")
            .count();
        let count = if self.sidecars == 0 {
            String::new()
        } else {
            format!(
                " ({} screens, {} sidecars)",
                self.files - self.sidecars,
                self.sidecars
            )
        };
        let skipped_text = if skipped == 0 {
            String::new()
        } else {
            format!(", {skipped} skipped")
        };
        lines.push(format!(
            "Checked {}/{} files{count}, {errors} errors, {} warnings{skipped_text}",
            self.checked,
            self.files,
            self.issues.len() - errors - skipped
        ));
        let ranked = self
            .issues
            .iter()
            .filter(|i| i.severity == "error")
            .chain(self.issues.iter().filter(|i| i.severity != "error"));
        let mut sources = BTreeMap::new();
        for issue in ranked.take(12) {
            let mut line = issue.place();
            if let (Some(row), Some(col)) = (issue.line, issue.column)
                && col > 0
            {
                let text = sources
                    .entry(&issue.file)
                    .or_insert_with(|| fs::read_to_string(&issue.file).unwrap_or_default());
                if let Some(excerpt) = loom_compiler::excerpt(text, row, col, 96) {
                    for part in excerpt.lines() {
                        line.push_str("\n    ");
                        line.push_str(part);
                    }
                }
            }
            lines.push(line);
        }
        for (file, cost) in self
            .costs
            .iter()
            .filter(|(file, _)| self.costs.len() == 1 || self.regressions.contains_key(*file))
        {
            lines.push(cost.text(&file.to_string_lossy()));
            lines.extend(cost.top.iter().map(|c| c.text()));
        }
        lines.join("\n")
    }
}

fn is_sidecar(path: &Path) -> bool {
    path.file_name().and_then(|n| n.to_str()).is_some_and(|n| {
        [".test.loom", ".mock.loom", ".mock.json"]
            .iter()
            .any(|suffix| n.ends_with(suffix))
    })
}

pub fn input_files(path: &Path) -> Result<Vec<PathBuf>, String> {
    if path.is_file() {
        let mut found = vec![path.to_owned()];
        if !is_sidecar(path) && path.extension().is_some_and(|e| e == "loom") {
            found.extend(
                ["test.loom", "mock.loom", "mock.json"]
                    .map(|ext| path.with_extension(ext))
                    .into_iter()
                    .filter(|p| p.exists()),
            );
        }
        return Ok(found);
    }
    let mut found = Vec::new();
    let mut dirs = vec![path.to_owned()];
    while let Some(dir) = dirs.pop() {
        let entries = fs::read_dir(&dir).map_err(|e| e.to_string())?;
        for entry in entries.flatten() {
            let path = entry.path();
            let name = entry.file_name();
            let name = name.to_string_lossy();
            if name.starts_with('.') {
                continue;
            }
            if entry.file_type().is_ok_and(|t| t.is_dir()) {
                if !matches!(&*name, "submodules" | "third-party" | "node_modules") {
                    dirs.push(path)
                }
            } else if name.ends_with(".loom") || name.ends_with(".mock.json") {
                found.push(path)
            }
        }
    }
    found.sort();
    if found.is_empty() {
        Err(format!("no Loom sources in {}", path.display()))
    } else {
        Ok(found)
    }
}

pub struct Environment {
    pub libraries: Libraries,
    pub prelude: Option<Prelude>,
    pub trust: Trust,
}

impl Default for Environment {
    fn default() -> Self {
        Self {
            libraries: Libraries::standard(),
            prelude: None,
            trust: Trust::App,
        }
    }
}

impl Environment {
    fn examine(
        &self,
        file: &Path,
        text: &str,
        all: &HashSet<&Path>,
        report: &mut Report,
    ) -> Result<(), Issue> {
        let name = file.file_name().unwrap_or_default().to_string_lossy();
        if name.ends_with(".test.loom") {
            let tests =
                fixture::parse(text, "test").map_err(|e| Issue::compiler(file, "error", e))?;
            if tests.is_empty() {
                return Err(Issue::new(file, "error", "expected at least one test"));
            }
            let before = report.issues.len();
            for (line, message) in tests.iter().flat_map(fixture::check) {
                report.issues.push(Issue {
                    line: Some(line),
                    ..Issue::new(file, "error", message)
                });
            }
            if report.issues.len() == before {
                report.checked += 1
            }
            return Ok(());
        }
        if is_sidecar(file) {
            let screen = file.with_extension("").with_extension("loom");
            if all.contains(screen.as_path())
                && report
                    .issues
                    .iter()
                    .any(|i| i.file == screen && i.severity == "error")
            {
                return Err(Issue::new(
                    file,
                    "skipped",
                    format!(
                        "skipped: {} does not compile",
                        screen.file_name().unwrap_or_default().to_string_lossy()
                    ),
                ));
            }
            return Err(Issue::new(
                file,
                "error",
                "mock validation is unavailable in the Rust tools",
            ));
        }
        let manifest = file.with_extension("libraries.json");
        let mut local;
        let libraries = if manifest.exists() {
            let json = fs::read_to_string(&manifest)
                .map_err(|e| Issue::new(file, "error", e.to_string()))?;
            let library = Library::from_json(&json).map_err(|e| Issue::new(file, "error", e))?;
            if self.libraries.has_library(&library.name) {
                &self.libraries
            } else {
                local = self.libraries.clone();
                local.declare(library);
                &local
            }
        } else {
            &self.libraries
        };
        let root = crate::files::module_root(file);
        let resolve =
            |name: &str, importer: Option<&str>| crate::files::module(root, name, importer);
        let options = Options {
            trust: self.trust,
            prelude: self.prelude.as_ref(),
            libraries,
            resolver: Some(&resolve),
            source_id: file.to_str(),
            lints: true,
            pixels: false,
        };
        let compiled = match compile(text, &options) {
            Ok(c) => c,
            Err(e)
                if e.message == "no views" && e.file.is_none() && crate::files::is_module(text) =>
            {
                report.checked += 1;
                return Ok(());
            }
            Err(e) => return Err(Issue::compiler(file, "error", e)),
        };
        report.issues.extend(
            compiled
                .warnings
                .into_iter()
                .map(|e| Issue::compiler(file, if e.strict { "error" } else { "warning" }, e)),
        );
        report.nodes += compiled.document.nodes.len();
        let cost = Cost::estimate(&compiled.document, |_| None);
        let presentation = compiled
            .document
            .meta
            .get("presentation")
            .and_then(|v| v.as_str())
            .unwrap_or("screen");
        let budget = crate::budget::Budget::load(&file.with_extension("budget.json"), presentation)
            .map_err(|e| Issue::new(file, "error", e))?;
        if !budget.costs.is_empty() {
            let over = budget.regressions(&cost);
            if !over.is_empty() {
                report.issues.extend(
                    over.iter()
                        .map(|s| Issue::new(file, "warning", format!("screen cost budget: {s}"))),
                );
                report.regressions.insert(file.into(), over);
            }
            report.budgets.insert(file.into(), budget);
        }
        report.costs.insert(file.into(), cost);
        report.checked += 1;
        Ok(())
    }

    pub fn check(&self, path: &Path) -> Result<Report, String> {
        self.check_files(&input_files(path)?)
    }

    pub fn check_files(&self, paths: &[PathBuf]) -> Result<Report, String> {
        let all = paths.iter().map(PathBuf::as_path).collect();
        let mut report = Report {
            files: paths.len(),
            sidecars: paths.iter().filter(|p| is_sidecar(p)).count(),
            ..Default::default()
        };
        for file in paths {
            let result = fs::read_to_string(file)
                .map_err(|e| Issue::new(file, "error", e.to_string()))
                .and_then(|s| {
                    self.examine(
                        file,
                        s.strip_prefix('\u{feff}').unwrap_or(&s),
                        &all,
                        &mut report,
                    )
                });
            if let Err(issue) = result {
                report.issues.push(issue)
            }
        }
        let mut unique = HashSet::new();
        report.issues.retain(|i| unique.insert(i.place()));
        Ok(report)
    }
}
