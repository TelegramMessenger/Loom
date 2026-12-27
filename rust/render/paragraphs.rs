use super::{Error, Face, Span, text, valid_face};
use std::collections::HashMap;
use std::fmt::Write;
use std::rc::Rc;
pub use text::LoomTextCluster as Cluster;

const CAPACITY: usize = 1024;
const BYTE_LIMIT: usize = 4 << 20;
const SWIFT_CLUSTER_STRIDE: usize = 32;
const MAX_FAMILY_KEY: usize = 8192;

#[derive(Clone, Copy, Hash, Eq, PartialEq)]
struct Style {
    size: u32,
    weight: u32,
    flags: u32,
    kern: u32,
}

impl Style {
    fn new(face: Face<'_>, kern: f32) -> Self {
        Self {
            size: face.size.to_bits(),
            weight: face.weight.to_bits(),
            flags: face.flags,
            kern: kern.to_bits(),
        }
    }
}

type Entries = HashMap<Rc<str>, Rc<[Cluster]>>;

#[derive(Default)]
struct Generation {
    families: HashMap<Rc<str>, HashMap<Style, Entries>>,
    bytes: usize,
    count: usize,
}

impl Generation {
    fn get(&self, family: &str, style: Style, source: &str) -> Option<(&Rc<str>, &Rc<[Cluster]>)> {
        self.families
            .get(family)?
            .get(&style)?
            .get_key_value(source)
    }

    fn insert(
        &mut self,
        family: &str,
        style: Style,
        source: Rc<str>,
        clusters: Rc<[Cluster]>,
        cost: usize,
    ) {
        if !self.families.contains_key(family) {
            self.families.insert(Rc::from(family), HashMap::new());
        }
        let styles = self.families.get_mut(family).unwrap();
        styles.entry(style).or_default().insert(source, clusters);
        self.count += 1;
        self.bytes += cost;
    }
}

pub struct Paragraphs {
    known: Generation,
    kept: Generation,
    limit: usize,
    scratch: String,
}

impl Default for Paragraphs {
    fn default() -> Self {
        Self {
            known: Generation::default(),
            kept: Generation::default(),
            limit: BYTE_LIMIT,
            scratch: String::new(),
        }
    }
}

impl Paragraphs {
    fn lookup(
        &mut self,
        source: &str,
        face: Face<'_>,
        kern: f32,
        remember: bool,
        make: impl FnOnce() -> Rc<[Cluster]>,
    ) -> Rc<[Cluster]> {
        let style = Style::new(face, kern);
        if let Some((_, hit)) = self.known.get(face.family, style, source) {
            return hit.clone();
        }
        let kept = self.kept.get(face.family, style, source);
        let made = kept.map_or_else(make, |(_, hit)| hit.clone());
        let cost = source.len() + made.len() * SWIFT_CLUSTER_STRIDE;
        if !remember || cost > self.limit || face.family.len() > MAX_FAMILY_KEY {
            return made;
        }
        let key = kept.map_or_else(|| Rc::from(source), |(key, _)| key.clone());
        if self.known.count >= CAPACITY || self.known.bytes > self.limit - cost {
            self.kept = std::mem::take(&mut self.known);
        }
        self.known
            .insert(face.family, style, key, made.clone(), cost);
        made
    }

    fn paragraph(
        &mut self,
        source: &str,
        face: Face<'_>,
        kern: f32,
        remember: bool,
    ) -> Rc<[Cluster]> {
        self.lookup(source, face, kern, remember, || {
            text::batch::shape(source, face, kern)
        })
    }

    pub fn joined(&mut self, source: &str, spans: &[Span<'_>]) -> Result<Rc<[Cluster]>, Error> {
        let first = spans.first().ok_or(Error::Index)?;
        if spans.iter().any(|s| !valid_face(s.face) || !s.kern.is_finite()) {
            return Err(Error::Geometry);
        }
        if source.len() > 1 << 20 {
            return Err(Error::Limit);
        }
        let mut family = std::mem::take(&mut self.scratch);
        family.clear();
        for span in spans {
            let (face, end) = (span.face, span.bytes.start + span.bytes.count - first.bytes.start);
            let _ = write!(
                &mut family,
                "{}\0{end} {:x} {:x}\0",
                face.family,
                face.weight.to_bits(),
                face.flags
            );
        }
        let face = Face { family: &family, ..first.face };
        let result = self.lookup(source, face, first.kern, true, || {
            text::batch::shape_joined(source, spans)
        });
        self.scratch = family;
        Ok(result)
    }

    pub fn clusters(
        &mut self,
        source: &str,
        face: Face<'_>,
        kern: f32,
        remember: bool,
    ) -> Result<Rc<[Cluster]>, Error> {
        if !valid_face(face) || !kern.is_finite() {
            return Err(Error::Geometry);
        }
        if source.len() > 1 << 20 {
            return Err(Error::Limit);
        }
        if source.is_empty() {
            return Ok(Rc::default());
        }
        let mut start = 0;
        let mut location = 0;
        let mut result = Vec::new();
        for (newline, _) in source.match_indices('\n') {
            if newline > start && source.as_bytes()[newline - 1] == b'\r' {
                continue;
            }
            let line = &source[start..newline];
            if !line.is_empty() {
                let clusters = self.paragraph(line, face, kern, remember);
                append(&mut result, &clusters, location);
                location += line.encode_utf16().count() as u32;
            }
            let space = self.paragraph(" ", face, kern, remember);
            result.push(Cluster {
                start: location,
                length: 1,
                advance: space.first().map_or(0., |c| c.advance),
                color: false,
            });
            location += 1;
            start = newline + 1;
        }
        if start == 0 {
            return Ok(self.paragraph(source, face, kern, remember));
        }
        if start < source.len() {
            let last = self.paragraph(&source[start..], face, kern, remember);
            append(&mut result, &last, location);
        }
        Ok(result.into())
    }
}

fn append(result: &mut Vec<Cluster>, line: &[Cluster], offset: u32) {
    result.extend(line.iter().map(|c| Cluster {
        start: c.start + offset,
        ..*c
    }));
}

#[cfg(all(test, feature = "capture"))]
#[path = "paragraph_tests.rs"]
mod tests;
