use super::box_model::Size;
use super::engine::{Layout, Measurer, TextAnswer};
use super::style::{Input, LayoutStyle, flag};
use super::tree::{Kind, NIL, ParentChange, Tree};
use crate::identity::InstanceId;
use crate::model::Value;
use crate::session::{EvaluatedProperty, Instance, Session};
use crate::values::{Error, Result, Values};
use std::collections::HashMap;
use std::hash::{Hash, Hasher};

const TEXT: u16 = 0;
const VALUE: u16 = 30;
const LINE_LIMIT: u16 = 27;
const IMAGE: u16 = 29;
const ELASTIC: u16 = 225;
const BINDING: u16 = 37;
const STEPS: u16 = 65;
const SPANS: u16 = 125;
const MAX_SPANS: usize = 512;
const PAINT_ONLY: [u64; 5] = [
    0x6dcffc39c0fe0000,
    0xc03e6001fffffff1,
    0x27ff6fbfe33c0787,
    0xea8ffffe7e377fc6,
    0x33bf7e5d8c,
];

pub fn affects_layout(key: u16) -> bool {
    PAINT_ONLY
        .get(key as usize / 64)
        .is_none_or(|word| word >> (key % 64) & 1 == 0)
}

fn input<'a>(values: Values<'a>, value: Value) -> Result<Input<'a>> {
    Ok(match value {
        Value::Null => Input::Null,
        Value::Bool(v) => Input::Bool(v),
        Value::Int(v) => Input::Int(v),
        Value::Double(v) => Input::Double(v),
        Value::String(id) => Input::Text(values.string(id)?),
        other => Input::Aggregate {
            empty: !values.truth(other)?,
        },
    })
}

#[derive(Clone, Copy)]
struct Bound {
    identity: InstanceId,
    instance: u32,
    content: u64,
}

pub struct TextItem<'a> {
    pub text: &'a str,
    pub line_limit: i64,
    pub instance: u32,
}

pub trait TextHost {
    fn text(&mut self, item: TextItem<'_>, max_width: f64) -> TextAnswer;
    fn image(&mut self, name: &str) -> Size;
}

pub struct PageLayout {
    pub layout: Layout,
    root: u32,
    bound: Vec<Bound>,
    elements: Vec<u32>,
    by_identity: HashMap<InstanceId, u32>,
    first_child: Vec<u32>,
    next_sibling: Vec<u32>,
    last_child: Vec<u32>,
    children: Vec<u32>,
    removed: Vec<u32>,
    revision: u64,
    viewport: Size,
}

impl Default for PageLayout {
    fn default() -> Self {
        Self {
            layout: Layout::default(),
            root: NIL,
            bound: Vec::new(),
            elements: Vec::new(),
            by_identity: HashMap::new(),
            first_child: Vec::new(),
            next_sibling: Vec::new(),
            last_child: Vec::new(),
            children: Vec::new(),
            removed: Vec::new(),
            revision: 0,
            viewport: Size::default(),
        }
    }
}

struct Described {
    style: LayoutStyle,
    content: u64,
    value: f64,
    elastic: bool,
}

fn describe(values: Values<'_>, kind: Kind, props: &[EvaluatedProperty]) -> Result<Described> {
    let mut style = LayoutStyle::default();
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    let mut value = 0.0;
    let mut elastic = false;
    for prop in props.iter().filter(|p| p.action.is_none()) {
        let v = input(values, prop.value)?;
        match prop.key {
            VALUE => value = v.double().unwrap_or(0.0),
            BINDING => {
                value = v.double().unwrap_or(0.0);
                if matches!(kind, Kind::Text | Kind::TextField) {
                    values.text(prop.value)?.hash(&mut hasher);
                }
            }
            ELASTIC => elastic = v.truthy(),
            38..=40 | 290 => {}
            STEPS if matches!(kind, Kind::Segments | Kind::StepSlider) => {
                let (count, titled) = steps(values, prop.value)?;
                style.leaf.width = count as f64;
                style.set_flag(flag::TITLED, titled);
            }
            _ if style.apply(prop.key, v) || !affects_layout(prop.key) => {}
            _ => {
                prop.key.hash(&mut hasher);
                hash_value(values, prop.value, &mut hasher, 0)?;
            }
        }
    }
    Ok(Described {
        style: style.derived(),
        content: hasher.finish(),
        value,
        elastic,
    })
}

fn steps(values: Values<'_>, value: Value) -> Result<(usize, bool)> {
    let Value::List(range) = value else {
        return Ok((0, false));
    };
    let items = values.list(range)?;
    let mut titled = false;
    for &item in items {
        titled |= match item {
            Value::Record(id) => {
                let mut found = false;
                for &key in values.record(id)?.0 {
                    found |= values.string(key)? == "title";
                }
                found
            }
            _ => true,
        };
    }
    Ok((items.len(), titled))
}

fn hash_value(values: Values<'_>, value: Value, into: &mut impl Hasher, depth: usize) -> Result<()> {
    if depth > 128 {
        return Err(Error::Limit("value depth"));
    }
    std::mem::discriminant(&value).hash(into);
    match value {
        Value::Null => {}
        Value::Bool(v) => v.hash(into),
        Value::Int(v) => v.hash(into),
        Value::Double(v) => v.to_bits().hash(into),
        Value::String(id) => values.string(id)?.hash(into),
        Value::List(range) => {
            range.count.hash(into);
            for &item in values.list(range)? {
                hash_value(values, item, into, depth + 1)?;
            }
        }
        Value::Record(id) => {
            let (keys, items) = values.record(id)?;
            keys.len().hash(into);
            for (&key, &item) in keys.iter().zip(items) {
                values.string(key)?.hash(into);
                hash_value(values, item, into, depth + 1)?;
            }
        }
        Value::Spans(id) => {
            let spans = values.spans(id)?;
            values.string(spans.text)?.hash(into);
            spans.runs.len().hash(into);
            for run in spans.runs {
                (run.location, run.length).hash(into);
                hash_value(values, run.attributes, into, depth + 1)?;
            }
        }
    }
    Ok(())
}

fn plain_text(values: Values<'_>, value: Value) -> Result<String> {
    let items = match value {
        Value::Spans(id) => return Ok(values.string(values.spans(id)?.text)?.to_owned()),
        Value::List(range) => values.list(range)?,
        _ => return Ok(String::new()),
    };
    let mut out = String::new();
    for &item in items.iter().take(MAX_SPANS) {
        let text = match item {
            Value::Record(id) => {
                let (keys, fields) = values.record(id)?;
                let mut found = Value::Null;
                for (&key, &field) in keys.iter().zip(fields) {
                    if values.string(key)? == "text" {
                        found = field;
                    }
                }
                found
            }
            other => other,
        };
        out += &values.text(text)?;
        if out.len() > crate::values::STRING_BYTES {
            return Err(Error::Limit("span text"));
        }
    }
    Ok(out)
}

fn last(props: &[EvaluatedProperty], keys: &[u16]) -> Option<Value> {
    props
        .iter()
        .rev()
        .find(|p| p.action.is_none() && keys.contains(&p.key))
        .map(|p| p.value)
}

impl PageLayout {
    pub fn root(&self) -> u32 {
        self.root
    }

