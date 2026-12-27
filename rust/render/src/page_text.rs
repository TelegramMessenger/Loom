use crate::{
    Frame, TableRange,
    list::{Error, MAX_COMMANDS, Picture, Revision, TextLine},
    runtime::{Align, DisplayLayer, Op, Rgba},
};
use loom_runtime::{
    identity::InstanceId, model::Value, page::Snapshot, session::EvaluatedProperty, values::Values,
};

pub struct TextRequest<'a> {
    pub identity: InstanceId,
    pub instance: u32,
    pub text: String,
    pub spans: Value,
    pub properties: &'a [EvaluatedProperty],
    pub font: crate::page_font::PageFont<'a>,
    pub span_values: Values<'a>,
    pub values: Values<'a>,
    pub inner: Frame,
    pub color: Rgba,
    pub alignment: Align,
    pub natural: bool,
}

impl TextRequest<'_> {
    pub fn origin(&self, text_height: f64) -> [f64; 2] {
        [
            self.inner.x,
            self.inner.y + ((self.inner.height - text_height) * 0.5).round().max(0.),
        ]
    }
}

#[derive(Clone, Copy, Debug)]
pub struct TextBackground {
    pub frame: Frame,
    pub radius: f32,
    pub color: u32,
}

impl TextBackground {
    pub fn valid(self) -> bool {
        crate::list::frame_ok(self.frame) && self.radius.is_finite() && self.radius >= 0.
    }
}

pub struct TextOutput<'a> {
    backgrounds: &'a mut Vec<TextBackground>,
    spoilers: &'a mut Vec<Frame>,
    lines: &'a mut Vec<TextLine>,
    pictures: &'a mut Vec<Picture>,
}

impl TextOutput<'_> {
    pub fn spoiler(&mut self, frame: Frame) -> Result<(), Error> {
        if !crate::list::frame_ok(frame) {
            return Err(Error::Geometry);
        }
        if self.spoilers.len() >= MAX_COMMANDS {
            return Err(Error::Limit);
        }
        self.spoilers.push(frame);
        Ok(())
    }

    pub fn background(&mut self, background: TextBackground) -> Result<(), Error> {
        if !background.valid() { return Err(Error::Geometry); }
        if self.backgrounds.len() >= MAX_COMMANDS { return Err(Error::Limit); }
        self.backgrounds.push(background);
        Ok(())
    }

    pub fn line(&mut self, line: TextLine) -> Result<(), Error> {
        if !line.valid() {
            return Err(Error::Geometry);
        }
        if self.lines.len() >= MAX_COMMANDS {
            return Err(Error::Limit);
        }
        self.lines.push(line);
        Ok(())
    }
    pub fn attachment(&mut self, picture: Picture) -> Result<(), Error> {
        if !picture.valid() {
            return Err(Error::Geometry);
        }
        if self.pictures.len() >= MAX_COMMANDS {
            return Err(Error::Limit);
        }
        self.pictures.push(picture);
        Ok(())
    }
}

#[derive(Clone, Copy)]
struct Entry {
    instance: u32,
    lines: TableRange,
    pictures: TableRange,
    backgrounds: TableRange,
    spoilers: TableRange,
}

#[derive(Default)]
pub struct PageText {
    revision: Option<Revision>,
    backgrounds: Vec<TextBackground>,
    spoilers: Vec<Frame>,
    entries: Vec<Entry>,
    lines: Vec<TextLine>,
    pictures: Vec<Picture>,
}

fn appended(start: usize, end: usize) -> Result<TableRange, Error> {
    if end > MAX_COMMANDS || start > end {
        return Err(Error::Limit);
    }
    Ok(TableRange {
        start: start as u32,
        count: (end - start) as u32,
    })
}

impl PageText {
    pub fn prepare(
        &mut self,
        s: &Snapshot<'_, '_>,
        mut shape: impl FnMut(TextRequest<'_>, &mut TextOutput<'_>) -> Result<(), Error>,
    ) -> Result<bool, Error> {
        self.prepare_layers(s, |_, request, output| shape(request, output))
    }

