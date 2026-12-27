use super::effects::Fields;
use super::motion::FRAME;
use super::scene::{Effect, Pen, SceneGradient, Shell, Step, axial};
use super::theme::{Ink, Rgba, Theme};
use crate::model::{Frame, TableRange, Value};
use crate::values::Result;
use loom_motion::{Preset, TimingCurve};

const STILL_PERIOD: f64 = 2.0;
const WIDEST: f64 = 16384.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shimmer {
    base: Ink,
    shine: Ink,
    fill: Ink,
    pub outside: Option<Ink>,
    area: Option<[f64; 2]>,
    origin: [f64; 2],
    band: f64,
    duration: f64,
    is_static: bool,
    vertical: bool,
}

enum Moment {
    Moving(f64),
    Resting(f64),
}

fn clear(color: Rgba) -> Rgba {
    [color[0], color[1], color[2], 0.0]
}

impl Shimmer {
    pub(super) fn read(fields: &Fields<'_>, theme: &mut Theme) -> Result<Option<Self>> {
        let Some(colors) = fields.list("colors")?.filter(|colors| colors.len() >= 2) else { return Ok(None) };
        let mut ink = |at: usize| -> Result<Ink> { fields.ink(colors[at], theme) };
        let (base, shine) = (ink(0)?, ink(1)?);
        let fill = if colors.len() > 2 { ink(2)? } else { base };
        let outside = match fields.find("outside")? {
            None | Some(Value::Null) => None,
            Some(value) => Some(fields.ink(value, theme)?),
        };
        let vertical = fields.input("vertical")?.truthy();
        let is_static = fields.input("static")?.truthy();
        let number = |name| -> Result<Option<f64>> {
            Ok(fields.find(name)?.and_then(|v| fields.values.double(v)).filter(|v| !v.is_nan()))
        };
        let pair = |name| -> Result<Option<[Option<f64>; 2]>> {
            let list = fields.list(name)?.filter(|list| list.len() == 2);
            Ok(list.map(|list| [fields.values.double(list[0]), fields.values.double(list[1])]))
        };
        let area = match pair("within")? {
            Some([Some(width), Some(height)]) if width > 0.0 && height > 0.0 => {
                Some([width.min(WIDEST), height.min(WIDEST)])
            }
            _ => None,
        };
        let origin = pair("at")?.map_or([0.0; 2], |at| {
            at.map(|at| at.filter(|at| at.is_finite()).unwrap_or(0.0))
        });
        Ok(Some(Self {
            base,
            shine,
            fill,
            outside,
            area,
            origin,
            band: number("band")?.unwrap_or(if vertical { 250.0 } else { 320.0 }).max(1.0),
            duration: number("duration")?.unwrap_or(if is_static { 0.7 } else { 1.5 }).max(0.05),
            is_static,
            vertical,
        }))
    }

    fn moment(&self, size: [f64; 2], time: f64) -> Moment {
        let period = if self.is_static { STILL_PERIOD.max(self.duration) } else { self.duration };
        let passed = (time - 1.0) % period;
        let local = if passed < 0.0 { passed + period } else { passed };
        if !(local < self.duration) {
            return Moment::Resting(period - local);
        }
        let travel = self.area.unwrap_or(size)[usize::from(self.vertical)] + self.band;
        Moment::Moving(travel * TimingCurve::new(Preset::EaseOut.control_points()).value(local / self.duration))
    }

    pub(super) fn draw(&self, theme: &Theme, shell: Shell, time: Option<f64>, pen: &mut Pen<'_>) {
        self.band(theme, shell, time, pen);
        if let Some(ink) = self.outside.and_then(Ink::shown)
            && shell.radii != [0.; 4]
            && shell.frame.width > 0. && shell.frame.height > 0.
        {
            let color = theme.rgba(ink);
            if color[3] > 0. {
                let path = pen.store_path(surround(shell));
                pen.put(Step::Path {
                    path, frame: shell.frame, fits: false, fill: Some(color), even_odd: true, stroke: None,
                });
            }
        }
    }

