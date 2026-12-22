// A motion-design reel of 64 animated scenes for benchmarking and video
// export. Every scene draws inside a 234x129 point design cell; `grid` and
// `single` place cells with a uniform scale. Static paths and the photo
// texture are registered once by `setup`, which must be staged first.

use super::*;
use std::f32::consts::{PI, TAU};

const F: fn(f32) -> u32 = f32::to_bits;
pub(super) const CW: f32 = 234.;
pub(super) const CH: f32 = 129.;
const CX: f32 = CW / 2.;
const CY: f32 = CH / 2.;
const DW: f32 = 240.;
const DH: f32 = 135.;
const BG: u32 = 0x141722ff;
const PAGE: u32 = 0x07080cff;
const CLEAR: u32 = 0;
const PHOTO: u32 = 1;

pub(super) type Draw = fn(&mut List, f32);

pub(super) struct List(Vec<u8>);

impl List {
    pub(super) fn new(t: f32) -> Self {
        let seq = (t as f64 * 60.).round() as u64 + 1;
        let time = (t as f64).to_bits();
        let mut list = Self(Vec::new());
        list.push(
            1,
            &[
                2,
                1,
                seq as u32,
                (seq >> 32) as u32,
                time as u32,
                (time >> 32) as u32,
            ],
        );
        list
    }

    fn push(&mut self, op: u32, p: &[u32]) {
        for w in [op, 8 + p.len() as u32 * 4].iter().chain(p) {
            self.0.extend(w.to_le_bytes());
        }
    }

    pub(super) fn finish(mut self) -> Vec<u8> {
        self.push(2, &[]);
        self.0
    }

    #[allow(clippy::too_many_arguments)]
    fn quad(
        &mut self,
        [x, y, w, h]: [f32; 4],
        [a, b, c, d]: [f32; 4],
        fill: u32,
        border: f32,
        border_color: u32,
        [dx, dy, blur, spread]: [f32; 4],
        shadow: u32,
    ) {
        self.push(
            3,
            &[
                F(x),
                F(y),
                F(w),
                F(h),
                F(a),
                F(b),
                F(c),
                F(d),
                fill,
                F(border),
                border_color,
                F(dx),
                F(dy),
                F(blur),
                F(spread),
                shadow,
            ],
        );
    }

    fn rect(&mut self, r: [f32; 4], radius: f32, fill: u32) {
        self.quad(r, [radius; 4], fill, 0., 0, [0.; 4], 0);
    }

    fn dot(&mut self, x: f32, y: f32, r: f32, fill: u32) {
        self.rect([x - r, y - r, 2. * r, 2. * r], r, fill);
    }

    fn ring(&mut self, x: f32, y: f32, r: f32, width: f32, color: u32) {
        self.quad(
            [x - r, y - r, 2. * r, 2. * r],
            [r; 4],
            CLEAR,
            width,
            color,
            [0.; 4],
            0,
        );
    }

    fn shadowed(&mut self, r: [f32; 4], radius: f32, fill: u32, shadow: [f32; 4], color: u32) {
        self.quad(r, [radius; 4], fill, 0., 0, shadow, color);
    }

    fn gradient(
        &mut self,
        op: u32,
        [x, y, w, h]: [f32; 4],
        radius: f32,
        line: [f32; 4],
        stops: &[(f32, u32)],
    ) {
        let mut p = vec![F(x), F(y), F(w), F(h)];
        p.extend([F(radius); 4]);
        p.extend(line.map(F));
        p.push(stops.len() as u32);
        let mut last = 0f32;
        for &(at, color) in stops {
            last = at.clamp(0., 1.).max(last);
            p.extend([F(last), color]);
        }
        self.push(op, &p);
    }

    fn linear(&mut self, r: [f32; 4], radius: f32, from: [f32; 2], to: [f32; 2], s: &[(f32, u32)]) {
        self.gradient(4, r, radius, [from[0], from[1], to[0], to[1]], s);
    }

    fn radial(&mut self, r: [f32; 4], radius: f32, s: &[(f32, u32)]) {
        self.gradient(64, r, radius, [0.5, 0.5, 1., 1.], s);
    }

    fn sweep(&mut self, r: [f32; 4], radius: f32, angle: f32, s: &[(f32, u32)]) {
        let (sin, cos) = angle.sin_cos();
        self.gradient(65, r, radius, [0.5, 0.5, 0.5 + cos, 0.5 + sin], s);
    }

    fn clip(&mut self, [x, y, w, h]: [f32; 4], radius: f32) {
        self.push(
            7,
            &[
                F(x),
                F(y),
                F(w),
                F(h),
                F(radius),
                F(radius),
                F(radius),
                F(radius),
            ],
        );
    }

    fn end_clip(&mut self) {
        self.push(8, &[]);
    }

    fn opacity(&mut self, alpha: f32) {
        self.push(9, &[F(alpha.clamp(0., 1.))]);
    }

    fn end_opacity(&mut self) {
        self.push(10, &[]);
    }

    fn xf(&mut self, m: [f32; 6]) {
        self.push(11, &m.map(F));
    }

    fn end_xf(&mut self) {
        self.push(12, &[]);
    }

    fn translate(&mut self, x: f32, y: f32) {
        self.xf([1., 0., 0., 1., x, y]);
    }

    fn rotate(&mut self, x: f32, y: f32, angle: f32) {
        self.trs(x, y, angle, 1., 1.);
    }

    // Translate to (x, y), rotate, then scale the children.
    fn trs(&mut self, x: f32, y: f32, angle: f32, sx: f32, sy: f32) {
        let (s, c) = angle.sin_cos();
        self.xf([c * sx, s * sx, -s * sy, c * sy, x, y]);
    }

    fn mask(&mut self) {
        self.push(66, &[]);
    }

    fn mask_content(&mut self) {
        self.push(67, &[]);
    }

    fn end_mask(&mut self) {
        self.push(68, &[]);
    }

    fn upload_path(&mut self, id: u32, generation: u32, path: &P) {
        let mut p = vec![id, 0, generation, 0, path.0.len() as u32 / 7];
        p.extend_from_slice(&path.0);
        self.push(15, &p);
    }

    #[allow(clippy::too_many_arguments)]
    fn path(
        &mut self,
        id: u32,
        generation: u32,
        paint: u32,
        color: u32,
        width: f32,
        trim: (f32, f32),
        dash: &[f32],
        phase: f32,
    ) {
        let mut p = vec![
            id,
            0,
            generation,
            0,
            paint,
            color,
            F(width),
            1,
            1,
            0,
            F(4.),
            F(trim.0.clamp(0., 1.)),
            F(trim.1.clamp(0., 1.)),
            F(phase),
            dash.len() as u32,
        ];
        p.extend(dash.iter().map(|&d| F(d)));
        self.push(6, &p);
    }

    fn stroke(&mut self, id: u32, generation: u32, color: u32, width: f32, trim: (f32, f32)) {
        self.path(id, generation, 1, color, width, trim, &[], 0.);
    }

    fn fill(&mut self, id: u32, generation: u32, color: u32) {
        self.path(id, generation, 0, color, 0., (0., 1.), &[], 0.);
    }

    fn image(&mut self, r: [f32; 4], radius: f32, crop: [f32; 4], opacity: f32) {
        let mut p = vec![PHOTO, 0, 1, 0];
        p.extend(r.map(F));
        p.extend([F(radius); 4]);
        p.extend(crop.map(F));
        p.push(F(opacity));
        self.push(5, &p);
    }
}

#[derive(Default)]
struct P(Vec<u32>);

impl P {
    fn cmd(mut self, verb: u32, a: [f32; 6]) -> Self {
        self.0.push(verb);
        self.0.extend(a.map(F));
        self
    }

    fn m(self, x: f32, y: f32) -> Self {
        self.cmd(0, [x, y, 0., 0., 0., 0.])
    }

    fn l(self, x: f32, y: f32) -> Self {
        self.cmd(1, [x, y, 0., 0., 0., 0.])
    }

    fn c(self, a: f32, b: f32, c: f32, d: f32, x: f32, y: f32) -> Self {
        self.cmd(3, [a, b, c, d, x, y])
    }

    fn z(self) -> Self {
        self.cmd(4, [0.; 6])
    }

    fn circle(self, x: f32, y: f32, r: f32) -> Self {
        let k = 0.5523 * r;
        self.m(x + r, y)
            .c(x + r, y + k, x + k, y + r, x, y + r)
            .c(x - k, y + r, x - r, y + k, x - r, y)
            .c(x - r, y - k, x - k, y - r, x, y - r)
            .c(x + k, y - r, x + r, y - k, x + r, y)
            .z()
    }

    fn polyline(pts: &[(f32, f32)]) -> Self {
        let mut p = P::default().m(pts[0].0, pts[0].1);
        for &(x, y) in &pts[1..] {
            p = p.l(x, y);
        }
        p
    }

    // Closed Catmull-Rom spline through the points.
    fn blob(pts: &[(f32, f32)]) -> Self {
        let n = pts.len();
        let mut p = P::default().m(pts[0].0, pts[0].1);
        for i in 0..n {
            let (a, b, c, d) = (
                pts[(i + n - 1) % n],
                pts[i],
                pts[(i + 1) % n],
                pts[(i + 2) % n],
            );
            p = p.c(
                b.0 + (c.0 - a.0) / 6.,
                b.1 + (c.1 - a.1) / 6.,
                c.0 - (d.0 - b.0) / 6.,
                c.1 - (d.1 - b.1) / 6.,
                c.0,
                c.1,
            );
        }
        p.z()
    }
}

fn hash(n: u32) -> f32 {
    let mut x = n.wrapping_mul(0x9e3779b9) ^ 0x85ebca6b;
    x ^= x >> 16;
    x = x.wrapping_mul(0x7feb352d);
    x ^= x >> 15;
    x = x.wrapping_mul(0x846ca68b);
    x ^= x >> 16;
    (x >> 8) as f32 / 16_777_216.
}

fn rgba(r: f32, g: f32, b: f32, a: f32) -> u32 {
    let c = |x: f32| (x.clamp(0., 1.) * 255.).round() as u32;
    c(r) << 24 | c(g) << 16 | c(b) << 8 | c(a)
}

fn hsv(h: f32, s: f32, v: f32, a: f32) -> u32 {
    let h = h.rem_euclid(1.) * 6.;
    let f = h - h.floor();
    let (p, q, u) = (v * (1. - s), v * (1. - s * f), v * (1. - s * (1. - f)));
    let (r, g, b) = match h as i32 {
        0 => (v, u, p),
        1 => (q, v, p),
        2 => (p, v, u),
        3 => (p, q, v),
        4 => (u, p, v),
        _ => (v, p, q),
    };
    rgba(r, g, b, a)
}

fn fade(color: u32, a: f32) -> u32 {
    color & !255 | ((color & 255) as f32 * a.clamp(0., 1.)).round() as u32
}

fn smooth(x: f32) -> f32 {
    let x = x.clamp(0., 1.);
    x * x * (3. - 2. * x)
}

fn wave(x: f32) -> f32 {
    0.5 + 0.5 * x.sin()
}

// Generation for paths re-uploaded every frame; it grows with time.
fn generation(t: f32) -> u32 {
    1 + (t.max(0.) * 1000.) as u32
}

