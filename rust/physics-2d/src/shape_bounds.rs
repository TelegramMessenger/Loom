use crate::collision::Poly;
use crate::math::{Aabb, Transform, V2, max, min, vmax, vmin};
use crate::types::Shape;

pub fn shape_aabb(shape: &Shape, polygon: &Poly, xf: Transform) -> Aabb {
    bounds(shape, |i| polygon.v.get(i), xf)
}

#[inline]
pub(crate) fn bounds(shape: &Shape, corner: impl Fn(usize) -> V2, xf: Transform) -> Aabb {
    let r = V2::splat(shape.radius);
    let (lower, upper) = match shape.count {
        1 => {
            let c = xf.apply(shape.centroid);
            (c, c)
        }
        2 => {
            let (a, b) = (xf.apply(corner(0)), xf.apply(corner(1)));
            (vmin(a, b), vmax(a, b))
        }
        4 => {
            let v = [corner(0), corner(1), corner(2), corner(3)];
            let x = v.map(|v| xf.p.x + (xf.q.x * v.x - xf.q.y * v.y));
            let y = v.map(|v| xf.p.y + (xf.q.y * v.x + xf.q.x * v.y));
            let least = |a: [f32; 4]| min(min(min(a[0], a[1]), a[2]), a[3]);
            let most = |a: [f32; 4]| max(max(max(a[0], a[1]), a[2]), a[3]);
            (V2::new(least(x), least(y)), V2::new(most(x), most(y)))
        }
        count => {
            let first = xf.apply(corner(0));
            (1..count as usize)
                .map(|i| xf.apply(corner(i)))
                .fold((first, first), |(lo, hi), p| (vmin(lo, p), vmax(hi, p)))
        }
    };
    Aabb { lower: lower - r, upper: upper + r }
}
