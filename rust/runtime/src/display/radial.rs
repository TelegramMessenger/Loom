use super::{
    Grid, Paint, Rgba, Shell, Step, Theme, effects::Fields, infinite::arc_path, motion::FRAME,
    scene::Pen,
};
use crate::{
    model::{Frame, Value},
    session::EvaluatedProperty,
    values::{Result, Values},
};
use loom_motion::{Content, FlowPath, Glyph, RadialProgress, RadialState, Spin};
use std::f64::consts::{FRAC_PI_2, TAU};

#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct Meter {
    state: RadialState,
    update: Option<i64>,
    animated: bool,
    twist: bool,
    clockwise: bool,
    finish: bool,
    width: f64,
}

impl Meter {
    pub fn read(values: Values<'_>, props: &[EvaluatedProperty]) -> Result<Self> {
        let property = |key| {
            props
                .iter()
                .rev()
                .find(|p| p.action.is_none() && p.key == key)
                .map(|p| p.value)
        };
        let get = |key| property(key).unwrap_or(Value::Null);
        let flag = |key, default| property(key).map_or(Ok(default), |v| values.truth(v));
        let fields = Fields {
            values,
            record: get(118),
        };
        let glyph = match get(0) {
            Value::String(id) => Glyph::named(values.string(id)?, None),
            _ => Glyph::None,
        };
        let progress = fields
            .find("value")?
            .and_then(|v| values.double(v))
            .or_else(|| values.double(get(118)))
            .or_else(|| values.double(get(30)))
            .filter(|x| x.is_finite())
            .unwrap_or_default()
            .clamp(0., 1.);
        Ok(Self {
            state: RadialState {
                glyph,
                progress,
                force: flag(144, false)?,
            },
            update: fields.find("updateID")?.and_then(|v| values.integer(v)),
            animated: flag(143, true)?,
            twist: flag(120, true)?,
            clockwise: flag(121, true)?,
            finish: values.truth(fields.find("finishFadeOnUpdate")?.unwrap_or(Value::Null))?,
            width: values
                .double(get(119))
                .filter(|x| x.is_finite() && *x >= 0.)
                .unwrap_or(2.),
        })
    }
}

#[derive(Default)]
pub(super) struct Motion {
    model: RadialProgress,
    last: Option<Meter>,
    pub drawn: bool,
}

impl Motion {
    pub fn sample(
        &mut self,
        meter: Meter,
        diameter: f64,
        grid: Grid,
        now: Option<f64>,
    ) -> RadialProgress {
        self.drawn = true;
        let time = now.unwrap_or_default();
        let model = &mut self.model;
        model.diameter = diameter;
        model.line_width = meter.width;
        model.twist = meter.twist;
        model.clockwise = meter.clockwise;
        model.scale = grid.backing.max(1.);
        model.finishes_ring_fade = meter.finish;
        if self
            .last
            .is_none_or(|old| old.state != meter.state || old.update != meter.update)
        {
            let animated = self.last.is_some() && meter.animated;
            model.set(meter.state, animated, time, animated && now.is_none());
        }
        self.last = Some(meter);
        model.advance(time);
        *model
    }
}