// Text-like rows of word bars.
fn words(l: &mut List, x: f32, y: f32, width: f32, rows: u32, seed: u32, color: u32) {
    for row in 0..rows {
        let mut cx = x;
        let mut k = 0;
        while cx < x + width - 8. {
            let w = (6. + hash(seed + row * 31 + k) * 22.).min(x + width - cx);
            l.rect([cx, y + row as f32 * 9., w, 5.], 2.5, color);
            cx += w + 4.;
            k += 1;
        }
    }
}

// Static paths registered by `setup`.
const CHECK_RING: u32 = 101;
const CHECK: u32 = 102;
const SPIN: u32 = 103;
const SIGNATURE: u32 = 104;
const ANTS_RECT: u32 = 105;
const ANTS_OVAL: u32 = 106;
const FAR: u32 = 107;
const NEAR: u32 = 108;
const LISSAJOUS: u32 = 109;
const ECG: u32 = 110;
const DONUT: u32 = 111;
const HEX: u32 = 112;

fn static_paths() -> Vec<(u32, P)> {
    let lissajous: Vec<_> = (0..=240)
        .map(|i| {
            let a = i as f32 / 240. * TAU;
            (CX + 90. * (3. * a).sin(), CY + 50. * (2. * a).sin())
        })
        .collect();
    let mut ecg = Vec::new();
    for beat in 0..3 {
        let x = beat as f32 * 78.;
        for (dx, dy) in [
            (0., 0.),
            (20., 0.),
            (26., -6.),
            (32., 0.),
            (36., 0.),
            (39., 6.),
            (43., -38.),
            (47., 14.),
            (51., 0.),
            (60., 0.),
            (66., -9.),
            (72., 0.),
            (78., 0.),
        ] {
            ecg.push((x + dx, CY + 10. + dy));
        }
    }
    let ridge = |base: f32, amp: f32, seed: u32| {
        let mut p = P::default().m(0., CH);
        for i in 0..=16 {
            let x = i as f32 * 30.;
            let y = base - amp * (0.4 + 0.6 * hash(seed + i % 16));
            p = p.l(x, y);
        }
        p.l(480., CH).z()
    };
    let hex = {
        let pts: Vec<_> = (0..6)
            .map(|i| {
                let (s, c) = (i as f32 / 6. * TAU + PI / 6.).sin_cos();
                (c * 10., s * 10.)
            })
            .collect();
        P::polyline(&pts).z()
    };
    vec![
        (CHECK_RING, P::default().circle(0., 0., 22.)),
        (CHECK, P::default().m(-11., 1.).l(-3., 9.).l(12., -8.)),
        (SPIN, P::default().circle(0., 0., 18.)),
        (
            SIGNATURE,
            P::default()
                .m(20., 90.)
                .c(30., 20., 50., 20., 45., 80.)
                .c(42., 110., 70., 40., 80., 70.)
                .c(88., 95., 100., 50., 110., 72.)
                .c(118., 90., 125., 40., 140., 60.)
                .c(150., 75., 160., 85., 170., 60.)
                .c(180., 35., 190., 95., 214., 70.),
        ),
        (
            ANTS_RECT,
            P::default()
                .m(14., 14.)
                .l(110., 14.)
                .l(110., 114.)
                .l(14., 114.)
                .z(),
        ),
        (ANTS_OVAL, P::default().circle(172., 64., 44.)),
        (FAR, ridge(80., 40., 7)),
        (NEAR, ridge(110., 30., 41)),
        (LISSAJOUS, P::polyline(&lissajous)),
        (ECG, P::polyline(&ecg)),
        (DONUT, P::default().circle(0., 0., 40.)),
        (HEX, hex),
    ]
}

fn photo_pixels() -> (u32, u32, Vec<u8>) {
    let (w, h) = (512u32, 128u32);
    let mut px = Vec::with_capacity((w * h * 4) as usize);
    for y in 0..h {
        for x in 0..w {
            let panel = x / 128;
            let (u, v) = ((x % 128) as f32 / 128., y as f32 / 128.);
            let hue = 0.55 + panel as f32 * 0.23;
            let ridge = 0.62 + 0.12 * (u * 9. + panel as f32).sin() + 0.06 * (u * 23.).sin();
            let sun = ((u - 0.3 - panel as f32 * 0.1).hypot(v - 0.3) < 0.1) as u32 as f32;
            let c = if v > ridge + 0.15 {
                hsv(hue + 0.3, 0.5, 0.35 + 0.2 * v, 1.)
            } else if v > ridge {
                hsv(hue + 0.15, 0.6, 0.3 + 0.3 * (ridge - v + 0.15), 1.)
            } else if sun > 0. {
                hsv(0.12, 0.3, 1., 1.)
            } else {
                hsv(hue - 0.05 * v, 0.4 + 0.4 * v, 0.95 - 0.3 * v, 1.)
            };
            px.extend(c.rotate_right(8).to_le_bytes());
        }
    }
    (w, h, px)
}

/// The registration frame: static paths and the photo texture.
pub(super) fn setup() -> Vec<u8> {
    let mut list = List::new(0.);
    for (id, path) in static_paths() {
        list.upload_path(id, 1, &path);
    }
    let (w, h, px) = photo_pixels();
    let mut p = vec![PHOTO, 0, 1, 0, w, h, w * 4];
    p.extend(px.as_chunks::<4>().0.iter().map(|b| u32::from_le_bytes(*b)));
    list.push(13, &p);
    list.finish()
}

// ---------------------------------------------------------------- scenes

fn orbit_particles(l: &mut List, t: f32) {
    l.radial(
        [CX - 55., CY - 55., 110., 110.],
        55.,
        &[
            (0., hsv(t * 0.05, 0.5, 1., 1.)),
            (0.35, hsv(t * 0.05 + 0.08, 0.8, 0.8, 0.6)),
            (1., 0),
        ],
    );
    for ring in 0..4u32 {
        let r = 18. + ring as f32 * 13.;
        let n = 10 + ring * 6;
        let dir = if ring % 2 == 0 { 1. } else { -1. };
        l.rotate(CX, CY, dir * t * (1.2 - ring as f32 * 0.2));
        for i in 0..n {
            let (s, c) = (i as f32 / n as f32 * TAU).sin_cos();
            let size = 1.5 + hash(ring * 97 + i) * 2.5;
            let hue = ring as f32 * 0.18 + i as f32 / n as f32 * 0.3 + t * 0.03;
            l.dot(c * r, s * r, size, hsv(hue, 0.7, 1., 0.9));
        }
        l.end_xf();
    }
}

fn pinwheel_field(l: &mut List, t: f32) {
    for k in 0..8u32 {
        let x = 30. + (k % 4) as f32 * 58.;
        let y = 34. + (k / 4) as f32 * 62.;
        let dir = if k % 2 == 0 { 1. } else { -1.3 };
        l.rotate(x, y, t * dir * (1. + k as f32 * 0.15));
        for j in 0..8u32 {
            let (s, c) = (j as f32 / 8. * TAU).sin_cos();
            l.rect(
                [c * 16. - 6., s * 16. - 4., 12., 8.],
                3.,
                hsv(k as f32 * 0.12 + j as f32 * 0.04, 0.75, 0.95, 0.85),
            );
        }
        l.dot(0., 0., 6., 0xffffffff);
        l.end_xf();
    }
}

fn gear(l: &mut List, x: f32, y: f32, r: f32, teeth: u32, angle: f32, color: u32) {
    l.rotate(x, y, angle);
    for i in 0..teeth {
        let (s, c) = (i as f32 / teeth as f32 * TAU).sin_cos();
        l.rect([c * r - 4., s * r - 4., 8., 8.], 2., color);
    }
    l.dot(0., 0., r - 1., color);
    for i in 0..3 {
        let (s, c) = (i as f32 / 3. * TAU).sin_cos();
        l.dot(c * r * 0.5, s * r * 0.5, r * 0.18, BG);
    }
    l.rect([-r * 0.8, -1.5, r * 1.6, 3.], 1., fade(BG, 0.6));
    l.dot(0., 0., r * 0.22, 0xe8e8f0ff);
    l.end_xf();
}

fn gears(l: &mut List, t: f32) {
    let a = t * 0.9;
    gear(l, 70., 64., 34., 16, a, 0xf0a030ff);
    gear(l, 70. + 56., 64. - 6., 20., 10, -a * 1.6 + 0.2, 0x40b0f0ff);
    gear(l, 126. + 38., 58. + 32., 16., 8, a * 2. + 0.3, 0xe04080ff);
    gear(l, 190., 34., 18., 9, -a * 1.8, 0x60d080ff);
}

fn skew_wave(l: &mut List, t: f32) {
    for i in 0..13u32 {
        let x = 12. + i as f32 * 17.;
        let shear = (t * 2. + i as f32 * 0.45).sin() * 0.7;
        l.xf([1., 0., shear, 1., x, CY]);
        l.linear(
            [0., -40., 12., 80.],
            4.,
            [0., 0.],
            [0., 1.],
            &[
                (0., hsv(i as f32 * 0.05 + t * 0.1, 0.7, 1., 1.)),
                (1., hsv(i as f32 * 0.05 + 0.3, 0.8, 0.5, 1.)),
            ],
        );
        l.rect([2., -6., 8., 12.], 3., 0xffffffcc);
        l.end_xf();
    }
}

fn scale_pulse(l: &mut List, t: f32) {
    for i in 0..15u32 {
        let x = 26. + (i % 5) as f32 * 45.;
        let y = 24. + (i / 5) as f32 * 40.;
        let p = t * 3. + i as f32 * 0.6;
        let (sx, sy) = (1. + 0.35 * p.sin(), 1. - 0.3 * p.sin());
        l.trs(x, y, 0., sx, sy);
        l.rect(
            [-15., -13., 30., 26.],
            7.,
            hsv(i as f32 * 0.07, 0.6, 0.9, 1.),
        );
        l.dot(0., 0., 5., 0xffffffdd);
        l.end_xf();
    }
}

fn solar_system(l: &mut List, t: f32) {
    l.radial(
        [CX - 22., CY - 22., 44., 44.],
        22.,
        &[(0., 0xfff4c0ff), (0.5, 0xffa020ff), (1., 0xff402000)],
    );
    for (i, (r, speed, size, color)) in [
        (30., 1.4, 4., 0x8fd0ffff),
        (48., 0.8, 6., 0x60e0a0ff),
        (62., 0.5, 5., 0xf08060ff),
    ]
    .into_iter()
    .enumerate()
    {
        l.ring(CX, CY, r, 1., 0xffffff30);
        l.rotate(CX, CY, t * speed + i as f32 * 2.);
        l.dot(r, 0., size, color);
        l.rotate(r, 0., t * 3.);
        l.dot(size + 5., 0., 1.8, 0xddddddff);
        l.rotate(size + 5., 0., -t * 5.);
        l.dot(3., 0., 0.8, 0xffffffff);
        l.end_xf();
        l.end_xf();
        l.end_xf();
    }
}

