use crate::collision::Poly;
use crate::math::{Aabb, Transform, V2, max, min, vmax, vmin};
use crate::types::Shape;

#[inline]
pub fn shape_aabb(shape: &Shape, polygon: &Poly, xf: Transform) -> Aabb {
    let v = &polygon.v;
    let r = V2::splat(shape.radius);
    let (lower, upper) = match shape.count {
        1 => {
            let c = xf.apply(shape.centroid);
            (c, c)
        }
        2 => {
            let (a, b) = (xf.apply(v.get(0)), xf.apply(v.get(1)));
            (vmin(a, b), vmax(a, b))
        }
        4 => {
            let x: [f32; 4] = std::array::from_fn(|i| xf.p.x + (xf.q.x * v.x[i] - xf.q.y * v.y[i]));
            let y: [f32; 4] = std::array::from_fn(|i| xf.p.y + (xf.q.y * v.x[i] + xf.q.x * v.y[i]));
            let least = |a: [f32; 4]| min(min(min(a[0], a[1]), a[2]), a[3]);
            let most = |a: [f32; 4]| max(max(max(a[0], a[1]), a[2]), a[3]);
            (V2::new(least(x), least(y)), V2::new(most(x), most(y)))
        }
        count => {
            let first = xf.apply(v.get(0));
            (1..count as usize)
                .map(|i| xf.apply(v.get(i)))
                .fold((first, first), |(lo, hi), p| (vmin(lo, p), vmax(hi, p)))
        }
    };
    Aabb { lower: lower - r, upper: upper + r }
}
