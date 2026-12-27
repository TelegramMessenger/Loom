use crate::blocks::{Colors, HALVES, LANES, Levels, colors, each, padded, spread};
use crate::grid::{Image, Level, Quality, Spot, Spots, Taps, whole_pixel};
use crate::number::{least, most};
use crate::resample::{Band, Resampler};
use crate::shape::{Bounds, Place};
use std::borrow::Cow;
use std::ops::Range;

pub(crate) struct Sampler<'a> {
    pub columns: Range<usize>,
    pub rows: Range<usize>,
    look: Look<'a>,
}

enum Look<'a> {
    Rows(Resampler<'a>),
    Columns(Points<'a>, Vec<Spot>),
    Points(Points<'a>),
}

pub(crate) struct Points<'a> {
    pixels: Cow<'a, [u8]>,
    width: usize,
    height: usize,
    bytes_per_row: usize,
    is_nearest: bool,
    place: Place,
    base: [f64; 2],
    extent: [f64; 2],
    size: [f64; 2],
    origin: [f64; 2],
}

impl<'a> Sampler<'a> {
    pub fn new(
        image: Image<'a>,
        rect: &Bounds,
        quality: Quality,
        place: Place,
        visible: &(Range<usize>, Range<usize>),
        shown: [f64; 4],
    ) -> Option<Self> {
        if !(rect.width > 0.0 && rect.height > 0.0) {
            return None;
        }
        let (across, down) = (image.width as f64 / rect.width, image.height as f64 / rect.height);
        let step_x = place.a.hypot(place.c) * across;
        let step_y = place.b.hypot(place.d) * down;
        if ![step_x, step_y, across, down, place.tx, place.ty].iter().all(|value| value.is_finite()) {
            return None;
        }
        let is_nearest = quality == Quality::None;
        let is_smaller = most(step_x, step_y) > 1.0001;
        let is_upright = place.b == 0.0 && place.c == 0.0;
        let made = |look| Some(Self { columns: visible.0.clone(), rows: visible.1.clone(), look });
        if !is_nearest && !is_smaller && is_upright {
            let (min_x, min_y) = (visible.0.start as f64, visible.1.start as f64);
            let left = (place.a * (min_x + 0.5) + place.tx - rect.min_x) * across;
            let top = (rect.max_y - place.d * (min_y + 0.5) - place.ty) * down;
            let (mut columns, mut rows) = (Taps::default(), Taps::default());
            for index in 0..visible.0.len() {
                columns.add(left + index as f64 * place.a * across, step_x, image.width, quality);
            }
            for index in 0..visible.1.len() {
                rows.add(top - index as f64 * place.d * down, step_y, image.height, quality);
            }
            return made(Look::Rows(Resampler::new(image, columns, rows)));
        }
        let side = |count: usize, step: f64| {
            let reduces = is_smaller && !is_nearest && quality != Quality::Low && step > 1.0001;
            if reduces { ((count as f64 / step - 0.001).ceil() as usize).max(1) } else { count }
        };
        let (width, height) = (side(image.width, step_x), side(image.height, step_y));
        let mut points = Points {
            pixels: Cow::Borrowed(image.pixels),
            width: image.width,
            height: image.height,
            bytes_per_row: image.bytes_per_row,
            is_nearest,
            place,
            base: [rect.min_x, rect.max_y],
            extent: [rect.width, -rect.height],
            size: [width as f64, height as f64],
            origin: [0.0; 2],
        };
        if width < image.width || height < image.height {
            let columns = span((shown[0] - rect.min_x) / rect.width, (shown[2] - rect.min_x) / rect.width, width);
            let rows = span((rect.max_y - shown[3]) / rect.height, (rect.max_y - shown[1]) / rect.height, height);
            points.origin = [columns.start as f64, rows.start as f64];
            let reduced = |columns: &[usize], rows: &[usize]| {
                let across = taps(columns, width, image.width, quality);
                let is_even = (columns, width, image.width) == (rows, height, image.height);
                let down = if is_even { across.clone() } else { taps(rows, height, image.height, quality) };
                Resampler::new(image, across, down)
            };
            if is_upright
                && let Some(columns) = moved(&visible.0, &columns, |x| points.place(x, visible.1.start)[0])
                && let Some(rows) = moved(&visible.1, &rows, |y| points.place(visible.0.start, y)[1])
            {
                return made(Look::Rows(reduced(&columns, &rows)));
            }
            points.take(&reduced(&columns.collect::<Vec<_>>(), &rows.collect::<Vec<_>>()));
        }
        if is_upright {
            let columns: Option<Vec<Spot>> =
                visible.0.clone().map(|x| points.spot(points.place(x, visible.1.start)[0], points.width)).collect();
            if let Some(columns) = columns {
                return made(Look::Columns(points, columns));
            }
        }
        made(Look::Points(points))
    }

    pub fn effort(&self) -> usize {
        match &self.look {
            Look::Rows(resampler) if !resampler.is_summed() => 1,
            _ => 8,
        }
    }

    pub fn line<'b>(&'b self, band: &'b mut Band, y: usize) -> Line<'b> {
        match &self.look {
            Look::Rows(resampler) => Line::Levels(resampler.row(band, 0..self.columns.len(), y - self.rows.start)),
            Look::Columns(points, spots) => {
                let image = points.image();
                match points.spot(points.place(self.columns.start, y)[1], image.height) {
                    Some(row) => Line::Spots(image.row(row.first), image.row(row.second), spots, row.blend),
                    None => Line::Clear,
                }
            }
            Look::Points(points) => Line::Points(points, self.columns.start, y),
        }
    }
}

pub(crate) enum Line<'a> {
    Clear,
    Levels(&'a [Level]),
    Spots(&'a [Level], &'a [Level], &'a [Spot], f32),
    Points(&'a Points<'a>, usize, usize),
}

impl Line<'_> {
    pub fn colors(&self, first: usize) -> Colors {
        match *self {
            Self::Clear => [0.0; LANES * 4],
            Self::Levels(levels) => colors(&padded(&levels[first..])),
            Self::Spots(upper, lower, spots, down) => {
                let spots: [Spot; LANES] = padded(&spots[first..]);
                let left = |row: &[Level]| spots.each_ref().map(|spot| row[spot.first]);
                let right = |row: &[Level]| spots.each_ref().map(|spot| row[spot.second]);
                let corners = [left(upper), right(upper), left(lower), right(lower)];
                between(&corners, &spots.map(|spot| spot.blend), &[down; LANES])
            }
            Self::Points(points, left, y) => points.colors(left + first, y),
        }
    }
}

pub(crate) fn sampled(image: &Image, x: &Spots, y: &Spots) -> Colors {
    let pick = |x: &[i32; LANES], y: &[i32; LANES]| -> Levels {
        std::array::from_fn(|index| {
            let start = y[index] as usize * image.bytes_per_row + x[index] as usize * 4;
            image.pixels[start..].first_chunk().copied().unwrap_or_default()
        })
    };
    let corners =
        [pick(&x.first, &y.first), pick(&x.second, &y.first), pick(&x.first, &y.second), pick(&x.second, &y.second)];
    between(&corners, &x.blend, &y.blend)
}

fn between(corners: &[Levels; 4], across: &[f32; LANES], down: &[f32; LANES]) -> Colors {
    let [a, b, c, d] = corners.each_ref().map(colors);
    let (across, down) = (spread(across), spread(down));
    each(|index| {
        let (right, lower) = (across[index], down[index]);
        let upper = a[index] * (1.0 - right) + b[index] * right;
        upper * (1.0 - lower) + (c[index] * (1.0 - right) + d[index] * right) * lower
    })
}

impl Points<'_> {
    fn take(&mut self, resampler: &Resampler) {
        (self.width, self.height, self.bytes_per_row) = (resampler.width(), resampler.height(), resampler.width() * 4);
        self.pixels = Cow::Owned(resampler.whole());
    }

    fn image(&self) -> Image<'_> {
        Image { width: self.width, height: self.height, bytes_per_row: self.bytes_per_row, pixels: &self.pixels }
    }

    fn place(&self, x: usize, y: usize) -> [f64; 2] {
        let point = self.place.point(x as f64 + 0.5, y as f64 + 0.5);
        std::array::from_fn(|axis| {
            (point[axis] - self.base[axis]) / self.extent[axis] * self.size[axis] - self.origin[axis]
        })
    }

    fn colors(&self, first: usize, y: usize) -> Colors {
        let (left, row) = (first as f64, y as f64 + 0.5);
        let places: [[f64; LANES]; 2] = std::array::from_fn(|axis| {
            let (across, down, origin) = match axis {
                0 => (self.place.a, self.place.c * row, self.place.tx),
                _ => (self.place.b, self.place.d * row, self.place.ty),
            };
            HALVES.map(|half| {
                let point = across * (left + half) + down + origin;
                (point - self.base[axis]) / self.extent[axis] * self.size[axis] - self.origin[axis]
            })
        });
        if !places.as_flattened().iter().all(|place| place.abs() < 1e9) {
            return self.colors_one_by_one(first, y);
        }
        let [x, y] =
            [Spots::new(&places[0], self.width, self.is_nearest), Spots::new(&places[1], self.height, self.is_nearest)];
        sampled(&self.image(), &x, &y)
    }

    fn colors_one_by_one(&self, first: usize, y: usize) -> Colors {
        let image = self.image();
        let mut corners = [[[0; 4]; LANES]; 4];
        let (mut across, mut down) = ([0.0; LANES], [0.0; LANES]);
        for index in 0..LANES {
            let [x, y] = self.place(first + index, y);
            if let (Some(x), Some(y)) = (self.spot(x, image.width), self.spot(y, image.height)) {
                let (upper, lower) = (image.row(y.first), image.row(y.second));
                let levels = [upper[x.first], upper[x.second], lower[x.first], lower[x.second]];
                corners.iter_mut().zip(levels).for_each(|(corner, level)| corner[index] = level);
                (across[index], down[index]) = (x.blend, y.blend);
            }
        }
        between(&corners, &across, &down)
    }

    fn spot(&self, at: f64, count: usize) -> Option<Spot> {
        if at.abs() < 1e9 { Some(Spot::new(at, count, self.is_nearest)) } else { None }
    }
}

fn span(low: f64, high: f64, count: usize) -> Range<usize> {
    let limit = count as f64;
    let start = most(0.0, least(limit - 1.0, (low * limit).floor() - 1.0));
    start as usize..most(start + 1.0, least(limit, (high * limit).ceil() + 1.0)) as usize
}

fn taps(places: &[usize], count: usize, length: usize, quality: Quality) -> Taps {
    let step = length as f64 / count as f64;
    let (stride, start) = if quality == Quality::Medium || count == 1 {
        (step, step / 2.0)
    } else {
        ((length - 1) as f64 / (count - 1) as f64, 0.5)
    };
    let mut taps = Taps::default();
    for &index in places {
        taps.add(start + index as f64 * stride, step, length, quality);
    }
    taps
}

fn moved(visible: &Range<usize>, made: &Range<usize>, position: impl Fn(usize) -> f64) -> Option<Vec<usize>> {
    let shift = visible.start as i64 - whole_pixel(position(visible.start))?;
    let last = made.len() as i64 - 1;
    let place = |x: usize| {
        let at = x as i64 - shift;
        (whole_pixel(position(x)) == Some(at)).then(|| made.start + at.min(last).max(0) as usize)
    };
    visible.clone().map(place).collect()
}
