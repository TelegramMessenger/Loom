use crate::glow::SHADOWS;
use crate::press::{BIG_GLOW_MATRIX, Press, PressState, WHITE_GLOW_MATRIX};
use crate::rect_ops::{self, glass_box, inset, intersects};
use crate::{Point, Rect, Size, swift_max, swift_min};

pub const GLOW_SHADOW_EXTENT: f64 = 1.8972;
pub const GLOW_SHADOW_EXTENT_BIAS: f64 = 0.635;
pub const GLOW_DITHER_SCALE: f64 = 2.0 / 255.0;
pub const VISIBLE_GLOW: f64 = 1e-4;

pub const COUNT: usize = 76;

#[derive(Clone, Debug, PartialEq)]
pub struct Vibrant {
    pub matrix: [f64; 20],
    pub clamp: f64,
    pub opacity: f64,
    pub shape: Option<(Rect, f64)>,
    pub mask: Option<Rect>,
    pub clip: Option<(Rect, f64)>,
    pub knock: Option<(Rect, f64)>,
    pub box_shadow: Option<(Point, f64)>,
    pub shadow_base_side: Option<f64>,
    pub offscreen8: bool,
    pub glow: bool,
    pub direct: bool,
    pub floors: bool,
    pub stretch: Option<Size>,
}

fn clone_clip_inset() -> f64 {
    (1.0 - 0.5f64.sqrt()) * 1.52866
}

pub fn layer_opacity(o: f64) -> f64 {
    let value = f64::from(((o * 255.0).round() / 255.0) as f32);
    if !value.is_finite() || value == 0.0 {
        return value;
    }
    let exponent = ((value.to_bits() >> 52) & 0x7ff) as i64 - 1023;
    let step = f64::from_bits(((exponent - 10 + 1023) as u64) << 52);
    (value / step).round_ties_even() * step
}

pub fn offset(o: f64) -> [f64; 20] {
    [
        1.0, 0.0, 0.0, 0.0, o, 0.0, 1.0, 0.0, 0.0, o, 0.0, 0.0, 1.0, 0.0, o, 0.0, 0.0, 0.0, 1.0,
        0.0,
    ]
}

pub fn clone_needs_offscreen(box_rect: Rect, lens: Rect, radius: f64) -> bool {
    if !intersects(box_rect, lens) {
        return false;
    }
    let delta = clone_clip_inset() * radius;
    let inner = inset(lens, delta, delta);
    let b = box_rect;
    rect_ops::min_x(b) < rect_ops::min_x(inner)
        || rect_ops::min_y(b) < rect_ops::min_y(inner)
        || rect_ops::max_x(b) > rect_ops::max_x(inner)
        || rect_ops::max_y(b) > rect_ops::max_y(inner)
}

impl Vibrant {
    pub fn new(matrix: [f64; 20]) -> Self {
        Self {
            matrix,
            clamp: 1.0,
            opacity: 1.0,
            shape: None,
            mask: None,
            clip: None,
            knock: None,
            box_shadow: None,
            shadow_base_side: None,
            offscreen8: false,
            glow: false,
            direct: false,
            floors: false,
            stretch: None,
        }
    }

    pub fn shadow_table(&self) -> Option<usize> {
        self.box_shadow?;
        let base = self.shadow_base_side.filter(|base| *base > 0.0)?;
        SHADOWS
            .iter()
            .position(|s| (s.base_side - base).abs() < 1e-6)
    }

