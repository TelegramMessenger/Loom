use crate::{
    Value,
    check::Environment,
    fixture, formatter, json,
    lsp::{
        frames::Item,
        text::{Position, Text},
    },
    protocol::{Fields, object},
};
use loom_compiler::{CompileError, Lexer, Options, TokenKind, compile};
use std::collections::{BTreeMap, HashSet, VecDeque};

const LOST: &str = "The language server lost an edit, so its text may differ from yours. Close the document and open it again.";
const SIZE: &str = "The document is too large for the language server. Close it and open it again when it is smaller.";
const COUNT: &str = "Too many documents are open in the language server. Close some of them and open this one again.";

pub fn parse(item: &Item) -> Result<Value, (i64, String)> {
    match item {
        Item::Message(body) => match json::read(body, 200_000, 48, false) {
            Some(v @ Value::Record(_)) => Ok(v),
            Some(_) => Err((-32600, "A message is one JSON object".into())),
            None => Err((-32700, "The message is not valid JSON in UTF-8".into())),
        },
        Item::TooLarge(count) => Err((
            -32600,
            format!(
                "The message has {count} bytes, the limit is {}",
                super::frames::MESSAGE_LIMIT
            ),
        )),
        Item::Broken => Err((-32700, "Expected a Content-Length header".into())),
    }
}

fn string(s: &str) -> Value {
    Value::string(s)
}
fn array<I: IntoIterator<Item = Value>>(i: I) -> Value {
    Value::list(i.into_iter().collect())
}
fn outgoing(id: &Value, key: &str, body: Value) -> Value {
    object([("jsonrpc", string("2.0")), ("id", id.clone()), (key, body)])
}
fn error(id: &Value, code: i64, text: &str) -> Value {
    outgoing(
        id,
        "error",
        object([("code", Value::Int(code)), ("message", string(text))]),
    )
}
fn pos(p: Position) -> Value {
    object([
        ("line", Value::Int(p.line as i64)),
        ("character", Value::Int(p.character as i64)),
    ])
}
fn position(v: &Value) -> Option<Position> {
    Some(Position {
        line: usize::try_from(v.integer("line")?).ok()?,
        character: usize::try_from(v.integer("character")?).ok()?,
    })
}
fn range(text: &Text, a: usize, b: usize) -> Value {
    object([
        ("start", pos(text.position(a))),
        ("end", pos(text.position(b))),
    ])
}
fn capabilities() -> Value {
    object([
        ("positionEncoding", string("utf-16")),
        (
            "textDocumentSync",
            object([
                ("openClose", Value::Bool(true)),
                ("change", Value::Int(2)),
                ("save", Value::Bool(true)),
            ]),
        ),
        (
            "completionProvider",
            object([
                (
                    "triggerCharacters",
                    array([".", "\"", "$", "("].map(string)),
                ),
                ("resolveProvider", Value::Bool(true)),
            ]),
        ),
        (
            "signatureHelpProvider",
            object([
                ("triggerCharacters", array(["(", ","].map(string))),
                ("retriggerCharacters", array([string(")")])),
            ]),
        ),
        ("hoverProvider", Value::Bool(true)),
        ("definitionProvider", Value::Bool(true)),
        ("referencesProvider", Value::Bool(true)),
        ("documentSymbolProvider", Value::Bool(true)),
        ("documentFormattingProvider", Value::Bool(true)),
    ])
}

struct Open {
    text: Text,
    version: Option<i64>,
}

#[derive(Default)]
pub struct Server {
    pub environment: Environment,
    initialized: bool,
    shutdown: bool,
    pub exit: Option<u8>,
    docs: BTreeMap<String, Open>,
    dirty: VecDeque<String>,
    closed: Vec<String>,
    suspended: HashSet<String>,
    refused: Vec<(String, &'static str)>,
}

impl Server {
    pub fn has_work(&self) -> bool {
        !self.dirty.is_empty() || !self.closed.is_empty() || !self.refused.is_empty()
    }

