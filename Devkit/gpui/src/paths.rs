use crate::effects::Packet;
use gpui::{
    ContentMask, FillOptions, FillRule, PaintedPath, PathStyle, ScaledPixels, point, px, rgba,
};
use tiny_skia_path::{
    LineCap, LineJoin, Path, PathBuilder, PathSegment, Point, Stroke, StrokeDash, Transform,
};

fn decode(commands: &[u8]) -> Option<PathBuilder> {
    let mut input = Packet(commands);
    let mut path = PathBuilder::new();
    while !input.0.is_empty() {
        let verb = input.word()?;
        if path.is_empty() && verb != 0 {
            return None;
        }
        let mut coordinate = || input.scalar().filter(|n| n.abs() <= 1e7);
        let (x, y) = (coordinate()?, coordinate()?);
        let (u, v) = (coordinate()?, coordinate()?);
        let (s, t) = (coordinate()?, coordinate()?);
        match verb {
            0 => path.move_to(x, y),
            1 => path.line_to(x, y),
            2 => path.quad_to(x, y, u, v),
            3 => path.cubic_to(x, y, u, v, s, t),
            4 => path.close(),
            _ => return None,
        }
    }
    Some(path)
}

fn lerp(a: Point, b: Point, f: f32) -> Point {
    a + (b - a) * Point::from_xy(f, f)
}

#[derive(Clone, Copy)]
enum Edge {
    Line(Point, Point),
    Cubic(Point, Point, Point, Point),
}

impl Edge {
    fn split(self, t: f32) -> (Self, Self) {
        match self {
            Self::Line(a, b) => {
                let mid = lerp(a, b, t);
                (Self::Line(a, mid), Self::Line(mid, b))
            }
            Self::Cubic(a, b, c, d) => {
                let (ab, bc, cd) = (lerp(a, b, t), lerp(b, c, t), lerp(c, d, t));
                let (p, q) = (lerp(ab, bc, t), lerp(bc, cd, t));
                let mid = lerp(p, q, t);
                (Self::Cubic(a, ab, p, mid), Self::Cubic(mid, q, cd, d))
            }
        }
    }

    fn length(self, depth: u8) -> f32 {
        match self {
            Self::Line(a, b) => a.distance(b),
            Self::Cubic(a, b, c, d) => {
                let chord = a.distance(d);
                let polygon = a.distance(b) + b.distance(c) + c.distance(d);
                if depth == 0 || polygon - chord < 0.01 {
                    return (polygon + chord) * 0.5;
                }
                let (left, right) = self.split(0.5);
                left.length(depth - 1) + right.length(depth - 1)
            }
        }
    }

    fn parameter_at_length(self, mut distance: f32, length: f32) -> f32 {
        let fraction = (distance / length).clamp(0., 1.);
        if fraction == 0. || fraction == 1. || matches!(self, Self::Line(..)) {
            return fraction;
        }
        let mut edge = self;
        let (mut lo, mut hi) = (0., 1.);
        for _ in 0..24 {
            let mid = (lo + hi) * 0.5;
            let (left, right) = edge.split(0.5);
            let half = left.length(9);
            if distance == half {
                return mid;
            }
            if distance < half {
                hi = mid;
                edge = left;
            } else {
                lo = mid;
                edge = right;
                distance -= half;
            }
        }
        (lo + hi) * 0.5
    }

    fn append(self, out: &mut PathBuilder, moved: bool) {
        if moved || out.is_empty() {
            let (Self::Line(p, _) | Self::Cubic(p, ..)) = self;
            out.move_to(p.x, p.y);
        }
        match self {
            Self::Line(_, p) => out.line_to(p.x, p.y),
            Self::Cubic(_, a, b, p) => out.cubic_to(a.x, a.y, b.x, b.y, p.x, p.y),
        }
    }
}

fn trim(path: &Path, from: f32, to: f32) -> Option<Path> {
    let mut edges = Vec::with_capacity(path.len());
    let mut total = 0.;
    let mut pos = Point::default();
    let mut first = pos;
    let mut moved = true;
    for segment in path.segments() {
        let edge = match segment {
            PathSegment::MoveTo(p) => {
                first = p;
                pos = p;
                moved = true;
                continue;
            }
            PathSegment::LineTo(p) => Edge::Line(pos, p),
            PathSegment::QuadTo(c, p) => {
                Edge::Cubic(pos, lerp(pos, c, 2. / 3.), lerp(p, c, 2. / 3.), p)
            }
            PathSegment::CubicTo(a, b, p) => Edge::Cubic(pos, a, b, p),
            PathSegment::Close => Edge::Line(pos, first),
        };
        let (Edge::Line(_, p) | Edge::Cubic(_, _, _, p)) = edge;
        pos = p;
        let length = edge.length(10);
        if length > 0. {
            edges.push((edge, length, moved));
            total += length;
            moved = false;
        }
    }
    let (start, end) = (total * from, total * to);
    let mut offset = 0.;
    let mut out = PathBuilder::new();
    for (edge, length, moved) in edges {
        if offset >= end {
            break;
        }
        if offset + length > start {
            let t0 = edge.parameter_at_length(start - offset, length);
            let t1 = edge.parameter_at_length(end - offset, length);
            let part = if t1 < 1. { edge.split(t1).0 } else { edge };
            let part = if t0 > 0. { part.split(t0 / t1).1 } else { part };
            part.append(&mut out, moved);
        }
        offset += length;
    }
    out.finish()
}

