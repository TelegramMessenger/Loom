use loom_vectors::geometry::Rect;
use loom_vectors::keyframe_mask::{MAX_VERTICES, Planar, padded};

fn near(a: Planar, b: [f64; 9]) {
    let a = [a.m11, a.m12, a.m14, a.m21, a.m22, a.m24, a.m41, a.m42, a.m44];
    assert!(a.iter().zip(b).all(|(a, b)| (a - b).abs() < 1e-9), "{a:?} {b:?}");
}

#[test]
fn an_unmoved_mask_is_cut_and_a_flat_one_is_empty() {
    let bounds = Rect { x: 0.0, y: 0.0, width: 100.0, height: 50.0 };
    let mask = Rect { x: 10.0, y: 5.0, width: 40.0, height: 20.0 };
    let points = Planar::IDENTITY.polygon(&mask, &bounds, [50.0, 25.0]);
    assert_eq!(points.len(), 4);
    for corner in [[10.0, 5.0], [50.0, 5.0], [50.0, 25.0], [10.0, 25.0]] {
        assert!(points.iter().any(|point| (0..2).all(|axis| (point[axis] - corner[axis]).abs() < 1e-3)), "{points:?}");
    }
    let flat = Planar { m11: 0.0, ..Planar::IDENTITY };
    assert!(flat.polygon(&mask, &bounds, [50.0, 25.0]).is_empty());
}

#[test]
fn missing_vertices_repeat_the_last_one() {
    assert_eq!(padded::<MAX_VERTICES>(&[], [10.0, 20.0]), [[0.0; 2]; MAX_VERTICES]);
    let points = [[15.0, 25.0], [30.0, 40.0]];
    assert_eq!(padded(&points, [10.0, 20.0]), [[5.0, 5.0], [20.0, 20.0], [20.0, 20.0], [20.0, 20.0]]);
    assert_eq!(padded(&points, [10.0, 20.0]), [[5.0, 5.0]]);
}

#[test]
fn a_matrix_turns_around_a_pivot() {
    let pivot = [10.0, 20.0];
    near(Planar::IDENTITY.conjugated(pivot, [2.0, 4.0]), [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0]);
    let moved = Planar { m41: 5.0, m42: 3.0, ..Planar::IDENTITY };
    near(moved.conjugated(pivot, [2.0, 4.0]), [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 10.0, 12.0, 1.0]);
    let doubled = Planar { m11: 2.0, m22: 2.0, ..Planar::IDENTITY };
    near(doubled.conjugated(pivot, [0.0, 0.0]), [2.0, 0.0, 0.0, 0.0, 2.0, 0.0, -10.0, -20.0, 1.0]);
    let leaning =
        Planar { m11: 1.5, m12: 0.25, m14: 0.002, m21: -0.5, m22: 2.0, m24: -0.004, m41: 8.0, m42: -12.0, m44: 1.25 };
    let turned = [1.49, -0.495, -0.001, 0.24, 2.005, -0.001, -17.2, -39.275, 1.255];
    near(leaning.conjugated([10.0, -5.0], [-2.0, 4.0]), turned);
}
