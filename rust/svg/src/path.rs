use std::collections::HashSet;
use std::f64::consts::PI;

use crate::numbers;
use crate::vector::Verb;

const KAPPA: f64 = 0.552_284_749_830_793_6;

pub(crate) struct PathSink {
    pub points: Vec<f32>,
    pub verbs: Vec<u8>,
    pub joins: Option<HashSet<usize>>,
}

impl PathSink {
    fn push(&mut self, verb: Verb, points: &[f64]) {
        self.verbs.push(verb as u8);
        self.points.extend(points.iter().map(|&v| v as f32));
    }

    pub fn move_to(&mut self, x: f64, y: f64) {
        self.push(Verb::Move, &[x, y]);
    }

    pub fn line_to(&mut self, x: f64, y: f64) {
        self.push(Verb::Line, &[x, y]);
    }

    fn cubic_to(&mut self, points: [f64; 6]) {
        self.push(Verb::Cubic, &points);
    }

    pub fn close(&mut self) {
        self.push(Verb::Close, &[]);
    }

    fn mark_join(&mut self) {
        if let Some(joins) = &mut self.joins {
            joins.insert(self.verbs.len().wrapping_sub(1));
        }
    }

    pub fn ellipse(&mut self, cx: f64, cy: f64, rx: f64, ry: f64) {
        let (kx, ky) = (rx * KAPPA, ry * KAPPA);
        self.move_to(cx + rx, cy);
        self.cubic_to([cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry]);
        self.cubic_to([cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy]);
        self.cubic_to([cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry]);
        self.cubic_to([cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy]);
        self.mark_join();
        self.close();
    }

    pub fn rect(&mut self, x: f64, y: f64, w: f64, h: f64, rx: f64, ry: f64) {
        if !(rx > 0.0 && ry > 0.0) {
            self.move_to(x, y);
            self.line_to(x + w, y);
            self.line_to(x + w, y + h);
            self.line_to(x, y + h);
            self.close();
            return;
        }
        let (kx, ky) = (rx * (1.0 - KAPPA), ry * (1.0 - KAPPA));
        self.move_to(x + rx, y);
        self.line_to(x + w - rx, y);
        self.cubic_to([x + w - kx, y, x + w, y + ky, x + w, y + ry]);
        self.line_to(x + w, y + h - ry);
        self.cubic_to([x + w, y + h - ky, x + w - kx, y + h, x + w - rx, y + h]);
        self.line_to(x + rx, y + h);
        self.cubic_to([x + kx, y + h, x, y + h - ky, x, y + h - ry]);
        self.line_to(x, y + ry);
        self.cubic_to([x, y + ky, x + kx, y, x + rx, y]);
        self.mark_join();
        self.close();
    }

    pub fn parse(&mut self, bytes: &[u8], maximum: i64) -> bool {
        Parser { bytes, at: 0 }.parse(maximum, self)
    }
}

struct Parser<'a> {
    bytes: &'a [u8],
    at: usize,
}

type Point = (f64, f64);

impl Parser<'_> {
    fn skip_separators(&mut self) {
        while self
            .bytes
            .get(self.at)
            .is_some_and(|&c| matches!(c, b' ' | b',' | b'\t' | b'\n' | b'\r'))
        {
            self.at += 1;
        }
    }

    fn number(&mut self) -> Option<f64> {
        let mut next = self.at;
        let value = numbers::read(self.bytes, &mut next, self.bytes.len())?;
        self.at = next;
        self.skip_separators();
        Some(value)
    }

    fn flag(&mut self) -> Option<bool> {
        let byte = *self.bytes.get(self.at)?;
        if byte != b'0' && byte != b'1' {
            return None;
        }
        self.at += 1;
        self.skip_separators();
        Some(byte == b'1')
    }

    fn pair(&mut self, relative: bool, point: Point) -> Option<Point> {
        let x = self.number()?;
        let y = self.number()?;
        Some(if relative {
            (point.0 + x, point.1 + y)
        } else {
            (0.0 + x, 0.0 + y)
        })
    }

    fn parse(&mut self, maximum: i64, sink: &mut PathSink) -> bool {
        let initial = sink.points.len() as i64;
        let mut command = 0u8;
        let mut point = (0.0, 0.0);
        let mut start: Option<Point> = None;
        let mut cubic: Option<Point> = None;
        let mut quad: Option<Point> = None;
        self.skip_separators();
        loop {
            if self.at == self.bytes.len() {
                return true;
            }
            if sink.points.len() as i64 - initial >= maximum {
                return false;
            }
            let byte = self.bytes[self.at];
            if b"mlhvcsqtaz".contains(&(byte | 0x20)) {
                command = byte;
                self.at += 1;
                self.skip_separators();
            } else if command == 0 || command | 0x20 == b'z' {
                return false;
            }
            let relative = command >= b'a';
            let kind = command & !0x20;
            if kind == b'M' {
                let Some(p) = self.pair(relative, point) else {
                    return false;
                };
                sink.move_to(p.0, p.1);
                (point, start, cubic, quad) = (p, Some(p), None, None);
                command = if relative { b'l' } else { b'L' };
                continue;
            }
            let Some(begin) = start else {
                if kind == b'Z' {
                    continue;
                }
                return false;
            };
            let reflected = |control: Option<Point>| {
                control.map_or(point, |c: Point| (2.0 * point.0 - c.0, 2.0 * point.1 - c.1))
            };
            let mut next_cubic = None;
            let mut next_quad = None;
            match kind {
                b'L' => {
                    let Some(p) = self.pair(relative, point) else {
                        return false;
                    };
                    sink.line_to(p.0, p.1);
                    point = p;
                }
                b'H' => {
                    let Some(x) = self.number() else { return false };
                    point.0 = if relative { point.0 + x } else { 0.0 + x };
                    sink.line_to(point.0, point.1);
                }
                b'V' => {
                    let Some(y) = self.number() else { return false };
                    point.1 = if relative { point.1 + y } else { 0.0 + y };
                    sink.line_to(point.0, point.1);
                }
                b'C' | b'S' => {
                    let first = if kind == b'C' {
                        self.pair(relative, point)
                    } else {
                        Some(reflected(cubic))
                    };
                    let Some(c1) = first else { return false };
                    let Some(c2) = self.pair(relative, point) else {
                        return false;
                    };
                    let Some(p) = self.pair(relative, point) else {
                        return false;
                    };
                    sink.cubic_to([c1.0, c1.1, c2.0, c2.1, p.0, p.1]);
                    point = p;
                    next_cubic = Some(c2);
                }
                b'Q' | b'T' => {
                    let first = if kind == b'Q' {
                        self.pair(relative, point)
                    } else {
                        Some(reflected(quad))
                    };
                    let Some(c) = first else { return false };
                    let Some(p) = self.pair(relative, point) else {
                        return false;
                    };
                    sink.push(Verb::Quad, &[c.0, c.1, p.0, p.1]);
                    point = p;
                    next_quad = Some(c);
                }
                b'A' => {
                    let (Some(rx), Some(ry), Some(rotation)) =
                        (self.number(), self.number(), self.number())
                    else {
                        return false;
                    };
                    let (Some(large), Some(sweep)) = (self.flag(), self.flag()) else {
                        return false;
                    };
                    let Some(p) = self.pair(relative, point) else {
                        return false;
                    };
                    arc(sink, point, (rx, ry), rotation, large, sweep, p);
                    if point != p {
                        point = p;
                    }
                }
                b'Z' => {
                    sink.close();
                    point = begin;
                }
                _ => return false,
            }
            cubic = next_cubic;
            quad = next_quad;
        }
    }
}

