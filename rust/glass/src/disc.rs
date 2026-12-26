#![forbid(unsafe_code)]

pub const CELL_LIMIT: usize = 20_000;
pub const OBSTACLE_LIMIT: usize = 64;
pub const TERM_LIMIT: usize = 16;
pub const WORK_LIMIT: usize = 2_000_000;

const SLACK: f64 = 1e-9;
const SMALLEST: f64 = 1e-280;

pub enum Candidates<'a, T = f64> {
    Points(&'a [[T; 2]]),
    Grid { step: f64, margin: f64 },
}

#[derive(Clone, Copy, Debug)]
pub enum Term {
    Size,
    Distance([f64; 2]),
    Room(f64),
    Gap {
        spacing: f64,
        overlap: f64,
        cap: f64,
    },
    Balance([f64; 2]),
    Align(f64),
    Noise(i64),
}

#[derive(Clone, Copy, Debug)]
pub struct Weighted {
    pub term: Term,
    pub weight: f64,
    pub times: f64,
}

#[derive(Clone, Copy, Debug)]
pub struct Nearest<'a> {
    pub target: [f64; 2],
    pub reach: Option<f64>,
    pub inset: f64,
    pub clearance: f64,
    pub terms: &'a [Weighted],
}

#[derive(Clone, Copy, Debug)]
pub struct Best<'a> {
    pub limit: f64,
    pub minimum: f64,
    pub room: [f64; 3],
    pub ease: [f64; 3],
    pub terms: &'a [Weighted],
}