    pub fn element(&self, instance: usize) -> Option<u32> {
        self.elements.get(instance).copied()
    }

    pub fn sync(&mut self, session: &Session<'_>) -> Result<()> {
        if self.revision == session.revision() {
            return Ok(());
        }
        let instances = session.instances();
        let same = self.elements.len() == instances.len()
            && self
                .elements
                .iter()
                .zip(instances)
                .all(|(&e, i)| self.bound[e as usize].identity == i.identity);
        if instances.iter().any(|i| Kind::from_code(i.kind).is_none()) {
            return Err(Error::Unsupported("element kind"));
        }
        self.layout.tree.begin_marks();
        if !same {
            self.adopt(instances);
        }
        for index in 0..instances.len() {
            self.refresh(session, index)?;
        }
        if !same {
            self.connect(instances);
        }
        self.layout.tree.end_marks();
        self.revision = session.revision();
        Ok(())
    }

    fn adopt(&mut self, instances: &[Instance]) {
        let fresh = u32::MAX;
        for &e in &self.elements {
            self.bound[e as usize].instance = fresh;
        }
        let old = std::mem::take(&mut self.elements);
        self.elements.reserve(instances.len());
        for (index, instance) in instances.iter().enumerate() {
            let e = match self.by_identity.get(&instance.identity) {
                Some(&e) => e,
                None => {
                    let kind = Kind::from_code(instance.kind).unwrap_or(Kind::Group);
                    let e = self.layout.tree.create(kind, LayoutStyle::default());
                    let bound = Bound {
                        identity: instance.identity,
                        instance: 0,
                        content: 0,
                    };
                    if e as usize == self.bound.len() {
                        self.bound.push(bound);
                    } else {
                        self.bound[e as usize] = bound;
                    }
                    self.by_identity.insert(instance.identity, e);
                    e
                }
            };
            self.bound[e as usize].instance = index as u32;
            self.elements.push(e);
        }
        self.removed.clear();
        for e in old {
            if self.bound[e as usize].instance == fresh {
                self.by_identity.remove(&self.bound[e as usize].identity);
                self.removed.push(e);
            }
        }
    }

