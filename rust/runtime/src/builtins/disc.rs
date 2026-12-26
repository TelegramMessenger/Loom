use super::numeric::random;
use crate::binary::Constants;
use crate::model::Value::{self, *};
use crate::values::{Arena, Result, Values};

const CELL_LIMIT: usize = 20_000;
const OBSTACLE_LIMIT: usize = 64;
const WORK_LIMIT: usize = 2_000_000;
const SLACK: f64 = 1e-9;

fn min(x: f64, y: f64) -> f64 {
    if y < x { y } else { x }
}
fn max(x: f64, y: f64) -> f64 {
    if y > x { y } else { x }
}
fn numbers<const N: usize>(v: Values<'_>, value: Value) -> Option<[f64; N]> {
    let List(range) = value else { return None };
    let items = v.list(range).ok()?;
    if items.len() != N {
        return None;
    }
    let mut out = [0.0; N];
    for (dest, &item) in out.iter_mut().zip(items) {
        *dest = v.double(item).filter(|n| n.is_finite())?
    }
    Some(out)
}
fn boxes<const N: usize>(v: Values<'_>, value: Value) -> Option<Vec<[f64; N]>> {
    if value == Null {
        return Some(vec![]);
    }
    let List(range) = value else { return None };
    let items = v.list(range).ok()?;
    if items.len() > OBSTACLE_LIMIT {
        return None;
    }
    items.iter().map(|&item| numbers(v, item)).collect()
}
fn candidates(v: Values<'_>, spec: Value, [w, h]: [f64; 2]) -> Option<Vec<[f64; 2]>> {
    let points = v.lookup(spec, "points").ok()?;
    if points != Null {
        let List(range) = points else { return None };
        let items = v.list(range).ok()?;
        if items.len() > CELL_LIMIT {
            return None;
        }
        return items.iter().map(|&item| numbers(v, item)).collect();
    }
    let step = v
        .double(v.lookup(spec, "step").ok()?)
        .filter(|n| n.is_finite() && *n > 0.0)?;
    let margin = v
        .double(v.lookup(spec, "margin").ok()?)
        .filter(|n| n.is_finite())?;
    let cols = ((w - 2.0 * margin) / step).floor() + 1.0;
    let rows = ((h - 2.0 * margin) / step).floor() + 1.0;
    if !(cols >= 1.0 && rows >= 1.0) {
        return Some(vec![]);
    }
    if !(cols * rows <= CELL_LIMIT as f64
        && margin + step > margin
        && h - margin + step > h - margin
        && w - margin + step > w - margin)
    {
        return None;
    }
    let mut out = Vec::with_capacity((cols * rows) as usize);
    let mut y = margin;
    let mut rows_left = rows as usize + 1;
    while y <= h - margin {
        rows_left = rows_left.checked_sub(1)?;
        let mut x = margin;
        while x <= w - margin {
            if out.len() >= CELL_LIMIT {
                return None;
            }
            out.push([x, y]);
            x += step;
        }
        y += step;
    }
    Some(out)
}
enum Term {
    Size,
    Distance([f64; 2]),
    Room(f64),
    Gap(f64, f64, f64),
    Balance([f64; 2]),
    Align(f64),
    Noise(i64),
}
struct Weighted {
    term: Term,
    weight: f64,
    times: f64,
}
fn terms(v: Values<'_>, value: Value) -> Option<Vec<Weighted>> {
    let List(range) = value else { return None };
    let items = v.list(range).ok()?;
    if items.len() > 16 {
        return None;
    }
    items
        .iter()
        .map(|&item| {
            let get = |k| v.lookup(item, k).ok();
            let num = |k| v.double(get(k)?);
            let String(id) = get("term")? else {
                return None;
            };
            let term = match v.string(id).ok()? {
                "size" => Term::Size,
                "distance" => Term::Distance(numbers(v, get("to")?)?),
                "room" => Term::Room(num("cap")?),
                "gap" => Term::Gap(num("spacing")?, num("overlap")?, num("cap")?),
                "balance" => Term::Balance(numbers(v, get("to")?)?),
                "align" => Term::Align(num("width").filter(|w| *w > 0.0)?),
                "noise" => Term::Noise(v.integer(get("seed")?)?),
                _ => return None,
            };
            Some(Weighted {
                weight: num("weight")?,
                times: num("times").unwrap_or(1.0),
                term,
            })
        })
        .collect()
}
fn farther(square: f64, limit: f64) -> bool {
    square > 1e-280 && square > limit * limit * (1.0 + SLACK)
}
fn nearer(dx: f64, dy: f64, limit: f64) -> bool {
    let square = dx * dx + dy * dy;
    if !(limit > 0.0) || farther(square, limit) {
        return false;
    }
    square > 1e-280 && square < limit * limit * (1.0 - SLACK) || dx.hypot(dy) < limit
}
struct Placement {
    size: [f64; 2],
    points: Vec<[f64; 2]>,
    edges: Vec<[f64; 4]>,
    discs: Vec<[f64; 3]>,
}
impl Placement {
    fn offset([x, y]: [f64; 2], edge: [f64; 4]) -> (f64, f64) {
        (
            min(max(x, edge[0]), edge[2]) - x,
            min(max(y, edge[1]), edge[3]) - y,
        )
    }
    fn nearest(
        &self,
        to: [f64; 2],
        reach: Option<f64>,
        inset: f64,
        clearance: f64,
    ) -> Option<[f64; 2]> {
        let [w, h] = self.size;
        let inner = [w - 2.0 * inset, h - 2.0 * inset];
        if !(inner[0] >= 0.0 && inner[1] >= 0.0) {
            return None;
        }
        let mut best = None;
        let mut distance = f64::MAX;
        'points: for &p @ [x, y] in &self.points {
            let (dx, dy) = (x - to[0], y - to[1]);
            if farther(dx * dx + dy * dy, distance) {
                continue;
            }
            let d = dx.hypot(dy);
            if !(d < distance
                && reach.is_none_or(|r| d <= r)
                && x >= inset
                && x < inset + inner[0]
                && y >= inset
                && y < inset + inner[1])
            {
                continue;
            }
            for &e in &self.edges {
                let (ex, ey) = Self::offset(p, e);
                if nearer(ex, ey, clearance) {
                    continue 'points;
                }
            }
            if self
                .discs
                .iter()
                .any(|&[cx, cy, r]| nearer(cx - x, cy - y, r))
            {
                continue;
            }
            best = Some(p);
            distance = d;
        }
        best
    }
    fn feature(
        &self,
        term: &Term,
        p: [f64; 2],
        sc: f64,
        index: usize,
        edge: f64,
        obstacle: f64,
    ) -> f64 {
        let [x, y] = p;
        match *term {
            Term::Size => sc,
            Term::Distance([px, py]) => (x - px).hypot(y - py),
            Term::Room(cap) => min(min(edge, obstacle), cap),
            Term::Gap(spacing, overlap, cap) => {
                let mut gap = if cap > 0.0 { cap } else { f64::MAX };
                for &[cx, cy, r] in &self.discs {
                    let dx = cx - x;
                    let dy = cy - y;
                    let around = spacing * (r + sc);
                    let reach = gap + around + (gap.abs() + around.abs()) * SLACK;
                    if reach > 0.0 && farther(dx * dx + dy * dy, reach) {
                        continue;
                    }
                    gap = min(gap, dx.hypot(dy) - around)
                }
                if gap < 0.0 {
                    gap * overlap
                } else {
                    min(gap, cap)
                }
            }
            Term::Balance([bx, by]) => {
                let (mut sx, mut sy, mut mass) = (x * sc * sc, y * sc * sc, sc * sc);
                for &[cx, cy, r] in &self.discs {
                    let m = r * r;
                    sx += cx * m;
                    sy += cy * m;
                    mass += m
                }
                (sx / mass - bx).hypot(sy / mass - by)
            }
            Term::Align(w) => {
                let mut aligned = 0.0;
                for &[cx, cy, _] in &self.discs {
                    let dx = (cx - x).abs();
                    let dy = (cy - y).abs();
                    if dy < w {
                        aligned += 1.0 - dy / w
                    }
                    if dx < w {
                        aligned += 1.0 - dx / w
                    }
                }
                aligned
            }
            Term::Noise(seed) => random(seed.wrapping_add(index as i64)),
        }
    }
    fn best(
        &self,
        limit: f64,
        minimum: f64,
        room: [f64; 3],
        ease: [f64; 3],
        terms: &[Weighted],
    ) -> Option<[f64; 3]> {
        let largest = ease[0] + ease[1];
        let bounded = minimum > 0.0 && ease[0] >= 0.0 && ease[1] >= 0.0 && ease[2] > 0.0;
        let mut gains = [0.0; 16];
        for i in (1..terms.len()).rev() {
            let t = &terms[i];
            let same = t.weight.is_sign_negative() == t.times.is_sign_negative();
            let gain = match t.term {
                Term::Distance(_) | Term::Balance(_) | Term::Align(_) => {
                    if same {
                        f64::INFINITY
                    } else {
                        0.0
                    }
                }
                Term::Noise(_) => 1.0,
                Term::Size => limit * largest,
                Term::Room(cap) => cap,
                Term::Gap(_, overlap, cap) => {
                    if overlap >= 0.0 {
                        cap
                    } else {
                        f64::INFINITY
                    }
                }
            };
            gains[i - 1] = gains[i]
                + if bounded && gain >= 0.0 && same {
                    t.weight * gain * t.times
                } else {
                    f64::INFINITY
                };
        }
        let mut best_score = -f64::MAX;
        let mut best = None;
        'points: for (i, &p @ [x, y]) in self.points.iter().enumerate() {
            let edge = min(min(x, self.size[0] - x), min(y, self.size[1] - y));
            let mut sc = min(limit, edge / room[0]);
            if bounded && sc * largest < minimum {
                continue;
            }
            let mut obstacle = f64::MAX;
            for &e in &self.edges {
                let (dx, dy) = Self::offset(p, e);
                if !farther(dx * dx + dy * dy, obstacle) {
                    obstacle = min(obstacle, dx.hypot(dy))
                }
            }
            sc = min(sc, obstacle / room[1]);
            if bounded && sc * largest < minimum {
                continue;
            }
            for &[cx, cy, r] in &self.discs {
                let dx = cx - x;
                let dy = cy - y;
                let reach = (sc + r) * room[2] + (sc.abs() + r.abs()) * room[2] * SLACK;
                if room[2] > 0.0 && reach > 0.0 && farther(dx * dx + dy * dy, reach) {
                    continue;
                }
                sc = min(sc, dx.hypot(dy) / room[2] - r);
                if bounded && sc * largest < minimum {
                    continue 'points;
                }
            }
            sc *= ease[0] + ease[1] * min(1.0, max(0.0, (edge - room[0] * sc) / ease[2]));
            if !(sc >= minimum) {
                continue;
            }
            let mut score = 0.0;
            for (j, t) in terms.iter().enumerate() {
                score += t.weight * self.feature(&t.term, p, sc, i, edge, obstacle) * t.times;
                if score + gains[j] + (score.abs() + gains[j]) * SLACK < best_score {
                    continue 'points;
                }
            }
            if score > best_score {
                best_score = score;
                best = Some([x, y, sc])
            }
        }
        best
    }
}

