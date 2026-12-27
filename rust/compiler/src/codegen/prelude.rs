use super::{PRELUDE_BASE, Result, error};
use crate::{Lexer, Parser, syntax::FileAst};
use std::{cell::OnceCell, collections::HashMap};

struct Section {
    name: String,
    source: String,
    dependencies: Vec<usize>,
    parsed: OnceCell<Result<FileAst>>,
}

struct Declaration {
    section: usize,
    dependencies: Vec<usize>,
}

pub struct Prelude {
    pub(super) modules: super::modules::ModuleCache,
    sections: Vec<Section>,
    owners: HashMap<String, usize>,
    declarations: Vec<Declaration>,
}

fn words(text: &str) -> impl Iterator<Item = &str> {
    text.split(|c: char| !(c.is_ascii_alphanumeric() || c == '_')).filter(|s| !s.is_empty())
}

fn declaration(line: &str) -> Option<&str> {
    let (keyword, rest) = line.split_once(' ')?;
    if !matches!(keyword, "component" | "func" | "let" | "type" | "enum") {
        return None;
    }
    words(rest).next()
}

impl Section {
    fn new(name: &str) -> Self {
        Self { name: name.into(), source: String::new(), dependencies: Vec::new(), parsed: OnceCell::new() }
    }

    fn ast(&self, index: usize) -> Result<&FileAst> {
        self.parsed
            .get_or_init(|| {
                let tokens = Lexer::new(&self.source, PRELUDE_BASE + ((index as u64) << 32), 1).tokens()?;
                let file = Parser::new(tokens, false).with_compact_lists(true).file(true)?;
                if let Some(action) = file.action_functions.values().min_by_key(|a| a.loc.offset) {
                    return Err(error(
                        format!("a prelude func must be pure: {} runs actions", action.name),
                        Some(action.loc),
                    ));
                }
                Ok(file)
            })
            .as_ref()
            .map_err(|e| {
                let mut e = e.clone();
                e.file = Some(self.name.clone());
                e.in_prelude = true;
                e
            })
    }
}

impl Prelude {
    pub(crate) fn build_sections(&self) -> impl Iterator<Item = (&str, &str)> {
        self.sections.iter().map(|s| (s.name.strip_prefix("prelude/").unwrap_or(""), s.source.as_str()))
    }

    pub(super) fn section_names(&self) -> impl Iterator<Item = &str> {
        self.sections.iter().map(|section| section.name.as_str())
    }

    pub fn parse(source: &str) -> Result<Self> {
        let mut sections = vec![Section::new("prelude")];
        let mut owners = HashMap::new();
        let mut declarations = Vec::new();
        for line in source.split_inclusive('\n') {
            if let Some(name) = line.strip_prefix("//@family ") {
                if sections.len() >= 256 {
                    return Err(error("too many prelude families", None));
                }
                let previous = &mut sections.last_mut().unwrap().source;
                if previous.ends_with('\n') {
                    previous.pop();
                }
                let name = name.strip_suffix('\n').unwrap_or(name);
                sections.push(Section::new(&format!("prelude/{name}")));
                continue;
            }
            if let Some(name) = declaration(line) {
                let index = *owners.entry(name.to_owned()).or_insert_with(|| {
                    let index = declarations.len();
                    declarations.push(Declaration { section: 0, dependencies: Vec::new() });
                    index
                });
                declarations[index].section = sections.len() - 1;
            }
            sections.last_mut().unwrap().source.push_str(line);
        }
        let mut used = vec![false; sections.len()];
        for section in &mut sections {
            used.fill(false);
            let mut current = None;
            for line in section.source.lines() {
                if let Some(name) = declaration(line) {
                    current = owners.get(name).copied();
                    if let Some(index) = current {
                        declarations[index].dependencies.clear();
                    }
                }
                for index in words(line).filter_map(|word| owners.get(word).copied()) {
                    used[declarations[index].section] = true;
                    if let Some(at) = current
                        && at != index
                    {
                        declarations[at].dependencies.push(index);
                    }
                }
            }
            section.dependencies.extend(used.iter().enumerate().filter_map(|(id, &present)| present.then_some(id)));
        }
        for declaration in &mut declarations {
            declaration.dependencies.sort_unstable();
            declaration.dependencies.dedup();
        }
        sections[0].ast(0)?;
        Ok(Self { sections, owners, declarations, modules: Default::default() })
    }

    fn selection<'a>(&self, texts: impl IntoIterator<Item = &'a str>) -> (Vec<bool>, Vec<bool>) {
        let mut pending = vec![0];
        let mut queue = Vec::new();
        let mut reached = vec![false; self.declarations.len()];
        for text in texts {
            for &index in words(text).filter_map(|word| self.owners.get(word)) {
                if !reached[index] {
                    reached[index] = true;
                    pending.push(self.declarations[index].section);
                    queue.push(index);
                }
            }
        }
        while let Some(index) = queue.pop() {
            for &next in &self.declarations[index].dependencies {
                if !reached[next] {
                    reached[next] = true;
                    queue.push(next);
                }
            }
        }
        let mut selected = vec![false; self.sections.len()];
        while let Some(id) = pending.pop() {
            if !selected[id] {
                selected[id] = true;
                pending.extend(&self.sections[id].dependencies);
            }
        }
        (selected, reached)
    }

    pub fn families_referencing<'a>(&self, texts: impl IntoIterator<Item = &'a str>) -> Vec<(&str, &str)> {
        let (selected, _) = self.selection(texts);
        self.sections.iter().zip(selected).skip(1).filter_map(|(section, active)| {
            active.then(|| (section.name.strip_prefix("prelude/").unwrap(), section.source.as_str()))
        }).collect()
    }

    pub(super) fn resolve(&self, source: &str, modules: &[String], families: Option<&mut Vec<String>>) -> Result<FileAst> {
        let (selected, reached) = self.selection(std::iter::once(source).chain(modules.iter().map(String::as_str)));
        if let Some(families) = families {
            families.extend(self.sections.iter().zip(&selected).skip(1).filter_map(|(section, active)| {
                active.then(|| section.name["prelude/".len()..].to_owned())
            }));
        }
        let mut result = FileAst::default();
        for (id, active) in selected.into_iter().enumerate() {
            if !active {
                continue;
            }
            let file = self.sections[id].ast(id)?;
            result.components.extend(file.components.iter().map(|(name, c)| (name.clone(), c.clone())));
            for shader in &file.shaders {
                result.shaders.retain(|other| other.name != shader.name);
                result.shaders.push(shader.clone());
            }
            result.types.extend(file.types.clone());
            result.state.extend(file.state.iter().filter(|s| file.constant_names.contains(&s.0)).cloned());
            for function in &file.functions {
                let name = &function.name;
                if !self.owners.get(name).is_some_and(|&i| self.declarations[i].section == id && reached[i]) {
                    continue;
                }
                result.functions.push(function.clone());
                if let Some(ty) = file.function_types.get(name) {
                    result.function_types.insert(name.clone(), ty.clone());
                }
                if let Some(bindings) = file.func_bindings.get(name) {
                    result.func_bindings.insert(name.clone(), bindings.clone());
                }
            }
        }
        Ok(result)
    }
}
