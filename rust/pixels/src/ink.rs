use crate::canvas::{Area, Canvas, over_levels};
use crate::grid::{Image, Spot, mixed};
use crate::layers::{Look, placed};
use crate::number::{least, most};
use crate::outline::{Element, Line, Pen, Point, chorded, dashed, outline, polylines};
use crate::round::Round;
use crate::runs::{Runs, fill};
use crate::shape::{Bounds, Path, Place};
use std::ops::Range;

#[derive(Clone, Debug)]
struct State {
    area: Area,
    cover: Option<Runs>,
}

#[derive(Clone, Debug)]
pub struct Ink {
    canvas: Canvas,
    state: State,
    saved: Vec<State>,
}

#[derive(Clone, Copy, Debug)]
pub enum Outline<'a> {
    Rect([f64; 4]),
    Path { elements: &'a [Element], place: Place, unit: f64 },
}

struct Cover {
    area: Area,
    runs: Runs,
}

fn whole(low: f64, high: f64) -> Range<i64> {
    low.floor() as i64..high.ceil() as i64
}

impl Ink {
    pub fn new(canvas: Canvas, area: &Area) -> Self {
        let state = State { area: canvas.whole().shared(area), cover: None };
        Self { canvas, state, saved: Vec::new() }
    }

    pub fn canvas(&self) -> &Canvas {
        &self.canvas
    }

    pub fn area(&self) -> &Area {
        &self.state.area
    }

    pub fn save(&mut self) {
        self.saved.push(self.state.clone());
    }

    pub fn restore(&mut self) {
        if let Some(state) = self.saved.pop() {
            self.state = state;
        }
    }

    pub fn fill(&mut self, shape: &Outline, color: [f32; 4]) {
        let cover = self.cover(shape);
        self.blend(color, cover);
    }

    pub fn stroke(&mut self, path: &[Element], color: [f32; 4], pen: &Pen, dash: &[f64], place: &Place, unit: f64) {
        if !(pen.width > 0.0 && unit > 0.0) {
            return;
        }
        let mut lines = polylines(path, unit);
        if !dash.is_empty() {
            lines = dashed(lines, dash, &polylines(&chorded(path), 1.0));
        }
        let cover = self.cover_polygons(&placed(&outline(&lines, pen, unit), place));
        self.blend(color, cover);
    }

    pub fn clip(&mut self, shape: &Outline) {
        if let (Outline::Rect(edges), None) = (shape, &self.state.cover)
            && edges.iter().all(|edge| (edge - edge.round()).abs() < 0.001)
        {
            self.state.area = self.state.area.shared(&around(*edges));
            return;
        }
        let cover = self.cover(shape);
        self.narrow(cover);
    }

    pub fn clip_mask(&mut self, mask: &Image, frame: [f64; 4], corner: Point, edge: &Round, inverse: &Place) {
        let area = self.state.area.shared(&around(frame));
        if !(edge.size[0] > 0.0 && edge.size[1] > 0.0 && edge.unit > 0.0) || area.is_empty() {
            return self.narrow(None);
        }
        let scale = [mask.width as f64 / edge.size[0], mask.height as f64 / edge.size[1]];
        let mut runs = Runs::new(area.rows.start);
        for row in area.rows.clone() {
            for column in area.columns.clone() {
                let point = inverse.center(column, row);
                let inside = edge.coverage(point);
                if inside > 0.0 {
                    let spot = |at: f64, count: usize| Spot::new(most(-1e9, least(1e9, at)), count, false);
                    let x = spot((point[0] - corner[0]) * scale[0], mask.width);
                    let y = spot((corner[1] - point[1]) * scale[1], mask.height);
                    let shade = mixed(mask.row(y.first), mask.row(y.second), &x, y.blend);
                    runs.add(column, column + 1, inside * shade[3]);
                }
            }
            runs.end_row();
        }
        self.narrow(Some(Cover { area, runs }));
    }

    pub fn composite(&mut self, image: &Image, left: i64, top: i64) {
        let columns = left..left.saturating_add(image.width as i64);
        let area = self.state.area.shared(&Area { columns, rows: top..top.saturating_add(image.height as i64) });
        self.paint(&area, |row, first, count| &image.row((row - top) as usize)[(first - left) as usize..][..count]);
    }

