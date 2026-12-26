pub const NORMAL_SIGMA_PIXELS: f64 = 3.2;
pub const THRESHOLD: f32 = 0.5;
pub const SEGMENT_LIMIT: usize = 2_048;
pub const COORDINATE_LIMIT: f64 = 1e6;
pub const WORK_LIMIT: usize = 200_000_000;
pub const ELEMENT_LIMIT: usize = 1 << 15;
pub const ANALYSIS_SEGMENT_LIMIT: usize = 1 << 14;
pub const INTERSECTION_LIMIT: usize = 1_000;
pub const PAIR_LIMIT: usize = 1_000_000;
pub const CACHED_FIELDS: usize = 16;
pub const CACHED_FIELD_PIXELS: usize = 1 << 24;
pub const DEFAULT_TOLERANCE: f64 = 0.02;

pub const MARGIN_TABLE: [[f64; 2]; 9] = [
    [0.0, 8.890357668551713],
    [1.0 / 6.0, 8.890357668551713],
    [31.0 / 96.0, 13.50482282025848],
    [0.375, 15.20403615531149],
    [50.0 / 96.0, 20.28562952656624],
    [53.39189147949219 / 96.0, 21.53216791375664],
    [0.6875, 26.2473000454228],
    [86.0 / 96.0, 33.9567669781506],
    [1.0, 37.90279930729474],
];

pub const DARK_MARGIN_TABLE: [[f64; 2]; 22] = [
    [79.397, 8.890357668551713],
    [80.0, 9.108050347595269],
    [84.0, 10.55233872163963],
    [86.0, 11.28155120366447],
    [90.0, 12.75407376036804],
    [95.0, 14.62043122145985],
    [100.0, 16.51394288682274],
    [104.0, 18.04720109831908],
    [108.0, 19.5959636229923],
    [112.0, 21.15945097432702],
    [118.0, 23.53071199123908],
    [122.0, 25.12794171889977],
    [126.0, 26.73757728463126],
    [130.0, 28.35906798674353],
    [134.0, 29.99190449532945],
    [138.0, 31.6356164888688],
    [142.0, 33.28976861216415],
    [146.0, 34.8158951514297],
    [150.0, 36.24367288349053],
    [154.0, 37.67537878239997],
    [157.0, 38.75173620680967],
    [160.0, 39.83030308810147],
];

pub fn margin(m: f64, dark: bool) -> f64 {
    let (x, table) = if dark {
        (m, DARK_MARGIN_TABLE.as_slice())
    } else {
        (((m - 64.0) / 96.0).clamp(0.0, 1.0), MARGIN_TABLE.as_slice())
    };
    if x <= table[0][0] {
        return table[0][1];
    }
    for (&[left, a], &[right, b]) in table.iter().zip(&table[1..]) {
        if x <= right {
            return a + (b - a) * (x - left) / (right - left);
        }
    }
    table[table.len() - 1][1]
}

pub fn image_rect<T: Into<f64>>(bounds: [T; 4], dark: bool) -> [f64; 4] {
    let bounds = bounds.map(Into::into);
    grow_rect(bounds, margin(swift_min(bounds[2], bounds[3]), dark))
}

pub fn group_clamp(m: f64, spacing: f64, dark: bool) -> f64 {
    swift_max(margin(m, dark), spacing) + 4.0
}

pub fn group_image_rect<T: Into<f64>>(
    bounds: [T; 4],
    m: f64,
    spacing: f64,
    dark: bool,
) -> [f64; 4] {
    grow_rect(bounds.map(Into::into), group_clamp(m, spacing, dark) - 4.0)
}

fn grow_rect([x, y, width, height]: [f64; 4], margin: f64) -> [f64; 4] {
    let (left, top) = ((x - margin).floor(), (y - margin).floor());
    let (right, bottom) = ((x + width + margin).ceil(), (y + height + margin).ceil());
    [left, top, right - left, bottom - top]
}

fn swift_min<T: PartialOrd>(first: T, second: T) -> T {
    if second < first { second } else { first }
}

