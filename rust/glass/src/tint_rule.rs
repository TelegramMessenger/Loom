use crate::scene::Tint;
use crate::{swift_max, swift_min};

pub const LUMA_WEIGHTS: [f64; 3] = [0.2126, 0.7152, 0.0722];
const NON_KEY_MATRIX: [f64; 9] = [
    0.763779998,
    0.214508116,
    0.021711912,
    0.063790202,
    0.914557517,
    0.021652289,
    0.06374377,
    0.214596272,
    0.721660018,
];
const ACHROMATIC_CHROMA: f64 = 3.5e-4;

fn clamp01(x: f64) -> f64 {
    swift_min(1.0, swift_max(0.0, x))
}

pub fn matrix(color: &[f64], dark: bool, clear: bool, key_window: bool) -> [f64; 20] {
    let c = &color[..color.len().min(3)];
    let mut m = [0.0; 20];
    m[18] = color.get(3).copied().unwrap_or(1.0);
    if c.len() != 3 {
        return m;
    }
    if !key_window && !clear {
        for i in 0..3 {
            m[i * 5..i * 5 + 3].copy_from_slice(&NON_KEY_MATRIX[i * 3..i * 3 + 3]);
            m[i * 5 + 4] = if dark { 0.1 } else { -0.1 };
        }
        return m;
    }
    let mx = c
        .iter()
        .skip(1)
        .fold(c[0], |r, &e| if r < e { e } else { r });
    let mn = c
        .iter()
        .skip(1)
        .fold(c[0], |r, &e| if e < r { e } else { r });
    let l = (mx + mn) / 2.0;
    if mx - mn < ACHROMATIC_CHROMA {
        let s = 0.3125 / (1.0 + 0.05 * l * (1.0 - l));
        for i in 0..3 {
            m[i * 5 + i] = s;
            m[i * 5 + 4] = s * (3.8 * l - 0.8);
        }
        return m;
    }
    let d = swift_min(l, 1.0 - l);
    let sat = if d > 0.0 { (mx - mn) / (2.0 * d) } else { 0.0 };
    let u = [
        (c[0] - l) * 2.0 / (mx - mn),
        (c[1] - l) * 2.0 / (mx - mn),
        (c[2] - l) * 2.0 / (mx - mn),
    ];
    let hsl = |lv: f64, sv: f64| u.map(|v| clamp01(lv + sv * swift_min(lv, 1.0 - lv) * v));
    let (ya, a, yb, b) = if dark && !clear {
        (0.15, [c[0], c[1], c[2]], 0.75, hsl(1.1 * l, 0.95 * sat))
    } else {
        (0.15, hsl(0.6 * l, 1.2 * sat), 1.0, [c[0], c[1], c[2]])
    };
    for i in 0..3 {
        let k = (b[i] - a[i]) / (yb - ya);
        for j in 0..3 {
            m[i * 5 + j] = k * LUMA_WEIGHTS[j];
        }
        m[i * 5 + 4] = a[i] - ya * k;
    }
    m
}

pub fn tint(color: &[f64], dark: bool, clear: bool, key_window: bool) -> Tint {
    Tint {
        fill_offset: if dark { 0.0 } else { -0.5 },
        ..Tint::new(matrix(color, dark, clear, key_window))
    }
}