    fn fits(&self, units: usize) -> bool {
        units <= 4 << 20
            && self.docs.values().map(|d| d.text.units()).sum::<usize>() + units <= 32 << 20
    }
    fn discard(&mut self, uri: &str) {
        self.docs.remove(uri);
        self.dirty.retain(|s| s != uri);
        self.refused.retain(|(s, _)| s != uri);
    }
    fn suspend(&mut self, uri: &str, reason: &'static str) {
        self.discard(uri);
        self.suspended.insert(uri.into());
        self.refused.push((uri.into(), reason));
    }
    fn open(&mut self, uri: &str, text: &str, version: Option<i64>) {
        self.discard(uri);
        if self.docs.len() >= 256 {
            self.suspend(uri, COUNT);
            return;
        }
        if !self.fits(text.encode_utf16().count()) {
            self.suspend(uri, SIZE);
            return;
        }
        self.suspended.remove(uri);
        self.docs.insert(
            uri.into(),
            Open {
                text: Text::new(text.into()),
                version,
            },
        );
        self.dirty.push_front(uri.into());
    }
    fn notify(&mut self, method: &str, params: &Value) {
        if method == "exit" {
            self.exit = Some(u8::from(!self.shutdown));
            return;
        }
        if !self.initialized {
            return;
        }
        if matches!(
            method,
            "textDocument/didSave" | "workspace/didChangeWatchedFiles"
        ) {
            for uri in self.docs.keys() {
                if !self.dirty.contains(uri) {
                    self.dirty.push_back(uri.clone())
                }
            }
            return;
        }
        let item = params.field("textDocument");
        let Some(uri) = item.string("uri") else {
            return;
        };
        let version = item.integer("version");
        match method {
            "textDocument/didOpen" if !uri.is_empty() => {
                if let Some(text) = item.string("text") {
                    self.open(uri, text, version)
                }
            }
            "textDocument/didClose"
                if self.docs.contains_key(uri) || self.suspended.contains(uri) =>
            {
                self.discard(uri);
                self.suspended.remove(uri);
                self.closed.push(uri.into());
                self.dirty = self.docs.keys().cloned().collect()
            }
            "textDocument/didChange" => {
                let mut changes = params.field("contentChanges").as_list().unwrap_or_default();
                if self.suspended.contains(uri)
                    && let Some(i) = changes
                        .iter()
                        .rposition(|v| !v.contains("range") && v.string("text").is_some())
                {
                    self.open(uri, changes[i].string("text").unwrap(), version);
                    changes = &changes[i + 1..]
                }
                let Some(mut doc) = self.docs.remove(uri) else {
                    return;
                };
                for change in changes {
                    let Some(text) = change.string("text") else {
                        self.suspend(uri, LOST);
                        return;
                    };
                    let r = change.field("range");
                    if r.as_record().is_some() {
                        let positions = position(r.field("start")).zip(position(r.field("end")));
                        if !positions.is_some_and(|(a, b)| doc.text.replace(a, b, text)) {
                            self.suspend(uri, LOST);
                            return;
                        }
                    } else {
                        doc.text = Text::new(text.into())
                    }
                    if !self.fits(doc.text.units()) {
                        self.suspend(uri, SIZE);
                        return;
                    }
                }
                doc.version = version;
                self.docs.insert(uri.into(), doc);
                self.dirty.retain(|s| s != uri);
                self.dirty.push_front(uri.into());
            }
            _ => {}
        }
    }

    pub fn handle(
        &mut self,
        message: Result<Value, (i64, String)>,
        cancelled: bool,
    ) -> Option<Value> {
        let m = match message {
            Ok(v) => v,
            Err((code, text)) => {
                for uri in self.docs.keys().cloned().collect::<Vec<_>>() {
                    self.suspend(&uri, LOST)
                }
                return Some(error(&Value::Null, code, &text));
            }
        };
        let id = m.field("id");
        let params = m.field("params");
        let Some(method) = m.string("method") else {
            return if m.contains("result") || m.contains("error") {
                None
            } else {
                Some(error(id, -32600, "The message has no method"))
            };
        };
        if !m.contains("id") {
            self.notify(method, params);
            return None;
        }
        if cancelled {
            return Some(error(id, -32800, "Cancelled"));
        }
        if !self.initialized && method != "initialize" {
            return Some(error(id, -32002, "The server is not initialized"));
        }
        if self.initialized && method == "initialize" {
            return Some(error(id, -32600, "The server is already initialized"));
        }
        if self.shutdown {
            return Some(error(id, -32600, "The server is shutting down"));
        }
        let result = match method {
            "initialize" => {
                self.initialized = true;
                object([
                    ("capabilities", capabilities()),
                    ("serverInfo", object([("name", string("loomc"))])),
                ])
            }
            "shutdown" => {
                self.shutdown = true;
                Value::Null
            }
            "completionItem/resolve" => params.clone(),
            "textDocument/formatting" => {
                let Some(uri) = params.field("textDocument").string("uri") else {
                    return Some(error(id, -32602, "Expected textDocument.uri"));
                };
                let Some(doc) = self.docs.get(uri) else {
                    return Some(error(
                        id,
                        -32602,
                        &format!("The document is not open: {uri}"),
                    ));
                };
                let opts = params.field("options");
                let indent = if *opts.field("insertSpaces") == Value::Bool(false) {
                    "\t".into()
                } else {
                    " ".repeat(opts.integer("tabSize").unwrap_or(4).clamp(1, 16) as usize)
                };
                let (text, _) = formatter::format(doc.text.as_str(), &indent, 1);
                if text == doc.text.as_str() {
                    Value::list(vec![])
                } else {
                    array([object([
                        ("newText", string(&text)),
                        ("range", range(&doc.text, 0, doc.text.units())),
                    ])])
                }
            }
            _ => return Some(error(id, -32601, &format!("Unknown method {method}"))),
        };
        Some(outgoing(id, "result", result))
    }

