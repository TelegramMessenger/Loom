use super::{
    Error, TableRange,
    desktop_counter::{property, single},
    resources::{Face, ShapedText, Span, TextPiece},
};
use crate::desktop::text;
use loom_render::{
    drawing::TextRoll,
    list::TextLine,
    motion::RollingDigit,
    page_text::{TextOutput, TextRequest},
    text::Value,
};
use std::collections::HashMap;

#[derive(Default)]
pub(super) struct Rolls {
    session: u64,
    previous: HashMap<u64, Shown>,
    current: HashMap<u64, Shown>,
    pieces: Vec<TextPiece>,
    glyphs: Vec<ShapedText>,
}

struct Shown {
    at: Option<f64>,
    text: String,
    size: [f32; 3],
    is_stopped: bool,
}

impl Rolls {
    pub(super) fn begin(&mut self, session: u64) {
        self.previous.clear();
        if self.session == session {
            std::mem::swap(&mut self.current, &mut self.previous);
        }
        self.current.clear();
        self.session = session;
        self.pieces.clear();
        self.glyphs.clear();
    }

    pub(super) fn finish(&mut self) {
        self.previous.clear();
    }

    fn is_stopped(&mut self, request: &TextRequest<'_>, roll: TextRoll, block: &ShapedText) -> bool {
        let (id, key) = (block.handle(), request.identity.0);
        let size = [
            text::loom_text_line_width(id, 0),
            text::loom_text_ascent(id),
            text::loom_text_descent(id),
        ];
        let is_stopped = self.previous.remove(&key).is_some_and(|old| {
            roll.at.is_some()
                && old.at == roll.at
                && (old.is_stopped || old.text != request.text || old.size != size)
        });
        let text = request.text.to_string();
        self.current.insert(key, Shown { at: roll.at, text, size, is_stopped });
        is_stopped
    }

    pub(super) fn prepare(
        &mut self,
        request: &TextRequest<'_>,
        roll: TextRoll,
        spans: &[Span<'_>],
        block: &ShapedText,
        output: &mut TextOutput<'_>,
    ) -> Result<(), Error> {
        if self.is_stopped(request, roll, block)
            || block.truncated
            || !matches!(property(request, 272), Value::Null)
        {
            return Ok(());
        }
        let &[line] = output.written_lines() else {
            return Ok(());
        };
        let span_at = |byte: usize| {
            let holds = |span: &Span<'_>| (byte as u32).wrapping_sub(span.bytes.start) < span.bytes.count;
            spans.iter().position(holds)
        };
        let is_picture = |byte| span_at(byte).is_some_and(|at| spans[at].attachment.is_some());
        let Some(digits) = RollingDigit::all(&request.text, is_picture, roll.turns) else {
            return Ok(());
        };
        output.take_lines();
        let mut start = 0;
        for end in digits.iter().map(|digit| digit.byte).chain([request.text.len()]) {
            if start < end {
                let still = TableRange { start: start as u32, count: (end - start) as u32 };
                let piece = block.piece(still, false)?;
                for line in piece.lines(&[line]) {
                    output.line(line?)?;
                }
                self.pieces.push(piece);
            }
            start = end + 1;
        }
        let mut known = HashMap::new();
        for digit in digits {
            let at = span_at(digit.byte).ok_or(Error::Index)?;
            let Span { face, kern, .. } = spans[at];
            let metrics = Face { flags: face.flags & !1, ..face }.metrics()?;
            let height = f64::from(metrics.ascent) + f64::from(metrics.descent);
            let from = digit.byte as u32;
            let extent = text::loom_text_extent(block.handle(), 0, from, from + 1);
            let (left, right) = (f64::from(extent.left), f64::from(extent.right));
            let baseline = f64::from(line.baseline);
            let center = [
                f64::from(line.x) + left + (right - left) / 2.,
                baseline - f64::from(metrics.cap_height) / 2.,
            ];
            for (value, pose) in digit.shown(roll.progress) {
                let id = match known.get(&(at, value)) {
                    Some(&id) => id,
                    None => {
                        let glyph = single(&value.to_string(), face, kern)?;
                        let id = glyph.handle();
                        known.insert((at, value), id);
                        self.glyphs.push(glyph);
                        id
                    }
                };
                let width = f64::from(text::loom_text_line_width(id, 0));
                output.line(TextLine {
                    block: id,
                    line: 0,
                    x: (center[0] - width / 2. * pose.scale) as f32,
                    baseline: (center[1]
                        + pose.offset * height
                        + (baseline - center[1]) * pose.scale) as f32,
                    scale: pose.scale as f32,
                    opacity: line.opacity * pose.opacity as f32,
                    tint: line.tint,
                })?;
            }
        }
        output.set_clip(None);
        Ok(())
    }
}
