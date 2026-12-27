use crate::desktop::text;
use loom_render::{
    Frame,
    drawing::Ink,
    list::TextLine,
    page_text::{
        field_display::{FieldInks, FieldPaint},
        field_geometry::{FieldBytes, FieldLayout, Line, Placement, ShapedField},
    },
    runtime::{Align, DisplayLayer, Op, PageLayout},
};
use std::ops::{Range, RangeInclusive};

struct Shape<'a>(&'a [TextLine]);

impl ShapedField for Shape<'_> {
    fn glyph_x(&self, line: usize, byte: usize) -> f64 {
        let row = self.0[line];
        text::loom_text_x(row.block, row.line, byte as u32).into()
    }

    fn extents(&self, line: usize, bytes: Range<usize>, mut emit: impl FnMut(RangeInclusive<f64>)) {
        let row = self.0[line];
        let (start, end) = (bytes.start as u32, bytes.end as u32);
        for i in 0..text::loom_text_extents(row.block, row.line, start, end) {
            let edge = |right| {
                f64::from(text::loom_text_extent_edge(
                    row.block, row.line, start, end, i, right,
                ))
            };
            emit(edge(false)..=edge(true));
        }
    }
}

pub(super) fn paint(
    layout: &PageLayout,
    layer: &DisplayLayer,
    area: Frame,
    glyphs: Op,
    rows: &[TextLine],
) -> Option<Vec<Op>> {
    let active = layout.active_field(layer.instance)?;
    let rows = if layout.layout.tree.n(layer.element).kind == loom_render::Kind::TokenField {
        &rows[rows.partition_point(|row| row.tint.is_some())..]
    } else {
        rows
    };
    let first = rows.first()?;
    let Op::Text { color, align, .. } = glyphs else {
        return None;
    };
    let lines: Vec<_> = rows
        .iter()
        .map(|row| {
            let left = text::loom_text_byte(row.block, row.line, -f32::MAX) as usize;
            let right = text::loom_text_byte(row.block, row.line, f32::MAX) as usize;
            Line {
                start: left.min(right),
                end: left.max(right),
                lead: f64::from(row.x) - area.x,
                baseline: row.baseline.into(),
            }
        })
        .collect();
    let hint = active.prefix == 0 && active.edit.text().is_empty();
    let field = FieldLayout {
        edit: &active.edit,
        bytes: FieldBytes::Plain {
            prefix: active.prefix,
        },
        shape: &Shape(rows),
        lines: &lines,
        placement: Placement {
            area,
            clip: area,
            left: area.x,
            top: 0.,
            hang: 0.,
            text_width: area.width,
            overflow: 0.,
        },
        ascent: text::loom_text_ascent(first.block).into(),
        descent: text::loom_text_descent(first.block).into(),
        hint_at_end: hint && align == Align::End,
        wraps: active.edit.multiline,
        spot: None,
    };
    let mut inks = FieldInks::from_theme(&layout.theme, Ink::NONE, Ink::NONE);
    inks.foreground = color;
    if let Some(caret) = active.caret {
        inks.caret = caret;
    }
    let mut ops = Vec::new();
    let mut blink = active.blink;
    FieldPaint {
        active: Some((&active.edit, &mut blink)),
        drop: None,
        key_window: active.key_window,
        time: layout.field_time().unwrap_or(0.),
        inks: &inks,
    }
    .paint(&field, &[glyphs], &mut ops);
    Some(ops)
}
