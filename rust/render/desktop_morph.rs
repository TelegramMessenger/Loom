use super::{
    Error, TableRange,
    resources::{Paragraphs, ShapedText, TextPiece},
};
use crate::desktop::text;
use loom_render::{
    Frame,
    drawing::TextMorph,
    list::TextLine,
    page_text::{TextOutput, TextRequest},
    text::Value,
};
use std::collections::HashMap;

#[derive(Default)]
pub(super) struct Labels {
    session: u64,
    previous: HashMap<u64, Label>,
    current: HashMap<u64, Label>,
    pieces: Vec<TextPiece>,
}

struct Label {
    source: Option<Run>,
    target: Run,
}

struct Run {
    value: String,
    block: ShapedText,
    lines: Vec<TextLine>,
    ranges: Vec<TableRange>,
    frame: Frame,
    local: Frame,
    color: u32,
}

struct Glyph {
    bytes: TableRange,
    line: usize,
    x: f64,
    y: f64,
    width: f64,
    center_y: f64,
    piece: TextPiece,
}

impl Run {
    fn glyphs(&self) -> Result<Vec<Glyph>, Error> {
        let id = self.block.handle();
        let center_y =
            (f64::from(text::loom_text_descent(id)) - f64::from(text::loom_text_ascent(id))) * 0.5;
        let mut result = Vec::new();
        for &bytes in &self.ranges {
            let piece = self.block.piece(bytes, false)?;
            let Some(source) = piece.first_line() else {
                continue;
            };
            let line = source as usize;
            let pass = self.lines.get(line).ok_or(Error::Index)?;
            let extent =
                text::loom_text_extent(id, line as u32, bytes.start, bytes.start + bytes.count);
            let x = f64::from(pass.x) + f64::from(extent.left);
            let y = f64::from(pass.baseline);
            let width = f64::from(extent.right) - f64::from(extent.left);
            result.push(Glyph {
                bytes,
                line,
                x,
                y,
                width,
                center_y: y + center_y,
                piece,
            });
        }
        Ok(result)
    }

    fn bytes(glyphs: &[Glyph]) -> Vec<std::ops::Range<usize>> {
        glyphs
            .iter()
            .map(|g| g.bytes.start as usize..(g.bytes.start + g.bytes.count) as usize)
            .collect()
    }
}

impl Glyph {
    fn draw(
        &self,
        run: &Run,
        output: &mut TextOutput<'_>,
        dx: f64,
        dy: f64,
        scale: f64,
        opacity: f64,
    ) -> Result<(), Error> {
        if opacity <= 0. {
            return Ok(());
        }
        let cx = self.x + self.width * 0.5;
        for pass in self.piece.lines(&run.lines) {
            let mut line = pass?;
            line.x = (cx + dx + (f64::from(line.x) - cx) * scale) as f32;
            line.baseline =
                (self.center_y + dy + (f64::from(line.baseline) - self.center_y) * scale) as f32;
            line.scale *= scale as f32;
            line.opacity *= opacity as f32;
            output.line(line)?;
        }
        Ok(())
    }
}

impl Labels {
    pub(super) fn begin(&mut self, session: u64) {
        self.previous.clear();
        if self.session == session {
            std::mem::swap(&mut self.current, &mut self.previous);
        }
        self.current.clear();
        self.pieces.clear();
        self.session = session;
    }

    pub(super) fn finish(&mut self) {
        self.previous.clear();
    }

    pub(super) fn tracked(request: &TextRequest<'_>) -> bool {
        let transition = request
            .properties
            .iter()
            .rev()
            .find(|p| p.key == 149 && p.action.is_none());
        request.text.len() <= 4800
            && matches!(transition.map(|p|p.value),Some(Value::String(id)) if request.values.string(id)==Ok("textMorph"))
    }