    fn band(&self, theme: &Theme, shell: Shell, time: Option<f64>, pen: &mut Pen<'_>) {
        let shell = if self.outside.is_some() { Shell { radii: [0.0; 4], ..shell } } else { shell };
        let [base, shine, fill] = [self.base, self.shine, self.fill].map(|ink| theme.color(ink, "clear"));
        if base[3] > 0.0 {
            pen.put(Step::Fill { shell, color: base });
        }
        let bounds = shell.frame;
        let size = [bounds.width, bounds.height];
        let Some(moment) = time.map(|time| self.moment(size, time)) else { return };
        let way = match moment {
            Moment::Resting(seconds) => return pen.again(seconds),
            Moment::Moving(way) => way,
        };
        pen.again(FRAME);
        let area = self.area.unwrap_or(size);
        let [mut x, mut y] = self.origin.map(|at| -at);
        let (width, height) = if self.vertical {
            y += way - self.band;
            (area[0], self.band)
        } else {
            x += way - self.band;
            (self.band, area[1])
        };
        if !(x + width > 0.0 && x < size[0] && y + height > 0.0 && y < size[1]) {
            return;
        }
        let lit = if self.vertical { [x, 0.0, x + width, size[1]] } else { [0.0, y, size[0], y + height] };
        let above = pen.level();
        if lit[0] > 0.0 || lit[1] > 0.0 || lit[2] < size[0] || lit[3] < size[1] {
            let (left, top) = (lit[0].max(0.0), lit[1].max(0.0));
            let frame = Frame {
                x: bounds.x + left,
                y: bounds.y + top,
                width: lit[2].min(size[0]) - left,
                height: lit[3].min(size[1]) - top,
            };
            pen.open(Effect::Clip(Shell { frame, radii: [0.0; 4], smooth: false }));
        }
        let to = if self.vertical { [x, y + height] } else { [x + width, y] };
        if fill[3] > 0.0 && (fill != base || base[3] < 1.0) {
            let stops = [(0.0, clear(fill)), (0.0, fill), (1.0, fill), (1.0, clear(fill))];
            shade(pen, shell, [x, y], to, &stops);
        }
        shade(pen, shell, [x, y], to, &[(0.0, clear(shine)), (0.5, shine), (1.0, clear(shine))]);
        pen.close(above);
    }
}

fn shade(pen: &mut Pen<'_>, shell: Shell, from: [f64; 2], to: [f64; 2], colors: &[(f64, Rgba)]) {
    let stops = pen.stops();
    let first = stops.len();
    stops.extend_from_slice(colors);
    let shape = axial(from, to, [shell.frame.width, shell.frame.height], stops, first);
    let count = (stops.len() - first) as u32;
    let stops = TableRange { start: first as u32, count };
    let gradient = pen.shade(SceneGradient { shape, stops });
    pen.put(Step::Shade { shell, gradient });
}

fn surround(shell: Shell) -> String {
    use loom_vectors::geometry::{Rect, contour};
    use std::fmt::Write;

    let bounds = Rect { x: 0., y: 0., width: shell.frame.width, height: shell.frame.height };
    let mut path = String::new();
    for corners in [[0.; 4], shell.radii] {
        contour(bounds, corners, 0.5522847498, |verb, points| {
            path.push(match verb { 0 => 'M', 1 => 'L', 3 => 'C', _ => 'Z' });
            for point in points {
                let _ = write!(path, " {point}");
            }
        });
    }
    path
}

#[test]
fn surround_leaves_the_rounded_interior_open_and_uses_local_coordinates() {
    let data = surround(Shell {
        frame: Frame { x: 18., y: 72., width: 72., height: 40. },
        radii: [8., 0., 8., 0.], smooth: false,
    });
    assert!(data.starts_with("M 0 0L 72 0L 72 40L 0 40L 0 0ZM 8 0L 72 0"));
    assert_eq!(data.matches('C').count(), 2);
    assert_eq!(data.matches('Z').count(), 2);
}