fn arc(
    sink: &mut PathSink,
    start: Point,
    radii: Point,
    rotation: f64,
    large: bool,
    sweep: bool,
    end: Point,
) {
    if start.0 == end.0 && start.1 == end.1 {
        return;
    }
    let (mut rx, mut ry) = (radii.0.abs(), radii.1.abs());
    if !(rx > 0.0 && ry > 0.0) {
        sink.line_to(end.0, end.1);
        return;
    }
    let phi = rotation * PI / 180.0;
    let (cos_phi, sin_phi) = (phi.cos(), phi.sin());
    let (dx, dy) = ((start.0 - end.0) / 2.0, (start.1 - end.1) / 2.0);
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
    let mut coefficient = if denominator > 0.0 {
        crate::geometry::max(0.0, numerator / denominator).sqrt()
    } else {
        0.0
    };
    if large == sweep {
        coefficient = -coefficient;
    }
    let cx1 = coefficient * rx * y1 / ry;
    let cy1 = -coefficient * ry * x1 / rx;
    let cx = cos_phi * cx1 - sin_phi * cy1 + (start.0 + end.0) / 2.0;
    let cy = sin_phi * cx1 + cos_phi * cy1 + (start.1 + end.1) / 2.0;
    let angle = |ux: f64, uy: f64, vx: f64, vy: f64| (ux * vy - uy * vx).atan2(ux * vx + uy * vy);
    let (ux, uy) = ((x1 - cx1) / rx, (y1 - cy1) / ry);
    let (vx, vy) = ((-x1 - cx1) / rx, (-y1 - cy1) / ry);
    let theta = angle(1.0, 0.0, ux, uy);
    let mut delta = angle(ux, uy, vx, vy);
    if !sweep && delta > 0.0 {
        delta -= 2.0 * PI;
    }
    if sweep && delta < 0.0 {
        delta += 2.0 * PI;
    }
    if !delta.is_finite() {
        sink.line_to(end.0, end.1);
        return;
    }
    let segments = ((delta.abs() / (PI / 2.0)).ceil() as usize).max(1);
    let step = delta / segments as f64;
    let t = 4.0 / 3.0 * (step / 4.0).tan();
    let map = |px: f64, py: f64| {
        (
            cx + rx * cos_phi * px - ry * sin_phi * py,
            cy + rx * sin_phi * px + ry * cos_phi * py,
        )
    };
    let mut a = theta;
    let (mut ca, mut sa) = (a.cos(), a.sin());
    for index in 0..segments {
        let b = a + step;
        let (cb, sb) = (b.cos(), b.sin());
        let c1 = map(ca - t * sa, sa + t * ca);
        let c2 = map(cb + t * sb, sb - t * cb);
        let continues = index + 1 < segments;
        let target = if continues { map(cb, sb) } else { end };
        sink.cubic_to([c1.0, c1.1, c2.0, c2.1, target.0, target.1]);
        if continues {
            sink.mark_join();
        }
        a = b;
        (ca, sa) = (cb, sb);
    }
}