    pub fn draw_image(&mut self, look: &Look, frame: [f64; 4], inverse: &Place, edge: &Round) {
        let area = self.state.area.shared(&around(frame));
        let size = [area.columns.end - area.columns.start, area.rows.end - area.rows.start].map(|side| side as usize);
        let Some(mut scratch) = Canvas::new(area.columns.start, area.rows.start, size[0], size[1]) else { return };
        scratch.draw_image(look, &area, inverse, edge, None);
        self.paint(&area, |row, first, count| scratch.line(row, &(first..first + count as i64)));
    }

    fn paint<'a>(&mut self, area: &Area, source: impl Fn(i64, i64, usize) -> &'a [[u8; 4]] + Sync) {
        let Some(cover) = &self.state.cover else {
            return self.canvas.change(area, |row, first, line| over_levels(line, source(row, first, line.len()), 1.0));
        };
        self.canvas.change(&area.shared(&cover.area()), |row, first, line| {
            let last = first + line.len() as i64;
            for run in cover.row(row) {
                let columns = run.start.max(first)..run.end.min(last);
                if !columns.is_empty() {
                    let part = &mut line[(columns.start - first) as usize..(columns.end - first) as usize];
                    over_levels(part, source(row, columns.start, part.len()), run.value);
                }
            }
        });
    }

    fn blend(&mut self, color: [f32; 4], cover: Option<Cover>) {
        if let Some(Cover { runs, .. }) = cover {
            let runs = self.masked(runs);
            self.canvas.fill(color, &runs);
        }
    }

    fn masked(&self, runs: Runs) -> Runs {
        match &self.state.cover {
            Some(cover) => runs.masked(cover),
            None => runs,
        }
    }

    fn narrow(&mut self, cover: Option<Cover>) {
        self.state = match cover {
            Some(Cover { area, runs }) => State { area, cover: Some(self.masked(runs)) },
            None => State { area: Area { columns: 0..0, rows: 0..0 }, cover: None },
        };
    }

    fn cover(&self, shape: &Outline) -> Option<Cover> {
        match *shape {
            Outline::Rect(edges) => self.cover_rect(edges),
            Outline::Path { elements, place, unit } => {
                let points = |line: &Line| line.points.iter().map(|&[x, y]| place.point(x, y)).collect();
                self.cover_polygons(&polylines(elements, unit).iter().map(points).collect::<Vec<_>>())
            }
        }
    }

    fn cover_polygons(&self, polygons: &[Vec<Point>]) -> Option<Cover> {
        let mut bounds = Path::new(false);
        for point in polygons.iter().flatten().filter(|point| point[0].is_finite() && point[1].is_finite()) {
            bounds.join(*point, [0.0; 2]);
        }
        let Bounds { min_x, min_y, max_x, max_y, .. } = bounds.bounds()?;
        let area = self.state.area.shared(&around([min_x, min_y, max_x, max_y]));
        (!area.is_empty()).then(|| Cover { runs: fill(polygons, false, &area).in_levels(), area })
    }

    fn cover_rect(&self, [left, top, right, bottom]: [f64; 4]) -> Option<Cover> {
        let area = self.state.area.shared(&around([left, top, right, bottom]));
        if area.is_empty() {
            return None;
        }
        let part = |low: f64, high: f64, at: i64| most(0.0, least(high, (at + 1) as f64) - most(low, at as f64));
        let (mut runs, mut last) = (Runs::new(area.rows.start), None);
        for row in area.rows.clone() {
            let down = part(top, bottom, row);
            if last == Some(down) {
                runs.repeat_row();
                continue;
            }
            for column in area.columns.clone() {
                runs.add(column, column + 1, (part(left, right, column) * down) as f32);
            }
            runs.end_row();
            last = Some(down);
        }
        Some(Cover { area, runs })
    }
}

fn around([left, top, right, bottom]: [f64; 4]) -> Area {
    Area { columns: whole(left, right), rows: whole(top, bottom) }
}
