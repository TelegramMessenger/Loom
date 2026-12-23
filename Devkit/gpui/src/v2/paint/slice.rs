use super::*;

const LONGEST: usize = 64;
const SHORTEST_CUT: f32 = 16.;
const KEY_STEPS: f32 = 256.;
const STRAIGHT: f32 = 1. / 2048.;

/// What a shadow needs to know about the only path that casts it.
pub(super) struct Outline {
    pub bounds: Rect,
    pub slices: Option<Slices>,
}

/// A path whose straight middle is taken out. Its shadow is the shadow of the
/// whole path with the columns and rows after `at` repeated `cut` times.
pub(super) struct Slices {
    pub path: Vec<u8>,
    pub matrix: Transform,
    pub key: Vec<u8>,
    at: [f32; 2],
    cut: [f32; 2],
}

impl Slices {
    /// The whole pixels that the cut path covers, if the path has `bounds`.
    pub fn shrink(&self, bounds: Rect) -> Rect {
        let (x, y) = (bounds.left().0.floor(), bounds.top().0.floor());
        let whole = |end: f32| ((end * KEY_STEPS).round() / KEY_STEPS).ceil();
        rect(
            x,
            y,
            whole(bounds.right().0 - self.cut[0]) - x,
            whole(bounds.bottom().0 - self.cut[1]) - y,
        )
    }

    /// Where the repeated middle of the cut `area` starts and how long it is,
    /// in parts of that area.
    pub fn repeated(&self, area: Rect) -> [f32; 4] {
        let size = area.size;
        [
            (self.at[0] - area.left().0) / size.width.0,
            (self.at[1] - area.top().0) / size.height.0,
            self.cut[0] / size.width.0,
            self.cut[1] / size.height.0,
        ]
    }
}

struct Axis {
    stops: [(f32, f32); LONGEST * 4 + 2],
    len: usize,
}

impl Axis {
    const EMPTY: Self = Self {
        stops: [(0., 0.); LONGEST * 4 + 2],
        len: 0,
    };

    fn add(&mut self, points: &[[f32; 2]], axis: usize) -> bool {
        let cross = 1 - axis;
        if points
            .iter()
            .all(|p| (p[cross] - points[0][cross]).abs() < STRAIGHT)
        {
            return true;
        }
        let end = points
            .iter()
            .map(|p| p[axis])
            .fold(f32::NEG_INFINITY, f32::max);
        for p in points {
            self.stops[self.len] = (p[axis], end);
            self.len += 1;
        }
        false
    }

    fn widest_gap(&mut self) -> Option<(f32, f32)> {
        let stops = &mut self.stops[..self.len];
        stops.sort_unstable_by(|a, b| a.0.total_cmp(&b.0));
        if stops.first()?.0.is_nan() || stops.last()?.0.is_nan() {
            return None;
        }
        let mut covered = f32::NEG_INFINITY;
        let mut before = covered;
        let mut previous = covered;
        stops
            .windows(2)
            .filter_map(|pair| {
                let (low, end) = pair[0];
                let high = pair[1].0;
                if previous != low {
                    before = covered;
                    previous = low;
                }
                covered = covered.max(end);
                let limit = if low == high { before } else { covered };
                (limit <= low).then_some((low, high))
            })
            .max_by(|a, b| (a.1 - a.0).total_cmp(&(b.1 - b.0)))
    }
}

