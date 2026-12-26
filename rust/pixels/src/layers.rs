use crate::canvas::{Area, Canvas, over_color, over_colors};
use crate::grid::{Color, Image, Spot, mixed, times};
use crate::number::{least, most};
use crate::outline::{Element, Pen, Point, oriented, outline, polylines, trimmed};
use crate::round::{Round, shaped};
use crate::runs::{Runs, fill};
use crate::shape::Place;
use std::f64::consts::PI;
use std::ops::Range;

const STEPS: usize = 1024;

#[derive(Clone, Copy, Debug)]
pub struct Look<'a> {
    pub image: Image<'a>,
    pub corner: Point,
    pub size: Point,
    pub is_nearest: bool,
    pub tint: Option<[f32; 4]>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Spread {
    Axial,
    Radial,
    Conic,
}

#[derive(Clone, Copy, Debug)]
pub struct Gradient<'a> {
    pub spread: Spread,
    pub size: Point,
    pub start: Point,
    pub end: Point,
    pub colors: &'a [[f32; 4]],
    pub places: Option<&'a [f64]>,
}

impl Canvas {
    pub fn draw_image(&mut self, look: &Look, area: &Area, inverse: &Place, frame: &Round, clip: Option<&Round>) {
        if !(look.size[0] > 0.0 && look.size[1] > 0.0) {
            return;
        }
        let shapes: Vec<&Round> = std::iter::once(frame).chain(clip).collect();
        let coverage = shaped(area, inverse, &shapes, |point| {
            let covered = frame.coverage(point);
            clip.map_or(covered, |clip| covered * clip.coverage(point))
        });
        self.paint_image(look, inverse, &coverage);
    }

    pub(crate) fn paint_image(&mut self, look: &Look, inverse: &Place, coverage: &Runs) {
        let image = &look.image;
        let count = [image.width, image.height];
        let scale: Point = std::array::from_fn(|axis| count[axis] as f64 / look.size[axis]);
        let spot = |point: Point, axis: usize| {
            let at = (point[axis] - look.corner[axis]) * scale[axis];
            if look.is_nearest {
                Spot::new(most(0.0, least(at, count[axis] as f64)), count[axis], true)
            } else {
                Spot::new(most(-1e9, least(1e9, at)), count[axis], false)
            }
        };
        let columns = coverage.area().columns;
        let spots: Vec<Spot> = match inverse.is_upright() {
            true => columns.clone().map(|column| spot(inverse.center(column, 0), 0)).collect(),
            false => Vec::new(),
        };
        self.change_runs(coverage, |row, first, value, out| {
            let shade = |color: Color| times(look.tint.map_or(color, |tint| times(tint, color[3])), value);
            if inverse.is_upright() {
                let line = spot(inverse.center(0, row), 1);
                let (upper, lower) = (image.row(line.first), image.row(line.second));
                let spots = &spots[(first - columns.start) as usize..];
                over_colors(out, spots.iter().map(|spot| shade(mixed(upper, lower, spot, line.blend))));
            } else {
                over_colors(
                    out,
                    (first..).map(|column| {
                        let point = inverse.center(column, row);
                        let (x, y) = (spot(point, 0), spot(point, 1));
                        shade(mixed(image.row(y.first), image.row(y.second), &x, y.blend))
                    }),
                );
            }
        });
    }

