use crate::geometry::Point;
use crate::number::{most, read_number};
use std::f64::consts::PI;

pub const MOVE: u8 = 0;
pub const LINE: u8 = 1;
pub const QUAD: u8 = 2;
pub const CUBIC: u8 = 3;
pub const CLOSE: u8 = 4;

pub const MAX_BYTES: usize = 64 << 10;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Path {
    pub verbs: Vec<u8>,
    pub points: Vec<Point>,
}

impl Path {
    pub fn parse(data: &[u8]) -> Option<Self> {
        if data.len() > MAX_BYTES {
            return None;
        }
        let room = data.len() / 12;
        let mut path = Self { verbs: Vec::with_capacity(room), points: Vec::with_capacity(room) };
        read(data, [0.0, 0.0], usize::MAX, &mut path).map(|()| path)
    }
}

pub trait PathSink {
    const IS_RUNTIME: bool;
    fn coordinate_count(&self) -> usize;
    fn move_to(&mut self, to: Point);
    fn line_to(&mut self, to: Point);
    fn quad_to(&mut self, control: Point, to: Point);
    fn cubic_to(&mut self, first: Point, second: Point, to: Point);
    fn continue_arc(&mut self);
    fn close(&mut self);
}

impl PathSink for Path {
    const IS_RUNTIME: bool = true;

    fn coordinate_count(&self) -> usize {
        self.points.len() * 2
    }

    fn move_to(&mut self, to: Point) {
        self.verbs.push(MOVE);
        self.points.push(to);
    }

    fn line_to(&mut self, to: Point) {
        self.verbs.push(LINE);
        self.points.push(to);
    }

    fn quad_to(&mut self, control: Point, to: Point) {
        self.verbs.push(QUAD);
        self.points.extend_from_slice(&[control, to]);
    }

    fn cubic_to(&mut self, first: Point, second: Point, to: Point) {
        self.verbs.push(CUBIC);
        self.points.extend_from_slice(&[first, second, to]);
    }

    fn continue_arc(&mut self) {}

    fn close(&mut self) {
        self.verbs.push(CLOSE);
    }
}

struct Reader<'a, Sink> {
    bytes: &'a [u8],
    at: usize,
    sink: &'a mut Sink,
}

impl<Sink: PathSink> Reader<'_, Sink> {
    #[inline(always)]
    fn skip_separators(&mut self) {
        while let Some(&byte) = self.bytes.get(self.at)
            && (matches!(byte, b' ' | b',' | b'\t' | b'\n' | b'\r') || (Sink::IS_RUNTIME && byte == 0x0c))
        {
            self.at += 1;
        }
    }

    #[inline(always)]
    fn number(&mut self) -> Option<f64> {
        let mut next = self.at;
        let value = read_number(self.bytes, &mut next)?;
        if Sink::IS_RUNTIME && value.abs() > 1e9 {
            return None;
        }
        self.at = next;
        self.skip_separators();
        Some(value)
    }

    fn flag(&mut self) -> Option<bool> {
        let value = match self.bytes.get(self.at) {
            Some(b'0') => false,
            Some(b'1') => true,
            _ => return None,
        };
        self.at += 1;
        self.skip_separators();
        Some(value)
    }

    #[inline(always)]
    fn coordinate(&mut self, base: f64, is_relative: bool) -> Option<f64> {
        let value = self.number()?;
        Some(if is_relative {
            base + value
        } else if Sink::IS_RUNTIME {
            value
        } else {
            0.0 + value
        })
    }

    #[inline]
    fn pair(&mut self, base: Point, is_relative: bool) -> Option<Point> {
        Some([self.coordinate(base[0], is_relative)?, self.coordinate(base[1], is_relative)?])
    }
}

fn reflected(control: Option<Point>, point: Point) -> Point {
    control.map_or(point, |control| [2.0 * point[0] - control[0], 2.0 * point[1] - control[1]])
}

