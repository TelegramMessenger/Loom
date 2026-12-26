const BOUNDS_PIECES: usize = 256;
const OUTLINE_PIECES: usize = 24;
const SAMPLES: usize = 4;
const MAX_DIMENSION: usize = 4096;
const MAX_SAFE_COORDINATE: f64 = 1e100;

pub type Point<T = f64> = [T; 2];
pub type Rect = [f64; 4];

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Step<T = f64> {
    Move(Point<T>),
    Line(Point<T>),
    Quad(Point<T>, Point<T>),
    Cubic(Point<T>, Point<T>, Point<T>),
    Close,
}

impl<T> Step<T> {
    fn map<U>(self, map: impl Fn(Point<T>) -> Point<U>) -> Step<U> {
        match self {
            Self::Move(a) => Step::Move(map(a)),
            Self::Line(a) => Step::Line(map(a)),
            Self::Quad(a, b) => Step::Quad(map(a), map(b)),
            Self::Cubic(a, b, c) => Step::Cubic(map(a), map(b), map(c)),
            Self::Close => Step::Close,
        }
    }
}

impl Step<f32> {
    pub fn widened(self) -> Step {
        self.map(|point| point.map(f64::from))
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Fitted {
    pub steps: Vec<Step>,
    pub bounds: Rect,
}

pub struct Outline {
    pub steps: Vec<Step>,
    pub bounds: Rect,
    pub rect: Rect,
    edges: Vec<Edge>,
    source_rect: Rect,
    scale: f64,
}

impl Outline {
    pub fn coverage(&self, width: usize, height: usize) -> Option<Vec<u8>> {
        rasterize(&self.edges, self.source_rect, self.scale, width, height)
    }
}

pub fn fit(steps: &[Step], rect: Rect, frame: Option<&[Step]>) -> Option<Fitted> {
    let [sx, sy, sw, sh] = standardized(bounds(steps)?);
    let [x, y, width, height] = standardized(rect);
    if !(sw > 0.0 && sh > 0.0 && width > 0.0 && height > 0.0) {
        return None;
    }
    let scale = swift_min(width / sw, height / sh);
    let dx = x + (width - sw * scale) / 2.0 - sx * scale;
    let dy = y + (height - sh * scale) / 2.0 - sy * scale;
    let [vx, vy, vw, vh] = if let Some(frame) = frame {
        standardized(bounds(frame)?)
    } else {
        [sx, sy, sw, sh]
    };
    let map = |[px, py]: Point| [px * scale + dx, py * scale + dy];
    Some(Fitted {
        steps: frame
            .unwrap_or(steps)
            .iter()
            .map(|step| step.map(map))
            .collect(),
        bounds: [vx * scale + dx, vy * scale + dy, vw * scale, vh * scale],
    })
}

pub fn bounds(steps: &[Step]) -> Option<Rect> {
    let mut extrema = None;
    let mut last = [0.0; 2];
    let mut start = last;
    let mut ring_has_point = false;
    for &step in steps {
        match step {
            Step::Move(point) => {
                start = point;
                last = point;
                ring_has_point = false;
                continue;
            }
            Step::Close => {
                last = start;
                ring_has_point = false;
                continue;
            }
            _ => {}
        }
        if !ring_has_point {
            include(&mut extrema, last);
            ring_has_point = true;
        }

        match step {
            Step::Line(point) => {
                include(&mut extrema, point);
                last = point;
            }
            Step::Quad(a, b) => {
                let low = coords(|i| swift_min(last[i], swift_min(a[i], b[i])));
                let high = coords(|i| swift_max(last[i], swift_max(a[i], b[i])));
                if !inside(extrema, low, high) {
                    for index in 1..=BOUNDS_PIECES {
                        let t = index as f64 * (1.0 / BOUNDS_PIECES as f64);
                        include(&mut extrema, quad([last, a, b], quad_weights(t)));
                    }
                }
                last = b;
            }
            Step::Cubic(a, b, c) => {
                let low = coords(|i| swift_min(swift_min(last[i], a[i]), swift_min(b[i], c[i])));
                let high = coords(|i| swift_max(swift_max(last[i], a[i]), swift_max(b[i], c[i])));
                if !inside(extrema, low, high) {
                    for index in 1..=BOUNDS_PIECES {
                        let t = index as f64 * (1.0 / BOUNDS_PIECES as f64);
                        include(&mut extrema, cubic([last, a, b, c], cubic_weights(t)));
                    }
                }
                last = c;
            }
            Step::Move(_) | Step::Close => unreachable!(),
        }
    }
    extrema.map(|[low, high]| [low[0], low[1], high[0] - low[0], high[1] - low[1]])
}

pub fn outline(steps: &[Step], bounds: Rect, rect: Rect, origin: Point, scale: f64) -> Outline {
    let shift = |[x, y]: Point| [x - origin[0], y - origin[1]];
    let offset = |rect| {
        let [x, y, w, h] = standardized(rect);
        standardized([x + -origin[0], y + -origin[1], w, h])
    };
    Outline {
        steps: steps.iter().map(|step| step.map(shift)).collect(),
        bounds: offset(bounds),
        rect: offset(rect),
        edges: build_edges(steps),
        source_rect: rect,
        scale,
    }
}

pub fn coverage(
    rings: &[&[Point]],
    rect: Rect,
    scale: f64,
    width: usize,
    height: usize,
) -> Option<Vec<u8>> {
    if !valid_dimensions(width, height) {
        return None;
    }
    let mut edges = Vec::with_capacity(rings.iter().map(|ring| ring.len()).sum());
    for ring in rings {
        if let Some((&first, tail)) = ring.split_first() {
            let mut a = first;
            for b in tail.iter().copied().chain([first]) {
                add_edge(&mut edges, a, b);
                a = b;
            }
        }
    }
    rasterize(&edges, rect, scale, width, height)
}

fn coords(map: impl FnMut(usize) -> f64) -> Point {
    std::array::from_fn(map)
}

fn swift_min(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn swift_max(a: f64, b: f64) -> f64 {
    if a <= b { b } else { a }
}

fn axis(origin: f64, extent: f64) -> [f64; 2] {
    if extent.is_nan() {
        [origin + extent, extent]
    } else if extent < 0.0 {
        [origin + extent, -extent]
    } else {
        [origin, extent.abs()]
    }
}

fn standardized([x, y, width, height]: Rect) -> Rect {
    let [x, width] = axis(x, width);
    let [y, height] = axis(y, height);
    [x, y, width, height]
}

fn include(extrema: &mut Option<[Point; 2]>, point: Point) {
    if let Some([low, high]) = extrema {
        *low = coords(|i| swift_min(low[i], point[i]));
        *high = coords(|i| swift_max(high[i], point[i]));
    } else {
        *extrema = Some([point, point]);
    }
}

fn inside(extrema: Option<[Point; 2]>, control_low: Point, control_high: Point) -> bool {
    let Some([low, high]) = extrema else {
        return false;
    };
    (0..2).all(|i| {
        let magnitude = swift_max(control_low[i].abs(), control_high[i].abs());
        low[i].is_finite()
            && high[i].is_finite()
            && control_low[i].is_finite()
            && control_high[i].is_finite()
            && magnitude <= MAX_SAFE_COORDINATE
            && control_low[i] - magnitude * 1e-13 > low[i]
            && control_high[i] + magnitude * 1e-13 < high[i]
    })
}

const fn quad_weights(t: f64) -> [f64; 3] {
    let u = 1.0 - t;
    [u * u, 2.0 * u * t, t * t]
}

const fn cubic_weights(t: f64) -> [f64; 4] {
    let u = 1.0 - t;
    [u * u * u, 3.0 * u * u * t, 3.0 * u * t * t, t * t * t]
}

fn quad([a, b, c]: [Point; 3], [wa, wb, wc]: [f64; 3]) -> Point {
    coords(|i| wa * a[i] + wb * b[i] + wc * c[i])
}

fn cubic([a, b, c, d]: [Point; 4], [wa, wb, wc, wd]: [f64; 4]) -> Point {
    coords(|i| wa * a[i] + wb * b[i] + wc * c[i] + wd * d[i])
}

const OUTLINE_WEIGHTS: [([f64; 3], [f64; 4]); OUTLINE_PIECES] = {
    let mut weights = [([0.0; 3], [0.0; 4]); OUTLINE_PIECES];
    let mut i = 0;
    while i < OUTLINE_PIECES {
        let t = (i + 1) as f64 / OUTLINE_PIECES as f64;
        weights[i] = (quad_weights(t), cubic_weights(t));
        i += 1;
    }
    weights
};

#[derive(Clone, Copy)]
struct Edge {
    a: Point,
    b: Point,
    low: f64,
    high: f64,
    turn: i64,
}

fn add_edge(edges: &mut Vec<Edge>, a: Point, b: Point) {
    if a[1] != b[1] {
        edges.push(Edge {
            a,
            b,
            low: swift_min(a[1], b[1]),
            high: swift_max(a[1], b[1]),
            turn: if b[1] > a[1] { 1 } else { -1 },
        });
    }
}

fn build_edges(steps: &[Step]) -> Vec<Edge> {
    let mut edges = Vec::with_capacity(steps.len() * 2);
    let mut start = [0.0; 2];
    let mut last = start;
    let mut ring = None;
    for &step in steps {
        match step {
            Step::Move(point) => {
                if let Some((first, end)) = ring.take() {
                    add_edge(&mut edges, end, first);
                }
                start = point;
                last = point;
            }
            Step::Close => {
                if let Some((first, end)) = ring.take() {
                    add_edge(&mut edges, end, first);
                }
                last = start;
            }
            Step::Line(point) => {
                let (_, end) = ring.get_or_insert((last, last));
                add_edge(&mut edges, *end, point);
                *end = point;
                last = point;
            }
            Step::Quad(a, b) => {
                let (_, end) = ring.get_or_insert((last, last));
                for (weights, _) in OUTLINE_WEIGHTS {
                    let point = quad([last, a, b], weights);
                    add_edge(&mut edges, *end, point);
                    *end = point;
                }
                last = b;
            }
            Step::Cubic(a, b, c) => {
                let (_, end) = ring.get_or_insert((last, last));
                for (_, weights) in OUTLINE_WEIGHTS {
                    let point = cubic([last, a, b, c], weights);
                    add_edge(&mut edges, *end, point);
                    *end = point;
                }
                last = c;
            }
        }
    }
    if let Some((first, end)) = ring {
        add_edge(&mut edges, end, first);
    }
    edges
}

fn valid_dimensions(width: usize, height: usize) -> bool {
    (1..=MAX_DIMENSION).contains(&width) && (1..=MAX_DIMENSION).contains(&height)
}

fn rasterize(
    source: &[Edge],
    rect: Rect,
    scale: f64,
    width: usize,
    height: usize,
) -> Option<Vec<u8>> {
    if !valid_dimensions(width, height) {
        return None;
    }
    let mut output = vec![0; width * height];
    if source.is_empty() {
        return Some(output);
    }
    let [min_x, _, _, _] = standardized(rect);
    let max_y = if rect[3] >= 0.0 {
        rect[1] + rect[3]
    } else if rect[3] < 0.0 {
        rect[1]
    } else {
        rect[1] + rect[3]
    };
    let safe = |value: f64| value.abs() <= MAX_SAFE_COORDINATE;
    let bounded = scale > 0.0
        && scale <= 1e50
        && safe(min_x)
        && safe(max_y)
        && source
            .iter()
            .all(|edge| edge.a.into_iter().chain(edge.b).all(safe));
    let mut edges = Vec::new();
    let mut active = Vec::new();
    if bounded {
        edges.extend_from_slice(source);
        edges.sort_by(|a, b| {
            b.high
                .partial_cmp(&a.high)
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        active.reserve(edges.len().min(64));
    } else {
        active.extend_from_slice(source);
    }
    let mut cursor = 0;
    let mut row = vec![0.0; width];
    let mut crossings = Vec::<(f64, i64)>::with_capacity(source.len().min(64));
    for (j, output) in output.chunks_exact_mut(width).enumerate() {
        let mut dirty_min = width;
        let mut dirty_max = 0;
        for s in 0..SAMPLES {
            let y = max_y - (j as f64 + (s as f64 + 0.5) / SAMPLES as f64) / scale;
            while cursor < edges.len() && edges[cursor].high > y {
                active.push(edges[cursor]);
                cursor += 1;
            }
            crossings.clear();
            let mut i = 0;
            while i < active.len() {
                let edge = active[i];
                if bounded && edge.low > y {
                    active.swap_remove(i);
                    continue;
                }
                let [ax, ay] = edge.a;
                let [bx, by] = edge.b;
                if (ay <= y) != (by <= y) {
                    let x = (ax + (y - ay) / (by - ay) * (bx - ax) - min_x) * scale;
                    crossings.push((x, edge.turn));
                }
                i += 1;
            }
            sort_crossings(&mut crossings);
            let mut winding = 0;
            for pair in crossings.windows(2) {
                winding += pair[0].1;
                if winding == 0 {
                    continue;
                }
                let from = swift_max(0.0, pair[0].0);
                let to = swift_min(width as f64, pair[1].0);
                if to <= from {
                    continue;
                }
                let first = from as usize;
                let last = width.min(to.ceil() as usize);
                if first >= last {
                    continue;
                }
                dirty_min = dirty_min.min(first);
                dirty_max = dirty_max.max(last);
                if last == first + 1 {
                    row[first] += to - from;
                } else {
                    row[first] += (first + 1) as f64 - from;
                    for v in &mut row[first + 1..last - 1] {
                        *v += 1.0;
                    }
                    row[last - 1] += to - (last - 1) as f64;
                }
            }
        }
        if dirty_min < dirty_max {
            for x in dirty_min..dirty_max {
                output[x] = swift_max(
                    0.0,
                    swift_min(255.0, (row[x] * 255.0 / SAMPLES as f64).round()),
                ) as u8;
                row[x] = 0.0;
            }
        }
        if bounded && active.is_empty() && cursor == edges.len() {
            break;
        }
    }
    Some(output)
}

fn sort_crossings(crossings: &mut [(f64, i64)]) {
    if let [a, b] = crossings {
        if b.0 < a.0 {
            std::mem::swap(a, b);
        }
        return;
    }
    for run in crossings.split_mut(|(x, _)| x.is_nan()) {
        run.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RECT: Rect = [0.0, 0.0, 4.0, 4.0];
    const SQUARE: [Point; 4] = [[1.0, 1.0], [3.0, 1.0], [3.0, 3.0], [1.0, 3.0]];

    #[test]
    fn coverage_fills_square() {
        assert_eq!(
            coverage(&[&SQUARE], RECT, 1.0, 4, 4),
            Some(vec![0, 0, 0, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 0, 0, 0])
        );
    }

    #[test]
    fn invalid_sizes_and_degenerate_rings() {
        for (width, height) in [(0, 4), (4, 0), (4097, 4), (4, 4097)] {
            assert_eq!(coverage(&[&SQUARE], RECT, 1.0, width, height), None);
        }
        for ring in [&[][..], &[[1.0, 1.0]], &[[0.0, 2.0], [4.0, 2.0]]] {
            assert_eq!(coverage(&[ring], RECT, 1.0, 4, 4), Some(vec![0; 16]));
        }
        let standalone = [
            Step::Move([10.0, 10.0]),
            Step::Close,
            Step::Move([20.0, 20.0]),
        ];
        assert_eq!(bounds(&standalone), None);
        assert_eq!(
            outline(&standalone, RECT, RECT, [0.0; 2], 1.0).coverage(4, 4),
            Some(vec![0; 16])
        );
    }

    #[test]
    fn fits_visible_frame_using_source_transform() {
        let source = [Step::Move([0.0, 0.0]), Step::Line([4.0, 2.0])];
        let frame = [Step::Move([1.0, 0.5]), Step::Line([3.0, 1.5])];
        let fitted = fit(&source, [10.0, 20.0, 8.0, 8.0], Some(&frame)).unwrap();
        assert_eq!(
            fitted.steps,
            [Step::Move([12.0, 23.0]), Step::Line([16.0, 25.0])]
        );
        assert_eq!(fitted.bounds, [12.0, 23.0, 4.0, 2.0]);
        assert_eq!(fit(&source, RECT, Some(&[Step::Move([0.0; 2])])), None);
    }

    #[test]
    fn bounds_sample_curve_extrema() {
        let path = [
            Step::<f32>::Move([0.0, 0.0]).widened(),
            Step::Quad([1.0, 2.0], [2.0, 0.0]),
            Step::Cubic([2.0, -4.0], [4.0, -4.0], [4.0, 0.0]),
        ];
        assert_eq!(bounds(&path), Some([0.0, -3.0, 4.0, 4.0]));
    }

    #[test]
    fn local_origin_changes_geometry_but_not_coverage() {
        let steps = [
            Step::Move(SQUARE[0]),
            Step::Line(SQUARE[1]),
            Step::Line(SQUARE[2]),
            Step::Line(SQUARE[3]),
        ];
        let local = outline(&steps, [1.0, 1.0, 2.0, 2.0], RECT, [2.0, 3.0], 1.0);
        assert_eq!(local.steps[0], Step::Move([-1.0, -2.0]));
        assert_eq!(local.bounds, [-1.0, -2.0, 2.0, 2.0]);
        assert_eq!(local.rect, [-2.0, -3.0, 4.0, 4.0]);
        assert_eq!(local.coverage(4, 4), coverage(&[&SQUARE], RECT, 1.0, 4, 4));
    }
}