    fn refresh(&mut self, session: &Session<'_>, index: usize) -> Result<()> {
        let e = self.elements[index];
        let instance = &session.instances()[index];
        let props = instance
            .properties
            .slice(session.properties())
            .ok_or(Error::InvalidReference)?;
        let tree = &mut self.layout.tree;
        let kind = tree.n(e).kind;
        let next = describe(session.values(), kind, props)?;
        let old = tree.style(e);
        let restyled = *old != next.style;
        let rewritten = self.bound[e as usize].content != next.content;
        let mut layout = restyled || rewritten;
        let mut change = ParentChange::None;
        if restyled {
            let vertical = tree.host_kind(e) == Some(Kind::VStack);
            change = old.parent_change(&next.style, vertical);
            tree.set_style(e, next.style);
        }
        if kind == Kind::HScroll || kind == Kind::Scroll {
            let pager = tree.is_pager(e);
            let scroll = tree.own_scroll(e);
            layout |= pager && scroll.value != next.value;
            scroll.value = next.value;
            scroll.elastic = next.elastic;
        }
        self.bound[e as usize].content = next.content;
        if layout {
            if change == ParentChange::Visibility {
                tree.forget_laid(e);
            }
            tree.mark(e, true, change);
        }
        Ok(())
    }

    fn connect(&mut self, instances: &[Instance]) {
        let count = instances.len();
        for list in [
            &mut self.first_child,
            &mut self.last_child,
            &mut self.next_sibling,
        ] {
            list.clear();
            list.resize(count, NIL);
        }
        for (index, instance) in instances.iter().enumerate() {
            let Some(parent) = instance.parent else {
                self.root = self.elements[index];
                continue;
            };
            let parent = parent as usize;
            match self.last_child[parent] {
                NIL => self.first_child[parent] = index as u32,
                before => self.next_sibling[before as usize] = index as u32,
            }
            self.last_child[parent] = index as u32;
        }
        for index in 0..count {
            self.children.clear();
            let mut child = self.first_child[index];
            while child != NIL {
                self.children.push(self.elements[child as usize]);
                child = self.next_sibling[child as usize];
            }
            let e = self.elements[index];
            if self.layout.tree.children(e) != self.children.as_slice() {
                self.layout.tree.set_children(e, &self.children);
                self.layout.tree.forget_laid(e);
                self.layout.tree.mark(e, true, ParentChange::None);
            }
        }
        for e in self.removed.drain(..) {
            self.layout.tree.remove(e);
        }
        self.layout.tree.recycle();
    }

    pub fn layout<H: TextHost>(
        &mut self,
        session: &Session<'_>,
        host: &mut H,
        viewport: Size,
    ) -> Result<()> {
        self.sync(session)?;
        if self.root == NIL {
            return Err(Error::InvalidReference);
        }
        let mut measure = PageMeasurer {
            session,
            bound: &self.bound,
            host,
            failure: None,
        };
        self.layout.layout(&mut measure, self.root, viewport);
        self.viewport = viewport;
        match measure.failure {
            Some(error) => Err(error),
            None => Ok(()),
        }
    }
}

struct PageMeasurer<'a, 'd, H> {
    session: &'a Session<'d>,
    bound: &'a [Bound],
    host: &'a mut H,
    failure: Option<Error>,
}

impl<H: TextHost> PageMeasurer<'_, '_, H> {
    fn properties(&self, e: u32) -> (u32, &[EvaluatedProperty]) {
        let index = self.bound[e as usize].instance;
        let props = self
            .session
            .instances()
            .get(index as usize)
            .and_then(|i| i.properties.slice(self.session.properties()));
        (index, props.unwrap_or_default())
    }

    fn answer(&mut self, e: u32, max_width: f64) -> Result<TextAnswer> {
        let (instance, props) = self.properties(e);
        let values = self.session.values();
        let line_limit = last(props, &[LINE_LIMIT]).and_then(|v| values.integer(v));
        let spans = last(props, &[SPANS]).filter(|v| !matches!(v, Value::Null));
        let text = match (spans, last(props, &[TEXT, BINDING])) {
            (Some(spans), _) => plain_text(values, spans)?,
            (None, Some(text)) => values.text(text)?,
            (None, None) => String::new(),
        };
        Ok(self.host.text(
            TextItem {
                text: &text,
                line_limit: line_limit.unwrap_or(0),
                instance,
            },
            max_width,
        ))
    }
}

impl<H: TextHost> Measurer for PageMeasurer<'_, '_, H> {
    fn text(&mut self, _: &Tree, e: u32, max_width: f64) -> TextAnswer {
        self.answer(e, max_width).unwrap_or_else(|error| {
            self.failure.get_or_insert(error);
            TextAnswer {
                size: Size::default(),
                reusable: false,
            }
        })
    }

    fn image(&mut self, _: &Tree, e: u32) -> Size {
        let (_, props) = self.properties(e);
        let name = last(props, &[IMAGE]).map(|v| self.session.values().text(v));
        match name.transpose() {
            Ok(name) => self.host.image(name.as_deref().unwrap_or("")),
            Err(error) => {
                self.failure.get_or_insert(error);
                Size::default()
            }
        }
    }
}