pub fn read<Sink: PathSink>(data: &[u8], origin: Point, max_coordinates: usize, sink: &mut Sink) -> Option<()> {
    let first_coordinate = sink.coordinate_count();
    let mut reader = Reader { bytes: data, at: 0, sink };
    let mut command = 0;
    let mut point = origin;
    let mut start = None;
    let mut cubic_control = None;
    let mut quad_control = None;
    let mut is_closed = false;
    reader.skip_separators();
    loop {
        let Some(&next) = data.get(reader.at) else {
            return (!Sink::IS_RUNTIME || start.is_some()).then_some(());
        };
        if !Sink::IS_RUNTIME && reader.sink.coordinate_count() - first_coordinate >= max_coordinates {
            return None;
        }
        if matches!(next | 0x20, b'm' | b'l' | b'h' | b'v' | b'c' | b's' | b'q' | b't' | b'a' | b'z') {
            command = next;
            reader.at += 1;
            reader.skip_separators();
        } else if command == 0 || command | 0x20 == b'z' {
            return None;
        }
        let is_relative = command >= b'a';
        let kind = command & !0x20;
        if kind == b'M' {
            point = reader.pair(point, is_relative)?;
            reader.sink.move_to(point);
            start = Some(point);
            is_closed = false;
            cubic_control = None;
            quad_control = None;
            command = if is_relative { b'l' } else { b'L' };
            continue;
        }
        let Some(start) = start else {
            if !Sink::IS_RUNTIME && kind == b'Z' {
                continue;
            }
            return None;
        };
        if is_closed && kind != b'Z' {
            reader.sink.move_to(point);
            is_closed = false;
        }
        let (mut next_cubic, mut next_quad) = (None, None);
        match kind {
            b'L' => {
                point = reader.pair(point, is_relative)?;
                reader.sink.line_to(point);
            }
            b'H' => {
                point[0] = reader.coordinate(point[0], is_relative)?;
                reader.sink.line_to(point);
            }
            b'V' => {
                point[1] = reader.coordinate(point[1], is_relative)?;
                reader.sink.line_to(point);
            }
            b'C' | b'S' => {
                let first =
                    if kind == b'C' { reader.pair(point, is_relative)? } else { reflected(cubic_control, point) };
                let second = reader.pair(point, is_relative)?;
                point = reader.pair(point, is_relative)?;
                reader.sink.cubic_to(first, second, point);
                next_cubic = Some(second);
            }
            b'Q' | b'T' => {
                let control =
                    if kind == b'Q' { reader.pair(point, is_relative)? } else { reflected(quad_control, point) };
                point = reader.pair(point, is_relative)?;
                reader.sink.quad_to(control, point);
                next_quad = Some(control);
            }
            b'A' => {
                let radii = [reader.number()?, reader.number()?];
                let rotation = reader.number()?;
                let (is_large, is_sweep) = (reader.flag()?, reader.flag()?);
                let end = reader.pair(point, is_relative)?;
                arc(point, radii, rotation, is_large, is_sweep, end, |segment| match segment {
                    ArcSegment::Line(to) => reader.sink.line_to(to),
                    ArcSegment::Cubic { first, second, to, continues } => {
                        reader.sink.cubic_to(first, second, to);
                        if continues {
                            reader.sink.continue_arc();
                        }
                    }
                });
                if Sink::IS_RUNTIME || point != end {
                    point = end;
                }
            }
            _ => {
                reader.sink.close();
                point = start;
                is_closed = Sink::IS_RUNTIME;
            }
        }
        cubic_control = next_cubic;
        quad_control = next_quad;
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum ArcSegment {
    Line(Point),
    Cubic { first: Point, second: Point, to: Point, continues: bool },
}

pub fn arc(
    start: Point,
    radii: [f64; 2],
    rotation: f64,
    is_large: bool,
    is_sweep: bool,
    end: Point,
    mut emit: impl FnMut(ArcSegment),
) {
    if start == end {
        return;
    }
    let (mut rx, mut ry) = (radii[0].abs(), radii[1].abs());
    if !(rx > 0.0 && ry > 0.0) {
        return emit(ArcSegment::Line(end));
    }
    let (sin_phi, cos_phi) = (rotation * PI / 180.0).sin_cos();
    let (dx, dy) = ((start[0] - end[0]) / 2.0, (start[1] - end[1]) / 2.0);
    let x1 = cos_phi * dx + sin_phi * dy;
    let y1 = -sin_phi * dx + cos_phi * dy;
    let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry);
    if lambda > 1.0 {
        let k = lambda.sqrt();
        rx *= k;
        ry *= k;
    }
    let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1;
    let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1;
    let mut coefficient = if denominator > 0.0 { most(0.0, numerator / denominator).sqrt() } else { 0.0 };
    if is_large == is_sweep {
        coefficient = -coefficient;
    }
    let cx1 = coefficient * rx * y1 / ry;
    let cy1 = -coefficient * ry * x1 / rx;
    let cx = cos_phi * cx1 - sin_phi * cy1 + (start[0] + end[0]) / 2.0;
    let cy = sin_phi * cx1 + cos_phi * cy1 + (start[1] + end[1]) / 2.0;
    let angle = |ux: f64, uy: f64, vx: f64, vy: f64| (ux * vy - uy * vx).atan2(ux * vx + uy * vy);
    let (ux, uy) = ((x1 - cx1) / rx, (y1 - cy1) / ry);
    let (vx, vy) = ((-x1 - cx1) / rx, (-y1 - cy1) / ry);
    let theta = angle(1.0, 0.0, ux, uy);
    let mut delta = angle(ux, uy, vx, vy);
    if !is_sweep && delta > 0.0 {
        delta -= 2.0 * PI;
    }
    if is_sweep && delta < 0.0 {
        delta += 2.0 * PI;
    }
    if !delta.is_finite() {
        return emit(ArcSegment::Line(end));
    }
    let segments = most(1, (delta.abs() / (PI / 2.0)).ceil() as usize);
    let step = delta / segments as f64;
    let t = 4.0 / 3.0 * (step / 4.0).tan();
    let map =
        |px: f64, py: f64| [cx + rx * cos_phi * px - ry * sin_phi * py, cy + rx * sin_phi * px + ry * cos_phi * py];
    let mut a = theta;
    let (mut sa, mut ca) = a.sin_cos();
    for index in 0..segments {
        let b = a + step;
        let (sb, cb) = b.sin_cos();
        let first = map(ca - t * sa, sa + t * ca);
        let second = map(cb + t * sb, sb - t * cb);
        let continues = index + 1 < segments;
        let to = if continues { map(cb, sb) } else { end };
        emit(ArcSegment::Cubic { first, second, to, continues });
        a = b;
        (sa, ca) = (sb, cb);
    }
}