    pub(super) fn prepare(
        &mut self,
        cache: &mut Paragraphs,
        request: &TextRequest<'_>,
        frame: Frame,
        local: Frame,
        sample: Option<TextMorph>,
        block: ShapedText,
        output: &mut TextOutput<'_>,
    ) -> Result<(), Error> {
        let face = super::face(request)?;
        let mut ranges = Vec::new();
        let mut chars = request.text.char_indices();
        let mut offset = 0;
        for cluster in cache.clusters(&request.text, face, 0., true)?.iter() {
            let start = offset;
            let mut units = 0;
            while units < cluster.length {
                let (byte, ch) = chars.next().ok_or(Error::Index)?;
                units += ch.len_utf16() as u32;
                offset = byte + ch.len_utf8();
            }
            if !request.text[start..offset].trim().is_empty() {
                ranges.push(TableRange {
                    start: start as u32,
                    count: (offset - start) as u32,
                });
            }
        }
        let key = request.identity.0;
        let target = Run {
            value: request.text.clone(),
            frame,
            local,
            lines: output.take_lines(),
            block,
            ranges,
            color: face.color,
        };
        let source = self.previous.remove(&key).and_then(|last| {
            if sample.is_none() {
                None
            } else if last.target.value != target.value {
                Some(last.target)
            } else {
                last.source
            }
        });
        if let (Some(old), Some(timing)) = (&source, sample)
            && !old.ranges.is_empty()
            && !target.ranges.is_empty()
        {
            self.draw(old, &target, timing, output)?;
        } else {
            for &line in &target.lines {
                output.line(line)?;
            }
        }
        self.current.insert(key, Label { source, target });
        Ok(())
    }

    fn draw(
        &mut self,
        old: &Run,
        new: &Run,
        timing: TextMorph,
        output: &mut TextOutput<'_>,
    ) -> Result<(), Error> {
        let lines = old.lines.len().max(new.lines.len());
        let mut sx = new.frame.x - old.frame.x;
        let mut sy = new.frame.y - old.frame.y;
        let dx = old.local.x - new.local.x;
        let dy = old.local.y - new.local.y;
        if dx.abs() <= old.local.width.max(new.local.width)
            && dy.abs() <= old.local.height.max(new.local.height)
        {
            sx += dx;
            sy += dy;
        }
        if old.block.truncated || new.block.truncated || old.ranges.len() + new.ranges.len() > 600 {
            for (run, entering) in [(old, false), (new, true)] {
                for (index, mut line) in run.lines.iter().copied().enumerate() {
                    let pose = timing.band(entering, index, lines);
                    if pose.opacity <= 0. {
                        continue;
                    }
                    if !entering {
                        line.x += sx as f32;
                        line.baseline += sy as f32;
                    }
                    line.baseline += pose.y as f32;
                    line.opacity *= pose.opacity as f32;
                    output.line(line)?;
                }
            }
            return Ok(());
        }
        let a = old.glyphs()?;
        let b = new.glyphs()?;
        let hits = loom_render::text_pairs::pairs(
            &old.value,
            &Run::bytes(&a),
            &new.value,
            &Run::bytes(&b),
        );
        let mut taken = vec![false; b.len()];
        for (g, hit) in a.iter().zip(&hits) {
            if hit.is_none() {
                let pose = timing.pose(false, g.line, lines);
                g.draw(old, output, sx, sy + pose.y, pose.scale, pose.opacity)?;
            }
        }
        let t = timing.movement();
        for (g, hit) in a.iter().zip(&hits) {
            let Some(index) = *hit else { continue };
            let h = &b[index];
            taken[index] = true;
            let dx = g.x + sx - h.x;
            let dy = g.y + sy - h.y;
            let ghost = old.color != new.color
                || (g.width - h.width).abs() > 0.01
                || ((g.center_y - g.y) - (h.center_y - h.y)).abs() > 0.01;
            if ghost {
                g.draw(
                    old,
                    output,
                    sx - dx * t,
                    sy - dy * t,
                    1.,
                    1. - timing.crossfade(),
                )?;
            }
            h.draw(
                new,
                output,
                dx * (1. - t),
                dy * (1. - t),
                1.,
                if ghost { timing.crossfade() } else { 1. },
            )?;
        }
        for (g, matched) in b.iter().zip(taken) {
            if !matched {
                let pose = timing.pose(true, g.line, lines);
                g.draw(new, output, 0., pose.y, pose.scale, pose.opacity)?;
            }
        }
        self.pieces.extend(a.into_iter().chain(b).map(|g| g.piece));
        Ok(())
    }
}
