use super::{
    Error, TableRange,
    resources::{Face, Paragraphs, Row, ShapedText, Span},
};
use crate::desktop::text;
use loom_render::{
    Frame,
    list::TextLine,
    motion::{CounterLine, CounterRoll, segments},
    page_text::{TextOutput, TextRequest},
    text::Value,
};
use std::collections::HashMap;

const CAP_HEIGHT: f64 = 0.7;

#[derive(Default)]
pub(super) struct Counters {
    session: u64,
    previous: HashMap<u64, Counter>,
    current: HashMap<u64, Counter>,
}

struct Counter {
    text: String,
    block: ShapedText,
    look: (u32, u32, u32, u32, String),
    line: Option<CounterLine>,
    roll: Option<CounterRoll>,
    glyphs: HashMap<String, ShapedText>,
}

fn property<'a>(request: &TextRequest<'a>, key: u16) -> Value {
    request
        .properties
        .iter()
        .rev()
        .find(|p| p.key == key && p.action.is_none())
        .map_or(Value::Null, |p| p.value)
}

pub(super) fn is_on(request: &TextRequest<'_>) -> Result<bool, Error> {
    match property(request, 131) {
        Value::String(id) => request.values.string(id).map(|mode| !mode.is_empty()),
        other => request.values.truth(other),
    }
    .map_err(|_| Error::Index)
}

fn single(text: &str, face: Face<'_>, kern: f32) -> Result<ShapedText, Error> {
    let bytes = TableRange {
        start: 0,
        count: u32::try_from(text.len()).map_err(|_| Error::Limit)?,
    };
    let span = Span {
        bytes,
        face,
        gap: 0.,
        kern,
        attachment: None,
    };
    ShapedText::prepare(text, face, &[span], &[Row { bytes, cut: None }])
}

impl Counters {
    pub(super) fn begin(&mut self, session: u64) {
        self.previous.clear();
        if self.session == session {
            std::mem::swap(&mut self.current, &mut self.previous);
        }
        self.current.clear();
        self.session = session;
    }

    pub(super) fn finish(&mut self) {
        self.previous.clear();
    }

    pub(super) fn tracked(request: &TextRequest<'_>) -> Result<bool, Error> {
        Ok(request.text.len() <= 4800 && request.spans == Value::Null && is_on(request)?)
    }

    fn line(
        cache: &mut Paragraphs,
        request: &TextRequest<'_>,
        face: Face<'_>,
        lines: &[TextLine],
        origin: f64,
    ) -> Result<Option<CounterLine>, Error> {
        let [line] = lines else { return Ok(None) };
        let count = match property(request, 132) {
            Value::Null => None,
            other => Some(request.values.text(other).map_err(|_| Error::Index)?),
        };
        let mut chars = request.text.char_indices();
        let mut end = 0;
        let mut breaks = Vec::new();
        for cluster in cache.clusters(&request.text, face, 0., true)?.iter() {
            let mut units = 0;
            while units < cluster.length {
                let (byte, ch) = chars.next().ok_or(Error::Index)?;
                units += ch.len_utf16() as u32;
                end = byte + ch.len_utf8();
            }
            breaks.push(end);
        }
        let found = segments(
            &request.text,
            count.as_deref().unwrap_or(&request.text),
            &breaks,
        );
        let mut at = 0;
        let mut edges = vec![0.];
        for segment in &found {
            at += segment.text.len();
            edges.push(f64::from(text::loom_text_x(line.block, line.line, at as u32)));
        }
        Ok(CounterLine::new(found, edges, origin))
    }

    pub(super) fn prepare(
        &mut self,
        cache: &mut Paragraphs,
        request: &TextRequest<'_>,
        frame: Frame,
        local: Frame,
        time: Option<f64>,
        block: ShapedText,
        output: &mut TextOutput<'_>,
    ) -> Result<(), Error> {
        let face = super::face(request)?;
        let lines = output.take_lines();
        let look = (
            face.size.to_bits(),
            face.weight.to_bits(),
            face.flags,
            face.color,
            face.family.to_owned(),
        );
        let origin = lines
            .first()
            .map_or(0., |line| f64::from(line.x) - frame.x + local.x);
        let key = request.identity.0;
        let next = if block.truncated {
            None
        } else {
            Self::line(cache, request, face, &lines, origin)?
        };
        let (mut roll, mut glyphs) = (None, HashMap::new());
        if let (Some(old), Some(now)) = (self.previous.remove(&key), time)
            && old.look == look
        {
            roll = old.roll.filter(|roll| roll.is_running(now));
            glyphs = old.glyphs;
            if old.text != request.text {
                roll = match (old.line, &next) {
                    (Some(from), Some(to)) => {
                        let mut roll = roll.unwrap_or_else(|| CounterRoll::new(from));
                        let reversed = request
                            .values
                            .truth(property(request, 134))
                            .map_err(|_| Error::Index)?;
                        roll.change(to.clone(), reversed, now);
                        Some(roll)
                    }
                    _ => None,
                };
            }
        }
        if let (Some(roll), Some(now), [line]) = (&roll, time, lines.as_slice()) {
            let kern = request
                .values
                .double(property(request, 271))
                .filter(|kern| kern.is_finite())
                .unwrap_or(0.)
                .clamp(-100., 100.) as f32;
            let id = block.handle();
            let height =
                f64::from(text::loom_text_ascent(id)) + f64::from(text::loom_text_descent(id));
            let mut used = HashMap::new();
            for glyph in roll.glyphs(now) {
                let shaped = match glyphs.remove(glyph.text) {
                    Some(shaped) => used.entry(glyph.text.to_owned()).or_insert(shaped),
                    None => match used.entry(glyph.text.to_owned()) {
                        std::collections::hash_map::Entry::Occupied(known) => known.into_mut(),
                        std::collections::hash_map::Entry::Vacant(place) => {
                            place.insert(single(glyph.text, face, kern)?)
                        }
                    },
                };
                let pose = glyph.pose;
                if pose.opacity <= 0. {
                    continue;
                }
                let left = f64::from(line.x) + glyph.x;
                let baseline = f64::from(line.baseline);
                let center = [
                    left + glyph.advance / 2.,
                    baseline - f64::from(face.size) * CAP_HEIGHT / 2.,
                ];
                output.line(TextLine {
                    block: shaped.handle(),
                    line: 0,
                    x: (center[0] + (left - center[0]) * pose.scale) as f32,
                    baseline: (center[1]
                        + pose.offset * height
                        + (baseline - center[1]) * pose.scale) as f32,
                    scale: pose.scale as f32,
                    opacity: line.opacity * pose.opacity as f32,
                    tint: line.tint,
                })?;
            }
            glyphs = used;
        } else {
            glyphs.clear();
            for line in lines {
                output.line(line)?;
            }
        }
        self.current.insert(
            key,
            Counter {
                text: request.text.clone(),
                block,
                look,
                line: next,
                roll,
                glyphs,
            },
        );
        Ok(())
    }
}