    pub fn draw_gradient(&mut self, gradient: &Gradient, area: &Area, inverse: &Place, round: &Round) {
        let table = ramp(gradient.colors, gradient.places);
        if !(gradient.size[0] > 0.0 && gradient.size[1] > 0.0) || table.is_empty() {
            return;
        }
        let along: Point = std::array::from_fn(|axis| gradient.end[axis] - gradient.start[axis]);
        let coverage = shaped(area, inverse, &[round], |point| round.coverage(point));
        let (length, turn) = (along[0] * along[0] + along[1] * along[1], along[1].atan2(along[0]));
        let color = |column: i64, row: i64| {
            let point = inverse.center(column, row);
            let [x, y]: Point = std::array::from_fn(|axis| point[axis] / gradient.size[axis] - gradient.start[axis]);
            let part = match gradient.spread {
                Spread::Axial if length > 0.0 => (x * along[0] + y * along[1]) / length,
                Spread::Axial => 0.0,
                Spread::Radial if along[0] != 0.0 && along[1] != 0.0 => (x / along[0]).hypot(y / along[1]),
                Spread::Radial => 1.0,
                Spread::Conic => {
                    let angle = (y.atan2(x) - turn) / (2.0 * PI);
                    angle - angle.floor()
                }
            };
            table[(most(0.0, least(1.0, part)) * (STEPS - 1) as f64).round() as usize]
        };
        let is_straight = gradient.spread == Spread::Axial && inverse.is_upright();
        let Area { columns, rows } = coverage.area();
        let line = |row: i64| columns.clone().map(|column| color(column, row)).collect::<Vec<Color>>();
        let shared = if is_straight && along[1] == 0.0 && !rows.is_empty() { line(rows.start) } else { Vec::new() };
        self.change_runs(&coverage, |row, first, value, out| {
            if is_straight && along[0] == 0.0 {
                over_color(out, times(color(columns.start, row), value));
            } else if shared.is_empty() {
                over_colors(out, (first..).map(|column| times(color(column, row), value)));
            } else {
                over_colors(out, shared[(first - columns.start) as usize..].iter().map(|&color| times(color, value)));
            }
        });
    }

    pub fn fill_path(&mut self, path: &[Element], color: [f32; 4], even_odd: bool, place: &Place, unit: f64) {
        if color[3] > 0.0 && unit > 0.0 && unit.is_finite() {
            let lines = polylines(path, unit);
            let polygons: Vec<Vec<Point>> =
                lines.iter().map(|line| line.points.iter().map(|&[x, y]| place.point(x, y)).collect()).collect();
            let coverage = fill(&polygons, even_odd, self.whole());
            self.fill(color, &coverage);
        }
    }

    pub fn stroke_path(
        &mut self,
        path: &[Element],
        color: [f32; 4],
        pen: &Pen,
        kept: Range<f64>,
        place: &Place,
        unit: f64,
    ) {
        if color[3] > 0.0 && pen.width > 0.0 && unit > 0.0 && unit.is_finite() {
            let lines = trimmed(polylines(path, unit), kept.start, kept.end);
            let coverage = fill(&placed(&outline(&lines, pen, unit), place), false, self.whole());
            self.fill(color, &coverage);
        }
    }
}

pub(crate) fn placed(polygons: &[Vec<Point>], place: &Place) -> Vec<Vec<Point>> {
    polygons.iter().map(|polygon| oriented(polygon.iter().map(|&[x, y]| place.point(x, y)).collect())).collect()
}

fn ramp(colors: &[Color], places: Option<&[f64]>) -> Vec<Color> {
    let (Some(&first), Some(&last)) = (colors.first(), colors.last()) else { return Vec::new() };
    let even = || (0..colors.len()).map(|index| index as f64 / (colors.len() - 1).max(1) as f64).collect();
    let places = places.filter(|places| places.len() == colors.len()).map_or_else(even, <[f64]>::to_vec);
    let mut segment = 0;
    (0..STEPS)
        .map(|step| {
            let at = step as f64 / (STEPS - 1) as f64;
            while segment + 1 < places.len() && at >= places[segment + 1] {
                segment += 1;
            }
            let mut color = if at < places[0] { first } else { last };
            if at >= places[0] && segment + 1 < colors.len() {
                let span = places[segment + 1] - places[segment];
                let part = if span > 0.0 { (at - places[segment]) / span } else { 1.0 } as f32;
                color = crate::grid::mix(colors[segment], colors[segment + 1], part);
            }
            crate::ramp::premultiplied(color)
        })
        .collect()
}
