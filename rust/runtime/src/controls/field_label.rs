use super::field_style::{FieldHost, FieldStyle};
use crate::display::{Display, DisplayLayer, Op, Rgba};
use crate::layout::{
    box_model::Size,
    page::PageLayout,
    style::{Align, flag},
    text::LineGrid,
    tree::{Kind, NIL, bit},
};
use crate::model::{Frame, Value};
use crate::session::Session;
use crate::values::{Error, Result};

const LINE_LIMIT: u16 = 27;
const PLACEHOLDER: u16 = 33;
const DISABLED: u16 = 58;
const SECURE: u16 = 63;
const PLACEHOLDER_LINES: u16 = 151;
const PREFIX: u16 = 166;
const SUFFIX: u16 = 175;
const SECRET_FIELD: u16 = 241;
const SECRET_TEXT: u16 = 244;

fn affix(text: &str, multiple_lines: bool) -> std::borrow::Cow<'_, str> {
    if !multiple_lines && text.contains('\n') {
        text.replace("\r\n", " ").replace('\n', " ").into()
    } else {
        text.into()
    }
}

#[derive(Clone, Copy)]
pub struct FieldLines {
    search: bool,
    multiline: bool,
    placeholder_limit: Option<i64>,
}

impl FieldLines {
    pub fn text_field(self) -> bool {
        !self.search
    }

    pub fn width(self, available: f64) -> f64 {
        if self.wraps() {
            available.max(1.)
        } else {
            f64::INFINITY
        }
    }

    pub fn wraps(self) -> bool {
        self.multiline || self.placeholder_limit.is_some()
    }

    pub fn limit(self) -> usize {
        match self.placeholder_limit {
            Some(n) if n > 0 => n as usize,
            _ if self.wraps() => usize::MAX,
            _ => 1,
        }
    }

    pub fn grid(ascent: f64, descent: f64) -> LineGrid {
        let baseline = ascent.round();
        LineGrid::field_line(baseline + descent.round(), baseline)
    }

    pub fn top(self, frame: Frame, block_height: f64, descent: f64) -> f64 {
        let rounding = descent.ceil() - descent.round();
        let local = Frame { y: 0., ..frame };
        frame.y
            + super::field_geometry::field_top(
                local,
                block_height,
                rounding,
                self.multiline,
                5.,
                0.,
            )
    }
}

pub struct FieldLabel {
    pub lines: Option<FieldLines>,
    pub text: String,
    pub frame: Frame,
    pub color: Rgba,
    pub align: Align,
}

impl FieldLabel {
    fn clip(&self) -> Frame {
        if !self.lines.is_some_and(|lines| lines.multiline) {
            return self.frame;
        }
        let inset = 5_f64.min(self.frame.height / 2.);
        Frame {
            y: self.frame.y + inset,
            height: self.frame.height - 2. * inset,
            ..self.frame
        }
    }

    pub fn read(
        layout: &PageLayout,
        session: &Session<'_>,
        layer: &DisplayLayer,
    ) -> Result<Option<Self>> {
        let node = layout
            .layout
            .tree
            .nodes
            .get(layer.element as usize)
            .ok_or(Error::InvalidReference)?;
        let search = node.kind == Kind::SearchField;
        if !search && node.kind != Kind::TextField {
            return Ok(None);
        }
        let instance = session
            .instances()
            .get(layer.instance as usize)
            .ok_or(Error::InvalidReference)?;
        if layout.element(layer.instance as usize) != Some(layer.element) {
            return Err(Error::InvalidReference);
        }
        let props = instance
            .properties
            .slice(session.properties())
            .ok_or(Error::InvalidReference)?;
        let values = session.values();
        let get = |key| {
            props
                .iter()
                .rev()
                .find(|p| p.key == key && p.action.is_none())
                .map_or(Value::Null, |p| p.value)
        };
        let host_field = match get(SECRET_FIELD) {
            Value::String(id) => !values.string(id)?.is_empty(),
            Value::Null | Value::Bool(false) => false,
            _ => return Ok(None),
        };
        if (!host_field && values.truth(get(SECURE))?) || values.truth(get(SECRET_TEXT))? {
            return Ok(None);
        }
        let text = |key| match get(key) {
            Value::String(id) => values.string(id),
            _ => Ok(""),
        };
        let bound = if host_field {
            String::new()
        } else {
            layout.content(session, layer.instance)?.0
        };
        let limit = values.integer(get(LINE_LIMIT)).unwrap_or(1);
        let affixes = !search && !host_field;
        let prefix = affix(if affixes { text(PREFIX)? } else { "" }, limit > 1);
        let hint = prefix.is_empty() && bound.is_empty();
        let mut label = if hint {
            text(PLACEHOLDER)?.to_owned()
        } else {
            let mut label = prefix.into_owned();
            label.push_str(&bound);
            if affixes {
                label.push_str(&affix(text(SUFFIX)?, limit > 1));
            }
            label
        };
        if label.is_empty() {
            if !search {
                return Ok(None);
            }
            label.push('\u{200b}');
        }
        let paint = layout.paint(layer.element);
        let rtl = layout.layout.tree.n(layer.element).has(bit::RTL);
        let padding = layout.layout.tree.style(layer.element).padding;
        let style = FieldStyle {
            kind: node.kind,
            rtl,
            align: paint.align,
            line_limit: limit,
            placeholder_lines: values.integer(get(PLACEHOLDER_LINES)).unwrap_or(1),
            has_placeholder: hint,
            leading_padding: padding.leading,
        };
        let mut area = style.plain_area(
            Size {
                width: layer.frame.width,
                height: layer.frame.height,
            },
            FieldHost {
                text_field_inset: 8.,
                hosts_text_fields: false,
                aligns_by_writing_direction: false,
            },
        );
        let mut align = if limit > 1 || rtl && paint.align == Align::End {
            paint.align
        } else {
            Align::Start
        };
        if search {
            let bare = layout
                .layout
                .tree
                .style(layer.element)
                .has(flag::BARE_SEARCH);
            if bare && hint {
                return Ok(None);
            }
            let frames = super::search::Layout {
                size: super::Point {
                    x: layer.frame.width,
                    y: layer.frame.height,
                },
                clear_size: super::Point { x: 16., y: 16. },
                left: !hint,
                bare_insets: bare.then_some((padding.leading, padding.trailing)),
                ..Default::default()
            };
            (area, align) = frames.label_area(hint, rtl);
        }
        let mut color = if hint {
            layout.theme.color(paint.tint, "secondary")
        } else {
            let mut foreground = paint.foreground;
            let mut parent = node.parent;
            while foreground.is_none() && parent != NIL {
                foreground = layout.paint(parent).foreground;
                parent = layout.layout.tree.n(parent).parent;
            }
            layout.theme.color(foreground, "text")
        };
        if !search && !hint && values.truth(get(DISABLED))? {
            color[3] *= 0.5;
        }
        Ok(Some(Self {
            lines: Some(FieldLines {
                search,
                multiline: !search && limit > 1,
                placeholder_limit: if !search && hint && style.placeholder_lines != 1 {
                    Some(style.placeholder_lines)
                } else if !search && hint && limit > 1 {
                    Some(limit)
                } else {
                    None
                },
            }),
            text: label,
            color,
            frame: Frame {
                x: layer.frame.x + area.x,
                y: layer.frame.y + area.y,
                ..area
            },
            align,
        }))
    }
}