fn robot_arm(l: &mut List, t: f32) {
    l.rect([0., 112., CW, 17.], 0., 0x2a2f40ff);
    for k in 0..3 {
        l.rect(
            [150. + k as f32 * 22., 100., 14., 12.],
            2.,
            hsv(0.1 + k as f32 * 0.2, 0.6, 0.8, 1.),
        );
    }
    let (a1, a2, a3) = (
        -1.1 + 0.4 * (t * 1.1).sin(),
        0.9 + 0.5 * (t * 1.3).sin(),
        0.6 * (t * 2.1).sin(),
    );
    l.rect([46., 104., 28., 10.], 3., 0x8a90a8ff);
    l.rotate(60., 104., a1);
    l.rect([0., -6., 54., 12.], 6., 0xf0b040ff);
    l.dot(0., 0., 8., 0x50566eff);
    l.rotate(54., 0., a2);
    l.rect([0., -5., 42., 10.], 5., 0x40b0f0ff);
    l.dot(0., 0., 6., 0x50566eff);
    l.rotate(42., 0., a3);
    l.rect([0., -3., 12., 6.], 2., 0xe0e0e8ff);
    let grip = 3. + 3. * wave(t * 4.);
    l.rect([10., -grip - 3., 10., 3.], 1., 0xe0e0e8ff);
    l.rect([10., grip, 10., 3.], 1., 0xe0e0e8ff);
    l.dot(0., 0., 4., 0x50566eff);
    l.end_xf();
    l.end_xf();
    l.end_xf();
}

fn card(l: &mut List, x: f32, y: f32, w: f32, h: f32, hue: f32, seed: u32) {
    l.rect([x, y, w, h], 8., 0x262b3cff);
    l.linear(
        [x, y, w, h * 0.4],
        8.,
        [0., 0.],
        [1., 1.],
        &[
            (0., hsv(hue, 0.7, 0.95, 1.)),
            (1., hsv(hue + 0.12, 0.7, 0.6, 1.)),
        ],
    );
    words(l, x + 8., y + h * 0.4 + 8., w - 16., 3, seed, 0xffffff50);
}

fn crossfade_cards(l: &mut List, t: f32) {
    for i in 0..3u32 {
        let a = wave(t * 1.7 + i as f32 * TAU / 3.);
        l.opacity(0.15 + 0.85 * a);
        card(
            l,
            20. + i as f32 * 52.,
            14. + i as f32 * 10.,
            110.,
            80.,
            i as f32 * 0.3 + t * 0.02,
            i * 7,
        );
        l.end_opacity();
    }
}

fn clip_carousel(l: &mut List, t: f32) {
    let frame = [16., 14., 202., 88.];
    l.clip(frame, 14.);
    l.rect(frame, 0., 0x1e2232ff);
    let shift = (t * 50.) % 360.;
    for i in 0..6u32 {
        let x = 20. + i as f32 * 90. - shift;
        let x = if x < -80. { x + 540. } else { x };
        card(l, x, 20., 80., 76., i as f32 * 0.16, i * 3);
        l.dot(x + 66., 28., 5., 0xffffffcc);
    }
    l.end_clip();
    let active = ((t * 50. / 90.) as u32) % 6;
    for i in 0..6u32 {
        let c = if i == active { 0xffffffff } else { 0xffffff50 };
        l.dot(CX - 25. + i as f32 * 10., 114., 3., c);
    }
}

fn tiles(l: &mut List, t: f32, cols: u32, rows: u32, hue: f32) {
    let (w, h) = (CW / cols as f32, CH / rows as f32);
    for i in 0..cols * rows {
        let (x, y) = ((i % cols) as f32 * w, (i / cols) as f32 * h);
        l.rect(
            [x + 2., y + 2., w - 4., h - 4.],
            4.,
            hsv(hue + hash(i) * 0.3 + t * 0.02, 0.6, 0.85, 1.),
        );
        l.rect([x + 6., y + h - 9., w * 0.5, 3.], 1.5, 0xffffffa0);
    }
}

fn spotlight_mask(l: &mut List, t: f32) {
    l.opacity(0.18);
    tiles(l, t, 10, 6, 0.6);
    l.end_opacity();
    let (x, y) = (CX + 80. * (t * 0.9).sin(), CY + 40. * (t * 1.3).cos());
    l.mask();
    l.radial(
        [x - 45., y - 45., 90., 90.],
        45.,
        &[(0., 0xffffffff), (0.6, 0xffffffcc), (1., 0xffffff00)],
    );
    l.mask_content();
    tiles(l, t, 10, 6, 0.6);
    l.end_mask();
}

fn scene_a(l: &mut List, t: f32) {
    l.linear(
        [0., 0., CW, CH],
        0.,
        [0., 0.],
        [1., 1.],
        &[(0., 0x1d3c8cff), (1., 0x0a1430ff)],
    );
    for i in 0..6 {
        l.dot(
            30. + i as f32 * 36.,
            CY + 20. * (t * 2. + i as f32).sin(),
            12.,
            0x7fb8ffcc,
        );
    }
}

fn scene_b(l: &mut List, t: f32) {
    l.linear(
        [0., 0., CW, CH],
        0.,
        [1., 0.],
        [0., 1.],
        &[(0., 0xff8a30ff), (1., 0x8c1a4aff)],
    );
    for i in 0..6 {
        let y = CY - 12. + 18. * (t * 1.5 + i as f32 * 0.8).cos();
        l.rect([18. + i as f32 * 36., y, 24., 24.], 5., 0xffe0a0cc);
    }
}

fn wipe_transition(l: &mut List, t: f32) {
    let p = (t * 0.45).fract() * 1.3 - 0.15;
    scene_a(l, t);
    l.mask();
    l.linear(
        [0., 0., CW, CH],
        0.,
        [0., 0.],
        [1., 0.4],
        &[
            (0., 0xffffffff),
            (p - 0.04, 0xffffffff),
            (p + 0.04, 0xffffff00),
            (1., 0xffffff00),
        ],
    );
    l.mask_content();
    scene_b(l, t);
    l.end_mask();
}

fn text_reveal(l: &mut List, t: f32) {
    l.rect([16., 14., 90., 12.], 6., 0x6080ffff);
    let p = (t * 0.35).fract() * 1.4 - 0.2;
    l.mask();
    l.linear(
        [0., 30., CW, 90.],
        0.,
        [0., 0.],
        [1., 0.25],
        &[
            (0., 0xffffffff),
            (p, 0xffffffff),
            (p + 0.15, 0xffffff30),
            (1., 0xffffff10),
        ],
    );
    l.mask_content();
    for row in 0..9u32 {
        words(
            l,
            16.,
            34. + row as f32 * 9.,
            200.,
            1,
            row * 13,
            hsv(0.55 + row as f32 * 0.03, 0.2, 1., 1.),
        );
    }
    l.end_mask();
}

fn diagonal_sweep(l: &mut List, t: f32) {
    let a = t * 0.6;
    let (s, c) = a.sin_cos();
    l.linear(
        [0., 0., CW, CH],
        0.,
        [0.5 - 0.5 * c, 0.5 - 0.5 * s],
        [0.5 + 0.5 * c, 0.5 + 0.5 * s],
        &[
            (0., hsv(t * 0.05, 0.7, 0.9, 1.)),
            (0.35, hsv(t * 0.05 + 0.2, 0.8, 0.7, 1.)),
            (0.7, hsv(t * 0.05 + 0.45, 0.7, 0.8, 1.)),
            (1., hsv(t * 0.05 + 0.7, 0.6, 0.5, 1.)),
        ],
    );
    for i in 0..3 {
        let x = 24. + i as f32 * 66. + 6. * (t + i as f32).sin();
        let (s, c) = (-a * 1.5 + i as f32).sin_cos();
        l.linear(
            [x, 34., 54., 60.],
            10.,
            [0.5 - 0.5 * c, 0.5 - 0.5 * s],
            [0.5 + 0.5 * c, 0.5 + 0.5 * s],
            &[(0., 0xffffffd0), (1., 0xffffff20)],
        );
    }
}

fn conic_loader(l: &mut List, t: f32) {
    for i in 0..3 {
        let r = [34., 26., 20.][i];
        let x = [50., 130., 194.][i];
        let hue = t * 0.1 + i as f32 * 0.3;
        l.sweep(
            [x - r, CY - r, 2. * r, 2. * r],
            r,
            t * (3. + i as f32),
            &[
                (0., hsv(hue, 0.8, 1., 0.)),
                (0.6, hsv(hue + 0.1, 0.8, 1., 0.6)),
                (1., hsv(hue + 0.2, 0.7, 1., 1.)),
            ],
        );
        l.dot(x, CY, r * 0.72, BG);
        l.dot(x, CY, r * 0.25, hsv(hue + 0.2, 0.5, 1., wave(t * 4.)));
    }
}

fn aurora(l: &mut List, t: f32) {
    l.linear(
        [0., 0., CW, CH],
        0.,
        [0., 0.],
        [0., 1.],
        &[(0., 0x050a20ff), (1., 0x102848ff)],
    );
    l.opacity(0.85);
    for i in 0..6u32 {
        let fi = i as f32;
        let x = 20. + fi * 38. + 20. * (t * 0.7 + fi).sin();
        let y = 30. + 20. * (t * 0.5 + fi * 1.7).cos();
        let hue = 0.3 + 0.25 * (t * 0.2 + fi * 0.5).sin();
        l.radial(
            [x - 50., y - 30., 100., 70.],
            0.,
            &[
                (0., hsv(hue, 0.8, 1., 0.8)),
                (0.5, hsv(hue + 0.1, 0.9, 0.8, 0.35)),
                (1., 0),
            ],
        );
    }
    l.end_opacity();
    for i in 0..30u32 {
        l.dot(hash(i) * CW, 70. + hash(i + 99) * 55., 0.8, 0xffffffb0);
    }
}

fn checkmark_draw(l: &mut List, t: f32) {
    for i in 0..3 {
        let p = ((t * 0.5 + i as f32 * 0.2).fract() * 1.4).min(1.);
        let x = 42. + i as f32 * 75.;
        let color = hsv(0.33 + i as f32 * 0.2, 0.7, 0.95, 1.);
        l.translate(x, CY);
        l.stroke(CHECK_RING, 1, 0xffffff20, 3., (0., 1.));
        l.end_xf();
        l.translate(x, CY);
        l.stroke(CHECK_RING, 1, color, 3., (0., smooth(p * 1.8)));
        l.end_xf();
        l.translate(x, CY);
        l.stroke(CHECK, 1, color, 4., (0., smooth(p * 2. - 0.9)));
        l.end_xf();
    }
}

fn spinner_trim(l: &mut List, t: f32) {
    for i in 0..4 {
        let x = 32. + i as f32 * 56.;
        let scale = 0.8 + i as f32 * 0.15;
        let phase = t * 1.3 + i as f32 * 0.4;
        let head = smooth(phase.fract() * 1.6);
        let tail = smooth(phase.fract() * 1.6 - 0.6);
        l.trs(x, CY, t * (3. + i as f32 * 0.5), scale, scale);
        l.stroke(
            SPIN,
            1,
            hsv(i as f32 * 0.25 + t * 0.05, 0.75, 1., 1.),
            3.5,
            (tail * 0.9, 0.05 + head * 0.95),
        );
        l.end_xf();
        l.rotate(x, CY, -t);
        l.path(SPIN, 1, 1, 0xffffff40, 1., (0., 1.), &[2., 4.], t * 10.);
        l.end_xf();
    }
}