    pub fn parameters(&self, canvas: Size, scale: f64, gamma: f64) -> [f32; COUNT] {
        let mut p = [0.0f32; COUNT];
        for (slot, value) in p.iter_mut().zip(self.matrix) {
            *slot = value as f32;
        }
        p[20] = (if self.clamp > 0.0 {
            self.clamp.powf(1.0 / gamma)
        } else {
            0.0
        }) as f32;
        p[21] = (if self.glow {
            layer_opacity(self.opacity)
        } else {
            self.opacity
        }) as f32;
        p[22] = scale as f32;
        let put = |p: &mut [f32; COUNT], i: usize, r: Rect| {
            let b = glass_box(r);
            p[i..i + 4].copy_from_slice(&b.map(|v| v as f32));
        };
        if let Some((r, radius)) = self.shape {
            put(&mut p, 24, r);
            p[28] = radius as f32;
            p[29] = 1.0;
        }
        if let Some(r) = self.mask {
            put(&mut p, 32, r);
            p[36] = 1.0;
        }
        if let Some((r, radius)) = self.clip {
            put(&mut p, 40, r);
            p[44] = radius as f32;
            p[45] = 1.0;
        }
        if let Some((r, radius)) = self.knock {
            put(&mut p, 48, r);
            p[52] = radius as f32;
            p[53] = 1.0;
        }
        if let Some((c, side)) = self.box_shadow {
            let (sigma, amplitude) = Press::little_glow_shadow(side);
            p[56] = 1.0;
            p[57] = c.x as f32;
            p[58] = c.y as f32;
            p[59] = (side / 2.0) as f32;
            p[60] = sigma as f32;
            p[61] = amplitude as f32;
            if let Some(base) = self.shadow_base_side.filter(|base| *base > 0.0) {
                let pitch = 2f64.powf((base / 2.0 / 8.0).log2().ceil());
                p[70] = (pitch * side / base) as f32;
                if let Some(k) = self.shadow_table() {
                    p[73] = (k + 1) as f32;
                }
            }
        }
        if self.offscreen8 {
            p[62] = 1.0;
        }
        if self.floors {
            p[74] = 1.0;
        }
        if let Some(stretch) = self.stretch {
            p[37] = stretch.width as f32;
            p[38] = stretch.height as f32;
        }
        p[46] = 1.0;
        p[47] = 1.0;
        if self.glow {
            p[69] = if self.direct { 2.0 } else { 1.0 };
            p[71] = GLOW_DITHER_SCALE as f32;
        }
        if self.glow && self.direct && self.box_shadow.is_some() {
            let hpx = (canvas.height * scale).round();
            p[63] = 1.0;
            p[66] = (canvas.width * scale).round() as f32;
            p[67] = hpx as f32;
            p[68] = hpx as f32;
        } else if let (true, Some((c, side)), Some((clip, _))) =
            (self.glow, self.box_shadow, self.clip)
        {
            let hpx = (canvas.height * scale).round();
            let e = GLOW_SHADOW_EXTENT * side + GLOW_SHADOW_EXTENT_BIAS;
            let x0 = swift_max(
                (rect_ops::min_x(clip) * scale).floor() - 1.0,
                ((c.x - e) * scale).floor(),
            );
            let x1 = swift_min(
                (rect_ops::max_x(clip) * scale).ceil() + 1.0,
                ((c.x + e) * scale).ceil(),
            );
            let yd0 = swift_max(
                (rect_ops::min_y(clip) * scale).floor() - 1.0,
                ((c.y - e) * scale).floor(),
            );
            let yd1 = swift_min(
                (rect_ops::max_y(clip) * scale).ceil() + 1.0,
                ((c.y + e) * scale).ceil(),
            );
            p[63] = 1.0;
            p[64] = x0 as f32;
            p[65] = (hpx - yd1) as f32;
            p[66] = x1 as f32;
            p[67] = (hpx - yd0) as f32;
            p[68] = hpx as f32;
        }
        if self.glow && !self.direct {
            p[47] = 2.0;
        }
        p
    }

    pub fn glows(
        g: &PressState,
        shape: Rect,
        map: impl Fn(Point) -> Point,
        scale: f64,
        radius: Option<f64>,
        dark: bool,
    ) -> Vec<Self> {
        let r = radius.unwrap_or(shape.height / 2.0);
        let platter = radius.is_none();
        let mut out = Vec::new();
        if g.big_glow_opacity > VISIBLE_GLOW {
            out.push(Self {
                clamp: g.glow_limit,
                opacity: g.big_glow_opacity,
                shape: (!platter).then_some((shape, r)),
                clip: platter.then_some((shape, r)),
                glow: true,
                ..Self::new(BIG_GLOW_MATRIX)
            });
        }
        if g.glow_opacity > VISIBLE_GLOW {
            let matrix = if g.glow_is_white {
                WHITE_GLOW_MATRIX
            } else {
                Press::little_glow_matrix(dark)
            };
            out.push(Self {
                clamp: g.glow_limit,
                opacity: g.glow_opacity,
                clip: Some((shape, r)),
                box_shadow: Some((map(g.glow_center), g.glow_size * scale)),
                shadow_base_side: Some(g.glow_base_size),
                glow: true,
                direct: scale == 1.0,
                ..Self::new(matrix)
            });
        }
        out
    }
}
