use crate::hull_lanes::HullLanes;
use crate::math::V3;
use crate::shapes::MAX_POLY_VERTICES;

pub struct HullWrap<'a> {
    groups: Vec<u64>,
    pts: &'a [V3],
    lanes: &'a HullLanes,
    depth: f32,
    tolerance: f32,
    taken: Vec<u64>,
    rims: Vec<(usize, usize, V3)>,
}

impl<'a> HullWrap<'a> {
    pub fn new(pts: &'a [V3], lanes: &'a HullLanes, depth: f32, tolerance: f32) -> Option<Self> {
        if pts.len() < 4 || pts.len() > MAX_POLY_VERTICES {
            return None;
        }
        let mut wrap = Self {
            groups: Vec::new(),
            pts,
            lanes,
            depth,
            tolerance,
            taken: vec![0u64; pts.len()],
            rims: Vec::new(),
        };
        let mut start = 0usize;
        for i in 0..pts.len() {
            if (pts[i].x, pts[i].y, pts[i].z) < (pts[start].x, pts[start].y, pts[start].z) {
                start = i;
            }
        }
        let axis = V3::new(0.0, 1.0, 0.0);
        let next = lanes.flattest(pts[start], axis, V3::new(-1.0, 0.0, 0.0), tolerance);
        if next == start
            || !wrap.close(
                start,
                next,
                (pts[next] - pts[start]).cross(axis).norm_or_zero(),
                true,
            )
        {
            return None;
        }
        while let Some((from, to, normal)) = wrap.rims.pop() {
            if (wrap.taken[to] & (1u64 << from)) == 0 && !wrap.close(from, to, normal, false) {
                return None;
            }
        }
        let all_mask = u64::MAX >> (MAX_POLY_VERTICES - pts.len());
        if wrap.groups.contains(&all_mask) {
            return None;
        }
        Some(wrap)
    }

    pub fn groups(&self) -> &[u64] {
        &self.groups
    }

    fn close(&mut self, from: usize, to: usize, normal: V3, opening: bool) -> bool {
        let a = self.pts[from];
        let b = self.pts[to];
        let corner = self
            .lanes
            .flattest(a, (b - a).norm_or_zero(), normal, self.tolerance);
        let outward = (a - b).cross(self.pts[corner] - b).norm_or_zero();
        let offset = outward.dot(a);
        let Some((close_mask, level_mask)) =
            self.lanes
                .corners_below(outward, offset, self.depth, self.tolerance)
        else {
            return false;
        };
        if !self.groups.contains(&close_mask) {
            self.groups.push(close_mask);
        }
        let flat = level_mask | (1u64 << from) | (1u64 << to) | (1u64 << corner);
        let first = if opening { from } else { to };
        let mut last = first;
        let mut next = if opening {
            self.following(from, flat, outward)
        } else {
            Some(from)
        };
        let mut steps = 0usize;
        loop {
            let Some(n) = next else {
                return false;
            };
            if (self.taken[last] & (1u64 << n)) != 0 {
                return false;
            }
            self.taken[last] |= 1u64 << n;
            self.rims.push((last, n, outward));
            last = n;
            next = self.following(last, flat, outward);
            steps += 1;
            if last == first {
                break;
            }
        }
        steps > 2
    }

    fn following(&self, corner: usize, group: u64, normal: V3) -> Option<usize> {
        let hub = self.pts[corner];
        let mut best: Option<usize> = None;
        let mut side = V3::ZERO;
        let mut length: f32 = 0.0;
        let mut rest = group & !(1u64 << corner);
        while rest != 0 {
            let m = rest.trailing_zeros() as usize;
            let d = self.pts[m] - hub;
            let turn = side.cross(d).dot(normal);
            let l = d.len_sq();
            rest &= rest - 1;
            let slack = 1e-5 * (length * l).sqrt();
            if best.is_none() || turn < -slack || (turn <= slack && l > length) {
                best = Some(m);
                side = d;
                length = l;
            }
        }
        best
    }
}