fn signature(l: &mut List, t: f32) {
    let p = (t * 0.3).fract() * 1.25;
    l.rect([16., 104., 200., 1.], 0., 0xffffff40);
    l.stroke(SIGNATURE, 1, 0x2b3550ff, 5., (0., 1.));
    l.stroke(SIGNATURE, 1, 0xe8ecffff, 2.5, (0., p.min(1.)));
    l.rect([16., 108., 200. * p.min(1.), 3.], 1.5, 0x6a8cffff);
}

fn marching_ants(l: &mut List, t: f32) {
    l.rect([14., 14., 96., 100.], 0., 0x3050a040);
    l.dot(172., 64., 44., 0xa0305040);
    l.path(
        ANTS_RECT,
        1,
        1,
        0xffffffff,
        1.5,
        (0., 1.),
        &[6., 4.],
        -t * 20.,
    );
    l.path(
        ANTS_OVAL,
        1,
        1,
        0xffe060ff,
        2.,
        (0., 1.),
        &[3., 5.],
        t * 25.,
    );
    for (x, y) in [
        (14., 14.),
        (110., 14.),
        (110., 114.),
        (14., 114.),
        (62., 14.),
        (62., 114.),
    ] {
        l.quad(
            [x - 3., y - 3., 6., 6.],
            [0.; 4],
            0xffffffff,
            1.,
            0x3050a0ff,
            [0.; 4],
            0,
        );
    }
}

fn blob_points(cx: f32, cy: f32, r: f32, n: u32, t: f32, seed: u32) -> Vec<(f32, f32)> {
    (0..n)
        .map(|i| {
            let a = i as f32 / n as f32 * TAU;
            let k = r
                * (1.
                    + 0.18 * (t * 1.7 + hash(seed + i) * TAU).sin()
                    + 0.1 * (t * 2.9 + a * 3.).sin());
            (cx + a.cos() * k, cy + a.sin() * k)
        })
        .collect()
}

fn morph_blob(l: &mut List, t: f32) {
    let g = generation(t);
    l.radial(
        [CX - 70., CY - 60., 140., 120.],
        0.,
        &[(0., hsv(t * 0.07, 0.7, 0.6, 1.)), (1., 0)],
    );
    l.upload_path(201, g, &P::blob(&blob_points(CX, CY, 40., 9, t, 3)));
    l.upload_path(202, g, &P::blob(&blob_points(CX, CY, 52., 12, t * 0.8, 17)));
    l.fill(201, g, hsv(t * 0.07 + 0.5, 0.7, 1., 1.));
    l.stroke(202, g, hsv(t * 0.07 + 0.2, 0.5, 1., 0.8), 2., (0., 1.));
}

fn equalizer(l: &mut List, t: f32) {
    for i in 0..24u32 {
        let fi = i as f32;
        let v = 0.5
            + 0.25 * (t * 5. + fi * 0.7).sin()
            + 0.2 * (t * 7.3 + fi * 1.9).sin() * (t * 0.7).cos();
        let h = 8. + v.clamp(0., 1.) * 96.;
        let x = 10. + fi * 9.;
        l.linear(
            [x, 116. - h, 7., h],
            2.,
            [0., 1.],
            [0., 0.],
            &[(0., 0x30d0a0ff), (0.6, 0xf0e040ff), (1., 0xff4060ff)],
        );
        let peak = 116. - h - 6. - 4. * (t * 3. + fi).sin().abs();
        l.rect([x, peak, 7., 2.], 1., 0xffffffcc);
    }
}

fn wave_grid(l: &mut List, t: f32) {
    for j in 0..13 {
        for i in 0..26 {
            let (x, y) = (5. + i as f32 * 9., 5. + j as f32 * 9.6);
            let d = (x - CX).hypot(y - CY) * 0.08;
            let v = wave(d - t * 3.);
            let s = 1.5 + 5.5 * v;
            l.rect(
                [x + 4. - s / 2., y + 4. - s / 2., s, s],
                s * 0.3,
                hsv(0.55 + v * 0.35, 0.7, 0.4 + 0.6 * v, 1.),
            );
        }
    }
}

fn moving_shadows(l: &mut List, t: f32) {
    let (s, c) = (t * 1.2).sin_cos();
    for i in 0..4 {
        let x = 16. + i as f32 * 54.;
        let blur = 3. + 9. * wave(t * 2. + i as f32);
        l.quad(
            [x, 34., 40., 56.],
            [10.; 4],
            hsv(i as f32 * 0.2 + 0.05, 0.5, 0.95, 1.),
            1.,
            0xffffff60,
            [c * 8., s * 8. + 4., blur, 1. + i as f32],
            0x000000c0,
        );
    }
    l.dot(CX - c * 100., CY - s * 50., 4., 0xfff0b0ff);
}

fn confetti(l: &mut List, t: f32) {
    let cycle = (t / 2.2).floor() as u32;
    let p = (t / 2.2).fract() * 2.2;
    for i in 0..36u32 {
        let seed = i + cycle * 101;
        let a = -PI / 2. + (hash(seed) - 0.5) * 2.2;
        let v = 90. + hash(seed + 7) * 60.;
        let x = CX + a.cos() * v * p;
        let y = 120. + a.sin() * v * p + 60. * p * p;
        l.trs(
            x,
            y,
            p * (4. + hash(seed + 3) * 8.),
            1.,
            0.4 + 0.6 * (p * 7. + i as f32).cos().abs(),
        );
        l.rect([-4., -2.5, 8., 5.], 1., hsv(hash(seed + 5), 0.8, 1., 1.));
        l.end_xf();
    }
}

fn ripple_rings(l: &mut List, t: f32) {
    for (k, (x, y)) in [(55., 50.), (160., 80.), (110., 30.)]
        .into_iter()
        .enumerate()
    {
        l.opacity(0.9);
        for j in 0..4 {
            let p = (t * 0.6 + j as f32 / 4. + k as f32 * 0.3).fract();
            l.ring(
                x,
                y,
                4. + p * 60.,
                2.5 * (1. - p) + 0.5,
                hsv(0.5 + k as f32 * 0.15, 0.6, 1., 1. - p),
            );
        }
        l.dot(x, y, 4., 0xffffffff);
        l.end_opacity();
    }
}

fn card_flip(l: &mut List, t: f32) {
    for i in 0..3 {
        let x = 42. + i as f32 * 75.;
        let a = t * 1.8 + i as f32 * 0.9;
        let sx = a.cos();
        if sx.abs() < 0.02 {
            continue;
        }
        l.trs(x, CY, 0., sx, 1.);
        if sx > 0. {
            l.linear(
                [-30., -42., 60., 84.],
                8.,
                [0., 0.],
                [1., 1.],
                &[(0., 0x4060f0ff), (1., 0x8040d0ff)],
            );
            l.dot(0., -10., 12., 0xffffffcc);
            l.rect([-18., 14., 36., 5.], 2.5, 0xffffff90);
        } else {
            l.linear(
                [-30., -42., 60., 84.],
                8.,
                [1., 0.],
                [0., 1.],
                &[(0., 0xf06040ff), (1., 0xf0c040ff)],
            );
            words(l, -22., -30., 44., 6, i * 9, 0xffffffa0);
        }
        l.end_xf();
    }
}

fn parallax(l: &mut List, t: f32) {
    l.linear(
        [0., 0., CW, CH],
        0.,
        [0., 0.],
        [0., 1.],
        &[(0., 0x3a2a70ff), (0.7, 0xf08060ff), (1., 0xffc080ff)],
    );
    l.dot(170., 50., 16., 0xfff0c0ff);
    for (id, speed, color) in [(FAR, 12., 0x5a3a80ff), (NEAR, 30., 0x2a1a40ff)] {
        let x = -((t * speed) % 240.);
        for k in 0..2 {
            l.translate(x + k as f32 * 240., 0.);
            l.fill(id, 1, color);
            l.end_xf();
        }
    }
    let x = -((t * 60.) % 60.);
    for k in 0..6 {
        let tx = x + k as f32 * 60.;
        l.rect([tx + 20., 100., 4., 29.], 0., 0x100818ff);
        l.dot(tx + 22., 98., 9., 0x180c24ff);
    }
}

fn skeleton_shimmer(l: &mut List, t: f32) {
    let shapes = |l: &mut List, c: u32| {
        for row in 0..3 {
            let y = 12. + row as f32 * 38.;
            l.dot(26., y + 14., 12., c);
            l.rect([46., y + 4., 150., 8.], 4., c);
            l.rect([46., y + 17., 100. - row as f32 * 14., 8.], 4., c);
        }
    };
    let p = (t * 0.6).fract() * 1.6 - 0.3;
    l.mask();
    shapes(l, 0xffffffff);
    l.mask_content();
    l.linear(
        [0., 0., CW, CH],
        0.,
        [0., 0.],
        [1., 0.6],
        &[
            (0., 0x2c3246ff),
            (p - 0.1, 0x2c3246ff),
            (p, 0x58607aff),
            (p + 0.1, 0x2c3246ff),
            (1., 0x2c3246ff),
        ],
    );
    l.end_mask();
}

fn clock_face(l: &mut List, x: f32, y: f32, r: f32, t: f32, hue: f32) {
    l.shadowed(
        [x - r, y - r, 2. * r, 2. * r],
        r,
        0xf4f4f8ff,
        [0., 3., 6., 0.],
        0x00000090,
    );
    for i in 0..60 {
        let (s, c) = (i as f32 / 60. * TAU).sin_cos();
        let big = i % 5 == 0;
        let k = if big { 2. } else { 0.8 };
        l.dot(x + c * (r - 6.), y + s * (r - 6.), k, 0x303040ff);
    }
    let hands = [
        (t * 0.05, r * 0.5, 4., 0x202030ff),
        (t * 0.6, r * 0.75, 3., 0x404058ff),
        (t * 6., r * 0.85, 1.2, hsv(hue, 0.8, 0.9, 1.)),
    ];
    for (a, len, w, color) in hands {
        l.rotate(x, y, a - PI / 2.);
        l.rect([-6., -w / 2., len + 6., w], w / 2., color);
        l.end_xf();
    }
    l.dot(x, y, 3., hsv(hue, 0.8, 0.9, 1.));
}

fn clock(l: &mut List, t: f32) {
    clock_face(l, 64., CY, 52., t, 0.0);
    clock_face(l, 172., CY, 38., t + 30., 0.6);
}

fn dna_helix(l: &mut List, t: f32) {
    let n = 22;
    for pass in 0..2 {
        for i in 0..n {
            let x = 12. + i as f32 * 10.;
            let a = i as f32 * 0.45 + t * 2.;
            let (s, c) = a.sin_cos();
            if pass == 0 {
                l.rect(
                    [x - 0.75, CY - 38. * s.abs(), 1.5, 76. * s.abs()],
                    0.,
                    0xffffff30,
                );
            }
            for (sign, hue) in [(1., 0.55), (-1., 0.9)] {
                let z = c * sign;
                if (z > 0.) == (pass == 1) {
                    let r = 3. + 2. * z;
                    l.dot(x, CY + 38. * s * sign, r, hsv(hue, 0.7, 0.6 + 0.4 * z, 1.));
                }
            }
        }
    }
}