pub(super) fn draw(
    model: RadialProgress,
    bounds: Frame,
    paint: &Paint,
    theme: &Theme,
    now: Option<f64>,
    pen: &mut Pen<'_>,
) {
    let d = bounds.width;
    if !(d > 0. && d.is_finite()) {
        return;
    }
    let frame = Frame {
        height: d,
        ..bounds
    };
    if let Some(bg) = paint.background.shown() {
        pen.put(Step::Fill {
            shell: Shell {
                frame,
                radii: [d / 2.; 4],
                smooth: false,
            },
            color: theme.rgba(bg),
        });
    }
    let color = theme.color(paint.foreground.or(paint.tint), "white");
    let time = now.unwrap_or_default();
    let shot = model.frame(time);
    let body = shot.body;
    let inner = model.inner_radius();
    if let Some(old) = body.old {
        glyph(
            old,
            frame,
            inner,
            color,
            body.old_alpha,
            body.old_scale,
            pen,
        );
        glyph(
            body.content,
            frame,
            inner,
            color,
            body.alpha,
            body.scale,
            pen,
        );
    } else {
        glyph(body.content, frame, inner, color, 1., 1., pen);
    }
    if let Some(value) = body.flow {
        let path = FlowPath::new(d, model.ring_center(), model.ring_radius());
        let start = value * path.measure.entry_distance;
        let end = start + path.measure.stem_length;
        let point = |at: f64| {
            let k = path
                .distances
                .partition_point(|x| *x < at)
                .clamp(1, path.points.len() - 1);
            let a = path.points[k - 1];
            let b = path.points[k];
            let span = path.distances[k] - path.distances[k - 1];
            let t = if span > 0. {
                ((at - path.distances[k - 1]) / span).clamp(0., 1.)
            } else {
                0.
            };
            (a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
        };
        let (x, y) = point(start);
        let trace = pen.trace(|tracer| {
            tracer.start([x, y]);
            for (p, s) in path.points.iter().zip(&path.distances) {
                if start < *s && *s < end {
                    tracer.line([p.x, p.y]);
                }
            }
            let (x, y) = point(end);
            tracer.line([x, y]);
        });
        let arrow = if d < 24. { 1.3 } else { 2. };
        pen.round_stroke(
            frame,
            trace,
            arrow + (model.line_width - arrow) * value,
            color,
        );
    }
    let spin = Spin::new(&model.frames(time));
    if shot.ring_alpha > 0. && shot.progress > 0. && model.ring_radius() > 0. {
        let turn = spin.as_ref().map_or(0., |s| s.angle(time)) - FRAC_PI_2;
        let end = shot.progress * TAU;
        let (start, stop) = if model.clockwise {
            (turn, turn + end)
        } else {
            (turn + end, turn + TAU)
        };
        let shape = Frame {
            height: model.ring_center().y * 2.,
            ..frame
        };
        let mut ink = color;
        ink[3] *= shot.ring_alpha;
        let radius = model.ring_radius();
        let ring = pen.trace(|tracer| arc_path(shape, radius, start, stop, tracer));
        pen.round_stroke(frame, ring, model.line_width, ink);
    }
    if now.is_some() && (model.is_animating() || spin.is_some()) {
        pen.again(FRAME);
    }
}

fn glyph(
    content: Content,
    frame: Frame,
    inner: f64,
    mut color: Rgba,
    alpha: f64,
    scale: f64,
    pen: &mut Pen<'_>,
) {
    if alpha <= 0. || scale <= 0. {
        return;
    }
    color[3] *= alpha;
    let d = frame.width;
    let h = d / 2.;
    let at = |x: f64| h + (x - h) * scale;
    let mut stroke = |width: f64, points: &[[f64; 2]]| {
        let path = pen.trace(|tracer| {
            for (index, &[x, y]) in points.iter().enumerate() {
                let to = [at(x), at(y)];
                if index == 0 { tracer.start(to) } else { tracer.line(to) }
            }
        });
        pen.round_stroke(frame, path, width * scale, color);
    };
    let k = d / 50.;
    let width = if d < 24. { 1.3 } else { 2. };
    let cross =
        (if d < 40. { 9_f64 } else { 14_f64 }).min((inner - 2.).max(0.) * 2_f64.sqrt()) / 2.;
    let tip = h + 18. * k / 2. + k;
    let head = 15. * k / 2.;
    let arrow = [
        [[h, h - 18. * k / 2. + k], [h, h + 18. * k / 2. - 1. + k]],
        [[h - head, h + 18. * k / 2. - head + k], [h, tip]],
        [[h + head, h + 18. * k / 2. - head + k], [h, tip]],
    ];
    let cancel = [
        [[h, h]; 2],
        [[h - cross, h - cross], [h + cross, h + cross]],
        [[h + cross, h - cross], [h - cross, h + cross]],
    ];
    match content {
        Content::Glyph(Glyph::Remote) => {
            stroke(width, &arrow[0]);
            stroke(width, &[arrow[1][0], arrow[1][1], arrow[2][0]]);
        }
        Content::Glyph(Glyph::Fetching) => {
            stroke(2., &cancel[1]);
            stroke(2., &cancel[2]);
        }
        Content::Morph { value, stem } => {
            for (i, (a, b)) in arrow.into_iter().zip(cancel).enumerate() {
                let line: [[_; 2]; 2] = std::array::from_fn(|j| {
                    std::array::from_fn(|q| a[j][q] + (b[j][q] - a[j][q]) * value)
                });
                if i != 0 || (stem && (line[0][1] - line[1][1]).abs() > 0.01) {
                    stroke(width + (2. - width) * value, &line);
                }
            }
        }
        Content::Glyph(Glyph::Success) => {
            let (left, down, dx, dy) = if d < 36. {
                (7., 4.5, 10., -11.)
            } else {
                (10., 7., 15., -16.)
            };
            let start = [h - left, h + 1.];
            let corner = [start[0] + down, start[1] + down];
            let reach = (1. - 0.33) * 1.5;
            stroke(
                if (d - 32.).abs() < 0.1 { 2. } else { 2.5 },
                &[
                    [corner[0] + dx * reach, corner[1] + dy * reach],
                    corner,
                    start,
                ],
            );
        }
        Content::Glyph(Glyph::Play) => {
            let factor = if d < 40. { k } else { 1. };
            let x = |u: f64| at((d - 15.) / 2. + 1.5 + 7.5 + (u - 7.5) * factor);
            let y = |v: f64| at((d - 18.) / 2. + 9. + (v - 9.) * factor);
            let path = pen.trace(|tracer| {
                tracer.start([x(1.71891969), y(0.209353049)]);
                tracer.curve(
                    [x(0.769586558), y(-0.350676705)],
                    [x(0.), y(0.0908839327)],
                    [x(0.), y(1.18800046)],
                );
                tracer.line([x(0.), y(16.8564753)]);
                tracer.curve(
                    [x(0.), y(17.9569971)],
                    [x(0.750549162), y(18.357187)],
                    [x(1.67393713), y(17.7519379)],
                );
                tracer.line([x(14.1073836), y(9.60224049)]);
                tracer.curve(
                    [x(15.0318735), y(8.99626906)],
                    [x(15.0094718), y(8.04970371)],
                    [x(14.062401), y(7.49100858)],
                );
                tracer.close();
            });
            pen.put(Step::Path {
                frame,
                path,
                fits: false,
                fill: Some(color),
                stroke: None,
                even_odd: false,
            });
        }
        Content::Glyph(Glyph::None | Glyph::Icon(_) | Glyph::Impossible) => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn download() -> Meter {
        Meter {
            state: RadialState {
                glyph: Glyph::Remote,
                ..Default::default()
            },
            update: None,
            animated: true,
            twist: false,
            clockwise: true,
            finish: true,
            width: 2.,
        }
    }

    #[test]
    fn first_frame_shows_the_requested_glyph_without_a_swap() {
        let mut motion = Motion::default();
        let model = motion.sample(download(), 40., Grid::default(), Some(0.));
        assert!(model.swap_track().is_none());
        assert_eq!(model.frame(0.).body.content, Content::Glyph(Glyph::Remote));
    }

    #[test]
    fn an_instant_update_from_a_loading_ring_restores_the_arrow() {
        let mut motion = Motion::default();
        let mut load = download();
        load.state.glyph = Glyph::Impossible;
        load.state.progress = 0.48;
        let model = motion.sample(load, 40., Grid::default(), Some(0.));
        assert_eq!(model.frame(0.).progress, 0.);
        assert_eq!(model.frame(1.).progress, 0.48);
        let model = motion.sample(
            Meter {
                animated: false,
                ..download()
            },
            40.,
            Grid::default(),
            Some(0.),
        );
        assert_eq!(model.frame(0.).body.content, Content::Glyph(Glyph::Remote));
        assert!(model.frame(0.).body.old.is_none());
    }
}