fn draw(
    commands: &[u8],
    style: &[u8],
    affine: [f32; 6],
    mask: ContentMask<ScaledPixels>,
) -> Option<Option<PaintedPath>> {
    let mut input = Packet(style);
    let paint = input.word()?;
    let color = input.word()?;
    let width = input.scalar()?;
    let line_cap = match input.word()? {
        0 => LineCap::Butt,
        1 => LineCap::Round,
        2 => LineCap::Square,
        _ => return None,
    };
    let line_join = match input.word()? {
        0 => LineJoin::Miter,
        1 => LineJoin::Round,
        2 => LineJoin::Bevel,
        _ => return None,
    };
    let rule = match input.word()? {
        0 => FillRule::NonZero,
        1 => FillRule::EvenOdd,
        _ => return None,
    };
    let miter_limit = input.scalar()?;
    let from = input.scalar()?.clamp(0., 1.);
    let to = input.scalar()?.clamp(0., 1.);
    let phase = input.scalar()?;
    let count = input.word()? as usize;
    if count > 4096
        || input.0.len() != count * 4
        || paint > 1
        || commands.len() > 262144 * 28
        || !affine.iter().all(|x| x.is_finite())
    {
        return None;
    }
    let dash = if count > 0 {
        let mut lengths = (0..count)
            .map(|_| input.scalar())
            .collect::<Option<Vec<_>>>()?;
        if count % 2 == 1 {
            lengths.extend_from_within(..);
        }
        Some(StrokeDash::new(lengths, phase)?)
    } else {
        None
    };
    let [a, b, c, d, tx, ty] = affine;
    let Some(mut path) = decode(commands)?.finish() else {
        return Some(None);
    };
    let fill_rule = if paint == 1 {
        if width <= 0. || from >= to {
            return Some(None);
        }
        let scale = a.hypot(b).max(c.hypot(d)).clamp(1., 64.);
        if from > 0. || to < 1. {
            let Some(part) = trim(&path, from, to) else {
                return Some(None);
            };
            path = part;
        }
        if let Some(dash) = dash {
            let Some(parts) = path.dash(&dash, scale) else {
                return Some(None);
            };
            path = parts;
        }
        let stroke = Stroke {
            width,
            line_cap,
            line_join,
            miter_limit,
            dash: None,
        };
        let Some(outline) = path.stroke(&stroke, scale) else {
            return Some(None);
        };
        path = outline;
        FillRule::NonZero
    } else {
        rule
    };
    let path = path.transform(Transform::from_row(a, b, c, d, tx, ty))?;
    let mut builder =
        gpui::PathBuilder::fill().with_style(PathStyle::Fill(FillOptions { fill_rule }));
    let at = |p: Point| point(px(p.x), px(p.y));
    for segment in path.segments() {
        match segment {
            PathSegment::MoveTo(p) => builder.move_to(at(p)),
            PathSegment::LineTo(p) => builder.line_to(at(p)),
            PathSegment::QuadTo(c, p) => builder.curve_to(at(p), at(c)),
            PathSegment::CubicTo(a, b, p) => builder.cubic_bezier_to(at(p), at(a), at(b)),
            PathSegment::Close => builder.close(),
        }
    }
    let clip = ContentMask {
        bounds: mask.bounds.map(|v| px(v.0)),
    };
    Some(Some(PaintedPath::new(
        builder.build().ok()?,
        1.,
        clip,
        rgba(color).into(),
    )))
}

/// Builds the tiles of a path, or None for an invalid one. Nothing to paint
/// is Some(None).
pub(crate) fn build(
    commands: &[u8],
    style: &[u8],
    affine: [f32; 6],
    mask: ContentMask<ScaledPixels>,
) -> Option<Option<PaintedPath>> {
    draw(commands, style, affine, mask)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn trim_crosses_contours_without_joining_them() {
        let mut path = PathBuilder::new();
        for y in [10., 30.] {
            path.move_to(10., y);
            path.line_to(90., y);
        }
        let part = trim(&path.finish().unwrap(), 0.25, 0.875).unwrap();
        assert_eq!(
            part.points(),
            &[
                Point::from_xy(50., 10.),
                Point::from_xy(90., 10.),
                Point::from_xy(10., 30.),
                Point::from_xy(70., 30.)
            ]
        );
    }

    #[test]
    fn trim_measures_distance_along_a_cubic() {
        let mut path = PathBuilder::new();
        path.move_to(0., 0.);
        path.cubic_to(0., 0., 0., 0., 100., 0.);
        let part = trim(&path.finish().unwrap(), 0.25, 0.75).unwrap();
        assert!((part.points().first().unwrap().x - 25.).abs() < 0.01);
        assert!((part.points().last().unwrap().x - 75.).abs() < 0.01);
    }

    #[test]
    fn trim_cuts_a_curved_edge_at_the_requested_distance() {
        let mut path = PathBuilder::new();
        path.move_to(0., 0.);
        path.cubic_to(0., 100., 100., 100., 100., 0.);
        let part = trim(&path.finish().unwrap(), 0., 0.296875).unwrap();
        let end = part.points().last().unwrap();
        assert!((end.x - 15.625).abs() < 0.02);
        assert!((end.y - 56.25).abs() < 0.02);
    }

    #[test]
    fn trim_includes_closing_edge() {
        let path =
            PathBuilder::from_rect(tiny_skia_path::Rect::from_xywh(0., 0., 20., 20.).unwrap());
        let part = trim(&path, 0.75, 1.).unwrap();
        assert_eq!(
            part.points(),
            &[Point::from_xy(0., 20.), Point::from_xy(0., 0.)]
        );
    }

    #[test]
    fn reject_invalid_commands() {
        let mut bytes = [0; 56];
        bytes[28] = 5;
        assert!(decode(&bytes).is_none());
        bytes[28] = 3;
        assert!(decode(&bytes[..55]).is_none());
        bytes[32..36].copy_from_slice(&f32::INFINITY.to_le_bytes());
        assert!(decode(&bytes).is_none());
    }
}