pub enum Request<'a> {
    Nearest(Nearest<'a>),
    Best(Best<'a>),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Placement {
    Nearest([f64; 2]),
    Best([f64; 3]),
}

pub fn place<T: Copy + Into<f64>>(
    size: [T; 2],
    candidates: Candidates<'_, T>,
    rectangles: &[[T; 4]],
    discs: &[[T; 3]],
    request: Request<'_>,
) -> Option<Placement> {
    let size = size.map(Into::into);
    if !finite(size)
        || size.into_iter().any(|v| v <= 0.0)
        || rectangles.len() > OBSTACLE_LIMIT
        || discs.len() > OBSTACLE_LIMIT
    {
        return None;
    }

    let term_count = match &request {
        Request::Nearest(nearest) => {
            if !finite(nearest.target) {
                return None;
            }
            if nearest.terms.len() <= TERM_LIMIT && nearest.terms.iter().all(valid_term) {
                nearest.terms.len()
            } else {
                0
            }
        }
        Request::Best(best) => {
            if !finite(best.room)
                || !finite(best.ease)
                || best.terms.is_empty()
                || best.terms.len() > TERM_LIMIT
                || !best.terms.iter().all(valid_term)
            {
                return None;
            }
            best.terms.len()
        }
    };

    let points = match candidates {
        Candidates::Points(points) => {
            if points.len() > CELL_LIMIT {
                return None;
            }
            points
                .iter()
                .map(|point| {
                    let point = point.map(Into::into);
                    finite(point).then_some(point)
                })
                .collect::<Option<Vec<_>>>()?
        }
        Candidates::Grid { step, margin } => grid(size, step, margin)?,
    };

    if points.len() * (rectangles.len() + discs.len() * (2 + term_count)) > WORK_LIMIT {
        return None;
    }

    let mut edges = Vec::with_capacity(rectangles.len());
    for rect in rectangles {
        let rect = rect.map(Into::into);
        if !finite(rect) {
            return None;
        }
        let [x, y, width, height] = rect;
        edges.push([x, y, x + width, y + height]);
    }
    let mut circles = Vec::with_capacity(discs.len());
    for disc in discs {
        let disc = disc.map(Into::into);
        if !finite(disc) {
            return None;
        }
        let [x, y, radius] = disc;
        circles.push([x, y, radius, radius.abs()]);
    }
    let search = Search {
        size,
        points: &points,
        edges: &edges,
        circles: &circles,
    };
    match request {
        Request::Nearest(options) => search.nearest(options).map(Placement::Nearest),
        Request::Best(options) => search.best(options).map(Placement::Best),
    }
}

fn finite<const N: usize>(values: [f64; N]) -> bool {
    values.into_iter().all(f64::is_finite)
}

fn valid_term(weighted: &Weighted) -> bool {
    match weighted.term {
        Term::Distance(point) | Term::Balance(point) => finite(point),
        Term::Align(width) => width > 0.0,
        _ => true,
    }
}

pub fn grid([width, height]: [f64; 2], step: f64, margin: f64) -> Option<Vec<[f64; 2]>> {
    if !finite([width, height, step, margin]) || step <= 0.0 {
        return None;
    }
    let columns = ((width - 2.0 * margin) / step).floor() + 1.0;
    let rows = ((height - 2.0 * margin) / step).floor() + 1.0;
    if columns < 1.0 || rows < 1.0 {
        return Some(Vec::new());
    }
    let right = width - margin;
    let bottom = height - margin;
    let cells = columns * rows;
    if cells > CELL_LIMIT as f64
        || margin + step <= margin
        || bottom + step <= bottom
        || right + step <= right
    {
        return None;
    }
    let mut points = Vec::with_capacity(cells as usize);
    let mut rows_left = rows as usize + 1;
    let mut y = margin;
    while y <= bottom {
        rows_left = rows_left.checked_sub(1)?;
        let mut x = margin;
        while x <= right {
            if points.len() == CELL_LIMIT {
                return None;
            }
            points.push([x, y]);
            x += step;
        }
        y += step;
    }
    Some(points)
}

pub fn noise(seed: i64) -> f64 {
    let mut value = (seed as u64).wrapping_add(0x9E37_79B9_7F4A_7C15);
    value = (value ^ (value >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    value = (value ^ (value >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    ((value ^ (value >> 31)) >> 11) as f64 / (1_u64 << 53) as f64
}

fn min(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn max(a: f64, b: f64) -> f64 {
    if a < b { b } else { a }
}

fn farther(square: f64, limit: f64) -> bool {
    square > SMALLEST && square > limit * limit * (1.0 + SLACK)
}

fn nearer(dx: f64, dy: f64, limit: f64) -> bool {
    let square = dx * dx + dy * dy;
    limit > 0.0
        && !farther(square, limit)
        && ((square > SMALLEST && square < limit * limit * (1.0 - SLACK)) || dx.hypot(dy) < limit)
}

fn offset([x, y]: [f64; 2], [left, top, right, bottom]: [f64; 4]) -> [f64; 2] {
    [min(max(x, left), right) - x, min(max(y, top), bottom) - y]
}

fn rectangle_room(point: [f64; 2], edges: &[[f64; 4]]) -> f64 {
    let mut room = f64::MAX;
    for &edge in edges {
        let [dx, dy] = offset(point, edge);
        if !farther(dx * dx + dy * dy, room) {
            room = min(room, dx.hypot(dy));
        }
    }
    room
}

struct Search<'a> {
    size: [f64; 2],
    points: &'a [[f64; 2]],
    edges: &'a [[f64; 4]],
    circles: &'a [[f64; 4]],
}

impl Search<'_> {
    fn nearest(
        &self,
        Nearest {
            target: [tx, ty],
            reach,
            inset,
            clearance,
            ..
        }: Nearest<'_>,
    ) -> Option<[f64; 2]> {
        let [width, height] = self.size;
        let inner_width = width - 2.0 * inset;
        let inner_height = height - 2.0 * inset;
        if !(inner_width >= 0.0 && inner_height >= 0.0) {
            return None;
        }
        let max_x = inset + inner_width;
        let max_y = inset + inner_height;
        let mut result = None;
        let mut distance = f64::MAX;
        'candidates: for &[x, y] in self.points {
            let dx = x - tx;
            let dy = y - ty;
            if farther(dx * dx + dy * dy, distance) {
                continue;
            }
            let d = dx.hypot(dy);
            if !(d < distance
                && reach.is_none_or(|limit| d <= limit)
                && x >= inset
                && x < max_x
                && y >= inset
                && y < max_y)
            {
                continue;
            }
            for &edge in self.edges {
                let [ex, ey] = offset([x, y], edge);
                if nearer(ex, ey, clearance) {
                    continue 'candidates;
                }
            }
            for &[cx, cy, radius, _] in self.circles {
                if nearer(cx - x, cy - y, radius) {
                    continue 'candidates;
                }
            }
            result = Some([x, y]);
            distance = d;
        }
        result
    }

    fn best(
        &self,
        Best {
            limit,
            minimum,
            room: [edge_unit, rect_unit, disc_unit],
            ease: [base, more, range],
            terms,
        }: Best<'_>,
    ) -> Option<[f64; 3]> {
        let [width, height] = self.size;
        let largest = base + more;
        let bounded = minimum > 0.0 && base >= 0.0 && more >= 0.0 && range > 0.0;
        let mut gains = [0.0; TERM_LIMIT];
        for i in (0..terms.len() - 1).rev() {
            gains[i] = gains[i + 1]
                + if bounded {
                    largest_gain(terms[i + 1], limit * largest)
                } else {
                    f64::INFINITY
                };
        }
        let mut best = -f64::MAX;
        let mut result = None;
        'candidates: for (index, &[x, y]) in self.points.iter().enumerate() {
            let edge_room = min(min(x, width - x), min(y, height - y));
            let mut size = min(limit, edge_room / edge_unit);
            if bounded && size * largest < minimum {
                continue;
            }

            let obstacle_room = rectangle_room([x, y], self.edges);
            size = min(size, obstacle_room / rect_unit);
            if bounded && size * largest < minimum {
                continue;
            }

            for &[cx, cy, radius, abs_radius] in self.circles {
                let dx = cx - x;
                let dy = cy - y;
                let reach =
                    (size + radius) * disc_unit + (size.abs() + abs_radius) * disc_unit * SLACK;
                if disc_unit > 0.0 && reach > 0.0 && farther(dx * dx + dy * dy, reach) {
                    continue;
                }
                size = min(size, dx.hypot(dy) / disc_unit - radius);
                if bounded && size * largest < minimum {
                    continue 'candidates;
                }
            }
            let edge_gap = edge_room - edge_unit * size;
            size *= base + more * min(1.0, max(0.0, edge_gap / range));
            if !matches!(
                size.partial_cmp(&minimum),
                Some(std::cmp::Ordering::Greater | std::cmp::Ordering::Equal)
            ) {
                continue;
            }

            let mut score = 0.0;
            for (i, weighted) in terms.iter().enumerate() {
                let gain = gains[i];
                let value = feature(
                    weighted.term,
                    [x, y],
                    size,
                    index,
                    self.circles,
                    edge_room,
                    obstacle_room,
                );
                score += weighted.weight * value * weighted.times;
                if score + gain + (score.abs() + gain) * SLACK < best {
                    continue 'candidates;
                }
            }
            if score > best {
                best = score;
                result = Some([x, y, size]);
            }
        }
        result
    }
}

fn largest_gain(weighted: Weighted, size: f64) -> f64 {
    let same_sign = weighted.weight.is_sign_negative() == weighted.times.is_sign_negative();
    let largest = match weighted.term {
        Term::Distance(_) | Term::Balance(_) | Term::Align(_) => {
            return if same_sign { f64::INFINITY } else { 0.0 };
        }
        Term::Noise(_) => 1.0,
        Term::Size => size,
        Term::Room(cap) => cap,
        Term::Gap { overlap, cap, .. } => {
            if overlap >= 0.0 {
                cap
            } else {
                f64::INFINITY
            }
        }
    };
    if largest >= 0.0 && same_sign {
        weighted.weight * largest * weighted.times
    } else {
        f64::INFINITY
    }
}

fn feature(
    term: Term,
    [x, y]: [f64; 2],
    size: f64,
    index: usize,
    circles: &[[f64; 4]],
    edge_room: f64,
    obstacle_room: f64,
) -> f64 {
    match term {
        Term::Size => size,
        Term::Distance([px, py]) => (x - px).hypot(y - py),
        Term::Room(cap) => min(min(edge_room, obstacle_room), cap),
        Term::Gap {
            spacing,
            overlap,
            cap,
        } => {
            let mut gap = if cap > 0.0 { cap } else { f64::MAX };
            for &[cx, cy, radius, _] in circles {
                let dx = cx - x;
                let dy = cy - y;
                let around = spacing * (radius + size);
                let reach = gap + around + (gap.abs() + around.abs()) * SLACK;
                if reach > 0.0 && farther(dx * dx + dy * dy, reach) {
                    continue;
                }
                gap = min(gap, dx.hypot(dy) - around);
            }
            if gap < 0.0 {
                gap * overlap
            } else {
                min(gap, cap)
            }
        }
        Term::Balance([bx, by]) => {
            let mut sx = x * size * size;
            let mut sy = y * size * size;
            let mut sum = size * size;
            for &[cx, cy, radius, _] in circles {
                let weight = radius * radius;
                sx += cx * weight;
                sy += cy * weight;
                sum += weight;
            }
            (sx / sum - bx).hypot(sy / sum - by)
        }
        Term::Align(width) => {
            let mut aligned = 0.0;
            for &[cx, cy, _, _] in circles {
                let dx = (cx - x).abs();
                let dy = (cy - y).abs();
                if dy < width {
                    aligned += 1.0 - dy / width;
                }
                if dx < width {
                    aligned += 1.0 - dx / width;
                }
            }
            aligned
        }
        Term::Noise(seed) => noise(seed.wrapping_add(index as i64)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn nearest(reach: Option<f64>, clearance: f64) -> Request<'static> {
        Request::Nearest(Nearest {
            target: [0.0; 2],
            reach,
            inset: 5.0,
            clearance,
            terms: &[],
        })
    }

    #[test]
    fn exact_clearance_and_reach_fit() {
        let point = [30.0, 20.0];
        let reach = 30.0_f64.hypot(20.0);
        let solve = |reach, clearance, radius| {
            place(
                [100.0, 60.0],
                Candidates::Points(&[point]),
                &[[33.0, 24.0, 10.0, 10.0]],
                &[[18.0, 15.0, radius]],
                nearest(reach, clearance),
            )
        };
        assert_eq!(
            solve(Some(reach), 5.0, 13.0),
            Some(Placement::Nearest(point))
        );
        assert_eq!(solve(Some(reach.next_down()), 5.0, 13.0), None);
        assert_eq!(solve(None, 5.0_f64.next_up(), 13.0), None);
        assert_eq!(solve(None, 5.0, 13.0_f64.next_up()), None);
    }

    #[test]
    fn nearest_keeps_first_tie_and_excludes_upper_inset_edge() {
        let target = [50.0, 30.0];
        let request = || {
            Request::Nearest(Nearest {
                target,
                reach: None,
                inset: 5.0,
                clearance: 0.0,
                terms: &[],
            })
        };
        let points = [[60.0_f32, 30.0], [40.0, 30.0]];
        assert_eq!(
            place(
                [100.0, 60.0],
                Candidates::Points(&points),
                &[],
                &[],
                request()
            ),
            Some(Placement::Nearest([60.0, 30.0])),
        );
        assert_eq!(
            place(
                [100.0, 60.0],
                Candidates::Points(&[[95.0, 30.0]]),
                &[],
                &[],
                request()
            ),
            None
        );
        assert_eq!(
            place(
                [100.0, 60.0],
                Candidates::Points(&[[f64::INFINITY, 30.0]]),
                &[],
                &[],
                request()
            ),
            None
        );
    }

    #[test]
    fn grid_preserves_row_major_order_and_rejects_unbounded_work() {
        assert_eq!(
            grid([10.0, 8.0], 3.0, 2.0).unwrap(),
            [
                [2.0, 2.0],
                [5.0, 2.0],
                [8.0, 2.0],
                [2.0, 5.0],
                [5.0, 5.0],
                [8.0, 5.0]
            ]
        );
        assert_eq!(grid([1.0, 19_999.0], 1.0, 0.0), None);
        assert_eq!(grid([1.0, 20_000.0], 1.0, 0.5).unwrap().len(), CELL_LIMIT);
        assert_eq!(grid([360.0, 220.0], 1.0, 1e19), Some(Vec::new()));
        assert_eq!(grid([4e19; 2], 1.0, 2e19), None);
        assert_eq!(grid([1.0; 2], 0.0, 0.0), None);
        assert_eq!(
            place(
                [100.0, 60.0],
                Candidates::Points(&[[30.0, 20.0]]),
                &[[0.0; 4]; 65],
                &[],
                nearest(None, 0.0)
            ),
            None
        );
        let term = Weighted {
            term: Term::Size,
            weight: 1.0,
            times: 1.0,
        };
        let terms = [term; TERM_LIMIT];
        let solve = |step| {
            place(
                [400.0; 2],
                Candidates::Grid { step, margin: 0.0 },
                &[],
                &[[10.0, 10.0, 1.0]; 64],
                Request::Best(Best {
                    limit: 1.0,
                    minimum: 0.0,
                    room: [1.0; 3],
                    ease: [1.0, 0.0, 1.0],
                    terms: &terms,
                }),
            )
        };
        assert_eq!(solve(3.0), None);
        assert!(solve(40.0).is_some());
    }

    #[test]
    fn best_size_matches_unpruned_search_at_extreme_scales() {
        let terms = [Weighted {
            term: Term::Size,
            weight: 2.0,
            times: 1.0,
        }];
        for unit in [1.0, 1e-160, 1e150] {
            let bounds = [100.0 * unit, 60.0 * unit];
            let room = [20.0 * unit, 18.0 * unit, 10.0 * unit];
            let range = 14.0 * unit;
            let rects = [[20.0 * unit, 10.0 * unit, 4.0 * unit, 8.0 * unit]];
            let discs = [
                [15.0 * unit, 50.0 * unit, 0.7],
                [70.0 * unit, 10.0 * unit, 0.2],
            ];
            for seed in 0..32 {
                let points: [_; 150] = std::array::from_fn(|i| {
                    let index = seed * 1000 + i as i64 * 2;
                    [noise(index) * bounds[0], noise(index + 1) * bounds[1]]
                });
                for minimum in [-10.0, 0.0, 0.3, 0.8] {
                    let mut expected = None;
                    let mut best = -f64::MAX;
                    for [x, y] in points {
                        let edge_room = x.min(bounds[0] - x).min(y.min(bounds[1] - y));
                        let [left, top, width, height] = rects[0];
                        let rect_room = ((x.max(left).min(left + width)) - x)
                            .hypot(y.max(top).min(top + height) - y);
                        let mut size = 1.05_f64.min(edge_room / room[0]).min(rect_room / room[1]);
                        for [cx, cy, radius] in discs {
                            size = size.min((cx - x).hypot(cy - y) / room[2] - radius);
                        }
                        size *= 0.9 + 0.1 * ((edge_room - room[0] * size) / range).clamp(0.0, 1.0);
                        if size >= minimum && size > best {
                            best = size;
                            expected = Some(Placement::Best([x, y, size]));
                        }
                    }
                    assert_eq!(
                        place(
                            bounds,
                            Candidates::Points(&points),
                            &rects,
                            &discs,
                            Request::Best(Best {
                                limit: 1.05,
                                minimum,
                                room,
                                ease: [0.9, 0.1, range],
                                terms: &terms,
                            })
                        ),
                        expected,
                    );
                }
            }
        }
    }

    #[test]
    fn score_after_a_negative_partial_sum_can_still_win() {
        let points = [[30.0, 30.0], [50.0, 30.0], [70.0, 30.0]];
        let terms = [
            Weighted {
                term: Term::Distance([30.0, 30.0]),
                weight: -1.0,
                times: 1.0,
            },
            Weighted {
                term: Term::Distance([30.0, 30.0]),
                weight: 2.0,
                times: 1.0,
            },
        ];
        let result = place(
            [100.0, 60.0],
            Candidates::Points(&points),
            &[],
            &[],
            Request::Best(Best {
                limit: 1.0,
                minimum: 0.1,
                room: [1.0; 3],
                ease: [1.0, 0.0, 1.0],
                terms: &terms,
            }),
        );
        assert_eq!(result, Some(Placement::Best([70.0, 30.0, 1.0])));
    }
}
