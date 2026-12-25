use std::f32::consts::FRAC_PI_2;

pub(crate) const CONTINUOUS_REACH: f32 = 1.528665;
pub(crate) const CORNER_TL: u8 = 1;
pub(crate) const CORNER_TR: u8 = 2;
pub(crate) const CORNER_BR: u8 = 4;
pub(crate) const CORNER_BL: u8 = 8;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub(crate) struct BoxRect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl BoxRect {
    pub(crate) fn new(x: f32, y: f32, w: f32, h: f32) -> Self {
        Self { x, y, w, h }
    }

    pub(crate) fn left(self) -> f32 {
        self.x
    }

    pub(crate) fn top(self) -> f32 {
        self.y
    }

    pub(crate) fn right(self) -> f32 {
        self.x + self.w
    }

    pub(crate) fn bottom(self) -> f32 {
        self.y + self.h
    }

    pub(crate) fn is_empty(self) -> bool {
        self.w <= 0. || self.h <= 0.
    }

    pub(crate) fn intersect(self, other: Self) -> Self {
        let l = self.left().max(other.left());
        let t = self.top().max(other.top());
        let r = self.right().min(other.right());
        let b = self.bottom().min(other.bottom());
        if r <= l || b <= t {
            Self::default()
        } else {
            Self::new(l, t, r - l, b - t)
        }
    }

    pub(crate) fn intersects(self, other: Self) -> bool {
        !self.intersect(other).is_empty()
    }

    pub(crate) fn covers(self, other: Self) -> bool {
        !other.is_empty()
            && self.left() <= other.left() + 1e-4
            && self.top() <= other.top() + 1e-4
            && self.right() + 1e-4 >= other.right()
            && self.bottom() + 1e-4 >= other.bottom()
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct RoundedClip {
    pub bounds: BoxRect,
    pub radii: [f32; 4],
    pub continuous: bool,
}

fn clamp01(v: f32) -> f32 {
    v.clamp(0., 1.)
}

pub(crate) fn continuous_corner_sdf(d: [f32; 2], h: [f32; 2], rad: f32) -> f32 {
    let extension = CONTINUOUS_REACH - 1.;
    let circle = [d[0] / rad + 1., d[1] / rad + 1.];
    let bend = [
        clamp01((1.14 - extension - circle[0]) / 1.14),
        clamp01((1.14 - extension - circle[1]) / 1.14),
    ];
    let b2 = [bend[0] * bend[0], bend[1] * bend[1]];
    let curve = [
        (circle[0] + b2[0] * (0.28182 + bend[0] * (0.672913 - 0.426068 * b2[0]))).max(0.),
        (circle[1] + b2[1] * (0.28182 + bend[1] * (0.672913 - 0.426068 * b2[1]))).max(0.),
    ];
    let slope = [
        1. - bend[0] * (0.494421 + bend[0] * (1.770824 - 1.868719 * b2[0])),
        1. - bend[1] * (0.494421 + bend[1] * (1.770824 - 1.868719 * b2[1])),
    ];
    let arc = [circle[0].max(0.), circle[1].max(0.)];
    let blend = [
        clamp01((h[0] / rad - 1.) / extension),
        clamp01((h[1] / rad - 1.) / extension),
    ];
    let mix = |a: f32, b: f32, t: f32| a + (b - a) * t;
    let squares = [
        mix(arc[0] * arc[0], curve[0] * curve[0], blend[0]),
        mix(arc[1] * arc[1], curve[1] * curve[1], blend[1]),
    ];
    let slopes = [
        mix(arc[0], curve[0] * slope[0], blend[0]) / rad,
        mix(arc[1], curve[1] * slope[1], blend[1]) / rad,
    ];
    let square = squares[0] + squares[1];
    if square == 0. {
        d[0].max(d[1])
    } else {
        (square - square.sqrt()) / (slopes[0] + slopes[1])
    }
}

pub(crate) fn rrect_sdf(p: [f32; 2], rect: BoxRect, radii: [f32; 4], continuous: bool) -> f32 {
    let h = [rect.w * 0.5, rect.h * 0.5];
    let q = [p[0] - (rect.x + h[0]), p[1] - (rect.y + h[1])];
    let rad = if q[0] < 0. {
        if q[1] < 0. { radii[0] } else { radii[3] }
    } else if q[1] < 0. {
        radii[1]
    } else {
        radii[2]
    };
    let edge = [q[0].abs() - h[0], q[1].abs() - h[1]];
    if continuous && rad > 0. {
        return continuous_corner_sdf(edge, h, rad);
    }
    let d = [edge[0] + rad, edge[1] + rad];
    let dist = d[0].max(0.).hypot(d[1].max(0.)) + d[0].max(d[1]).min(0.) - rad;
    let n = if rad > 0. && d[0] > 0. && d[1] > 0. {
        let len = d[0].hypot(d[1]);
        [d[0] / len, d[1] / len]
    } else {
        [1., 0.]
    };
    dist / (n[0] + n[1])
}

pub(crate) fn rrect_coverage(p: [f32; 2], clip: &RoundedClip) -> f32 {
    clamp01(0.5 - rrect_sdf(p, clip.bounds, clip.radii, clip.continuous))
}

pub(crate) fn corner_reach(radius: f32, continuous: bool) -> f32 {
    if radius <= 0. {
        0.
    } else if continuous {
        radius * CONTINUOUS_REACH + 1.
    } else {
        radius + 1.
    }
}

pub(crate) fn is_fractional(v: f32) -> bool {
    (v - v.round()).abs() > 1e-4
}

pub(crate) fn clears_fractional_edges(clip: BoxRect, area: BoxRect) -> bool {
    let vis = area.intersect(clip);
    if vis.is_empty() {
        return true;
    }
    (!is_fractional(clip.left()) || area.left() >= clip.left() + 1.)
        && (!is_fractional(clip.top()) || area.top() >= clip.top() + 1.)
        && (!is_fractional(clip.right()) || area.right() <= clip.right() - 1.)
        && (!is_fractional(clip.bottom()) || area.bottom() <= clip.bottom() - 1.)
}

pub(crate) fn clears_corner(
    clip: &RoundedClip,
    area: BoxRect,
    child_radii: [f32; 4],
    corner: usize,
) -> bool {
    let r = clip.radii[corner];
    if r <= 0. {
        return true;
    }
    let b = clip.bounds;
    if !area.intersects(b) {
        return true;
    }
    let reach = corner_reach(r, clip.continuous);
    let (cx, cy, sx, sy) = match corner {
        0 => (b.left(), b.top(), 1f32, 1f32),
        1 => (b.right(), b.top(), -1f32, 1f32),
        2 => (b.right(), b.bottom(), -1f32, -1f32),
        _ => (b.left(), b.bottom(), 1f32, -1f32),
    };
    let dx = if sx > 0. {
        area.left() - b.left()
    } else {
        b.right() - area.right()
    };
    let dy = if sy > 0. {
        area.top() - b.top()
    } else {
        b.bottom() - area.bottom()
    };
    if dx >= reach || dy >= reach {
        return true;
    }
    if dx < 1. || dy < 1. {
        return false;
    }
    let cr = child_radii[corner]
        .max(0.)
        .min(area.w * 0.5)
        .min(area.h * 0.5);
    let safe = |vx: f32, vy: f32| {
        vx >= 0.
            && vy >= 0.
            && rrect_sdf(
                [cx + sx * vx, cy + sy * vy],
                b,
                clip.radii,
                clip.continuous,
            ) <= -1.
    };
    if cr <= 0. {
        return safe(dx - 1., dy - 1.);
    }
    if !safe(dx - 1., dy + cr) || !safe(dx + cr, dy - 1.) {
        return false;
    }
    let inflated = cr + 1.;
    let step = FRAC_PI_2 / 4.;
    let radial = inflated / (step * 0.5).cos();
    for k in 0..4 {
        let angle = (k as f32 + 0.5) * step;
        let vx = dx + cr - radial * angle.cos();
        let vy = dy + cr - radial * angle.sin();
        if !safe(vx, vy) {
            return false;
        }
    }
    true
}

pub(crate) fn touched_corners(clip: &RoundedClip, area: BoxRect, child_radii: [f32; 4]) -> u8 {
    let mut mask = 0u8;
    for corner in 0..4 {
        if !clears_corner(clip, area, child_radii, corner) {
            mask |= 1 << corner;
        }
    }
    mask
}

pub(crate) fn subrect_corner_radii(
    clip: &RoundedClip,
    child: BoxRect,
    own_radii: [f32; 4],
    own_continuous: bool,
    touched: u8,
) -> Option<[f32; 4]> {
    let own_rounded = own_radii.iter().any(|&v| v > 0.);
    if own_rounded && own_continuous != clip.continuous {
        return None;
    }
    let b = clip.bounds;
    if child == b {
        return Some([
            own_radii[0].max(clip.radii[0]),
            own_radii[1].max(clip.radii[1]),
            own_radii[2].max(clip.radii[2]),
            own_radii[3].max(clip.radii[3]),
        ]);
    }
    if !b.covers(child) {
        return None;
    }
    let near = |a: f32, b: f32| (a - b).abs() <= 1e-4;
    let edge_ok = |clip_edge: f32, child_edge: f32, inset: f32| {
        !is_fractional(clip_edge) || near(clip_edge, child_edge) || inset >= 1.
    };
    if !edge_ok(b.left(), child.left(), child.left() - b.left())
        || !edge_ok(b.top(), child.top(), child.top() - b.top())
        || !edge_ok(b.right(), child.right(), b.right() - child.right())
        || !edge_ok(b.bottom(), child.bottom(), b.bottom() - child.bottom())
    {
        return None;
    }
    let mut out = own_radii;
    for corner in 0..4 {
        if touched & (1 << corner) == 0 {
            continue;
        }
        let aligned = match corner {
            0 => near(child.left(), b.left()) && near(child.top(), b.top()),
            1 => near(child.right(), b.right()) && near(child.top(), b.top()),
            2 => near(child.right(), b.right()) && near(child.bottom(), b.bottom()),
            _ => near(child.left(), b.left()) && near(child.bottom(), b.bottom()),
        };
        if !aligned {
            return None;
        }
        let r = clip.radii[corner];
        if child.w < 2. * r || child.h < 2. * r {
            return None;
        }
        if clip.continuous {
            let need = r * CONTINUOUS_REACH;
            if child.w * 0.5 < need
                || child.h * 0.5 < need
                || b.w * 0.5 < need
                || b.h * 0.5 < need
            {
                return None;
            }
        }
        out[corner] = out[corner].max(r);
    }
    if out[0] + out[1] > child.w
        || out[3] + out[2] > child.w
        || out[0] + out[3] > child.h
        || out[1] + out[2] > child.h
    {
        return None;
    }
    Some(out)
}

pub(crate) fn tile_crop_uv(
    bounds: BoxRect,
    vis: BoxRect,
    source: [f32; 4],
    tile_origin: [f32; 2],
    tile_size: [f32; 2],
) -> ([f32; 4], [f32; 4]) {
    let [sx, sy, sw, sh] = source;
    let [ox, oy] = tile_origin;
    let [tw, th] = tile_size;
    let u0 = ox + (sx + (vis.left() - bounds.left()) / bounds.w * sw) * tw;
    let v0 = oy + (sy + (vis.top() - bounds.top()) / bounds.h * sh) * th;
    let u1 = ox + (sx + (vis.right() - bounds.left()) / bounds.w * sw) * tw;
    let v1 = oy + (sy + (vis.bottom() - bounds.top()) / bounds.h * sh) * th;
    let tile_min_u = ox + 0.5;
    let tile_min_v = oy + 0.5;
    let tile_max_u = (ox + tw - 0.5).max(tile_min_u);
    let tile_max_v = (oy + th - 0.5).max(tile_min_v);
    let min_u = (ox + sx * tw + 0.5).clamp(tile_min_u, tile_max_u);
    let min_v = (oy + sy * th + 0.5).clamp(tile_min_v, tile_max_v);
    let max_u = (ox + (sx + sw) * tw - 0.5).clamp(min_u, tile_max_u);
    let max_v = (oy + (sy + sh) * th - 0.5).clamp(min_v, tile_max_v);
    ([u0, v0, u1, v1], [min_u, min_v, max_u, max_v])
}

pub(crate) fn is_opaque_bgra(bgra: &[u8]) -> bool {
    const ALPHA_MASK: u64 = 0xff00_0000_ff00_0000;
    let (blocks, rest) = bgra.as_chunks::<32>();
    for block in blocks {
        let mut acc = ALPHA_MASK;
        for word in block.as_chunks::<8>().0 {
            acc &= u64::from_le_bytes(*word);
        }
        if acc != ALPHA_MASK {
            return false;
        }
    }
    for pixel in rest.as_chunks::<4>().0 {
        if pixel[3] != 255 {
            return false;
        }
    }
    true
}

fn mix_word(h: u64, word: u64) -> u64 {
    (h.rotate_left(5) ^ word).wrapping_mul(0x517c_c1b7_2722_0a95)
}

pub(crate) fn digest_key_pair(bytes: &[u8]) -> (u64, u64) {
    let mut a = 0u64;
    let mut b = 0x9e37_79b9_7f4a_7c15u64;
    let (blocks, rest) = bytes.as_chunks::<32>();
    if !blocks.is_empty() {
        let mut la = [a; 4];
        let mut lb = [b; 4];
        for block in blocks {
            for (i, word) in block.as_chunks::<8>().0.iter().enumerate() {
                let w = u64::from_le_bytes(*word);
                la[i] = mix_word(la[i], w);
                lb[i] = mix_word(lb[i], w);
            }
        }
        a = la.into_iter().fold(a, mix_word);
        b = lb.into_iter().fold(b, mix_word);
    }
    let (words, tail) = rest.as_chunks::<8>();
    for word in words {
        let w = u64::from_le_bytes(*word);
        a = mix_word(a, w);
        b = mix_word(b, w);
    }
    let mut last = [0u8; 8];
    last[..tail.len()].copy_from_slice(tail);
    let final_word = u64::from_le_bytes(last) ^ ((bytes.len() as u64) << 56);
    a = mix_word(a, final_word);
    b = mix_word(b, final_word);
    (a ^ (a >> 32), b ^ (b >> 32))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn assert_all_child_pixels_have_unit_clip_coverage(
        clip: &RoundedClip,
        child: BoxRect,
        child_radii: [f32; 4],
        child_continuous: bool,
    ) {
        let child_clip = RoundedClip {
            bounds: child,
            radii: child_radii,
            continuous: child_continuous,
        };
        let x0 = (child.left().floor() as i32 - 1).max(clip.bounds.left().floor() as i32);
        let x1 = (child.right().ceil() as i32 + 1).min(clip.bounds.right().ceil() as i32);
        let y0 = (child.top().floor() as i32 - 1).max(clip.bounds.top().floor() as i32);
        let y1 = (child.bottom().ceil() as i32 + 1).min(clip.bounds.bottom().ceil() as i32);
        for py in y0..y1 {
            for px in x0..x1 {
                let p = [px as f32 + 0.5, py as f32 + 0.5];
                if rrect_coverage(p, &child_clip) > 0. {
                    let c = rrect_coverage(p, clip);
                    assert_eq!(c, 1., "pixel {p:?} had clip coverage {c} for child {child:?}");
                }
            }
        }
    }

    #[test]
    fn media_viewer_hero_tile_video_badge_clears_outer_corners() {
        for continuous in [false, true] {
            let clip = RoundedClip {
                bounds: BoxRect::new(48., 48., 3504., 1520.),
                radii: [24., 24., 24., 24.],
                continuous,
            };
            let badge = BoxRect::new(48. + 3504. - 10. - 108., 48. + 1520. - 10. - 40., 108., 40.);
            let badge_radii = [16., 16., 16., 16.];
            assert_eq!(touched_corners(&clip, badge, badge_radii), 0);
            assert_all_child_pixels_have_unit_clip_coverage(&clip, badge, badge_radii, continuous);
            let icon = BoxRect::new(badge.left() + 12., badge.top() + 12., 14., 16.);
            let text = BoxRect::new(badge.left() + 32., badge.top() + 4., 64., 32.);
            assert_eq!(touched_corners(&clip, icon, [0.; 4]), 0);
            assert_eq!(touched_corners(&clip, text, [0.; 4]), 0);
            assert_all_child_pixels_have_unit_clip_coverage(&clip, icon, [0.; 4], false);
            assert_all_child_pixels_have_unit_clip_coverage(&clip, text, [0.; 4], false);
        }
    }

    #[test]
    fn modal_sheet_interior_rows_touch_zero_corners() {
        for continuous in [false, true] {
            let clip = RoundedClip {
                bounds: BoxRect::new(0., 380., 1040., 2339.),
                radii: [36., 36., 0., 0.],
                continuous,
            };
            let handle = BoxRect::new(480., 396., 80., 10.);
            let picker = BoxRect::new(0., 456., 1040., 148.);
            let row = BoxRect::new(0., 604., 1040., 108.);
            assert_eq!(touched_corners(&clip, handle, [6.; 4]), 0);
            assert_eq!(touched_corners(&clip, picker, [0.; 4]), 0);
            assert_eq!(touched_corners(&clip, row, [0.; 4]), 0);
            assert_eq!(touched_corners(&clip, clip.bounds, [0.; 4]), CORNER_TL | CORNER_TR);
        }
    }

    #[test]
    fn album_body_four_photos_have_disjoint_corner_masks() {
        for continuous in [false, true] {
            let clip = RoundedClip {
                bounds: BoxRect::new(20., 40., 640., 610.),
                radii: [28., 28., 28., 28.],
                continuous,
            };
            let top = BoxRect::new(20., 40., 640., 396.);
            let bl = BoxRect::new(20., 440., 210., 210.);
            let bm = BoxRect::new(234., 440., 210., 210.);
            let br = BoxRect::new(448., 440., 212., 210.);
            let m0 = touched_corners(&clip, top, [0.; 4]);
            let m1 = touched_corners(&clip, bl, [0.; 4]);
            let m2 = touched_corners(&clip, bm, [0.; 4]);
            let m3 = touched_corners(&clip, br, [0.; 4]);
            assert_eq!(m0, CORNER_TL | CORNER_TR);
            assert_eq!(m1, CORNER_BL);
            assert_eq!(m2, 0);
            assert_eq!(m3, CORNER_BR);
            assert_eq!(m0 & m1, 0);
            assert_eq!((m0 | m1) & m2, 0);
            assert_eq!((m0 | m1 | m2) & m3, 0);
        }
    }

    #[test]
    fn clears_corner_is_sound_across_randomized_shapes() {
        let mut seed = 0x1234_5678_9abc_def0u64;
        let mut next = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            ((seed >> 33) as f32) / ((1u64 << 31) as f32)
        };
        for _ in 0..400 {
            let w = 60. + next() * 200.;
            let h = 60. + next() * 200.;
            let r = (next() * 48.).min(w * 0.48).min(h * 0.48);
            let continuous = next() > 0.5;
            let clip = RoundedClip {
                bounds: BoxRect::new(0., 0., w, h),
                radii: [r, r, r, r],
                continuous,
            };
            let cx = next() * (w * 0.6);
            let cy = next() * (h * 0.6);
            let cw = 4. + next() * (w - cx);
            let ch = 4. + next() * (h - cy);
            let cr = (next() * 32.).min(cw * 0.5).min(ch * 0.5);
            let child = BoxRect::new(cx, cy, cw, ch);
            let child_radii = [cr; 4];
            if touched_corners(&clip, child, child_radii) == 0
                && clears_fractional_edges(clip.bounds, child)
            {
                assert_all_child_pixels_have_unit_clip_coverage(&clip, child, child_radii, false);
                assert_all_child_pixels_have_unit_clip_coverage(&clip, child, child_radii, true);
            }
        }
    }

    #[test]
    fn subrect_quad_rejects_narrow_continuous_half_panels() {
        let clip = RoundedClip {
            bounds: BoxRect::new(0., 0., 120., 120.),
            radii: [40.; 4],
            continuous: true,
        };
        let left = BoxRect::new(0., 0., 60., 120.);
        assert!(subrect_corner_radii(&clip, left, [0.; 4], false, CORNER_TL | CORNER_BL).is_none());

        let wide_clip = RoundedClip {
            bounds: BoxRect::new(0., 0., 300., 300.),
            radii: [20.; 4],
            continuous: true,
        };
        let top = BoxRect::new(0., 0., 300., 120.);
        assert_eq!(
            subrect_corner_radii(&wide_clip, top, [0.; 4], false, CORNER_TL | CORNER_TR),
            Some([20., 20., 0., 0.])
        );
    }

    #[test]
    fn tile_crop_uv_maps_aspect_fill_and_clamps_to_texel_centers() {
        let bounds = BoxRect::new(-100., 0., 600., 300.);
        let vis = BoxRect::new(0., 0., 400., 300.);
        let ([u0, v0, u1, v1], [min_u, min_v, max_u, max_v]) =
            tile_crop_uv(bounds, vis, [0., 0., 1., 1.], [16., 32.], [1200., 600.]);
        assert!((u0 - 216.).abs() < 1e-4);
        assert!((v0 - 32.).abs() < 1e-4);
        assert!((u1 - 1016.).abs() < 1e-4);
        assert!((v1 - 632.).abs() < 1e-4);
        assert_eq!([min_u, min_v, max_u, max_v], [16.5, 32.5, 1215.5, 631.5]);
    }

    #[test]
    fn opaque_bgra_detects_transparent_pixels_in_blocks_and_tail() {
        let mut full = vec![0xffu8; 32 * 4 + 12];
        let last = full.len() - 1;
        assert!(is_opaque_bgra(&full));
        full[last] = 254;
        assert!(!is_opaque_bgra(&full));
        full[last] = 255;
        full[35] = 0;
        assert!(!is_opaque_bgra(&full));
    }

    #[test]
    fn single_pass_digest_key_pair_matches_two_independent_lanes() {
        let sample: Vec<u8> = (0..137u8).map(|i| i.wrapping_mul(37).wrapping_add(11)).collect();
        let (a, b) = digest_key_pair(&sample);
        assert_ne!(a, b);
        let mut mutated = sample.clone();
        mutated[71] ^= 1;
        assert_ne!(digest_key_pair(&sample), digest_key_pair(&mutated));
    }
}