fn lissajous_trail(l: &mut List, t: f32) {
    l.stroke(LISSAJOUS, 1, 0xffffff18, 1., (0., 1.));
    let p = (t * 0.15).fract();
    let color = hsv(t * 0.1, 0.6, 1., 1.);
    l.stroke(LISSAJOUS, 1, color, 2.5, (p, (p + 0.12).min(1.)));
    if p + 0.12 > 1. {
        l.stroke(LISSAJOUS, 1, color, 2.5, (0., p + 0.12 - 1.));
    }
    for i in 0..40 {
        let a = (t * 0.5 - i as f32 * 0.02) * TAU * 0.7;
        let (x, y) = (CX + 90. * (3. * a).sin(), CY + 50. * (2. * a).sin());
        l.dot(
            x,
            y,
            3.5 - i as f32 * 0.07,
            hsv(0.1 + i as f32 * 0.01, 0.8, 1., 1. - i as f32 / 40.),
        );
    }
}

fn liquid_progress(l: &mut List, t: f32) {
    let g = generation(t);
    let frame = [20., 20., 194., 70.];
    let level = 0.15 + 0.75 * wave(t * 0.6);
    let surface = 90. - level * 70.;
    let wave_path = |phase: f32, amp: f32| {
        let pts: Vec<_> = (0..=40)
            .map(|i| {
                let x = 20. + i as f32 * 194. / 40.;
                (x, surface + amp * (x * 0.06 + phase).sin())
            })
            .collect();
        P::polyline(&pts).l(214., 90.).l(20., 90.).z()
    };
    l.upload_path(203, g, &wave_path(t * 3., 4.));
    l.upload_path(204, g, &wave_path(-t * 2.3 + 1., 3.));
    l.clip(frame, 35.);
    l.rect(frame, 0., 0x1e2436ff);
    l.fill(204, g, 0x3a6ad0b0);
    l.fill(203, g, 0x50a0ffe0);
    for i in 0..8u32 {
        let y = 90. - ((t * 0.4 + hash(i)).fract() * 70. * level);
        l.dot(
            30. + hash(i + 50) * 170.,
            y,
            1.5 + hash(i + 9) * 2.,
            0xffffff70,
        );
    }
    l.end_clip();
    l.quad(
        [20., 20., 194., 70.],
        [35.; 4],
        0,
        2.,
        0xffffff50,
        [0.; 4],
        0,
    );
    for i in 0..10 {
        let on = (i as f32) < level * 10.;
        l.rect(
            [30. + i as f32 * 18., 104., 14., 8.],
            3.,
            if on { 0x50a0ffff } else { 0x2a3048ff },
        );
    }
}

fn photo_carousel(l: &mut List, t: f32) {
    let frame = [10., 12., 214., 92.];
    l.clip(frame, 12.);
    l.rect(frame, 0., 0x101420ff);
    let shift = (t * 40.) % 400.;
    for i in 0..5 {
        let mut x = 14. + i as f32 * 100. - shift;
        if x < -90. {
            x += 500.;
        }
        let k = (i % 4) as f32;
        l.image([x, 16., 92., 84.], 8., [k * 0.25, 0., 0.25, 1.], 1.);
        l.linear(
            [x, 70., 92., 30.],
            8.,
            [0., 0.],
            [0., 1.],
            &[(0., 0), (1., 0x000000b0)],
        );
    }
    l.end_clip();
    for i in 0..5 {
        l.dot(CX - 20. + i as f32 * 10., 116., 2.5, 0xffffff80);
    }
}

fn ken_burns(l: &mut List, t: f32) {
    let frame = [8., 8., 218., 113.];
    l.clip(frame, 10.);
    let s = 1.25 + 0.15 * (t * 0.4).sin();
    l.trs(CX, CY, 0.06 * (t * 0.3).sin(), s, s);
    l.image([-110., -60., 220., 120.], 0., [0.25, 0., 0.25, 1.], 1.);
    l.end_xf();
    l.opacity(wave(t * 0.8));
    l.image([8., 8., 218., 113.], 0., [0.75, 0.1, 0.25, 0.8], 1.);
    l.rect([20., 96., 120., 8.], 4., 0xffffffc0);
    l.end_opacity();
    l.end_clip();
}

fn radar_sweep(l: &mut List, t: f32) {
    let r = 56.;
    l.dot(CX, CY, r, 0x06200eff);
    for k in 1..4 {
        l.ring(CX, CY, r * k as f32 / 3., 1., 0x30ff6050);
    }
    l.rect([CX - r, CY - 0.5, 2. * r, 1.], 0., 0x30ff6050);
    l.rect([CX - 0.5, CY - r, 1., 2. * r], 0., 0x30ff6050);
    let a = t * 2.;
    l.sweep(
        [CX - r, CY - r, 2. * r, 2. * r],
        r,
        a,
        &[
            (0., 0x40ff8000),
            (0.75, 0x40ff8000),
            (0.995, 0x40ff80a0),
            (1., 0xa0ffc0ff),
        ],
    );
    for i in 0..12u32 {
        let ba = hash(i) * TAU;
        let br = 10. + hash(i + 20) * (r - 14.);
        let age = (a - ba).rem_euclid(TAU) / TAU;
        l.dot(
            CX + ba.cos() * br,
            CY + ba.sin() * br,
            2.5,
            fade(0x80ffa0ff, 1. - age),
        );
    }
}

fn starfield(l: &mut List, t: f32) {
    for i in 0..160u32 {
        let z = (hash(i) + t * 0.25).fract();
        let a = hash(i + 1000) * TAU;
        let d = 4. + 12. / (1.05 - z);
        let (x, y) = (CX + a.cos() * d * 1.6, CY + a.sin() * d);
        let s = 0.4 + z * 2.2;
        l.rect(
            [x - s, y - s, 2. * s, 2. * s],
            s,
            hsv(0.6, 0.2 * (1. - z), 1., z),
        );
    }
}

fn metaball_lava(l: &mut List, t: f32) {
    l.linear(
        [0., 0., CW, CH],
        0.,
        [0., 0.],
        [0., 1.],
        &[(0., 0x30081cff), (1., 0x601020ff)],
    );
    l.opacity(0.95);
    for i in 0..7u32 {
        let fi = i as f32;
        let x = CX + 80. * (t * (0.3 + fi * 0.07) + fi).sin();
        let y = CY + 40. * (t * (0.4 + fi * 0.05) + fi * 2.).cos();
        let r = 22. + 8. * hash(i);
        l.radial(
            [x - r, y - r, 2. * r, 2. * r],
            r,
            &[
                (0., hsv(0.05 + fi * 0.02, 0.9, 1., 1.)),
                (0.6, hsv(0.02, 0.9, 0.9, 0.7)),
                (1., 0xff200000),
            ],
        );
    }
    l.end_opacity();
}

fn tunnel(l: &mut List, t: f32) {
    l.translate(CX, CY);
    let depth = 9;
    for k in 0..depth {
        let s = 0.86;
        l.trs(0., 0., 0.12 * (t * 0.8).sin() + 0.05, s, s);
        let r = 60.;
        l.quad(
            [-r, -r * 0.9, 2. * r, 1.8 * r],
            [6.; 4],
            CLEAR,
            3.,
            hsv(k as f32 * 0.08 + t * 0.05, 0.7, 1., 1.),
            [0.; 4],
            0,
        );
    }
    l.dot(0., 0., 6., 0xffffffff);
    for _ in 0..depth {
        l.end_xf();
    }
    l.end_xf();
}

fn kaleidoscope(l: &mut List, t: f32) {
    for k in 0..8 {
        l.rotate(CX, CY, k as f32 * TAU / 8. + t * 0.4);
        let hue = t * 0.05 + k as f32 * 0.02;
        l.linear(
            [8., -6., 40., 12.],
            6.,
            [0., 0.],
            [1., 0.],
            &[
                (0., hsv(hue, 0.8, 1., 1.)),
                (1., hsv(hue + 0.3, 0.8, 0.6, 0.)),
            ],
        );
        l.dot(
            30. + 12. * (t * 1.5).sin(),
            14.,
            5.,
            hsv(hue + 0.5, 0.6, 1., 0.9),
        );
        l.rect([50., -2., 10. + 6. * wave(t * 2.), 4.], 2., 0xffffffb0);
        l.end_xf();
    }
}

fn heartbeat_ecg(l: &mut List, t: f32) {
    for i in 0..12 {
        l.rect([i as f32 * 20., 0., 1., CH], 0., 0x30ff5018);
    }
    for j in 0..7 {
        l.rect([0., j as f32 * 20., CW, 1.], 0., 0x30ff5018);
    }
    l.stroke(ECG, 1, 0x20ff6040, 1.5, (0., 1.));
    let p = (t * 0.4).fract();
    l.stroke(ECG, 1, 0x60ff90ff, 2.5, ((p - 0.25).max(0.), p));
    let pulse = wave(t * 8.);
    l.dot(214., 20., 4. + 2. * pulse, 0xff5060ff);
}

fn donut_chart(l: &mut List, t: f32) {
    let mut values: Vec<f32> = (0..5)
        .map(|i| 1. + 0.8 * (t * 0.9 + i as f32 * 1.3).sin())
        .collect();
    let total: f32 = values.iter().sum();
    values.iter_mut().for_each(|v| *v /= total);
    let mut at = 0.;
    for (i, v) in values.iter().enumerate() {
        l.rotate(80., CY, t * 0.3);
        l.stroke(
            DONUT,
            1,
            hsv(i as f32 * 0.18 + 0.55, 0.7, 0.95, 1.),
            14.,
            (at + 0.004, at + v - 0.004),
        );
        l.end_xf();
        at += v;
    }
    l.rotate(80., CY, -t);
    l.path(DONUT, 1, 1, 0xffffff40, 1., (0., 1.), &[1., 3.], 0.);
    l.end_xf();
    for (i, v) in values.iter().enumerate() {
        let y = 22. + i as f32 * 18.;
        l.rect(
            [150., y, 8., 8.],
            2.,
            hsv(i as f32 * 0.18 + 0.55, 0.7, 0.95, 1.),
        );
        l.rect([162., y + 1., 60. * v * 2.5, 6.], 3., 0xffffff60);
    }
}

fn bouncing_balls(l: &mut List, t: f32) {
    l.rect([0., 112., CW, 17.], 0., 0x252a3cff);
    for i in 0..5 {
        let x = 30. + i as f32 * 44.;
        let p = (t * (1.2 + i as f32 * 0.1) + i as f32 * 0.3).fract();
        let h = 4. * p * (1. - p);
        let squash = (1. - (p.min(1. - p) * 12.)).max(0.) * 0.35;
        let r = 12.;
        let y = 112. - r - h * 70.;
        l.shadowed(
            [x - r * (1. - h * 0.5), 110., 2. * r * (1. - h * 0.5), 4.],
            2.,
            0x00000060,
            [0., 0., 3. + h * 4., 0.],
            0x00000080,
        );
        l.trs(x, 112., 0., 1. + squash, 1. - squash);
        l.radial(
            [-r, y - 112. - r, 2. * r, 2. * r],
            r,
            &[
                (0., hsv(i as f32 * 0.2, 0.4, 1., 1.)),
                (1., hsv(i as f32 * 0.2, 0.9, 0.7, 1.)),
            ],
        );
        l.dot(-4., y - 112. - 4., 3., 0xffffffb0);
        l.end_xf();
    }
}