    pub fn work(&mut self) -> Option<Value> {
        if let Some(uri) = self.closed.pop() {
            return Some(publish(&uri, None, vec![]));
        }
        if let Some((uri, reason)) = self.refused.pop() {
            let zero = pos(Position {
                line: 0,
                character: 0,
            });
            return Some(publish(
                &uri,
                None,
                vec![diagnostic(
                    object([("start", zero.clone()), ("end", zero)]),
                    true,
                    reason,
                )],
            ));
        }
        let uri = self.dirty.pop_front()?;
        let doc = self.docs.get(&uri)?;
        let text = doc.text.as_str();
        let mut errors = Vec::new();
        if uri.ends_with(".test.loom") || uri.ends_with(".mock.loom") {
            let test = uri.ends_with(".test.loom");
            match fixture::parse(text, if test { "test" } else { "scenario" }) {
                Err(e) => errors.push((true, e)),
                Ok(blocks) if test => errors.extend(
                    blocks
                        .iter()
                        .flat_map(fixture::check)
                        .map(|(line, message)| (true, CompileError::new(message, line, 1))),
                ),
                _ => {}
            }
        } else {
            let env = &self.environment;
            match compile(
                text,
                &Options {
                    trust: env.trust,
                    prelude: env.prelude.as_ref(),
                    libraries: &env.libraries,
                    resolver: None,
                    source_id: None,
                    lints: true,
                    pixels: false,
                },
            ) {
                Err(e) => errors.push((true, e)),
                Ok(c) => errors.extend(c.warnings.into_iter().map(|e| (e.strict, e))),
            }
        }
        let mut known = HashSet::new();
        let tokens = if errors.is_empty() {
            vec![]
        } else {
            Lexer::new(text, 0, 1).tokens_and_errors().0
        };
        let issues = errors
            .into_iter()
            .take(500)
            .filter(|(_, e)| known.insert((e.line, e.column, e.message.clone())))
            .map(|(severity, e)| {
                let line = e.line.saturating_sub(1) as usize;
                let chars = text.split('\n').nth(line).unwrap_or("");
                let start = doc.text.offset(Position {
                    line,
                    character: loom_compiler::utf16_column(chars, e.column.max(1)),
                });
                let end = tokens
                    .iter()
                    .find(|t| t.loc.offset == start as u64 && matches!(t.kind, TokenKind::Ident(_)))
                    .map_or(start + 1, |t| t.end as usize);
                diagnostic(range(&doc.text, start, end), severity, &e.message)
            })
            .collect();
        Some(publish(&uri, doc.version, issues))
    }
}

fn diagnostic(range: Value, is_error: bool, text: &str) -> Value {
    object([
        ("range", range),
        ("severity", Value::Int(if is_error { 1 } else { 2 })),
        ("source", string("loomc")),
        ("message", string(text)),
    ])
}
fn publish(uri: &str, version: Option<i64>, diagnostics: Vec<Value>) -> Value {
    let mut params = object([
        ("uri", string(uri)),
        ("diagnostics", Value::list(diagnostics)),
    ]);
    if let (Some(version), Value::Record(record)) = (version, &mut params) {
        record.set("version", Value::Int(version))
    }
    object([
        ("jsonrpc", string("2.0")),
        ("method", string("textDocument/publishDiagnostics")),
        ("params", params),
    ])
}
