#![forbid(unsafe_code)]

use loom_render::{Frame, geometry::Affine};

#[test]
fn swift_projected_bounds_agree_bit_for_bit() {
    for (index, row) in include_str!("affine.txt").lines().enumerate() {
        let v: Vec<_> = row
            .split_whitespace()
            .map(|s| f64::from_bits(u64::from_str_radix(s, 16).unwrap()))
            .collect();
        assert_eq!(v.len(), 14);
        let transform = Affine {
            a: v[0],
            b: v[1],
            c: v[2],
            d: v[3],
            tx: v[4],
            ty: v[5],
        };
        let bounds = transform.bounds(Frame {
            x: v[6],
            y: v[7],
            width: v[8],
            height: v[9],
        });
        assert_eq!(
            [bounds.x, bounds.y, bounds.width, bounds.height].map(f64::to_bits),
            [v[10], v[11], v[12], v[13]].map(f64::to_bits),
            "Swift fixture {index}"
        );
    }
    assert_eq!(include_str!("affine.txt").lines().count(), 206);
}
