use super::{
    Grid, Rgba, Shell, Step, Theme, effects::Fields, infinite::arc_path, motion::FRAME, scene::Pen,
};
use crate::{
    model::{Frame, Value},
    session::EvaluatedProperty,
    values::{Result, Values},
};
use loom_motion::{
    FireTimer, FireTimerBlend, FireTimerGeometry, PaceInput, Size, fire_angle, fire_delay,
    fire_share, spark_diameter, sparks,
};

#[derive(Clone, Debug, PartialEq)]
pub(super) struct Timer {
    deadline: f64,
    timeout: f64,
    paused: bool,
    width: f64,
    disc: f64,
    colors: Vec<Rgba>,
}

#[derive(Default)]
pub(super) struct Motion {
    state: FireTimer,
    pub drawn: bool,
}

impl Timer {
    pub fn read(
        values: Values<'_>,
        props: &[EvaluatedProperty],
        theme: &mut Theme,
    ) -> Result<Self> {
        let get = |key| {
            props
                .iter()
                .rev()
                .find(|p| p.key == key && p.action.is_none())
                .map_or(Value::Null, |p| p.value)
        };
        let number = |key| values.double(get(key)).filter(|x| x.is_finite());
        let mut colors = Vec::new();
        if let Value::List(range) = get(65) {
            let fields = Fields {
                values,
                record: Value::Null,
            };
            for &item in values.list(range)? {
                if let Some(ink) = fields.ink(item, theme)?.shown() {
                    colors.push(theme.rgba(ink));
                    if colors.len() == 16 {
                        break;
                    }
                }
            }
        }
        Ok(Self {
            deadline: number(30).unwrap_or_default(),
            timeout: number(32).unwrap_or_default(),
            paused: values.truth(get(168))?,
            width: line_width(values.double(get(119))),
            disc: disc(number(124).unwrap_or_default()),
            colors,
        })
    }

    pub fn draw(
        &self,
        state: FireTimer,
        frame: Frame,
        wall: f64,
        grid: Grid,
        fallback: Rgba,
        pen: &mut Pen<'_>,
    ) {
        let blend = FireTimerBlend::new(self.colors.iter().copied().map(Some).collect());
        let color = FireTimerBlend::progress(self.deadline, self.timeout, wall)
            .and_then(|t| blend.at(t).1)
            .or_else(|| self.colors.first().copied())
            .unwrap_or(fallback);
        if self.disc > 0. {
            circle(disc_frame(frame, self.disc), color, pen);
        }
        let Some((geometry, ring)) = ring_box(frame, self.width, state.is_timed()) else {
            return;
        };
        let left = state.remaining(wall);
        let share = fire_share(left, self.timeout);
        if share > 0. {
            let (from, to) = (fire_angle(share), 1.5 * std::f64::consts::PI);
            let arc = pen.trace(|tracer| arc_path(ring, geometry.radius, from, to, tracer));
            pen.round_stroke(ring, arc, self.width, color);
        }
        let mut particles = Vec::new();
        sparks(&geometry, self.timeout, left, &mut particles);
        let d = spark_diameter(self.width);
        for spark in &particles {
            let mut ink = color;
            ink[3] *= spark.opacity;
            circle(
                Frame {
                    x: ring.x + spark.position.x - d / 2.,
                    y: ring.y + spark.position.y - d / 2.,
                    width: d,
                    height: d,
                },
                ink,
                pen,
            );
        }
        if !self.paused {
            if !particles.is_empty() {
                pen.again(FRAME);
            }
            if let Some(delay) = fire_delay(&PaceInput {
                remaining: left,
                timeout: self.timeout,
                radius: geometry.radius,
                scale: grid.backing,
                wall,
                color_count: blend.count(),
                per_second_step: blend.redraw_step(),
            }) {
                pen.again(delay);
            }
        }
    }
}

impl Motion {
    pub fn sample(&mut self, timer: &Timer, wall: f64) -> FireTimer {
        self.drawn = true;
        self.state
            .set(timer.deadline, timer.timeout, timer.paused, false, wall);
        self.state
    }
}

fn circle(frame: Frame, color: Rgba, pen: &mut Pen<'_>) {
    pen.put(Step::Fill {
        shell: Shell {
            frame,
            radii: [frame.width / 2.; 4],
            smooth: false,
        },
        color,
    });
}

pub(super) fn wall() -> f64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs_f64()
}
fn disc_frame(frame: Frame, disc: f64) -> Frame {
    Frame {
        x: frame.x + ((frame.width - disc) / 2.).round(),
        y: frame.y + ((frame.height - disc) / 2.).round(),
        width: disc,
        height: disc,
    }
}

fn line_width(width: Option<f64>) -> f64 {
    let width = width.unwrap_or(2.);
    if width.is_nan() {
        return 0.;
    }
    width.min(64.)
}

fn disc(inset: f64) -> f64 {
    if inset.is_finite() {
        inset.clamp(0., 4096.)
    } else {
        0.
    }
}

fn ring_box(frame: Frame, width: f64, timed: bool) -> Option<(FireTimerGeometry, Frame)> {
    if !timed || !width.is_finite() || width <= 0. {
        return None;
    }
    let geometry = FireTimerGeometry::new(
        Size {
            width: frame.width,
            height: frame.height,
        },
        width,
    );
    if geometry.side <= width {
        return None;
    }
    Some((
        geometry,
        Frame {
            x: frame.x + geometry.origin.x,
            y: frame.y + geometry.origin.y,
            width: geometry.side,
            height: geometry.side,
        },
    ))
}

#[cfg(test)]
#[allow(non_snake_case)]
mod tests {
    use super::*;

    #[test]
    fn testDiscAndStroke() {
        for inset in [f64::NAN, f64::INFINITY, -1.] {
            assert_eq!(disc(inset), 0.);
        }
        assert_eq!(disc(5000.), 4096.);
        assert_eq!(disc(12.), 12.);
        assert_eq!(line_width(None), 2.);
        assert_eq!(line_width(Some(100.)), 64.);
        assert_eq!(line_width(Some(3.)), 3.);
        let frame = Frame {
            width: 51.,
            height: 41.,
            ..Frame::default()
        };
        assert_eq!(
            disc_frame(frame, 12.),
            Frame {
                x: 20.,
                y: 15.,
                width: 12.,
                height: 12.
            }
        );
    }

    #[test]
    fn testRingUsesExactStrokeAfterConfiguration() {
        let frame = Frame {
            width: 101.,
            height: 120.,
            ..Frame::default()
        };
        assert!(ring_box(frame, 2., false).is_none());
        for width in [f64::NAN, f64::INFINITY, -1., 0., 100., 101.] {
            assert!(ring_box(frame, width, true).is_none());
        }
        let (geometry, bounds) = ring_box(frame, 70., true).unwrap();
        assert_eq!(
            geometry,
            FireTimerGeometry::new(
                Size {
                    width: 101.,
                    height: 120.
                },
                70.
            )
        );
        assert_eq!(
            bounds,
            Frame {
                x: 1.,
                y: 10.,
                width: 100.,
                height: 100.
            }
        );
    }
}
