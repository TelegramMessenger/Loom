use loom_runtime::{
    controls::step_slider::{self, Geometry, StepSlider},
    layout::{box_model::Size, style::flag, tree::bit},
};

use crate::{
    Frame, Kind,
    list::{BoxShape, Command, DisplayList, Error, MAX_COMMANDS, Quad, TextLine},
    runtime::{Snapshot, packed},
};
use loom_runtime::{display::Step, model::Value};

#[derive(Default)]
pub struct StepFills {
    commands: Vec<Command>,
    quads: Vec<Quad>,
    text: Vec<TextLine>,
}

pub struct Label {
    pub block: u32,
    pub width: f64,
    pub height: f64,
    pub ascent: f64,
}

impl StepFills {
    pub fn list(&self) -> DisplayList<'_> {
        DisplayList {
            commands: &self.commands,
            quads: &self.quads,
            text: &self.text,
            ..Default::default()
        }
    }

    fn pill(&mut self, frame: Frame, color: u32) {
        self.rect(frame, color, (frame.height / 2.) as f32);
    }

    fn rect(&mut self, frame: Frame, color: u32, radius: f32) {
        self.commands.push(Command::Quad(self.quads.len() as u32));
        self.quads.push(Quad {
            shape: BoxShape {
                frame,
                radii: [radius; 4],
                smooth: false,
            },
            color,
            ..Default::default()
        });
    }

    fn label(&mut self, label: Label, x: f64, y: f64, tint: u32) {
        self.commands.push(Command::Text(self.text.len() as u32));
        self.text.push(TextLine {
            block: label.block,
            line: 0,
            x: x as f32,
            baseline: (y + label.ascent) as f32,
            scale: 1.,
            opacity: 1.,
            tint: Some(tint),
        });
    }
    pub fn prepare(
        items: &mut Vec<(u32, Self)>,
        page: &Snapshot<'_, '_>,
        mut line: impl FnMut(&str, f32, f32) -> Result<Label, Error>,
    ) -> Result<(), Error> {
        items.clear();
        let Some(scene) = page.display.drawing() else {
            return Ok(());
        };
        let mut budget = MAX_COMMANDS;
        let values = page.session.values();
        for cmd in &scene.commands {
            let Step::Control {
                kind: Kind::StepSlider,
                frame,
            } = cmd.step
            else {
                continue;
            };
            page.layout
                .layout
                .tree
                .nodes
                .get(cmd.element as usize)
                .ok_or(Error::Index)?;
            let props = page
                .session
                .instances()
                .get(cmd.instance as usize)
                .ok_or(Error::Index)?
                .properties
                .slice(page.session.properties())
                .ok_or(Error::Index)?;
            let prop = |key| {
                props
                    .iter()
                    .rev()
                    .find(|p| p.key == key && p.action.is_none())
                    .map_or(Value::Null, |p| p.value)
            };
            let Value::List(range) = prop(65) else {
                continue;
            };
            let titles = values.list(range).map_err(|_| Error::Index)?;
            budget = budget.checked_sub(titles.len() + 2).ok_or(Error::Limit)?;
            let value = props
                .iter()
                .rev()
                .find(|p| matches!(p.key, 30 | 37) && p.action.is_none())
                .and_then(|p| values.double(p.value))
                .unwrap_or(0.);

            budget = budget
                .checked_sub(titles.len().saturating_mul(2) + 1)
                .ok_or(Error::Limit)?;
            items.push((
                cmd.instance,
                Self::steps(page, cmd.element, frame, prop(65), value, &mut line)?,
            ));
        }
        Ok(())
    }
}
impl StepFills {
    pub(super) fn steps(
        page: &Snapshot<'_, '_>,
        element: u32,
        frame: Frame,
        choices: Value,
        value: f64,
        line: &mut impl FnMut(&str, f32, f32) -> Result<Label, Error>,
    ) -> Result<Self, Error> {
        let mut drawing = Self::default();
        let values = page.session.values();
        let options = step_slider::options(values, choices).map_err(|_| Error::Index)?;
        let count = options.len();
        if count == 0 {
            return Ok(drawing);
        }
        let theme = &page.layout.theme;
        let paint = page.layout.paint(element);
        let accent = packed(theme.color(paint.tint, "accent"), 1.);
        let gray = packed(theme.token("secondary"), 1.);
        let card = packed(theme.token("card"), 1.);
        let border = packed(theme.token("separator"), 1.);
        let layout = &page.layout.layout;
        let style = layout.tree.style(element);
        let titled = style.has(flag::TITLED);
        let track = Geometry::new(
            Size {
                width: frame.width,
                height: frame.height,
            },
            count,
            style.padding,
            titled,
            &[],
            layout.scale,
        );
        let rtl = layout.tree.n(element).has(bit::MIRRORED);
        let place = |r: Frame| Frame {
            x: frame.x
                + if rtl {
                    frame.width - r.x - r.width
                } else {
                    r.x
                },
            y: frame.y + r.y,
            ..r
        };
        let position = StepSlider::index(value, count) as f64;
        let knob = track.thumb(position);
        let bar = track.line();
        let split = knob.x + knob.width * 0.5;
        drawing.rect(
            place(Frame {
                width: split - bar.x,
                ..bar
            }),
            accent,
            0.,
        );
        drawing.rect(
            place(Frame {
                x: split,
                width: bar.x + bar.width - split,
                ..bar
            }),
            gray,
            0.,
        );
        for i in track.marks() {
            drawing.rect(place(track.square(i)), card, 0.);
        }
        for i in track.marks() {
            drawing.pill(
                place(track.dot(i)),
                if i as f64 <= position + 0.001 {
                    accent
                } else {
                    gray
                },
            );
        }
        if titled && track.per > 0. {
            let mut next = 0;
            for (i, option) in options.enumerate() {
                if i < next && i + 1 != count {
                    continue;
                }
                let title = option.map_err(|_| Error::Index)?.title;
                if title == Value::Null {
                    continue;
                }
                let text = values.text(title).map_err(|_| Error::Index)?;
                if text.is_empty() {
                    continue;
                }
                next = i.saturating_add(track.stride());
                let label = line(&text, 12., 400.)?;
                let size = Size {
                    width: label.width,
                    height: label.height,
                };
                let target = place(if count == 1 {
                    track.caption(size)
                } else {
                    track.title(i, size, None).0
                });
                drawing.label(label, target.x, target.y, gray);
            }
        }
        drawing.pill(place(knob), 0xffffffff);
        if let Some(q) = drawing.quads.last_mut() {
            q.border = 0.5;
            q.border_color = border
        }
        Ok(drawing)
    }
}