pub(super) fn call(c: &Constants<'_>, a: &mut Arena, spec: Value) -> Result<Value> {
    let v = Values {
        constants: c,
        arena: a,
    };
    let get = |name| v.lookup(spec, name);
    let Some(size) = numbers::<2>(v, get("size")?).filter(|s| s.iter().all(|&n| n > 0.0)) else {
        return Ok(Null);
    };
    let Some(rects) = boxes::<4>(v, get("rects")?) else {
        return Ok(Null);
    };
    let Some(discs) = boxes::<3>(v, get("discs")?) else {
        return Ok(Null);
    };
    let Some(points) = candidates(v, spec, size) else {
        return Ok(Null);
    };
    let terms = terms(v, get("terms")?).unwrap_or_default();
    if points.len() * (rects.len() + discs.len() * (2 + terms.len())) > WORK_LIMIT {
        return Ok(Null);
    }
    let edges = rects
        .into_iter()
        .map(|[x, y, w, h]| [x, y, x + w, y + h])
        .collect();
    let placement = Placement {
        size,
        points,
        edges,
        discs,
    };
    let String(id) = get("mode")? else {
        return Ok(Null);
    };
    match v.string(id)? {
        "nearest" => {
            let (Some(to), Some(inset), Some(clearance)) = (
                numbers(v, get("to")?),
                v.double(get("inset")?),
                v.double(get("clearance")?),
            ) else {
                return Ok(Null);
            };
            let Some(p) = placement.nearest(to, v.double(get("reach")?), inset, clearance) else {
                return Ok(Null);
            };
            a.list(&p.map(Double))
        }
        "best" if !terms.is_empty() => {
            let (Some(limit), Some(minimum), Some(room), Some(ease)) = (
                v.double(get("limit")?),
                v.double(get("min")?),
                numbers(v, get("room")?),
                numbers(v, get("ease")?),
            ) else {
                return Ok(Null);
            };
            let Some(p) = placement.best(limit, minimum, room, ease, &terms) else {
                return Ok(Null);
            };
            a.list(&p.map(Double))
        }
        _ => Ok(Null),
    }
}