fn swift_max<T: PartialOrd>(first: T, second: T) -> T {
    if first <= second { second } else { first }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Step<T = f64> {
    Move([T; 2]),
    Line([T; 2]),
    Quad([T; 2], [T; 2]),
    Cubic([T; 2], [T; 2], [T; 2]),
    Close,
}

pub fn fillable<T: Copy + Into<f64>>(steps: &[Step<T>], scale: f64) -> bool {
    segments(steps, 0.5 / scale, ANALYSIS_SEGMENT_LIMIT)
        .is_some_and(|outline| intersections(&outline, INTERSECTION_LIMIT).is_some())
}

pub fn usable<T: Copy + Into<f64>>(values: &[T]) -> bool {
    values
        .iter()
        .all(|&value| value.into().abs() <= COORDINATE_LIMIT)
}

pub fn pixel_size(width: f64, height: f64, scale: f64) -> Option<[usize; 2]> {
    let size = [width, height].map(|side| (side * scale).round());
    size.iter()
        .all(|&side| (3.0..=4096.0).contains(&side))
        .then(|| size.map(|side| side as usize))
}

pub fn affordable(width: usize, height: usize, segments: usize) -> bool {
    if width == 0 || height == 0 || segments == 0 {
        return true;
    }
    width
        .checked_mul(height)
        .and_then(|pixels| pixels.checked_mul(segments))
        .is_some_and(|work| work <= WORK_LIMIT)
}

pub fn segments<T: Copy + Into<f64>>(
    steps: &[Step<T>],
    tolerance: f64,
    limit: usize,
) -> Option<Vec<f32>> {
    let mut outline = Outline {
        tolerance,
        limit,
        segments: Vec::new(),
        at: None,
        start: [0.0; 2],
    };
    let point = |value: [T; 2]| value.map(Into::into);
    for &step in steps {
        match step {
            Step::Move(p) => outline.move_to(point(p))?,
            Step::Line(p) if outline.at.is_some() => outline.line(point(p))?,
            Step::Line(_) => {}
            Step::Quad(b, c) => outline.quad(point(b), point(c))?,
            Step::Cubic(b, c, d) => outline.cubic(point(b), point(c), point(d))?,
            Step::Close => outline.close()?,
        }
    }
    outline.close()?;
    (!outline.segments.is_empty()).then_some(outline.segments)
}

struct Outline {
    tolerance: f64,
    limit: usize,
    segments: Vec<f32>,
    at: Option<[f64; 2]>,
    start: [f64; 2],
}

impl Outline {
    fn move_to(&mut self, point: [f64; 2]) -> Option<()> {
        self.close()?;
        if !usable(&point) {
            return None;
        }
        self.start = point;
        self.at = Some(point);
        Some(())
    }

    fn close(&mut self) -> Option<()> {
        if self.at.is_some() {
            self.line(self.start)?;
        }
        Some(())
    }

    fn line(&mut self, point: [f64; 2]) -> Option<()> {
        if !usable(&point) || self.segments.len() / 4 >= self.limit {
            return None;
        }
        if let Some(from) = self.at.filter(|&from| from != point) {
            self.segments
                .extend([from[0], from[1], point[0], point[1]].map(|value| value as f32));
        }
        self.at = Some(point);
        Some(())
    }

    fn pieces(&self, deviation: f64) -> Option<usize> {
        let count = (deviation / self.tolerance).sqrt().ceil();
        (count <= self.limit as f64).then(|| (count as usize).max(1))
    }

    fn quad(&mut self, b: [f64; 2], c: [f64; 2]) -> Option<()> {
        let Some(a) = self.at else {
            return Some(());
        };
        if !usable(&b) || !usable(&c) {
            return None;
        }
        let count = self.pieces(bend(a, b, c) / 4.0)?;
        for index in 1..=count {
            let t = index as f64 / count as f64;
            let u = 1.0 - t;
            let (p, q, r) = (u * u, 2.0 * u * t, t * t);
            self.line(std::array::from_fn(|axis| {
                (p * a[axis] + q * b[axis]) + r * c[axis]
            }))?;
        }
        Some(())
    }

    fn cubic(&mut self, b: [f64; 2], c: [f64; 2], d: [f64; 2]) -> Option<()> {
        let Some(a) = self.at else {
            return Some(());
        };
        if !usable(&b) || !usable(&c) || !usable(&d) {
            return None;
        }
        let count = self.pieces(swift_max(bend(a, b, c), bend(b, c, d)) * 0.75)?;
        for index in 1..=count {
            let t = index as f64 / count as f64;
            let u = 1.0 - t;
            let (p, q, r, s) = (u * u * u, 3.0 * u * u * t, 3.0 * u * t * t, t * t * t);
            self.line(std::array::from_fn(|axis| {
                ((p * a[axis] + q * b[axis]) + r * c[axis]) + s * d[axis]
            }))?;
        }
        Some(())
    }
}

fn bend(a: [f64; 2], b: [f64; 2], c: [f64; 2]) -> f64 {
    (a[0] - 2.0 * b[0] + c[0]).hypot(a[1] - 2.0 * b[1] + c[1])
}

struct Span {
    low: f32,
    high: f32,
    left: f32,
    right: f32,
    line: [f32; 4],
}

fn overlap(lines: &[[f32; 4]], axis: usize) -> f32 {
    let (mut first, mut last, mut total) = (f32::INFINITY, f32::NEG_INFINITY, 0.0);
    for line in lines {
        let low = swift_min(line[axis], line[axis + 2]);
        let high = swift_max(line[axis], line[axis + 2]);
        first = swift_min(first, low);
        last = swift_max(last, high);
        total = total + high - low;
    }
    if last > first {
        total / (last - first)
    } else {
        f32::INFINITY
    }
}

fn sweep(lines: &[[f32; 4]], axis: usize) -> Vec<Span> {
    let mut spans: Vec<_> = lines
        .iter()
        .map(|&line| {
            let (a, b, c, d) = (line[axis], line[axis + 2], line[1 - axis], line[3 - axis]);
            Span {
                low: swift_min(a, b),
                high: swift_max(a, b),
                left: swift_min(c, d),
                right: swift_max(c, d),
                line,
            }
        })
        .collect();
    spans.sort_by(|a, b| match (a.low.is_nan(), b.low.is_nan()) {
        (true, true) => std::cmp::Ordering::Equal,
        (false, false) => a
            .low
            .partial_cmp(&b.low)
            .expect("конечные числа и бесконечности сравнимы"),
        (left, right) => left.cmp(&right),
    });
    spans
}

pub fn intersections(segments: &[f32], stopping_at: usize) -> Option<usize> {
    let lines = segments.as_chunks::<4>().0;
    let axis = if overlap(lines, 0) < overlap(lines, 1) {
        0
    } else {
        1
    };
    let sorted = sweep(lines, axis);
    let (mut found, mut pairs) = (0, 0);
    for (index, a) in sorted.iter().enumerate() {
        let [ax, ay, bx, by] = a.line;
        let r = [bx - ax, by - ay];
        for b in sorted[index + 1..].iter().take_while(|b| b.low <= a.high) {
            pairs += 1;
            if pairs > PAIR_LIMIT {
                return None;
            }
            if b.left > a.right || b.right < a.left {
                continue;
            }
            let [cx, cy, dx, dy] = b.line;
            let side = [dx - cx, dy - cy];
            let determinant = cross(r, side);
            if determinant == 0.0 {
                continue;
            }
            let q = [cx - ax, cy - ay];
            let t = cross(q, side) / determinant;
            let u = cross(q, r) / determinant;
            if t > 1e-4 && t < 1.0 - 1e-4 && u > 1e-4 && u < 1.0 - 1e-4 {
                found += 1;
                if found > stopping_at {
                    return None;
                }
            }
        }
    }
    Some(found)
}

fn cross([ax, ay]: [f32; 2], [bx, by]: [f32; 2]) -> f32 {
    ax * by - ay * bx
}

pub fn jumps(width: usize, height: usize) -> Vec<usize> {
    let side = width.max(height);
    let mut jump = 1;
    while jump <= side.saturating_sub(1) / 2 {
        jump *= 2;
    }
    let mut jumps = Vec::new();
    while jump > 0 {
        jumps.push(jump);
        jump /= 2;
    }
    jumps
}

pub fn halves(values: &[f32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|&value| half_bits(value).to_le_bytes())
        .collect()
}

pub fn half_bits(value: f32) -> u16 {
    if value.is_nan() {
        return 0x7e00;
    }
    let sign = (value.to_bits() >> 16) as u16 & 0x8000;
    let magnitude = value.abs();
    if magnitude >= 65_520.0 {
        return sign | 0x7c00;
    }
    if magnitude < f32::from_bits(0x3880_0000) {
        return sign | (magnitude / f32::from_bits(0x3380_0000)).round_ties_even() as u16;
    }
    let bits = magnitude.to_bits();
    let exponent = (bits >> 23) - 112;
    let mantissa = (bits & 0x007f_ffff) + 0x0fff + ((bits >> 13) & 1);
    sign | ((exponent << 10) + (mantissa >> 13)) as u16
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn margins_follow_the_captured_light_and_dark_shapes() {
        for (m, expected) in [
            (190.0, 37.90279930729474),
            (160.0, 37.90279930729474),
            (150.0, 33.9567669781506),
            (100.0, 15.20403615531149),
            (80.0, 8.890357668551713),
            (40.0, 8.890357668551713),
        ] {
            assert!((margin(m, false) - expected).abs() <= 1e-12);
        }
        assert!((15.20403615531149..26.2473000454228).contains(&margin(115.0, false)));
        for (m, expected) in [
            (64.0, 8.890357668551713),
            (79.0, 8.890357668551713),
            (80.0, 9.108050347595269),
            (95.0, 14.62043122145985),
            (100.0, 16.51394288682274),
            (114.0, 21.94648645627689),
            (130.0, 28.35906798674353),
            (150.0, 36.24367288349053),
            (160.0, 39.83030308810147),
            (200.0, 39.83030308810147),
        ] {
            assert!((margin(m, true) - expected).abs() <= 0.03);
        }
    }

    #[test]
    fn rectangles_round_outward_and_group_spacing_controls_growth() {
        for (bounds, expected) in [
            (
                [0.110_888_768_504_494_8, 0.0, 199.77822246299098, 190.0],
                [-38.0, -38.0, 276.0, 266.0],
            ),
            (
                [5.8708399882238345, 0.0, 188.25832002355233, 170.0],
                [-33.0, -38.0, 266.0, 246.0],
            ),
            ([0.0, 0.0, 200.0, 180.0], [-38.0, -38.0, 276.0, 256.0]),
            ([0.0, 0.0, 200.0, 150.0], [-34.0, -34.0, 268.0, 218.0]),
        ] {
            assert_eq!(image_rect(bounds, false), expected);
        }
        assert_eq!(
            image_rect([0.0_f32, 0.0, 200.0, 180.0], true),
            [-40.0, -40.0, 280.0, 260.0]
        );
        assert!((group_clamp(114.0, 0.0, true) - 25.94648645627689).abs() <= 0.01);
        for (m, spacing, expected) in [
            (114.0, 20.0, 24.28562952656624),
            (114.0, 40.0, 44.0),
            (57.0, 0.0, 12.890357668551713),
            (95.0, 0.0, 17.50482282025848),
            (171.0, 20.0, 41.90279930729474),
        ] {
            assert!((group_clamp(m, spacing, false) - expected).abs() <= 1e-9);
        }
        assert_eq!(
            group_image_rect(
                [80.066_535_949_707_03, 93.0, 119.86692810058594, 114.0],
                114.0,
                20.0,
                false
            ),
            [59.0, 72.0, 162.0, 156.0]
        );
        assert_eq!(
            group_image_rect([210.0, 96.0, 120.0, 108.0], 114.0, 40.0, false),
            [170.0, 56.0, 200.0, 188.0]
        );
    }

    #[test]
    fn curves_close_and_remain_within_tolerance() {
        let k = 10.0 * 0.5522847498;
        let circle = [
            Step::Move([10.0, 0.0]),
            Step::Cubic([10.0, k], [k, 10.0], [0.0, 10.0]),
            Step::Cubic([-k, 10.0], [-10.0, k], [-10.0, 0.0]),
            Step::Cubic([-10.0, -k], [-k, -10.0], [0.0, -10.0]),
            Step::Cubic([k, -10.0], [10.0, -k], [10.0, 0.0]),
            Step::Close,
        ];
        let circle = segments(&circle, DEFAULT_TOLERANCE, SEGMENT_LIMIT).unwrap();
        let circle = circle.as_chunks::<4>().0;
        for (index, &[x, y, end_x, end_y]) in circle.iter().enumerate() {
            let next = circle[(index + 1) % circle.len()];
            assert!((end_x - next[0]).abs() <= 1e-5 && (end_y - next[1]).abs() <= 1e-5);
            let middle = (f64::from(x + end_x) / 2.0).hypot(f64::from(y + end_y) / 2.0);
            assert!((middle - 10.0).abs() <= 0.021);
        }
        let [a, b, c, d] = [[3.0, 40.0], [60.0, -20.0], [90.0, 75.0], [140.0, 10.0]];
        for (curve, end) in [(Step::Quad(b, c), c), (Step::Cubic(b, c, d), d)] {
            let outline =
                segments(&[Step::Move(a), curve, Step::Close], 0.1, SEGMENT_LIMIT).unwrap();
            let outline = outline.as_chunks::<4>().0;
            let pieces = outline.len() - 1;
            assert_eq!(outline[0][..2], [3.0, 40.0]);
            assert_eq!(outline[pieces], [end[0] as f32, end[1] as f32, 3.0, 40.0]);
            for (index, &[x, y, end_x, end_y]) in outline[..pieces].iter().enumerate() {
                let t = (index as f64 + 0.5) / pieces as f64;
                let u = 1.0 - t;
                let [cx, cy] = std::array::from_fn(|axis| match curve {
                    Step::Quad(..) => u * u * a[axis] + 2.0 * u * t * b[axis] + t * t * c[axis],
                    _ => {
                        ((u * u * u * a[axis] + 3.0 * u * u * t * b[axis])
                            + 3.0 * u * t * t * c[axis])
                            + t * t * t * d[axis]
                    }
                });
                let error =
                    (cx - f64::from(x + end_x) / 2.0).hypot(cy - f64::from(y + end_y) / 2.0);
                assert!(error < 0.101);
            }
        }
    }

    #[test]
    fn outlines_reject_bad_coordinates_and_stop_at_the_segment_limit() {
        use Step::{Close, Cubic, Line, Move, Quad};
        let flatten = |steps: &[Step]| segments(steps, DEFAULT_TOLERANCE, SEGMENT_LIMIT);
        for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, 1e40, 1e300, 1e7] {
            for steps in [
                [Move([0.0, 0.0]), Quad([bad, 0.0], [10.0, 10.0]), Close],
                [
                    Move([0.0, 0.0]),
                    Cubic([0.0, bad], [5.0, 5.0], [10.0, 10.0]),
                    Close,
                ],
                [Move([0.0, 0.0]), Line([bad, 3.0]), Close],
                [Move([bad, 0.0]), Line([1.0, 3.0]), Close],
            ] {
                assert_eq!(flatten(&steps), None);
            }
        }
        assert_eq!(flatten(&[]), None);
        assert_eq!(flatten(&[Close]), None);
        assert_eq!(flatten(&[Line([5.0, 5.0]), Line([9.0, 5.0]), Close]), None);
        assert_eq!(
            flatten(&[Line([5.0, 5.0]), Move([0.0, 0.0]), Line([4.0, 0.0]), Close]),
            Some(vec![0.0, 0.0, 4.0, 0.0, 4.0, 0.0, 0.0, 0.0])
        );
        assert_eq!(
            flatten(&[Move([0.0, 0.0]), Line([4.0, 0.0]), Line([4.0, 3.0])]),
            Some(vec![
                0.0, 0.0, 4.0, 0.0, 4.0, 0.0, 4.0, 3.0, 4.0, 3.0, 0.0, 0.0
            ])
        );
        assert_eq!(
            flatten(&[Move([0.0, 0.0]), Quad([1e6, 1e6], [1.0, 0.0]), Close]),
            None
        );
        let move_to_start = [Move([0.0, 0.0])];
        let lines: Vec<_> = move_to_start
            .into_iter()
            .chain((1..=3000).map(|i| Line([f64::from(i), f64::from(i % 2)])))
            .collect();
        let curves: Vec<_> = move_to_start
            .into_iter()
            .chain((0..5000).map(|i| Quad([f64::from(i), 40.0], [f64::from(i) + 1.0, 0.0])))
            .collect();
        assert_eq!(flatten(&lines), None);
        assert_eq!(flatten(&curves), None);
    }

    #[test]
    fn intersections_stop_at_the_limit_and_handle_separated_bars() {
        use Step::{Close, Line, Move};
        let square = [
            Move([0.0, 0.0]),
            Line([10.0, 0.0]),
            Line([10.0, 10.0]),
            Line([0.0, 10.0]),
            Close,
        ];
        let bow = [
            Move([0.0, 0.0]),
            Line([10.0, 10.0]),
            Line([10.0, 0.0]),
            Line([0.0, 10.0]),
            Close,
        ];
        let square = segments(&square, DEFAULT_TOLERANCE, SEGMENT_LIMIT).unwrap();
        let bow = segments(&bow, DEFAULT_TOLERANCE, SEGMENT_LIMIT).unwrap();
        assert_eq!(intersections(&square, 0), Some(0));
        assert_eq!(intersections(&bow, 1), Some(1));
        assert_eq!(intersections(&bow, 0), None);
        let bars: Vec<_> = (0..1000)
            .flat_map(|i| {
                let x = f64::from(i) * 2.0;
                [
                    Move([x, 0.0]),
                    Line([x + 1.0, 0.0]),
                    Line([x + 1.0, 100.0]),
                    Line([x, 100.0]),
                    Close,
                ]
            })
            .collect();
        assert!(fillable(&bars[..1500], 2.0));
        let raw = segments(&bars, DEFAULT_TOLERANCE, ANALYSIS_SEGMENT_LIMIT).unwrap();
        let flipped: Vec<_> = raw
            .as_chunks::<2>()
            .0
            .iter()
            .flat_map(|&[x, y]| [y, x])
            .collect();
        assert_eq!(intersections(&raw, INTERSECTION_LIMIT), Some(0));
        assert_eq!(intersections(&flipped, INTERSECTION_LIMIT), Some(0));
        let mut crossed = vec![Move([0.0, 0.0])];
        crossed.extend(
            (1..400).map(|i| Line([f64::from(i % 2) * 100.0, f64::from((i * 37) % 101) / 50.0])),
        );
        crossed.push(Close);
        assert!(!fillable(&crossed, 2.0));
        assert_eq!(
            intersections(&[0.0, 0.0, 10.0, 10.0].repeat(1500), usize::MAX),
            None
        );
    }

    #[test]
    fn sweep_matches_a_comparison_of_every_pair() {
        for seed in 1..=12 {
            let steps: Vec<_> = (0..6 * seed)
                .map(|i| {
                    let point = [
                        f64::from((i * i * 37 + seed * 11) % 101),
                        f64::from((i * 53 + i * i * seed) % 89),
                    ];
                    if i == 0 {
                        Step::Move(point)
                    } else {
                        Step::Line(point)
                    }
                })
                .collect();
            let outline = segments(&steps, DEFAULT_TOLERANCE, SEGMENT_LIMIT).unwrap();
            let outline_lines = outline.as_chunks::<4>().0;
            let mut expected = 0;
            for (index, &[ax, ay, bx, by]) in outline_lines.iter().enumerate() {
                let (rx, ry) = (bx - ax, by - ay);
                for &[cx, cy, dx, dy] in &outline_lines[index + 1..] {
                    let (sx, sy) = (dx - cx, dy - cy);
                    let (qx, qy) = (cx - ax, cy - ay);
                    let determinant = rx * sy - ry * sx;
                    if determinant != 0.0 {
                        let t = (qx * sy - qy * sx) / determinant;
                        let u = (qx * ry - qy * rx) / determinant;
                        if t > 1e-4 && t < 1.0 - 1e-4 && u > 1e-4 && u < 1.0 - 1e-4 {
                            expected += 1;
                        }
                    }
                }
            }
            assert_eq!(
                intersections(&outline, usize::MAX),
                Some(expected),
                "{seed}"
            );
        }
    }

    #[test]
    fn sizes_work_and_jumps_respect_bounds() {
        for bad in [
            f64::NAN,
            f64::INFINITY,
            f64::NEG_INFINITY,
            1e40,
            -5.0,
            0.0,
            4097.0,
        ] {
            assert_eq!(pixel_size(bad, 100.0, 1.0), None);
            assert_eq!(pixel_size(100.0, bad, 1.0), None);
        }
        assert_eq!(pixel_size(100.0, 100.0, f64::NAN), None);
        assert_eq!(pixel_size(276.0, 266.0, 2.0), Some([552, 532]));
        assert!(affordable(552, 532, 12));
        assert!(!affordable(4096, 4096, SEGMENT_LIMIT));
        assert!(!affordable(usize::MAX, 2, 1));
        assert_eq!(jumps(552, 532), [512, 256, 128, 64, 32, 16, 8, 4, 2, 1]);
        assert_eq!(jumps(3, 2), [2, 1]);
    }

    #[test]
    fn halves_encode_binary16_and_preserve_negative_zero() {
        for (value, expected) in [
            (0.5, 0x3800),
            (1.0, 0x3c00),
            (512.0, 0x6000),
            (-2.0, 0xc000),
            (0.0, 0),
            (-0.0, 0x8000),
            (1e-7, 2),
            (f32::NAN, 0x7e00),
            (-f32::NAN, 0x7e00),
            (65_520.0, 0x7c00),
        ] {
            assert_eq!(half_bits(value), expected);
        }
        assert_eq!(
            halves(&[0.5, 1.0, f32::NAN]),
            [0x00, 0x38, 0x00, 0x3c, 0x00, 0x7e]
        );
    }
}
