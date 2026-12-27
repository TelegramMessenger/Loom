use super::scene::Pen;
use super::{Effect, Grid, Paint, Rgba, Shell, Step, Theme};
use crate::layout::page::input;
use crate::layout::style::Input;
use crate::layout::tree::Kind;
use crate::model::Frame;
use crate::session::EvaluatedProperty;
use crate::values::{Result, Values};

#[derive(Clone, Copy, Debug, PartialEq)]
enum Form {
    Bar,
    Plain,
    Line(f64),
    Knob { diameter: f64, origin: Option<f64> },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct Slider {
    form: Form,
    fraction: f64,
}

impl Slider {
    pub(super) fn read(
        values: Values<'_>,
        props: &[EvaluatedProperty],
        kind: Kind,
    ) -> Result<Option<Self>> {
        let (mut value, mut low, mut high) = (0., 0., 1.);
        let (mut line, mut diameter, mut origin) = (None, None, None);
        let (mut vertical, mut linear) = (false, false);
        for p in props.iter().filter(|p| p.action.is_none()) {
            let v = input(values, p.value)?;
            let number = v.double().filter(|n| !n.is_nan());
            let finite = || Some(v.finite()).filter(|n| n.is_finite());
            match p.key {
                30 | 37 => value = number.unwrap_or(0.),
                31 => low = number.unwrap_or(0.),
                32 => high = number.unwrap_or(1.),
                119 => line = finite(),
                169 => linear = v != Input::Null,
                188 => vertical = v.truthy(),
                202 => diameter = finite().filter(|d| *d > 0.),
                203 => origin = finite(),
                _ => {}
            }
        }
        let fraction = |v: f64| {
            if high > low {
                ((v - low) / (high - low)).min(1.).max(0.)
            } else {
                0.
            }
        };
        let form = if kind == Kind::Progress {
            Form::Bar
        } else if vertical || (linear && line.is_some()) {
            return Ok(None);
        } else if let Some(height) = line {
            Form::Line(height.max(0.))
        } else if let Some(diameter) = diameter {
            Form::Knob {
                diameter,
                origin: origin.map(fraction),
            }
        } else {
            Form::Plain
        };
        Ok(Some(Self {
            form,
            fraction: fraction(value),
        }))
    }

    pub(super) fn draw(
        self,
        bounds: Frame,
        grid: Grid,
        paint: &Paint,
        theme: &Theme,
        pen: &mut Pen<'_>,
    ) {
        let (w, h) = (bounds.width, bounds.height);
        let shell = |x, y, width, height, radius| Shell {
            frame: Frame {
                x: bounds.x + x,
                y: bounds.y + y,
                width,
                height,
            },
            radii: [radius; 4],
            smooth: false,
        };
        let scale = grid.backing.max(1.);
        let snap = |x: f64| (x * scale).floor() / scale;
        let filled = self.fraction * w;
        let (track, fill, knob, tick) = match self.form {
            Form::Knob { diameter, origin } => {
                let inset = diameter / 2.;
                let width = (w - diameter).max(1.);
                let current = inset + width * self.fraction;
                let start = inset + width * origin.unwrap_or(0.);
                let y = ((h - 2.) / 2.).floor();
                (
                    shell(inset, y, width, 2., 0.),
                    shell(current.min(start), y, (current - start).abs(), 2., 0.),
                    Some(shell(
                        current - inset,
                        ((h - diameter) / 2.).floor(),
                        diameter,
                        diameter,
                        inset,
                    )),
                    origin.map(|_| shell(start - 2., ((h - 12.) / 2.).floor(), 4., 12., 0.)),
                )
            }
            form => {
                let (height, y, filled) = match form {
                    Form::Line(height) => (height, snap((h - height) / 2.), snap(filled)),
                    Form::Bar => (h, 0., filled),
                    _ => (4., (h - 4.) / 2., filled),
                };
                let r = height / 2.;
                let fill_radius = if form == Form::Plain {
                    r.min(filled / 2.)
                } else {
                    r
                };
                (
                    shell(0., y, w, height, r),
                    shell(0., y, filled, height, fill_radius),
                    (form != Form::Bar)
                        .then(|| shell((filled - h / 2.).min(w - h).max(0.), 0., h, h, h / 2.)),
                    None,
                )
            }
        };
        let line = matches!(self.form, Form::Line(_));
        let tint = if line {
            paint.tint
        } else {
            paint.tint.or(paint.foreground)
        };
        let accent = theme.color(tint, "accent");
        put(pen, track, theme.color(paint.background, "track"));
        let level = pen.level();
        if line {
            pen.open(Effect::Clip(track));
        }
        put(pen, fill, accent);
        pen.close(level);
        if let Some(tick) = tick {
            put(pen, tick, accent);
        }
        if let Some(knob) = knob {
            if line {
                put(pen, knob, theme.color(paint.border_ink, "separator"));
                let f = knob.frame;
                let disc = shell(
                    f.x - bounds.x + 1.,
                    f.y - bounds.y + 1.,
                    f.width - 2.,
                    f.height - 2.,
                    knob.radii[0] - 1.,
                );
                put(pen, disc, theme.color(paint.foreground, "card"));
            } else {
                let (dy, radius, alpha) = if matches!(self.form, Form::Knob { .. }) {
                    (0.5, 0.75, 0.5)
                } else {
                    (1., 2., 0.25)
                };
                pen.put(Step::Shadow {
                    shell: knob,
                    offset: [0., dy],
                    radius,
                    color: [0., 0., 0., alpha],
                });
                put(pen, knob, [1.; 4]);
            }
        }
    }
}

fn put(pen: &mut Pen<'_>, shell: Shell, color: Rgba) {
    if shell.frame.width > 0. && shell.frame.height > 0. {
        pen.put(Step::Fill { shell, color });
    }
}