/// Takes the middle out of a filled path drawn with the scale of `m`, so far
/// from its corners that a blur reaching `reach` pixels can't tell. Takes only
/// whole pixels if `whole`.
pub(super) fn slices(item: &Record, m: Transform, reach: f32, whole: bool) -> Option<Slices> {
    let commands = item.path?;
    if item.op != 6
        || word(item.p, 16) == 1
        || commands.len() > LONGEST * 28
        || m.kx != 0.
        || m.ky != 0.
        || m.sx <= 0.
        || m.sx != m.sy
    {
        return None;
    }
    let mut axes = [Axis::EMPTY; 2];
    let pixels = |[x, y]: [f32; 2]| [x * m.sx + m.tx, y * m.sy + m.ty];
    let (mut from, mut start) = ([0f32; 2], [0f32; 2]);
    let mut straight = 0u64;
    let mut has_edges = false;
    let mut key_len = item.p.len() - 16;
    let mut add = |points: &[[f32; 2]]| axes[0].add(points, 0) | axes[1].add(points, 1);
    for (i, command) in commands.as_chunks::<28>().0.iter().enumerate() {
        let verb = word(command, 0);
        key_len += 4;
        match verb {
            0 => {
                if has_edges {
                    add(&[from, start]);
                }
                start = pixels(floats(command, 4));
                from = start;
                key_len += 8;
            }
            1..=3 => {
                let count = verb as usize;
                let mut points = [from; 4];
                for (n, point) in points[1..=count].iter_mut().enumerate() {
                    *point = pixels(floats(command, 4 + 8 * n));
                }
                if add(&points[..=count]) {
                    straight |= 1 << i;
                }
                from = points[count];
                key_len += 8 * count;
                has_edges = true;
            }
            4 => {
                add(&[from, start]);
                from = start;
                has_edges = true;
            }
            _ => return None,
        }
    }
    add(&[from, start]);
    let (mut at, mut cut) = ([0f32; 2], [0f32; 2]);
    for (axis, projection) in axes.iter_mut().enumerate() {
        let Some((low, high)) = projection.widest_gap() else {
            continue;
        };
        let kept = low.ceil() + reach + 1.;
        let length = if whole {
            (high.floor() - reach - 1. - kept).floor()
        } else {
            high - reach - 1. - kept
        };
        if length >= SHORTEST_CUT {
            (at[axis], cut[axis]) = (kept, length);
        }
    }
    if cut == [0.; 2] {
        return None;
    }
    let mut path = commands.to_vec();
    let mut key = Vec::with_capacity(key_len);
    key.extend_from_slice(&item.p[16..]);
    let scaled = cut.map(|length| length / m.sx);
    let kept = [(at[0] - m.tx) / m.sx, (at[1] - m.ty) / m.sx];
    for (i, command) in path.as_chunks_mut::<28>().0.iter_mut().enumerate() {
        key.extend_from_slice(&command[..4]);
        let count = match word(command, 0) {
            0 | 1 => 1,
            4 => continue,
            n => n as usize,
        };
        for n in 0..count {
            let source = if straight & (1 << i) == 0 {
                n
            } else {
                count - 1
            };
            let mut point: [f32; 2] = floats(command, 4 + 8 * source);
            for (axis, origin) in [m.tx, m.ty].into_iter().enumerate() {
                if cut[axis] > 0. && point[axis] * m.sx + origin > at[axis] {
                    point[axis] = (point[axis] - scaled[axis]).max(kept[axis]);
                }
                let place = 4 + 8 * n + 4 * axis;
                command[place..place + 4].copy_from_slice(&point[axis].to_le_bytes());
                key.extend(((pixels(point)[axis] * KEY_STEPS).round() as i32).to_le_bytes());
            }
        }
    }
    Some(Slices {
        path,
        matrix: m,
        key,
        at,
        cut,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn last_equal_gap_and_whole_cut() {
        let mut path = Vec::new();
        for x in [-18.25f32, 0., 18.25] {
            for (verb, y) in [(0u32, 0f32), (1, 10.)] {
                path.extend(verb.to_le_bytes());
                path.extend(x.to_le_bytes());
                path.extend(y.to_le_bytes());
                path.extend([0; 16]);
            }
        }
        let path = path.into();
        let mut item = Record::leaf(6, &[0; 20]);
        item.path = Some(&path);
        let cut = slices(&item, Transform::default(), 0., true).unwrap();
        assert_eq!(cut.at, [1., 0.]);
        assert_eq!(cut.cut, [16., 0.]);
        let area = cut.shrink(rect(-19., 0., 38., 10.));
        assert_eq!(cut.repeated(area), [20. / 22., 0., 16. / 22., 0.]);
        let subpixel = slices(&item, Transform::default(), 0., false).unwrap();
        assert_eq!(subpixel.cut, [16.25, 0.]);
    }

    #[test]
    fn touching_spans() {
        let mut axis = Axis::EMPTY;
        assert!(axis.add(&[[0., 0.], [4., STRAIGHT / 2.]], 0));
        assert_eq!(axis.widest_gap(), None);
        assert!(!axis.add(&[[0., 0.], [4., STRAIGHT]], 0));
        axis.add(&[[4., 0.], [10., 1.]], 0);
        assert_eq!(axis.widest_gap(), Some((4., 4.)));
        axis.add(&[[f32::NAN, 0.], [40., 1.]], 0);
        assert_eq!(axis.widest_gap(), None);
    }
}