impl Display {
    pub fn append_field_labels(
        &mut self,
        layout: &PageLayout,
        session: &Session<'_>,
    ) -> Result<()> {
        if !self.is_complete() {
            return Err(Error::Limit("display layers"));
        }
        let mut end = self.ops.len();
        for layer in self.layers.iter().rev() {
            let start = layer.ops as usize;
            if start > end {
                return Err(Error::InvalidReference);
            }
            end = start;
        }
        if end != 0 {
            return Err(Error::InvalidReference);
        }
        let mut additions = Vec::new();
        for (i, layer) in self.layers.iter().enumerate() {
            if layer.opacity > 0.
                && !self.ops(i).iter().any(|op| matches!(op, Op::Text { .. }))
                && let Some(label) = FieldLabel::read(layout, session, layer)?
            {
                additions.push((
                    i,
                    Op::Text {
                        frame: label.clip(),
                        color: label.color,
                        align: label.align,
                    },
                ));
            }
        }
        if additions.is_empty() {
            return Ok(());
        }
        let count = self
            .ops
            .len()
            .checked_add(additions.len())
            .ok_or(Error::Limit("field ops"))?;
        u32::try_from(count).map_err(|_| Error::Limit("field ops"))?;
        let mut write = count;
        let mut end = self.ops.len();
        self.ops.resize(count, additions[0].1);
        for (i, layer) in self.layers.iter_mut().enumerate().rev() {
            if additions.last().is_some_and(|(at, _)| *at == i) {
                write -= 1;
                self.ops[write] = additions.pop().unwrap().1;
            }
            let start = layer.ops as usize;
            write -= end - start;
            self.ops.copy_within(start..end, write);
            layer.ops = write as u32;
            end = start;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_wrapped_labels_break_at_the_available_width() {
        let mut lines = FieldLines {
            search: true,
            multiline: false,
            placeholder_limit: None,
        };
        assert_eq!(lines.width(176.), f64::INFINITY);
        lines.search = false;
        assert_eq!(lines.width(176.), f64::INFINITY);
        lines.placeholder_limit = Some(2);
        assert_eq!(lines.width(176.), 176.);
        lines.placeholder_limit = None;
        lines.multiline = true;
        assert_eq!(lines.width(0.), 1.);
    }

    #[test]
    fn field_lines_round_baseline_and_descent_individually() {
        let grid = FieldLines::grid(14.502, 3.164);
        assert_eq!(grid.baseline(0), 15.);
        assert_eq!(grid.advance(), 18.);
        let frame = Frame {
            y: 30.,
            height: 28.,
            ..Default::default()
        };
        let mut lines = FieldLines {
            search: false,
            multiline: false,
            placeholder_limit: None,
        };
        assert_eq!(lines.top(frame, grid.advance(), 3.164), 34.5);
        assert_eq!(lines.limit(), 1);
        lines.multiline = true;
        assert_eq!(lines.top(frame, grid.advance() * 2., 3.164), 35.);
        assert_eq!(lines.limit(), usize::MAX);
        lines.placeholder_limit = Some(2);
        assert_eq!(lines.limit(), 2);
    }
}