fn pendulum_wave(l: &mut List, t: f32) {
    l.rect([10., 6., 214., 4.], 2., 0x8088a0ff);
    for i in 0..15 {
        let x = 17. + i as f32 * 14.3;
        let len = 60. + i as f32 * 3.;
        let a = 0.55 * (t * TAU * (0.5 + i as f32 * 0.02)).sin();
        l.rotate(x, 8., a);
        l.rect([-0.5, 0., 1., len], 0., 0xffffff70);
        l.dot(0., len, 5., hsv(i as f32 / 15., 0.7, 1., 1.));
        l.end_xf();
    }
}

fn hex_pulse(l: &mut List, t: f32) {
    for j in 0..7 {
        for i in 0..13 {
            let x = 10. + i as f32 * 17.5 + if j % 2 == 1 { 8.75 } else { 0. };
            let y = 8. + j as f32 * 15.5;
            let d = (x - CX).hypot(y - CY) * 0.05;
            let v = wave(t * 3. - d);
            let s = 0.6 + 0.35 * v;
            l.trs(x, y, 0., s, s);
            l.fill(HEX, 1, hsv(0.75 - 0.3 * v, 0.7, 0.4 + 0.6 * v, 1.));
            l.end_xf();
        }
    }
}

fn typing_cursor(l: &mut List, t: f32) {
    let chars = (t * 30.) % 160.;
    let mut count = 0.;
    let (mut x, mut y) = (16., 18.);
    let mut k = 0;
    while count < chars && y < 110. {
        let w = 6. + hash(k) * 24.;
        if x + w > 218. {
            x = 16.;
            y += 14.;
            continue;
        }
        let shown = ((chars - count) * 4.).min(w);
        l.rect(
            [x, y, shown, 7.],
            2.,
            hsv(0.55 + hash(k + 7) * 0.2, 0.3, 1., 0.9),
        );
        count += w / 4.;
        x += w + 5.;
        k += 1;
    }
    l.opacity(if (t * 2.).fract() < 0.5 { 1. } else { 0.25 });
    l.rect([x, y - 2., 2.5, 11.], 1., 0x80c0ffff);
    l.rect([x - 3., y - 4., 8.5, 15.], 4., 0x80c0ff30);
    l.end_opacity();
}

fn notification_stack(l: &mut List, t: f32) {
    let frame = [6., 6., 222., 117.];
    l.clip(frame, 12.);
    l.rect(frame, 0., 0x1a1e2cff);
    let cycle = (t / 4.).fract() * 4.;
    for i in 0..4 {
        let p = smooth((cycle - i as f32 * 0.5) * 2.);
        let out = smooth((cycle - 3.4) * 3.);
        let x = 18. + (1. - p) * 220. + out * 220.;
        let y = 12. + i as f32 * 27.;
        l.opacity(p * (1. - out));
        l.shadowed(
            [x, y, 198., 23.],
            7.,
            0x2c3248ff,
            [0., 2., 6., 0.],
            0x000000a0,
        );
        l.dot(x + 12., y + 11.5, 7., hsv(i as f32 * 0.22, 0.7, 0.95, 1.));
        words(l, x + 26., y + 5., 150., 2, i * 5, 0xffffff70);
        l.end_opacity();
    }
    l.end_clip();
}

fn toggle_switches(l: &mut List, t: f32) {
    for i in 0..9 {
        let x = 26. + (i % 3) as f32 * 68.;
        let y = 22. + (i / 3) as f32 * 36.;
        let p = smooth(wave(t * 2. + i as f32 * 0.7) * 1.4 - 0.2);
        let on = hsv(0.33 + i as f32 * 0.07, 0.65, 0.85, 1.);
        let mix = |a: u32, b: u32| {
            let ch = |s: u32| ((a >> s & 255) as f32 * (1. - p) + (b >> s & 255) as f32 * p) as u32;
            ch(24) << 24 | ch(16) << 16 | ch(8) << 8 | 255
        };
        l.rect([x, y, 46., 22.], 11., mix(0x3a4058ff, on));
        l.shadowed(
            [x + 2. + p * 24., y + 2., 18., 18.],
            9.,
            0xffffffff,
            [0., 1.5, 3., 0.],
            0x00000090,
        );
    }
}

fn sine_ribbons(l: &mut List, t: f32) {
    let g = generation(t);
    for k in 0..4u32 {
        let fk = k as f32;
        let pts: Vec<_> = (0..=48)
            .map(|i| {
                let x = 8. + i as f32 * 218. / 48.;
                let y =
                    CY + (30. - fk * 5.) * (x * (0.03 + fk * 0.008) + t * (2. + fk * 0.5)).sin();
                (x, y)
            })
            .collect();
        l.upload_path(205 + k, g, &P::polyline(&pts));
        l.stroke(
            205 + k,
            g,
            hsv(fk * 0.15 + t * 0.03, 0.7, 1., 0.9),
            3. - fk * 0.4,
            (0., 1.),
        );
    }
}

fn orbit_rings_3d(l: &mut List, t: f32) {
    l.radial(
        [CX - 20., CY - 20., 40., 40.],
        20.,
        &[(0., 0xa0d0ffff), (1., 0x2040a0ff)],
    );
    for k in 0..3 {
        let tilt = k as f32 * 1.0 - 1.;
        l.trs(CX, CY, tilt, 1., 0.32);
        l.rotate(0., 0., t * (1. + k as f32 * 0.3));
        for i in 0..16 {
            let (s, c) = (i as f32 / 16. * TAU).sin_cos();
            l.dot(
                c * 80.,
                s * 80.,
                4.,
                hsv(k as f32 * 0.3 + i as f32 * 0.02, 0.6, 1., 1.),
            );
        }
        l.end_xf();
        l.end_xf();
    }
}

fn plasma_tiles(l: &mut List, t: f32) {
    for j in 0..10 {
        for i in 0..18 {
            let (x, y) = (i as f32, j as f32);
            let v = (x * 0.4 + t).sin()
                + (y * 0.5 - t * 1.3).sin()
                + ((x + y) * 0.3 + t * 0.7).sin()
                + ((x - 9.).hypot(y - 5.) * 0.6 - t * 2.).sin();
            l.rect(
                [3. + x * 12.8, 3. + y * 12.4, 11.5, 11.],
                2.,
                hsv(v * 0.12 + t * 0.03, 0.8, 0.9, 1.),
            );
        }
    }
}

fn sunburst(l: &mut List, t: f32) {
    let mut stops = Vec::new();
    for i in 0..24 {
        let c = if i % 2 == 0 {
            hsv(0.1 + t * 0.02, 0.8, 1., 1.)
        } else {
            hsv(0.02 + t * 0.02, 0.85, 0.8, 1.)
        };
        stops.push((i as f32 / 24., c));
        stops.push(((i + 1) as f32 / 24., c));
    }
    l.sweep([CX - 130., CY - 130., 260., 260.], 0., t * 0.5, &stops);
    l.radial(
        [0., 0., CW, CH],
        0.,
        &[(0., 0), (0.6, 0x00000040), (1., 0x000000d0)],
    );
    l.dot(CX, CY, 18. + 3. * wave(t * 3.), 0xfff4d0ff);
}

fn mask_iris(l: &mut List, t: f32) {
    scene_b(l, t);
    let r = 8. + 70. * smooth(wave(t * 1.2) * 1.3 - 0.15);
    l.mask();
    l.dot(CX, CY, r, 0xffffffff);
    l.mask_content();
    l.linear(
        [0., 0., CW, CH],
        0.,
        [0., 1.],
        [1., 0.],
        &[
            (0., 0x102040ff),
            (0.4, 0x2080a0ff),
            (0.7, 0x40e0c0ff),
            (1., 0xe0ffe0ff),
        ],
    );
    for i in 0..10 {
        l.dot(
            CX + 40. * (i as f32 * 0.63 + t).cos(),
            CY + 30. * (i as f32 * 0.63 + t).sin(),
            5.,
            0xffffffc0,
        );
    }
    l.end_mask();
}

fn glitch_bars(l: &mut List, t: f32) {
    let base = |l: &mut List, dx: f32, tint: f32| {
        l.linear(
            [dx, 0., CW, CH],
            0.,
            [0., 0.],
            [1., 0.],
            &[
                (0., hsv(0.7 + tint, 0.7, 0.4, 1.)),
                (1., hsv(0.9 + tint, 0.7, 0.5, 1.)),
            ],
        );
        let drift = 12. * (t * 1.4).sin();
        l.rect([dx + 40. + drift, 30., 70., 70.], 35., 0x40e0ffff);
        l.rect(
            [dx + 120. - drift, 40. + drift * 0.5, 70., 50.],
            6.,
            0xff4080ff,
        );
    };
    base(l, 0., 0.);
    let step = (t * 12.) as u32;
    for i in 0..8u32 {
        let h = hash(step * 17 + i);
        if h < 0.5 {
            continue;
        }
        let y = hash(step * 31 + i) * CH;
        let dx = (hash(step * 7 + i) - 0.5) * 30.;
        let rounded = if i % 2 == 0 { 4. } else { 0. };
        l.clip([0., y, CW, 4. + h * 10.], rounded);
        base(l, dx, 0.1 * h);
        l.end_clip();
    }
}

fn loading_dots(l: &mut List, t: f32) {
    for i in 0..5 {
        let x = 45. + i as f32 * 36.;
        let p = (t * 1.6 - i as f32 * 0.15).fract();
        let b = (p * PI * 2.).sin().max(0.);
        let s = 0.7 + 0.5 * b;
        l.trs(x, CY + 10. - 25. * b, 0., s, s);
        l.opacity(0.5 + 0.5 * b);
        l.dot(0., 0., 14., hsv(0.55 + i as f32 * 0.05, 0.5, 1., 0.25));
        l.dot(0., 0., 8., hsv(0.55 + i as f32 * 0.05, 0.6, 1., 1.));
        l.end_opacity();
        l.end_xf();
    }
    let p = (t * 0.3).fract();
    l.rect([30., 108., 174., 5.], 2.5, 0x2a3048ff);
    l.rect([30., 108., 174. * p, 5.], 2.5, 0x80c0ffff);
}

fn fireworks(l: &mut List, t: f32) {
    for k in 0..3u32 {
        let cycle = ((t + k as f32 * 0.8) / 2.4).floor() as u32;
        let p = ((t + k as f32 * 0.8) / 2.4).fract();
        let seed = k * 1000 + cycle;
        let (x, y) = (40. + hash(seed) * 150., 30. + hash(seed + 1) * 50.);
        let hue = hash(seed + 2);
        l.opacity(1. - p * p);
        for ray in 0..16 {
            let (s, c) = (ray as f32 / 16. * TAU).sin_cos();
            for j in 0..4 {
                let d = (p * 50.) * (1. - j as f32 * 0.12);
                l.dot(
                    x + c * d,
                    y + s * d + 15. * p * p,
                    2. - j as f32 * 0.4,
                    hsv(hue + j as f32 * 0.03, 0.6, 1., 1. - j as f32 * 0.2),
                );
            }
        }
        l.end_opacity();
    }
}