    pub fn prepare_layers(
        &mut self,
        s: &Snapshot<'_, '_>,
        mut shape: impl FnMut(&DisplayLayer, TextRequest<'_>, &mut TextOutput<'_>) -> Result<(), Error>,
    ) -> Result<bool, Error> {
        let stamp = Revision::from(s);
        if self.revision == Some(stamp) {
            return Ok(false);
        }
        self.revision = None;
        self.entries.clear();
        self.backgrounds.clear();
        self.spoilers.clear();
        self.lines.clear();
        self.pictures.clear();
        crate::scene_content::visit_text(s.display, |layer, op| {
            let Op::Text {
                frame,
                color,
                align,
            } = op
            else {
                return Ok(());
            };
            let item = s
                .session
                .instances()
                .get(layer.instance as usize)
                .ok_or(Error::Index)?;
            if s.layout.element(layer.instance as usize) != Some(layer.element) {
                return Err(Error::Index);
            }
            let props = item
                .properties
                .slice(s.session.properties())
                .ok_or(Error::Index)?;
            if loom_runtime::controls::field_capture::uses_host_text(
                item.kind,
                props,
                s.session.values(),
            )
            .map_err(|_| Error::Resource)?
            {
                let empty = TableRange { start: 0, count: 0 };
                self.entries.push(Entry { instance: layer.instance, lines: empty, pictures: empty, backgrounds: empty, spoilers: empty });
                return Ok(());
            }
            let field =
                loom_runtime::controls::field_label::FieldLabel::read(s.layout, s.session, layer)
                    .map_err(|_| Error::Resource)?;
            let (text, spans, inner) = if let Some(field) = field {
                (field.text, Value::Null, frame)
            } else if s.layout.layout.tree.n(layer.element).kind
                == loom_runtime::layout::tree::Kind::TextField
            {
                return Err(Error::Resource);
            } else {
                let (text, spans) = s
                    .layout
                    .content(s.session, layer.instance)
                    .map_err(|_| Error::Resource)?;
                let padding = s.layout.insets(layer.element);
                (
                    text,
                    spans,
                    Frame {
                        x: frame.x + padding.leading,
                        y: frame.y + padding.top,
                        width: (frame.width - padding.horizontal()).max(0.),
                        height: (frame.height - padding.vertical()).max(0.),
                    },
                )
            };
            let style = props.iter().rev().find(|p| p.key == 67 && p.action.is_none())
                .map_or(Value::Null, |p| p.value);
            let lines = self.lines.len();
            let pictures = self.pictures.len();
            let backgrounds = self.backgrounds.len();
            let spoilers = self.spoilers.len();
            let font = crate::page_font::PageFont::read(s.session, layer.instance)?;
            s.session.values().with_markdown_runs(style, text, spans, |text, spans, span_values| {
                let request = TextRequest {
                    identity: item.identity,
                    instance: layer.instance,
                    text,
                    spans,
                    properties: props,
                    font,
                    span_values,
                    values: s.session.values(),
                    inner,
                    color,
                    alignment: align,
                    natural: s.layout.paint(layer.element).natural,
                };
                shape(
                    layer, request,
                    &mut TextOutput {
                        backgrounds: &mut self.backgrounds,
                        spoilers: &mut self.spoilers,
                        lines: &mut self.lines,
                        pictures: &mut self.pictures,
                    },
                )
            }).map_err(|_| Error::Resource)??;
            self.entries.push(Entry {
                instance: layer.instance,
                lines: appended(lines, self.lines.len())?,
                pictures: appended(pictures, self.pictures.len())?,
                backgrounds: appended(backgrounds, self.backgrounds.len())?,
                spoilers: appended(spoilers, self.spoilers.len())?,
            });
            Ok(())
        })?;
        self.entries.sort_unstable_by_key(|item| item.instance);
        if self.entries.windows(2).any(|pair| pair[0].instance == pair[1].instance) {
            return Err(Error::Index);
        }
        self.revision = Some(stamp);
        Ok(true)
    }
    pub fn revision(&self) -> Option<Revision> {
        self.revision
    }
    fn entry(&self, layer: &DisplayLayer) -> Result<Entry, Error> {
        self.revision.ok_or(Error::Resource)?;
        self.entries
            .binary_search_by_key(&layer.instance, |item| item.instance)
            .map(|n| self.entries[n])
            .map_err(|_| Error::Resource)
    }
    pub fn lines(&self, layer: &DisplayLayer) -> Result<&[TextLine], Error> {
        self.entry(layer)?.lines.slice(&self.lines).ok_or(Error::Index)
    }
    pub fn backgrounds(&self, layer: &DisplayLayer) -> Result<&[TextBackground], Error> {
        self.entry(layer)?.backgrounds.slice(&self.backgrounds).ok_or(Error::Index)
    }
    pub fn spoilers(&self, layer: &DisplayLayer) -> Result<&[Frame], Error> {
        self.entry(layer)?.spoilers.slice(&self.spoilers).ok_or(Error::Index)
    }
    pub fn attachments(&self, layer: &DisplayLayer) -> Result<&[Picture], Error> {
        self.entry(layer)?
            .pictures
            .slice(&self.pictures)
            .ok_or(Error::Index)
    }
}
