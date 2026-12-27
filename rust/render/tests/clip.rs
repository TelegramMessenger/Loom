#![forbid(unsafe_code)]

use loom_render::{clip::RoundedRect, geometry::Edges};

fn rounded(left: f64, top: f64, w: f64, h: f64, r: f64) -> RoundedRect {
    RoundedRect {
        rect: Edges {
            left,
            top,
            right: left + w,
            bottom: top + h,
        },
        radii: [r; 4],
        smooth: false,
    }
}

#[test]
fn round_clips_cut_children_only_where_they_reach_a_corner() {
    let clip = rounded(0., 0., 200., 100., 12.);
    let inset = rounded(16., -20., 168., 40., 8.);
    assert_eq!(clip.quad(inset), (inset, true));
    let mut row = rounded(0., 0., 200., 20., 0.);
    row.radii = [12., 12., 0., 0.];
    assert_eq!(clip.quad(rounded(0., -20., 200., 40., 0.)), (row, false));
    assert!(clip.quad(rounded(0., -20., 200., 44., 0.)).1);
}

#[test]
fn a_view_near_a_corner_is_whole_until_the_curve_touches_it() {
    let clip = rounded(0., 0., 80., 80., 20.);
    assert!(clip.keeps(rounded(10., 10., 50., 50., 0.)));
    assert!(!clip.keeps(rounded(4., 4., 50., 50., 0.)));
    assert!(clip.keeps(rounded(4., 4., 50., 50., 16.)));
    assert!(clip.keeps(clip));
    assert!(clip.keeps(rounded(30., -10., 20., 100., 0.)));
    assert!(clip.keeps(rounded(90., 90., 20., 20., 0.)));
}

#[test]
fn gradients_keep_their_place_across_a_cut() {
    let from = rounded(0., 0., 30., 200., 0.).rect;
    let to = rounded(10., 50., 20., 100., 0.).rect;
    let [start, scale] = from.rebase(to, 180.);
    assert_eq!([start, start + scale], [-0.5, 1.5]);
}

fn area(r: Edges) -> f64 {
    (r.right - r.left) * (r.bottom - r.top)
}
#[test]
fn pieces_fill_the_intersection_on_whole_pixel_edges() {
    for (w, h, r) in [(21., 21., 10.5), (40., 33., 7.3), (15., 60., 7.5)] {
        let clip = rounded(3., 5., w, h, r);
        let view = rounded(0., 0., 60., 17., 0.);
        let mut total = 0.;
        clip.pieces(view, |p, _| {
            assert!(
                [p.left, p.top, p.right, p.bottom]
                    .into_iter()
                    .all(|v| v == v.floor())
            );
            total += area(p);
            Ok::<_, ()>(())
        })
        .unwrap();
        assert_eq!(total, area(clip.rect.intersect(view.rect)));
    }
}

#[test]
fn huge_clip_is_bounded() {
    let clip = rounded(0., 0., 1e12, 1e12, 4e11);
    let mut total = 0.;
    clip.pieces(rounded(0., 0., 1e12, 1e12, 0.), |p, _| {
        total += area(p);
        Ok::<_, ()>(())
    })
    .unwrap();
    assert!((total / 1e24 - 1.).abs() <= 1e-9);
}

fn contains(shape: RoundedRect, x: f64, y: f64, margin: f64) -> bool {
    let r = shape.rect;
    let dx = (x - r.left).min(r.right - x);
    let dy = (y - r.top).min(r.bottom - y);
    let left = x < (r.left + r.right) / 2.;
    let i = if y < (r.top + r.bottom) / 2. {
        usize::from(!left)
    } else {
        2 + usize::from(left)
    };
    let radius = shape.radii[i];
    dx >= margin
        && dy >= margin
        && (dx >= radius || dy >= radius || (radius - dx).hypot(radius - dy) <= radius - margin)
}

#[test]
fn pieces_show_the_part_of_the_child_inside_both_shapes() {
    let mut seed = 7u64;
    let mut random = |low: f64, high: f64| {
        seed = seed
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        low + (high - low) * (seed >> 33) as f64 / 2147483648.
    };
    let clip = rounded(10., 10., 120., 100., 20.);
    for _ in 0..300 {
        let x = if random(0., 1.) < 0.5 {
            10.
        } else {
            random(-20., 120.).round()
        };
        let y = random(-70., 100.).round();
        let w = if random(0., 1.) < 0.5 {
            120.
        } else {
            random(8., 160.).round()
        };
        let h = random(8., 90.).round();
        let radius = if random(0., 1.) < 0.5 {
            0.
        } else {
            random(2., 40.).min(w.min(h) / 2.)
        };
        let view = rounded(x, y, w, h, radius);
        let (shape, exact) = clip.quad(view);
        let mut pieces = Vec::new();
        if !exact {
            clip.pieces(view, |p, own| {
                pieces.push((p, own));
                Ok::<_, ()>(())
            })
            .unwrap();
        }
        for _ in 0..60 {
            let x = random(10., 129.).floor() + 0.5;
            let y = random(10., 109.).floor() + 0.5;
            let mut hit = pieces
                .iter()
                .filter(|(p, _)| x >= p.left && x < p.right && y >= p.top && y < p.bottom);
            let shown = if exact {
                contains(shape, x, y, 0.)
            } else {
                hit.next()
                    .is_some_and(|(_, own)| contains(if *own { view } else { clip }, x, y, 0.))
            };
            assert!(hit.next().is_none());
            if contains(view, x, y, 0.5) && contains(clip, x, y, 0.5) {
                assert!(shown, "{view:?} {x} {y}");
            }
            if !contains(view, x, y, -0.5) || !contains(clip, x, y, -0.5) {
                assert!(!shown, "{view:?} {x} {y}");
            }
        }
    }
}