fn matrix_rain(l: &mut List, t: f32) {
    l.clip([0., 0., CW, CH], 0.);
    for c in 0..20u32 {
        let x = 4. + c as f32 * 11.5;
        let speed = 40. + hash(c) * 50.;
        let head = (t * speed + hash(c + 50) * 200.) % 200. - 30.;
        for j in 0..12 {
            let y = head - j as f32 * 9.;
            let k = if j == 0 {
                0xd0ffd0ff
            } else {
                fade(0x30ff60ff, 1. - j as f32 / 12.)
            };
            l.rect([x, y, 7., 7.], 1., k);
        }
    }
    l.end_clip();
    l.linear(
        [0., 0., CW, 30.],
        0.,
        [0., 0.],
        [0., 1.],
        &[(0., BG), (1., fade(BG, 0.))],
    );
}

fn tilt_cards(l: &mut List, t: f32) {
    for i in 0..2 {
        let x = 62. + i as f32 * 110.;
        let a = t * 1.3 + i as f32 * 1.7;
        let (skew, sx) = (0.25 * a.sin(), 0.85 + 0.15 * a.cos());
        l.xf([sx, 0.12 * a.cos(), skew, 1., x, CY]);
        l.linear(
            [-45., -40., 90., 80.],
            10.,
            [0., 0.],
            [1., 1.],
            &[
                (0., hsv(0.6 + i as f32 * 0.3, 0.7, 0.9, 1.)),
                (1., hsv(0.8 + i as f32 * 0.3, 0.7, 0.5, 1.)),
            ],
        );
        let shine = (a * 0.5).sin() * 0.6 + 0.5;
        l.linear(
            [-45., -40., 90., 80.],
            10.,
            [0., 0.],
            [1., 1.],
            &[
                (0., 0xffffff00),
                (shine - 0.1, 0xffffff00),
                (shine, 0xffffff50),
                (shine + 0.1, 0xffffff00),
                (1., 0xffffff00),
            ],
        );
        l.dot(-28., -24., 8., 0xffffffd0);
        words(l, -34., 4., 68., 3, i * 11, 0xffffffa0);
        l.end_xf();
    }
}

fn waveform_path(l: &mut List, t: f32) {
    let g = generation(t);
    let n = 60;
    let amp = |i: usize| {
        let x = i as f32 / n as f32;
        6. + 38.
            * (0.5 + 0.5 * (x * 17. + t * 4.).sin() * (x * 5. - t).cos()).powf(1.5)
            * (0.4 + 0.6 * hash(i as u32 * 3 + (t * 8.) as u32 % 2))
    };
    let top: Vec<_> = (0..=n)
        .map(|i| (12. + i as f32 * 210. / n as f32, CY - amp(i)))
        .collect();
    let mut p = P::polyline(&top);
    for i in (0..=n).rev() {
        p = p.l(12. + i as f32 * 210. / n as f32, CY + amp(i) * 0.7);
    }
    l.upload_path(210, g, &p.z());
    l.fill(210, g, 0x50608cff);
    let head = 12. + (t * 0.2).fract() * 210.;
    l.clip([0., 0., head, CH], 0.);
    l.fill(210, g, 0xff7040ff);
    l.end_clip();
    l.rect([head - 1., 10., 2., 109.], 1., 0xffffffff);
}

fn spiral_galaxy(l: &mut List, t: f32) {
    l.radial(
        [CX - 40., CY - 30., 80., 60.],
        0.,
        &[(0., 0xfff0d0ff), (0.3, 0xffb06080), (1., 0)],
    );
    l.rotate(CX, CY, t * 0.5);
    for i in 0..180u32 {
        let arm = (i % 2) as f32 * PI;
        let k = i as f32 / 180.;
        let a = arm + k * 9. + (hash(i) - 0.5) * 0.5;
        let r = 6. + k * 70. + hash(i + 9) * 6.;
        l.dot(
            a.cos() * r * 1.3,
            a.sin() * r * 0.75,
            0.6 + hash(i + 3) * 1.4,
            hsv(0.6 - k * 0.2, 0.5, 1., 0.9 - k * 0.5),
        );
    }
    l.end_xf();
}

fn color_wheel(l: &mut List, t: f32) {
    let r = 52.;
    let stops: Vec<_> = (0..=6)
        .map(|i| (i as f32 / 6., hsv(i as f32 / 6., 0.85, 1., 1.)))
        .collect();
    l.mask();
    l.ring(70., CY, r - 9., 18., 0xffffffff);
    l.mask_content();
    l.sweep([70. - r, CY - r, 2. * r, 2. * r], r, t * 0.8, &stops);
    l.end_mask();
    let a = t * 1.4;
    l.shadowed(
        [
            70. + a.cos() * (r - 9.) - 7.,
            CY + a.sin() * (r - 9.) - 7.,
            14.,
            14.,
        ],
        7.,
        0xffffffff,
        [0., 1., 4., 0.],
        0x000000b0,
    );
    let hue = (a / TAU - t * 0.8 / TAU).rem_euclid(1.);
    l.shadowed(
        [150., 30., 64., 64.],
        14.,
        hsv(hue, 0.85, 1., 1.),
        [0., 4., 10., 0.],
        0x00000090,
    );
}

fn stacked_progress(l: &mut List, t: f32) {
    for i in 0..4 {
        let y = 14. + i as f32 * 28.;
        let w = 30. + 170. * wave(t * (0.7 + i as f32 * 0.2) + i as f32);
        l.rect([16., y, 202., 16.], 8., 0x252a3cff);
        let hue = i as f32 * 0.2 + 0.5;
        let shift = (t * 0.8).fract() / 8.;
        let mut stops = Vec::new();
        for k in 0..10 {
            let a = (k as f32 / 8. - 0.125 + shift).clamp(0., 1.);
            let b = (a + 1. / 16.).min(1.);
            stops.push((a, hsv(hue, 0.7, 1., 1.)));
            stops.push((b, hsv(hue, 0.7, 1., 1.)));
            stops.push((b, hsv(hue, 0.7, 0.75, 1.)));
            stops.push(((b + 1. / 16.).min(1.), hsv(hue, 0.7, 0.75, 1.)));
        }
        l.clip([16., y, 202., 16.], 8.);
        l.linear([16., y, w, 16.], 0., [0., 0.], [1., 0.2 * w / 16.], &stops);
        l.rect([16. + w - 4., y, 4., 16.], 0., 0xffffff80);
        l.end_clip();
    }
}

fn blob_trio(l: &mut List, t: f32) {
    let g = generation(t);
    for k in 0..3u32 {
        let x = CX + 45. * (t * 0.7 + k as f32 * TAU / 3.).cos();
        let y = CY + 22. * (t * 0.9 + k as f32 * TAU / 3.).sin();
        l.upload_path(
            220 + k,
            g,
            &P::blob(&blob_points(x, y, 34., 8, t + k as f32, k * 40)),
        );
        l.opacity(0.7);
        l.fill(220 + k, g, hsv(k as f32 / 3. + t * 0.03, 0.7, 1., 1.));
        l.stroke(220 + k, g, 0xffffffff, 1.5, (0., 1.));
        l.end_opacity();
    }
}

fn shadow_orbit(l: &mut List, t: f32) {
    let (lx, ly) = (CX + 90. * (t * 0.8).cos(), CY + 45. * (t * 0.8).sin());
    l.radial(
        [lx - 30., ly - 30., 60., 60.],
        30.,
        &[(0., 0xfff0b0a0), (1., 0xfff0b000)],
    );
    for i in 0..5 {
        let (x, y) = (30. + i as f32 * 42., CY - 14. + 10. * (i as f32).sin());
        let (dx, dy) = (x + 14. - lx, y + 14. - ly);
        let d = dx.hypot(dy).max(1.);
        l.shadowed(
            [x, y, 28., 28.],
            6.,
            hsv(0.55 + i as f32 * 0.08, 0.4, 0.95, 1.),
            [dx / d * 10., dy / d * 10., 2. + d * 0.08, 0.],
            0x000000b0,
        );
    }
    l.dot(lx, ly, 5., 0xfff8e0ff);
}

fn mosaic_flip(l: &mut List, t: f32) {
    for i in 0..32u32 {
        let (cx, cy) = (17. + (i % 8) as f32 * 28.5, 19. + (i / 8) as f32 * 30.5);
        let a = t * 2. - ((i % 8) as f32 + (i / 8) as f32) * 0.35;
        let sx = a.cos();
        if sx.abs() < 0.03 {
            continue;
        }
        let side = (a / PI + 0.5).floor().rem_euclid(2.) as u32;
        l.trs(cx, cy, 0., sx, 1.);
        let hue = (if side == 0 { 0.58 } else { 0.95 }) + hash(i) * 0.08;
        l.rect([-12., -13., 24., 26.], 4., hsv(hue, 0.6, 0.9, 1.));
        l.rect([-6., -2., 12., 4.], 2., 0xffffffb0);
        l.end_xf();
    }
}

pub(super) const SCENES: [(&str, Draw); 64] = [
    ("orbit_particles", orbit_particles),
    ("pinwheel_field", pinwheel_field),
    ("gears", gears),
    ("skew_wave", skew_wave),
    ("scale_pulse", scale_pulse),
    ("solar_system", solar_system),
    ("robot_arm", robot_arm),
    ("crossfade_cards", crossfade_cards),
    ("clip_carousel", clip_carousel),
    ("spotlight_mask", spotlight_mask),
    ("wipe_transition", wipe_transition),
    ("text_reveal", text_reveal),
    ("diagonal_sweep", diagonal_sweep),
    ("conic_loader", conic_loader),
    ("aurora", aurora),
    ("checkmark_draw", checkmark_draw),
    ("spinner_trim", spinner_trim),
    ("signature", signature),
    ("marching_ants", marching_ants),
    ("morph_blob", morph_blob),
    ("equalizer", equalizer),
    ("wave_grid", wave_grid),
    ("moving_shadows", moving_shadows),
    ("confetti", confetti),
    ("ripple_rings", ripple_rings),
    ("card_flip", card_flip),
    ("parallax", parallax),
    ("skeleton_shimmer", skeleton_shimmer),
    ("clock", clock),
    ("dna_helix", dna_helix),
    ("lissajous_trail", lissajous_trail),
    ("liquid_progress", liquid_progress),
    ("photo_carousel", photo_carousel),
    ("ken_burns", ken_burns),
    ("radar_sweep", radar_sweep),
    ("starfield", starfield),
    ("metaball_lava", metaball_lava),
    ("tunnel", tunnel),
    ("kaleidoscope", kaleidoscope),
    ("heartbeat_ecg", heartbeat_ecg),
    ("donut_chart", donut_chart),
    ("bouncing_balls", bouncing_balls),
    ("pendulum_wave", pendulum_wave),
    ("hex_pulse", hex_pulse),
    ("typing_cursor", typing_cursor),
    ("notification_stack", notification_stack),
    ("toggle_switches", toggle_switches),
    ("sine_ribbons", sine_ribbons),
    ("orbit_rings_3d", orbit_rings_3d),
    ("plasma_tiles", plasma_tiles),
    ("sunburst", sunburst),
    ("mask_iris", mask_iris),
    ("glitch_bars", glitch_bars),
    ("loading_dots", loading_dots),
    ("fireworks", fireworks),
    ("matrix_rain", matrix_rain),
    ("tilt_cards", tilt_cards),
    ("waveform_path", waveform_path),
    ("spiral_galaxy", spiral_galaxy),
    ("color_wheel", color_wheel),
    ("stacked_progress", stacked_progress),
    ("blob_trio", blob_trio),
    ("shadow_orbit", shadow_orbit),
    ("mosaic_flip", mosaic_flip),
];

// One scene inside its rounded cell. (x, y) is the top-left corner of the
// 240x135 design cell and s its uniform scale.
fn cell(l: &mut List, index: usize, x: f32, y: f32, s: f32, t: f32) {
    l.xf([s, 0., 0., s, x + 3. * s, y + 3. * s]);
    l.clip([0., 0., CW, CH], 10.);
    l.rect([0., 0., CW, CH], 0., BG);
    (SCENES[index].1)(l, t);
    l.end_clip();
    l.end_xf();
}

/// All 64 scenes in an 8x8 grid filling a w x h point viewport.
pub(super) fn grid(t: f32, w: f32, h: f32) -> Vec<u8> {
    let mut l = List::new(t);
    l.rect([0., 0., w, h], 0., PAGE);
    let s = (w / (8. * DW)).min(h / (8. * DH));
    let (ox, oy) = ((w - 8. * DW * s) / 2., (h - 8. * DH * s) / 2.);
    for i in 0..64 {
        let (col, row) = ((i % 8) as f32, (i / 8) as f32);
        cell(&mut l, i, ox + col * DW * s, oy + row * DH * s, s, t);
    }
    l.finish()
}

/// One scene filling a w x h point viewport.
pub(super) fn single(index: usize, t: f32, w: f32, h: f32) -> Vec<u8> {
    let mut l = List::new(t);
    l.rect([0., 0., w, h], 0., PAGE);
    let s = (w / DW).min(h / DH);
    cell(&mut l, index, (w - DW * s) / 2., (h - DH * s) / 2., s, t);
    l.finish()
}

// ---------------------------------------------------------------- harness

#[cfg(test)]
mod checks {
use super::*;

fn surface(w: u32, h: u32) -> Result<Surface> {
    let mut s = Surface::new(MetalRenderer::new_headless(Default::default())?, w, h, 1.)?;
    s.stage(&setup())?;
    Ok(s)
}

fn write_png(path: &std::path::Path, w: u32, h: u32, bgra: &[u8]) -> Result<()> {
    let mut rgba = bgra.to_vec();
    for p in rgba.as_chunks_mut::<4>().0 {
        p.swap(0, 2);
    }
    let mut encoder = png::Encoder::new(std::fs::File::create(path)?, w, h);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    let mut writer = encoder.write_header()?;
    writer.write_image_data(&rgba)?;
    writer.finish()?;
    Ok(())
}

#[test]
fn every_scene_renders_opaque() {
    let (w, h) = (480u32, 270u32);
    let mut s = surface(w, h).unwrap();
    for (index, (name, _)) in SCENES.iter().enumerate() {
        for t in [0.37f32, 2.9] {
            let pixels = s
                .read(&single(index, t, w as f32, h as f32))
                .unwrap_or_else(|e| panic!("{name} at t={t}: {e:#}"));
            // The cell spans 6..474 x 6..264 at scale 2; skip the 20 px corners.
            let mut colors = std::collections::HashSet::new();
            for y in (6 + 20)..(264 - 20) {
                for x in (6 + 20)..(474 - 20) {
                    let i = (y * w as usize + x) * 4;
                    assert_eq!(
                        pixels[i + 3],
                        255,
                        "{name} at t={t}: transparent pixel at ({x},{y})"
                    );
                    if colors.len() < 64 {
                        colors.insert(&pixels[i..i + 3]);
                    }
                }
            }
            assert!(colors.len() >= 8, "{name} at t={t}: looks empty");
        }
    }
}

struct Bench {
    name: String,
    result: std::result::Result<(Vec<f64>, Vec<f64>), String>,
}

fn bench(
    name: &str,
    w: u32,
    h: u32,
    warmup: usize,
    timed: usize,
    frame: &dyn Fn(f32) -> Vec<u8>,
) -> Bench {
    use objc2_metal::MTLCommandBuffer;
    use std::time::Instant;
    let run = || -> Result<(Vec<f64>, Vec<f64>)> {
        let mut s = surface(w, h)?;
        let (mut submit, mut complete) = (Vec::new(), Vec::new());
        for i in 0..warmup + timed {
            let bytes = frame(i as f32 / 60.);
            let start = Instant::now();
            s.prepare(&bytes)?;
            let command = s.renderer.render_scene(&s.scene, s.viewport)?;
            let submitted = start.elapsed();
            command.waitUntilCompleted();
            let completed = start.elapsed();
            ensure!(command.error().is_none(), "command buffer error");
            if i >= warmup {
                submit.push(submitted.as_secs_f64() * 1000.);
                complete.push(completed.as_secs_f64() * 1000.);
            }
        }
        Ok((submit, complete))
    };
    Bench {
        name: name.into(),
        result: run().map_err(|e| format!("{e:#}")),
    }
}

fn percentile(sorted: &[f64], p: f64) -> f64 {
    sorted[((sorted.len() - 1) as f64 * p).round() as usize]
}

impl Bench {
    fn fields(&self) -> std::result::Result<Vec<(&'static str, f64)>, &str> {
        let (submit, complete) = self.result.as_ref().map_err(|e| e.as_str())?;
        let mut submit = submit.clone();
        let mut complete = complete.clone();
        submit.sort_by(f64::total_cmp);
        complete.sort_by(f64::total_cmp);
        Ok(vec![
            ("submit_p50", percentile(&submit, 0.5)),
            ("submit_p95", percentile(&submit, 0.95)),
            ("complete_p50", percentile(&complete, 0.5)),
            ("complete_p95", percentile(&complete, 0.95)),
            ("complete_p99", percentile(&complete, 0.99)),
            ("complete_max", *complete.last().unwrap()),
            (
                "over8",
                complete.iter().filter(|&&v| v > 1000. / 120.).count() as f64,
            ),
        ])
    }

    fn line(&self) -> String {
        match self.fields() {
            Ok(fields) => {
                let values: Vec<_> = fields
                    .iter()
                    .map(|(k, v)| {
                        if *k == "over8" {
                            format!("{k}={v}")
                        } else {
                            format!("{k}={v:.3}")
                        }
                    })
                    .collect();
                format!("BENCH name={} {}", self.name, values.join(" "))
            }
            Err(e) => format!("BENCH name={} error={:?}", self.name, e),
        }
    }

    fn json(&self) -> String {
        match self.fields() {
            Ok(fields) => {
                let values: Vec<_> = fields
                    .iter()
                    .map(|(k, v)| {
                        if *k == "over8" {
                            format!("\"{k}\":{v}")
                        } else {
                            format!("\"{k}\":{v:.4}")
                        }
                    })
                    .collect();
                format!("{{\"name\":\"{}\",{}}}", self.name, values.join(","))
            }
            Err(e) => format!("{{\"name\":\"{}\",\"error\":{:?}}}", self.name, e),
        }
    }
}

#[test]
#[ignore]
fn demo_bench() {
    let mut results = Vec::new();
    let mut report = |b: Bench| {
        println!("{}", b.line());
        results.push(b);
    };
    report(bench("grid", 1920, 1080, 30, 300, &|t| {
        grid(t, 1920., 1080.)
    }));
    for (index, (name, _)) in SCENES.iter().enumerate() {
        report(bench(name, 480, 270, 10, 120, &|t| {
            single(index, t, 480., 270.)
        }));
    }
    let out =
        std::env::var("LOOM_GPUI_BENCH_OUT").unwrap_or_else(|_| "target/demo-bench.json".into());
    if let Some(dir) = std::path::Path::new(&out).parent() {
        std::fs::create_dir_all(dir).unwrap();
    }
    let body: Vec<_> = results.iter().map(Bench::json).collect();
    std::fs::write(&out, format!("[\n{}\n]\n", body.join(",\n"))).unwrap();
    println!("wrote {out}");
}

#[test]
#[ignore]
fn demo_video() {
    use std::io::Write;
    use std::process::{Command, Stdio};
    let (w, h) = (1920u32, 1080u32);
    let seconds = std::env::var("LOOM_GPUI_VIDEO_SECONDS")
        .ok()
        .and_then(|v| v.parse::<f32>().ok())
        .unwrap_or(12.);
    let out = std::env::var("LOOM_GPUI_VIDEO").unwrap_or_else(|_| "target/demo.mp4".into());
    std::fs::create_dir_all("target").unwrap();
    let mut s = surface(w, h).unwrap();
    let sheet = s.read(&grid(3., w as f32, h as f32)).unwrap();
    write_png(std::path::Path::new("target/demo-grid.png"), w, h, &sheet).unwrap();
    let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        .into_iter()
        .find(|p| std::path::Path::new(p).exists())
        .unwrap_or("ffmpeg");
    let mut child = Command::new(ffmpeg)
        .args([
            "-y",
            "-loglevel",
            "error",
            "-f",
            "rawvideo",
            "-pix_fmt",
            "bgra",
            "-s",
        ])
        .arg(format!("{w}x{h}"))
        .args([
            "-r", "60", "-i", "-", "-c:v", "libx264", "-preset", "slow", "-pix_fmt", "yuv420p",
        ])
        .args(["-crf", "23", "-movflags", "+faststart"])
        .arg(&out)
        .stdin(Stdio::piped())
        .spawn()
        .expect("ffmpeg");
    let mut stdin = child.stdin.take().unwrap();
    let mut s = surface(w, h).unwrap();
    let frames = (seconds * 60.).round() as u32;
    let start = std::time::Instant::now();
    for i in 0..frames {
        let pixels = s.read(&grid(i as f32 / 60., w as f32, h as f32)).unwrap();
        assert_eq!(pixels.len(), (w * h * 4) as usize);
        stdin.write_all(&pixels).unwrap();
    }
    drop(stdin);
    assert!(child.wait().unwrap().success());
    println!(
        "wrote {out} ({frames} frames in {:.1}s, {} bytes)",
        start.elapsed().as_secs_f64(),
        std::fs::metadata(&out).unwrap().len()
    );
}

#[test]
#[ignore]
fn grid_profile() {
    let mut s = Surface::new(MetalRenderer::new_headless(Default::default()).unwrap(), 3200, 1800, 2.).unwrap();
    s.stage(&setup()).unwrap();
    let start = std::time::Instant::now();
    let mut n = 0u32;
    while start.elapsed().as_secs() < 12 {
        let frame = grid(n as f32 / 60., 1600., 900.);
        s.prepare(&frame).unwrap();
        let c = s.renderer.render_scene(&s.scene, s.viewport).unwrap();
        objc2_metal::MTLCommandBuffer::waitUntilCompleted(&*c);
        n += 1;
    }
    println!("frames {n}");
}
}
