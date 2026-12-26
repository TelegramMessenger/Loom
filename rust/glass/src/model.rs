use std::f64::consts::PI;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(usize)]
pub enum Number {
    AberrationAmount,
    AberrationAngle,
    AberrationHeight,
    AberrationOffset,
    BleedAmount,
    BleedBlurRadius,
    BleedColorMatrixBlack,
    BleedColorMatrixSaturation,
    BleedColorMatrixWhite,
    BleedDarkenBlend,
    BleedDistance0,
    BleedDistance1,
    BleedHeight,
    BleedOpacity,
    BlurDistance0,
    BlurDistance1,
    BlurDistance2,
    BlurDistance3,
    BlurFillBlurRadius,
    BlurFillDarkenOpacity,
    BlurFillLightenOpacity,
    BlurFillNormalOpacity,
    BlurOpacity0,
    BlurOpacity1,
    BlurOpacity2,
    BlurOpacity3,
    BlurRadius,
    Clamp,
    ClampPreserveHue,
    FaceColorMatrixBlack,
    FaceColorMatrixMaxLuma,
    FaceColorMatrixMaxLumaSDR,
    FaceColorMatrixSaturation,
    FaceColorMatrixWhite,
    FaceOpacity,
    InnerRefractionAmount,
    InnerRefractionHeight,
    KeyFillHighlightAmount,
    KeyFillHighlightAngle,
    KeyFillHighlightColorBias,
    KeyFillHighlightEffectOffset,
    KeyFillHighlightHeight,
    KeyFillHighlightSpread,
    KeyFillHighlightSpreadSDR,
    MaxHeadroom,
    OuterRefractionAmount,
    OuterRefractionHeight,
    RefractionDistance0,
    RefractionDistance1,
    RefractionOpacity,
    RingShadowBlurRadius,
    RingShadowMask,
    RingShadowOffset,
    RingShadowOpacity,
    RingShadowStrokeWidth,
    SdrGradientDistance0,
    SdrGradientDistance1,
    SdrHoldingToneEnabled,
    SdrHoldingToneWhite,
    SdrShadowOpacity,
    ShadowAmount,
    ShadowBlurRadius,
    ShadowColorMatrixBlack,
    ShadowColorMatrixSaturation,
    ShadowColorMatrixWhite,
    ShadowDistanceOffset,
    ShadowHeight,
    ShadowOpacity,
    ShadowRadius,
    ShadowVibrancyContribution,
}
pub const NUMBERS: [Number; 70] = [
    Number::AberrationAmount,
    Number::AberrationAngle,
    Number::AberrationHeight,
    Number::AberrationOffset,
    Number::BleedAmount,
    Number::BleedBlurRadius,
    Number::BleedColorMatrixBlack,
    Number::BleedColorMatrixSaturation,
    Number::BleedColorMatrixWhite,
    Number::BleedDarkenBlend,
    Number::BleedDistance0,
    Number::BleedDistance1,
    Number::BleedHeight,
    Number::BleedOpacity,
    Number::BlurDistance0,
    Number::BlurDistance1,
    Number::BlurDistance2,
    Number::BlurDistance3,
    Number::BlurFillBlurRadius,
    Number::BlurFillDarkenOpacity,
    Number::BlurFillLightenOpacity,
    Number::BlurFillNormalOpacity,
    Number::BlurOpacity0,
    Number::BlurOpacity1,
    Number::BlurOpacity2,
    Number::BlurOpacity3,
    Number::BlurRadius,
    Number::Clamp,
    Number::ClampPreserveHue,
    Number::FaceColorMatrixBlack,
    Number::FaceColorMatrixMaxLuma,
    Number::FaceColorMatrixMaxLumaSDR,
    Number::FaceColorMatrixSaturation,
    Number::FaceColorMatrixWhite,
    Number::FaceOpacity,
    Number::InnerRefractionAmount,
    Number::InnerRefractionHeight,
    Number::KeyFillHighlightAmount,
    Number::KeyFillHighlightAngle,
    Number::KeyFillHighlightColorBias,
    Number::KeyFillHighlightEffectOffset,
    Number::KeyFillHighlightHeight,
    Number::KeyFillHighlightSpread,
    Number::KeyFillHighlightSpreadSDR,
    Number::MaxHeadroom,
    Number::OuterRefractionAmount,
    Number::OuterRefractionHeight,
    Number::RefractionDistance0,
    Number::RefractionDistance1,
    Number::RefractionOpacity,
    Number::RingShadowBlurRadius,
    Number::RingShadowMask,
    Number::RingShadowOffset,
    Number::RingShadowOpacity,
    Number::RingShadowStrokeWidth,
    Number::SdrGradientDistance0,
    Number::SdrGradientDistance1,
    Number::SdrHoldingToneEnabled,
    Number::SdrHoldingToneWhite,
    Number::SdrShadowOpacity,
    Number::ShadowAmount,
    Number::ShadowBlurRadius,
    Number::ShadowColorMatrixBlack,
    Number::ShadowColorMatrixSaturation,
    Number::ShadowColorMatrixWhite,
    Number::ShadowDistanceOffset,
    Number::ShadowHeight,
    Number::ShadowOpacity,
    Number::ShadowRadius,
    Number::ShadowVibrancyContribution,
];
pub const NUMBER_NAMES: [&str; NUMBERS.len()] = [
    "AberrationAmount",
    "AberrationAngle",
    "AberrationHeight",
    "AberrationOffset",
    "BleedAmount",
    "BleedBlurRadius",
    "BleedColorMatrixBlack",
    "BleedColorMatrixSaturation",
    "BleedColorMatrixWhite",
    "BleedDarkenBlend",
    "BleedDistance0",
    "BleedDistance1",
    "BleedHeight",
    "BleedOpacity",
    "BlurDistance0",
    "BlurDistance1",
    "BlurDistance2",
    "BlurDistance3",
    "BlurFillBlurRadius",
    "BlurFillDarkenOpacity",
    "BlurFillLightenOpacity",
    "BlurFillNormalOpacity",
    "BlurOpacity0",
    "BlurOpacity1",
    "BlurOpacity2",
    "BlurOpacity3",
    "BlurRadius",
    "Clamp",
    "ClampPreserveHue",
    "FaceColorMatrixBlack",
    "FaceColorMatrixMaxLuma",
    "FaceColorMatrixMaxLumaSDR",
    "FaceColorMatrixSaturation",
    "FaceColorMatrixWhite",
    "FaceOpacity",
    "InnerRefractionAmount",
    "InnerRefractionHeight",
    "KeyFillHighlightAmount",
    "KeyFillHighlightAngle",
    "KeyFillHighlightColorBias",
    "KeyFillHighlightEffectOffset",
    "KeyFillHighlightHeight",
    "KeyFillHighlightSpread",
    "KeyFillHighlightSpreadSDR",
    "MaxHeadroom",
    "OuterRefractionAmount",
    "OuterRefractionHeight",
    "RefractionDistance0",
    "RefractionDistance1",
    "RefractionOpacity",
    "RingShadowBlurRadius",
    "RingShadowMask",
    "RingShadowOffset",
    "RingShadowOpacity",
    "RingShadowStrokeWidth",
    "SDRGradientDistance0",
    "SDRGradientDistance1",
    "SDRHoldingToneEnabled",
    "SDRHoldingToneWhite",
    "SDRShadowOpacity",
    "ShadowAmount",
    "ShadowBlurRadius",
    "ShadowColorMatrixBlack",
    "ShadowColorMatrixSaturation",
    "ShadowColorMatrixWhite",
    "ShadowDistanceOffset",
    "ShadowHeight",
    "ShadowOpacity",
    "ShadowRadius",
    "ShadowVibrancyContribution",
];
pub const SERVER_DEFAULTS: [f64; NUMBERS.len()] = [
    0.0, 0.0, 20.0, 0.0, 400.0, 100.0, 0.0, 1.0, 1.0, 0.0, -400.0, -42.0, 500.0, 0.2, -450.0, -3.0,
    0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.1, 0.1, 0.4, 30.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0,
    -150.0, 60.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.2, 100.0, 50.0, -11.0, -3.0, 0.75, 0.0, 1.0,
    0.0, 0.0, 0.0, -2.5, -1.5, 0.0, 0.97, 0.0, 200.0, 25.0, 0.0, 1.0, 1.0, -50.0, 250.0, 1.0, 25.0,
    1.0,
];
const RECIPE_BASE: &[(Number, f64)] = &[
    (Number::BleedDistance0, 1.0),
    (Number::BleedDistance1, 0.0),
    (Number::BlurDistance1, -1.0),
    (Number::BlurDistance2, 0.0),
    (Number::BlurDistance3, 0.0),
    (Number::BlurFillBlurRadius, 8.0),
    (Number::BlurFillNormalOpacity, 0.5),
    (Number::BlurOpacity2, 0.5),
    (Number::BlurOpacity3, 1.0),
    (Number::BlurRadius, 5.0),
    (Number::ClampPreserveHue, 0.0),
    (Number::FaceOpacity, 1.0),
    (Number::KeyFillHighlightAmount, 0.4),
    (Number::KeyFillHighlightAngle, PI / 2.0),
    (Number::KeyFillHighlightColorBias, -0.25),
    (Number::KeyFillHighlightEffectOffset, -0.5),
    (Number::KeyFillHighlightHeight, 0.5),
    (Number::MaxHeadroom, 9999.0),
    (Number::RefractionDistance0, -1.0),
    (Number::RefractionDistance1, 0.0),
    (Number::RefractionOpacity, 0.6),
    (Number::RingShadowBlurRadius, 5.0),
    (Number::RingShadowMask, 1.0),
    (Number::RingShadowOffset, 8.0),
    (Number::RingShadowOpacity, 0.06),
    (Number::RingShadowStrokeWidth, 4.0),
    (Number::SdrGradientDistance0, 0.0),
    (Number::SdrGradientDistance1, 0.0),
    (Number::SdrHoldingToneEnabled, 0.0),
    (Number::SdrHoldingToneWhite, 1.0),
    (Number::SdrShadowOpacity, 0.0),
    (Number::ShadowAmount, 0.0),
    (Number::ShadowBlurRadius, 0.0),
    (Number::ShadowColorMatrixBlack, 0.0),
    (Number::ShadowColorMatrixSaturation, 1.0),
    (Number::ShadowColorMatrixWhite, 1.0),
    (Number::ShadowDistanceOffset, 0.0),
    (Number::ShadowHeight, 0.0),
    (Number::ShadowVibrancyContribution, 0.0),
];
pub mod uniforms {
    pub const DISPLACEMENT_MAT: usize = 0;
    pub const INNER_REFRACTION_AMOUNT: usize = 4;
    pub const INNER_REFRACTION_INV_HEIGHT: usize = 5;
    pub const OUTER_REFRACTION_AMOUNT: usize = 6;
    pub const OUTER_REFRACTION_INV_HEIGHT: usize = 7;
    pub const REFRACTION_THRESHOLD0: usize = 8;
    pub const REFRACTION_THRESHOLD1: usize = 9;
    pub const BLUR_RADIUS: usize = 10;
    pub const EDGE_BLEED_BLUR_RADIUS: usize = 11;
    pub const EDGE_BLEED_AMOUNT: usize = 12;
    pub const EDGE_BLEED_INV_HEIGHT: usize = 13;
    pub const SHADOW_AMOUNT: usize = 14;
    pub const SHADOW_INV_HEIGHT: usize = 15;
    pub const SHADOW_OFFSET: usize = 16;
    pub const SHADOW_BLUR_RADIUS: usize = 18;
    pub const SHADOW_INV_RADIUS: usize = 19;
    pub const FACE_CM0: usize = 20;
    pub const BLEED_CM0: usize = 32;
    pub const SHADOW_CM0: usize = 44;
    pub const SHADOW_CONTRIBUTION: usize = 56;
    pub const SHADOW_FACE_OPACITY: usize = 57;
    pub const BLUR_ALPHA0: usize = 58;
    pub const BLUR_DIST0: usize = 62;
    pub const EDGE_BLEED_DIST0: usize = 66;
    pub const EDGE_BLEED_DIST1: usize = 67;
    pub const EDGE_BLEED_OPACITY: usize = 68;
    pub const FACE_OPACITY: usize = 69;
    pub const BLEED_DARKEN: usize = 70;
    pub const SHADOW_DIST_OFFSET: usize = 72;
    pub const SHADOW_OPACITY: usize = 73;
    pub const REFRACTION_OPACITY: usize = 74;
    pub const HOLDING_TONE_OPACITY: usize = 75;
    pub const SDR_SHADOW_DIST0: usize = 76;
    pub const SDR_SHADOW_INV: usize = 77;
    pub const RING_SHADOW_OFFSET: usize = 78;
    pub const RING_SHADOW_STROKE_WIDTH: usize = 80;
    pub const RING_SHADOW_RADIUS: usize = 81;
    pub const RING_SHADOW_OPACITY: usize = 82;
    pub const RING_SHADOW_MASK: usize = 83;
    pub const KEY_FILL_HIGHLIGHT_DIR: usize = 84;
    pub const KEY_FILL_HIGHLIGHT_HEIGHT: usize = 86;
    pub const KEY_FILL_HIGHLIGHT_SPREAD: usize = 87;
    pub const KEY_FILL_HIGHLIGHT_AMOUNT: usize = 88;
    pub const KEY_FILL_HIGHLIGHT_EFFECT_OFFSET: usize = 89;
    pub const KEY_FILL_HIGHLIGHT_COLOR_BIAS: usize = 90;
    pub const BLUR_FILL_BLUR_RADIUS: usize = 91;
    pub const BLUR_FILL_LIGHTEN_OPACITY: usize = 92;
    pub const BLUR_FILL_DARKEN_OPACITY: usize = 93;
    pub const BLUR_FILL_NORMAL_OPACITY: usize = 94;
    pub const ABERRATION_AMOUNT: usize = 95;
    pub const ABERRATION_DIR: usize = 96;
    pub const INV_ABERRATION_HEIGHT: usize = 98;
    pub const ABERRATION_OFFSET: usize = 99;
    pub const SDR_WHITE_VALUE: usize = 100;
    pub const CLAMP_LIMIT: usize = 101;
    pub const FACE_COLOR_MATRIX_MAX_LUMA_COMPLEMENT: usize = 102;
    pub const PRESERVE_HUE: usize = 103;
    pub const BLUR_FILL_ENABLED: usize = 104;
    pub const STROKE_MODE: usize = 105;
    pub const HIGHLIGHT_EXTENSION: usize = 106;
    pub const WANTS_HIGHLIGHT_BIAS_CORRECTION: usize = 107;
    pub const SDF_ARG: usize = 108;
    pub const SDF_TR: usize = 112;
    pub const SDF_ARG2: usize = 116;
    pub const FLAG_C: usize = 120;
    pub const FLAG_R: usize = 121;
    pub const FLAG_E: usize = 122;
    pub const EDR_SCALE: usize = 123;
    pub const SHAPE_CENTER: usize = 124;
    pub const CAPTURE_ORIGIN: usize = 126;
    pub const POINTS_TO_TEXELS: usize = 128;
    pub const DEVICE_SCALE: usize = 129;
    pub const ELEMENT_COUNT: usize = 130;
    pub const SMOOTHNESS: usize = 131;
    pub const CANVAS_SIZE: usize = 132;
    pub const ORIGIN_PX: usize = 134;
    pub const ELEMENTS: usize = 136;
    pub const ELEMENT_STRIDE: usize = 12;
    pub const MAX_ELEMENTS: usize = 16;
    pub const SHAPE_XFORM: usize = ELEMENTS + ELEMENT_STRIDE * MAX_ELEMENTS;
    pub const COUNT: usize = SHAPE_XFORM + 4;
}

pub fn half_round(x: f32) -> f32 {
    if !x.is_finite() || x == 0.0 {
        return x;
    }
    let a = x.abs();
    let quantum = if a < f32::from_bits(0x3880_0000) {
        f32::from_bits(0x3380_0000)
    } else {
        f32::from_bits((a.to_bits() & 0x7f80_0000) - (10 << 23))
    };
    let rounded = (a / quantum).round_ties_even() * quantum;
    let value = if rounded > 65504.0 {
        f32::INFINITY
    } else {
        rounded
    };
    if x < 0.0 { -value } else { value }
}

fn min(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}
fn max(a: f64, b: f64) -> f64 {
    if a < b { b } else { a }
}
fn clamp01(x: f64) -> f64 {
    min(1.0, max(0.0, x))
}

#[derive(Clone, Debug, PartialEq)]
pub struct Inputs {
    pub numbers: [Option<f64>; NUMBERS.len()],
    pub face_fill: Option<[f64; 4]>,
    pub bleed_fill: Option<[f64; 4]>,
    pub shadow_fill: Option<[f64; 4]>,
    pub shadow_offset: Option<[f64; 2]>,
}

impl Default for Inputs {
    fn default() -> Self {
        Self {
            numbers: [None; NUMBERS.len()],
            face_fill: None,
            bleed_fill: None,
            shadow_fill: None,
            shadow_offset: None,
        }
    }
}

impl Inputs {
    pub fn num(&self, number: Number) -> f64 {
        self.numbers[number as usize].unwrap_or_else(|| {
            if number == Number::KeyFillHighlightSpreadSDR {
                self.num(Number::KeyFillHighlightSpread)
            } else {
                SERVER_DEFAULTS[number as usize]
            }
        })
    }

    pub fn named(&self, name: &str) -> f64 {
        NUMBER_NAMES
            .iter()
            .position(|&key| key == name)
            .map_or(0.0, |index| self.num(NUMBERS[index]))
    }

    pub fn set(&mut self, number: Number, value: f64) {
        self.numbers[number as usize] = Some(value);
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Element {
    pub frame: [f64; 4],
    pub corner_radius: f64,
    pub continuous: bool,
    pub gradient_ovalization: f64,
    pub stretch: [f64; 2],
}

impl Element {
    pub fn new<T: Copy + Into<f64>>(frame: [T; 4], corner_radius: T) -> Self {
        Self {
            frame: frame.map(Into::into),
            corner_radius: corner_radius.into(),
            continuous: true,
            gradient_ovalization: 0.5,
            stretch: [1.0; 2],
        }
    }

    pub fn is_stretched(self) -> bool {
        self.stretch[0] > 0.0 && self.stretch[1] > 0.0 && self.stretch != [1.0; 2]
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rim {
    pub key_angle: f64,
    pub fill_angle: f64,
    pub key_spread: f64,
    pub fill_spread: f64,
    pub key_height: f64,
    pub fill_height: f64,
    pub key_amount: f64,
    pub fill_amount: f64,
    pub curvature: f64,
    pub diffuse_amount_scale: f64,
    pub diffuse_height_scale: f64,
    pub diffuse_spread_scale: f64,
    pub key_color: [f64; 4],
    pub fill_color: [f64; 4],
    pub opacity: f64,
    pub matrix: [f64; 20],
    pub clamp: f64,
    pub backdrop_aware: bool,
}

impl Default for Rim {
    fn default() -> Self {
        Self {
            key_angle: 0.0,
            fill_angle: PI,
            key_spread: 1.4944381720201447,
            fill_spread: 1.4944381720201447,
            key_height: 1.0,
            fill_height: 1.0,
            key_amount: 0.5,
            fill_amount: 0.5,
            curvature: 0.75,
            diffuse_amount_scale: 0.15,
            diffuse_height_scale: 8.0,
            diffuse_spread_scale: 0.65,
            key_color: [1.0; 4],
            fill_color: [1.0; 4],
            opacity: 1.0,
            matrix: [
                1.1202, -0.1894, -0.019, 0.0, 0.1471, -0.0563, 0.9871, -0.0191, 0.0, 0.1471,
                -0.0563, -0.1893, 1.1574, 0.0, 0.1471, 0.0, 0.0, 0.0, 1.0, 0.0,
            ],
            clamp: 1.0,
            backdrop_aware: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Tint {
    pub matrix: [f64; 20],
    pub clamp: f64,
    pub distances: [f64; 3],
    pub alphas: [f64; 3],
    pub fill_offset: f64,
    pub bezier: [f64; 4],
}

impl Tint {
    pub fn new(matrix: [f64; 20]) -> Self {
        Self {
            matrix,
            clamp: 1.2,
            distances: [-1.0, 0.0, 10.0],
            alphas: [1.0, 1.0, 0.0],
            fill_offset: -0.5,
            bezier: [0.60938, 0.00663, 0.47124, 0.99115],
        }
    }

    pub fn from_slices(matrix: &[f64], distances: &[f64], alphas: &[f64]) -> Option<Self> {
        let mut tint = Self::new([0.0; 20]);
        let n = matrix.len().min(20);
        tint.matrix[..n].copy_from_slice(&matrix[..n]);
        let last_distance = *distances.last()?;
        let last_alpha = *alphas.last()?;
        tint.distances =
            std::array::from_fn(|k| distances.get(k).copied().unwrap_or(last_distance));
        tint.alphas = std::array::from_fn(|k| alphas.get(k).copied().unwrap_or(last_alpha));
        Some(tint)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Foreground {
    pub refraction_amount: f64,
    pub refraction_height: f64,
    pub refraction_offset: f64,
    pub refraction_angle: f64,
    pub aberration_amount: f64,
    pub aberration_height: f64,
    pub aberration_offset: f64,
    pub aberration_angle: f64,
    pub edge_start: f64,
    pub edge_end: f64,
    pub edge_opacity_start: f64,
    pub edge_opacity_end: f64,
}

impl Default for Foreground {
    fn default() -> Self {
        Self {
            refraction_amount: -150.0,
            refraction_height: 100.0,
            refraction_offset: -10.0,
            refraction_angle: 0.0,
            aberration_amount: -15.0,
            aberration_height: 20.0,
            aberration_offset: 0.0,
            aberration_angle: 0.0,
            edge_start: -4.5,
            edge_end: -3.0,
            edge_opacity_start: 0.0,
            edge_opacity_end: 1.0,
        }
    }
}

impl Foreground {
    pub fn content_lensing() -> Self {
        Self {
            refraction_amount: -16.0,
            refraction_height: 16.0,
            refraction_offset: -3.3,
            aberration_amount: -5.0,
            aberration_height: 6.6,
            aberration_angle: PI / 2.0,
            edge_start: 0.0,
            edge_end: 0.0,
            ..Self::default()
        }
    }

    pub fn none() -> Self {
        Self {
            refraction_amount: 0.0,
            aberration_amount: 0.0,
            edge_start: 0.0,
            edge_end: 0.0,
            edge_opacity_start: 0.0,
            edge_opacity_end: 0.0,
            ..Self::default()
        }
    }

    pub fn content_offscreen([x, y, w, h]: [f64; 4]) -> [i64; 4] {
        let padded = |side: f64| (side.ceil() as i64).saturating_add(46 + 63) / 64 * 64;
        [
            (x.floor() as i64).saturating_sub(23),
            (y.floor() as i64).saturating_sub(23),
            padded(w),
            padded(h),
        ]
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Snap {
    Down(f64),
    None,
    Nearest,
}

impl Snap {
    pub fn from_name(name: &str) -> Self {
        match name {
            "none" => Self::None,
            "nearest" => Self::Nearest,
            _ => Self::Down(
                name.strip_prefix("down")
                    .and_then(|suffix| suffix.parse().ok())
                    .unwrap_or(1.0),
            ),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CaptureFormat {
    Auto,
    Byte,
    Half,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Options {
    pub capture_snap: Snap,
    pub pyramid_apron_k: f64,
    pub pyramid_reach: f64,
    pub pyramid_extra_outset: f64,
    pub pyramid_covers_stretch: bool,
    pub pyramid_y_up: bool,
    pub pyramid_capture_format: CaptureFormat,
    pub pyramid_no_base_mip: i32,
    pub headroom: f64,
    pub target_gamma: f64,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            capture_snap: Snap::Down(1.0),
            pyramid_apron_k: 3.0f64.sqrt(),
            pyramid_reach: 2.0,
            pyramid_extra_outset: 0.0,
            pyramid_covers_stretch: false,
            pyramid_y_up: true,
            pyramid_capture_format: CaptureFormat::Auto,
            pyramid_no_base_mip: -1,
            headroom: 1.0,
            target_gamma: 2.2,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Scene {
    pub canvas: [f64; 2],
    pub scale: f64,
    pub backdrop_scale: f64,
    pub margin_width: f64,
    pub smoothness: f64,
    pub elements: Vec<Element>,
    pub inputs: Inputs,
    pub rim: Option<Rim>,
    pub tint: Option<Tint>,
    pub foreground: Option<Foreground>,
    pub content_fill: Option<Tint>,
    pub options: Options,
    pub shape_transform: Option<[f64; 4]>,
    pub origin_px: [f64; 2],
}

impl Default for Scene {
    fn default() -> Self {
        Self {
            canvas: [400.0, 300.0],
            scale: 2.0,
            backdrop_scale: 0.5,
            margin_width: 0.0,
            smoothness: 8.0,
            elements: Vec::new(),
            inputs: Inputs::default(),
            rim: Some(Rim::default()),
            tint: None,
            foreground: None,
            content_fill: None,
            options: Options::default(),
            shape_transform: None,
            origin_px: [0.0; 2],
        }
    }
}

impl Scene {
    pub fn union_frame(&self) -> [f64; 4] {
        let [mut x0, mut y0, mut x1, mut y1] = [
            f64::INFINITY,
            f64::INFINITY,
            f64::NEG_INFINITY,
            f64::NEG_INFINITY,
        ];
        for element in &self.elements {
            let [x, y, w, h] = element.frame;
            x0 = min(x0, x);
            y0 = min(y0, y);
            x1 = max(x1, x + w);
            y1 = max(y1, y + h);
        }
        [x0, y0, x1 - x0, y1 - y0]
    }

    pub fn offset(&self, [dx, dy]: [f64; 2], canvas: [f64; 2]) -> Self {
        let mut copy = self.clone();
        copy.canvas = canvas;
        for element in &mut copy.elements {
            element.frame[0] -= dx;
            element.frame[1] -= dy;
        }
        copy.shape_transform = self
            .shape_transform
            .map(|[x, y, w, h]| [x - dx, y - dy, w, h]);
        copy
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Style {
    #[default]
    Regular,
    Clear,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Recipe {
    pub dark: bool,
    pub style: Style,
    pub key_window: bool,
    pub subdued: bool,
    pub interacting: bool,
    pub tint: Option<Tint>,
    pub smoothness: f64,
}

impl Default for Recipe {
    fn default() -> Self {
        Self {
            dark: false,
            style: Style::Regular,
            key_window: true,
            subdued: false,
            interacting: false,
            tint: None,
            smoothness: 8.0,
        }
    }
}

impl Recipe {
    pub fn rim_spread(m: f64) -> f64 {
        (80.0 + 10.0 * clamp01((m - 96.0) / 96.0)) * PI / 180.0
    }
    pub fn edge_highlight(scale: f64) -> f64 {
        (if scale > 2.0 { 1.6 } else { 1.0 }) / scale
    }

    pub fn backdrop_scale(radius: f64, dark: bool, clear: bool, scale: f64) -> f64 {
        let q = if dark { 0.9661 } else { 0.9181 };
        if clear || radius < 2.0 * q {
            return 0.5;
        }
        if radius >= 4.0 * q {
            return 0.25;
        }
        if scale >= 3.0 && radius >= 3.0 * q {
            1.0 / 3.0
        } else {
            0.5
        }
    }

    pub fn system_blue_tint(dark: bool, alpha: f64) -> Tint {
        if dark {
            let mut tint = Tint::new([
                0.0434, 0.146, 0.0147, 0.0, -0.0306, 0.0142, 0.0477, 0.0048, 0.0, 0.5586, -0.008,
                -0.0268, -0.0027, 0.0, 1.0056, 0.0, 0.0, 0.0, alpha, 0.0,
            ]);
            tint.fill_offset = 0.0;
            tint
        } else if alpha < 1.0 {
            Tint::new([
                0.0, 0.0, 0.0, 0.0, 0.0, 0.0548, 0.1845, 0.0186, 0.0, 0.3107, 0.085, 0.2861,
                0.0289, 0.0, 0.6, 0.0, 0.0, 0.0, alpha, 0.0,
            ])
        } else {
            Tint::new([
                0.0, 0.0, 0.0, 0.0, 0.0, 0.0524, 0.1761, 0.0178, 0.0, 0.2871, 0.085, 0.2861,
                0.0289, 0.0, 0.6, 0.0, 0.0, 0.0, 1.0, 0.0,
            ])
        }
    }

    pub fn inputs(self, m: f64, scale: f64) -> Inputs {
        use Number::*;
        let mut input = Inputs {
            shadow_fill: Some([0.0, 0.0, 0.0, 0.3]),
            shadow_offset: Some([0.0, 8.0]),
            ..Inputs::default()
        };
        for &(key, value) in RECIPE_BASE {
            input.set(key, value);
        }
        let t = clamp01((m - 64.0) / 96.0);
        for (key, value) in [
            (BleedAmount, 0.35 * m),
            (BleedHeight, 0.35 * m),
            (BlurDistance0, -m / 2.0),
            (BlurOpacity0, 0.8 * t),
            (BlurOpacity1, 0.4 * t),
            (InnerRefractionAmount, -min(60.0, m / 2.0)),
            (InnerRefractionHeight, min(20.0, m / 4.0)),
            (OuterRefractionAmount, max(16.0, m / 4.0)),
            (OuterRefractionHeight, max(16.0, m / 5.0)),
            (ShadowRadius, 4.0 + 20.0 * t),
        ] {
            input.set(key, value);
        }
        if self.dark {
            let ml = max(0.35, 0.6 - 0.6 * t);
            input.face_fill = Some([0.0; 4]);
            for (key, value) in [
                (BleedColorMatrixBlack, 0.125),
                (BleedColorMatrixSaturation, 1.0),
                (BleedColorMatrixWhite, 0.5),
                (BleedDarkenBlend, 0.0),
                (BleedOpacity, 0.8 * t),
                (BlurFillDarkenOpacity, 0.9),
                (BlurFillLightenOpacity, 0.0),
                (Clamp, 1.30831),
                (FaceColorMatrixBlack, 0.125),
                (FaceColorMatrixSaturation, 1.3),
                (FaceColorMatrixWhite, 1.125),
                (FaceColorMatrixMaxLuma, ml),
                (FaceColorMatrixMaxLumaSDR, ml),
                (KeyFillHighlightSpread, 1.309),
                (KeyFillHighlightSpreadSDR, 1.309),
                (ShadowOpacity, 0.04 + 0.56 * t),
            ] {
                input.set(key, value);
            }
        } else {
            input.face_fill = Some([1.0, 1.0, 1.0, 0.2]);
            for (key, value) in [
                (BleedColorMatrixBlack, 0.9),
                (BleedColorMatrixSaturation, 1.2),
                (BleedColorMatrixWhite, 1.0),
                (BleedDarkenBlend, 1.0),
                (BleedOpacity, 0.5 * t),
                (BlurFillDarkenOpacity, 0.0),
                (BlurFillLightenOpacity, 0.9),
                (Clamp, 1.06961),
                (FaceColorMatrixBlack, 0.4),
                (FaceColorMatrixSaturation, 1.2),
                (FaceColorMatrixWhite, 1.03),
                (FaceColorMatrixMaxLuma, 1.0),
                (FaceColorMatrixMaxLumaSDR, 0.94),
                (KeyFillHighlightSpread, 1.67552),
                (KeyFillHighlightSpreadSDR, 1.85005),
                (ShadowOpacity, 0.04 + 0.36 * t),
            ] {
                input.set(key, value);
            }
        }
        input.set(
            BleedBlurRadius,
            if input.num(BleedOpacity) > 0.0 {
                min(160.0, 0.35 * m)
            } else {
                0.0
            },
        );
        if self.style == Style::Clear {
            for key in [
                BleedAmount,
                BleedHeight,
                BleedBlurRadius,
                BleedOpacity,
                BlurFillBlurRadius,
                BlurFillDarkenOpacity,
                BlurFillLightenOpacity,
                BlurFillNormalOpacity,
                RefractionOpacity,
                RingShadowBlurRadius,
                RingShadowMask,
                RingShadowOffset,
                RingShadowOpacity,
                RingShadowStrokeWidth,
                ShadowOpacity,
                ShadowRadius,
            ] {
                input.set(key, 0.0);
            }
            for (key, value) in [
                (BleedColorMatrixBlack, 0.75),
                (BleedColorMatrixSaturation, 1.2),
                (BleedColorMatrixWhite, 1.0),
                (BleedDarkenBlend, 1.0),
                (BlurOpacity0, 1.0),
                (BlurOpacity1, 0.5),
                (BlurRadius, 0.75),
                (Clamp, 1.19175),
                (FaceColorMatrixBlack, 0.125),
                (FaceColorMatrixSaturation, 1.06),
                (FaceColorMatrixWhite, 1.08),
                (FaceColorMatrixMaxLuma, 1.0),
                (FaceColorMatrixMaxLumaSDR, 1.0),
                (KeyFillHighlightSpread, 1.309),
                (KeyFillHighlightSpreadSDR, 1.309),
                (InnerRefractionAmount, -min(60.0, 0.65 * m)),
                (InnerRefractionHeight, min(20.0, 0.36 * m)),
                (OuterRefractionAmount, m / 5.0),
                (OuterRefractionHeight, m / 8.0),
                (ShadowAmount, min(75.0, 0.625 * m)),
                (ShadowHeight, 0.4 * m),
                (ShadowColorMatrixSaturation, 1.2),
            ] {
                input.set(key, value);
            }
            input.face_fill = Some([1.0, 1.0, 1.0, 0.0]);
            input.shadow_fill = Some([0.0, 0.0, 0.0, 0.1]);
        }
        if !self.key_window || self.subdued {
            for key in [
                BleedBlurRadius,
                BleedOpacity,
                BlurDistance0,
                BlurDistance1,
                OuterRefractionAmount,
                OuterRefractionHeight,
                RefractionOpacity,
                RingShadowOpacity,
                ShadowOpacity,
                ShadowRadius,
            ] {
                input.set(key, 0.0);
            }
            input.set(SdrGradientDistance0, 1.0);
            input.set(SdrGradientDistance1, 1.0);
            if self.style == Style::Clear {
                for (key, value) in [
                    (BlurOpacity1, 1.0),
                    (BlurOpacity2, 1.0),
                    (BlurRadius, 5.0 + 5.0 * clamp01((m - 48.0) / 72.0)),
                    (Clamp, 1.0),
                    (FaceColorMatrixBlack, if self.dark { 0.05 } else { 0.2 }),
                    (FaceColorMatrixSaturation, 1.0),
                    (FaceColorMatrixWhite, if self.dark { 0.8 } else { 0.95 }),
                ] {
                    input.set(key, value);
                }
                input.face_fill = Some([1.0, 1.0, 1.0, if self.dark { 0.05 } else { 0.1 }]);
            } else {
                for (key, value) in [
                    (BlurOpacity0, 0.4 + 0.4 * t),
                    (BlurOpacity1, 0.4 + 0.4 * t),
                    (BlurOpacity2, 1.0),
                    (KeyFillHighlightAmount, 0.5),
                    (KeyFillHighlightColorBias, -0.1875),
                    (KeyFillHighlightSpread, 2.0944),
                    (KeyFillHighlightSpreadSDR, 2.0944),
                ] {
                    input.set(key, value);
                }
                if self.dark {
                    input.set(FaceColorMatrixBlack, 0.08);
                } else {
                    input.set(FaceColorMatrixWhite, 0.96);
                    input.set(Clamp, 1.0);
                }
            }
        }
        let edge = Self::edge_highlight(scale);
        input.set(KeyFillHighlightHeight, edge);
        input.set(KeyFillHighlightEffectOffset, -edge);
        if scale > 2.0 {
            input.set(
                KeyFillHighlightColorBias,
                input.num(KeyFillHighlightColorBias) * 1.2,
            );
        }
        input
    }

    pub fn scene(
        self,
        canvas: [f64; 2],
        scale: f64,
        frames: &[([f64; 4], f64)],
        layer_scale: f64,
    ) -> Scene {
        let m = frames
            .iter()
            .map(|(frame, _)| min(frame[2], frame[3]))
            .reduce(min)
            .unwrap_or(100.0 * layer_scale)
            / layer_scale;
        let inputs = self.inputs(m, scale);
        let clear = self.style == Style::Clear;
        let inactive = !self.key_window || self.subdued;
        let flat = clear || inactive;
        let oval = if flat || m <= 64.0 { 0.0 } else { 0.5 };
        let elements = frames
            .iter()
            .map(|&(frame, radius)| Element {
                gradient_ovalization: oval,
                ..Element::new(frame, radius)
            })
            .collect();
        let margin_width = if self.subdued && !clear {
            16.0
        } else if flat {
            Self::edge_highlight(scale)
        } else if inputs.num(Number::BleedOpacity) > 0.0 {
            inputs.num(Number::BleedAmount)
        } else {
            max(16.0, m / 4.0)
        };
        let spread = Self::rim_spread(m);
        let mut rim = Rim {
            key_spread: spread,
            fill_spread: spread,
            ..Rim::default()
        };
        if clear {
            rim.matrix = [
                1.3192, -0.0478, -0.0047, 0.0, 0.2, -0.0142, 1.286, -0.0048, 0.0, 0.2, -0.0142,
                -0.0476, 1.329, 0.0, 0.2, 0.0, 0.0, 0.0, 1.0, 0.0,
            ];
        }
        if inactive {
            rim.opacity = 0.0;
        }
        let content_fill = self.interacting.then(|| {
            let bias = if self.dark { 0.9375 } else { -0.25 };
            Tint {
                clamp: 0.0,
                alphas: [1.0; 3],
                fill_offset: 0.0,
                ..Tint::new([
                    0.3125, 0.0, 0.0, 0.0, bias, 0.0, 0.3125, 0.0, 0.0, bias, 0.0, 0.0, 0.3125,
                    0.0, bias, 0.0, 0.0, 0.0, 0.1, 0.0,
                ])
            }
        });
        let mut tint = self.tint;
        if let Some(tint) = &mut tint
            && tint.fill_offset < 0.0
        {
            tint.fill_offset = -Self::edge_highlight(scale);
        }
        let backdrop_scale = Self::backdrop_scale(
            inputs.num(Number::BlurOpacity0) * inputs.num(Number::BlurRadius),
            self.dark,
            clear,
            scale,
        );
        Scene {
            canvas,
            scale,
            backdrop_scale,
            margin_width,
            smoothness: self.smoothness,
            elements,
            inputs,
            rim: Some(rim),
            tint,
            content_fill,
            ..Scene::default()
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Capture {
    pub origin_points: [f64; 2],
    pub width: i64,
    pub height: i64,
    pub texels_per_point: f64,
}

impl Capture {
    pub fn from_scene(scene: &Scene) -> Self {
        let u = scene.union_frame();
        let m = scene.margin_width;
        let s = scene.backdrop_scale * scene.scale;
        let snap = scene.options.capture_snap;
        let lo = |v: f64| match snap {
            Snap::None => v,
            Snap::Nearest => v.round(),
            Snap::Down(align) => (v / align).floor() * align,
        };
        let hi = |v: f64| match snap {
            Snap::Nearest => v.round(),
            _ => v.ceil(),
        };
        let x0 = lo((u[0] - m) * s);
        let y0 = lo((u[1] - m) * s);
        let x1 = hi((u[0] + u[2] + m) * s);
        let y1 = hi((u[1] + u[3] + m) * s);
        Self {
            origin_points: [x0 / s, y0 / s],
            width: ((x1 - x0).ceil() as i64).max(1),
            height: ((y1 - y0).ceil() as i64).max(1),
            texels_per_point: s,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Variant {
    pub c: bool,
    pub r: bool,
    pub e: bool,
}

impl Variant {
    pub fn name(self) -> &'static str {
        match (self.c, self.r, self.e) {
            (false, false, false) => "minimal",
            (true, false, false) => "c",
            (false, true, false) => "r",
            (false, false, true) => "e",
            (true, false, true) => "ce",
            (true, true, false) => "cr",
            (false, true, true) => "re",
            (true, true, true) => "all",
        }
    }
}

pub const IDENTITY_COLOR: [[f64; 5]; 3] = [
    [1.0, 0.0, 0.0, 0.0, 0.0],
    [0.0, 1.0, 0.0, 0.0, 0.0],
    [0.0, 0.0, 1.0, 0.0, 0.0],
];
pub const LUMA: [f64; 3] = [0.2126, 0.7152, 0.0722];
const ALPHA_ROW: [f64; 5] = [0.0, 0.0, 0.0, 1.0, 0.0];
const RGB_TO_YCC: [[f64; 5]; 4] = [
    [0.2126, 0.7152, 0.0722, 0.0, 0.0],
    [-0.1146, -0.3854, 0.5, 0.0, 0.5],
    [0.5, -0.4542, -0.0458, 0.0, 0.5],
    ALPHA_ROW,
];
const YCC_TO_RGB: [[f64; 5]; 4] = [
    [1.0, 0.0, 1.5748, 0.0, -0.7874],
    [1.0, -0.187324, -0.468124, 0.0, 0.327724],
    [1.0, 1.8556, 0.0, 0.0, -0.9278],
    ALPHA_ROW,
];

fn matrix_after(rows: [[f64; 5]; 4], other: [[f64; 5]; 4]) -> [[f64; 5]; 4] {
    other.map(|row| {
        let mut out = [0.0; 5];
        for (weight, source) in row.into_iter().zip(rows) {
            for (target, part) in out.iter_mut().zip(source) {
                *target += weight * part;
            }
        }
        out[4] += row[4];
        out
    })
}

pub fn ycc_composite(
    white: f64,
    black: f64,
    saturation: f64,
    fill: Option<[f64; 4]>,
) -> [[f64; 5]; 3] {
    let levels = [
        [white - black, 0.0, 0.0, 0.0, black],
        IDENTITY_COLOR[1],
        IDENTITY_COLOR[2],
        ALPHA_ROW,
    ];
    let grey = 0.5 - 0.5 * saturation;
    let sat = [
        IDENTITY_COLOR[0],
        [0.0, saturation, 0.0, 0.0, grey],
        [0.0, 0.0, saturation, 0.0, grey],
        ALPHA_ROW,
    ];
    let [mut first, mut second, mut third, _] = matrix_after(
        matrix_after(matrix_after(RGB_TO_YCC, levels), sat),
        YCC_TO_RGB,
    );
    if let Some([r, g, b, a]) = fill {
        for (row, color) in [(&mut first, r), (&mut second, g), (&mut third, b)] {
            for part in row.iter_mut() {
                *part *= 1.0 - a;
            }
            row[4] += color * a;
        }
    }
    [first, second, third]
}

pub fn shadow_vibrancy_contribution(i: &Inputs) -> f64 {
    use Number::*;
    if i.num(ShadowOpacity) <= 0.0 {
        0.0
    } else {
        i.num(ShadowVibrancyContribution)
    }
}

pub fn blur_fill_opacities(i: &Inputs) -> [f64; 3] {
    use Number::*;
    let mut l = clamp01(i.num(BlurFillLightenOpacity));
    let mut d = clamp01(i.num(BlurFillDarkenOpacity));
    let sum = l + d;
    if sum > 1.0 {
        l /= sum;
        d /= sum;
    }
    [l, d, clamp01(i.num(BlurFillNormalOpacity))]
}

pub fn flags(i: &Inputs) -> Variant {
    use Number::*;
    let ops = [BlurOpacity0, BlurOpacity1, BlurOpacity2, BlurOpacity3].map(|key| i.num(key));
    Variant {
        e: i.num(BleedOpacity) != 0.0
            || i.num(AberrationAmount) != 0.0
            || shadow_vibrancy_contribution(i) != 0.0,
        r: i.num(InnerRefractionAmount) != 0.0
            || i.num(OuterRefractionAmount) != 0.0
            || (i.num(BlurRadius) != 0.0 && ops != [ops[0]; 4]),
        c: i.num(RingShadowOpacity) != 0.0
            || blur_fill_opacities(i).iter().any(|&x| x > 0.0)
            || i.num(KeyFillHighlightHeight) != 0.0,
    }
}

pub fn hdr_factor(i: &Inputs, headroom: f64) -> f64 {
    let mh = i.num(Number::MaxHeadroom);
    if mh <= 1.0000001 || mh.is_nan() {
        return 1.0;
    }
    let h = min(headroom, mh);
    (if h < 1.0 { 0.0 } else { h - 1.0 }) / (mh - 1.0)
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SdfArgs {
    pub arg: [f32; 4],
    pub tr: [f32; 4],
    pub arg2: [f32; 4],
}

pub fn sdf_args(e: Element) -> SdfArgs {
    let hw = e.frame[2] / 2.0;
    let hh = e.frame[3] / 2.0;
    let r = min(max(0.01, e.corner_radius), min(hw, hh));
    let rr = if e.continuous { -r } else { r };
    let sm = |h| {
        if rr < 0.0 {
            clamp01((-1.528665 - h / rr) * -1.8915572)
        } else {
            1.0
        }
    };
    SdfArgs {
        arg: [hw as f32, hh as f32, 4.0, e.gradient_ovalization as f32],
        tr: [1.0, 0.0, 0.0, 1.0],
        arg2: [sm(hw) as f32, sm(hh) as f32, r as f32, 0.0],
    }
}

pub fn shadow_fill_alpha(i: &Inputs, hdr: f64) -> f64 {
    let alpha = i.shadow_fill.map_or(0.0, |color| color[3]);
    let sdr = i.num(Number::SdrShadowOpacity);
    if sdr > 0.0 {
        alpha + sdr * (1.0 - hdr)
    } else {
        alpha
    }
}

fn gamma_clamp(value: f64, gamma: f64) -> f64 {
    if value > 0.0 {
        value.powf(1.0 / gamma)
    } else {
        0.0
    }
}

pub fn pack(scene: &Scene, capture: Capture) -> Option<[f32; uniforms::COUNT]> {
    use Number::*;
    use uniforms as u;
    let first = *scene.elements.first()?;
    let i = &scene.inputs;
    let mut values = [0.0; u::COUNT];
    let s = capture.texels_per_point;
    let k = s * 1.6;
    let hdr = hdr_factor(i, scene.options.headroom);
    let n = |key| i.num(key);
    let svc = shadow_vibrancy_contribution(i);
    let bleed_blur = if n(BleedOpacity) > 0.0 {
        0.5 * n(BleedBlurRadius)
    } else {
        0.0
    };
    let shadow_blur = if n(ShadowOpacity) * svc > 0.0 {
        0.5 * n(ShadowBlurRadius)
    } else {
        0.0
    };
    let shade = shadow_fill_alpha(i, hdr);
    let mut shadow = i.shadow_fill.unwrap_or([0.0; 4]);
    shadow[3] = shade;
    for (base, matrix) in [
        (
            u::FACE_CM0,
            ycc_composite(
                n(FaceColorMatrixWhite),
                n(FaceColorMatrixBlack),
                n(FaceColorMatrixSaturation),
                i.face_fill,
            ),
        ),
        (
            u::BLEED_CM0,
            ycc_composite(
                n(BleedColorMatrixWhite),
                n(BleedColorMatrixBlack),
                n(BleedColorMatrixSaturation),
                i.bleed_fill,
            ),
        ),
        (
            u::SHADOW_CM0,
            ycc_composite(
                n(ShadowColorMatrixWhite),
                n(ShadowColorMatrixBlack),
                n(ShadowColorMatrixSaturation),
                Some(shadow),
            ),
        ),
    ] {
        for (row, [r, g, b, _, bias]) in matrix.into_iter().enumerate() {
            values[base + row * 4..base + row * 4 + 4].copy_from_slice(&[
                r as f32,
                g as f32,
                b as f32,
                bias as f32,
            ]);
        }
    }
    let [sx, sy] = i.shadow_offset.unwrap_or([0.0, 10.0]);
    let [l, d, f] = blur_fill_opacities(i);
    let fill = l > 0.0 || d > 0.0 || f > 0.0;
    let darken = n(BleedDarkenBlend) != 0.0;
    let g0 = n(SdrGradientDistance0);
    let g1 = n(SdrGradientDistance1);
    let th = n(KeyFillHighlightAngle);
    let spread = n(KeyFillHighlightSpreadSDR)
        + (n(KeyFillHighlightSpread) - n(KeyFillHighlightSpreadSDR)) * hdr;
    let amt = n(KeyFillHighlightAmount);
    let eo = n(KeyFillHighlightEffectOffset);
    let bias = n(KeyFillHighlightColorBias);
    let phi = n(AberrationAngle);
    let max_luma = n(FaceColorMatrixMaxLumaSDR)
        + (n(FaceColorMatrixMaxLuma) - n(FaceColorMatrixMaxLumaSDR)) * hdr;
    let fl = flags(i);
    let count = scene.elements.len().min(u::MAX_ELEMENTS);
    for (offset, val) in [
        (u::DISPLACEMENT_MAT, s / capture.width as f64),
        (u::DISPLACEMENT_MAT + 3, s / capture.height as f64),
        (u::INNER_REFRACTION_AMOUNT, n(InnerRefractionAmount)),
        (
            u::INNER_REFRACTION_INV_HEIGHT,
            1.0 / n(InnerRefractionHeight),
        ),
        (u::OUTER_REFRACTION_AMOUNT, n(OuterRefractionAmount)),
        (
            u::OUTER_REFRACTION_INV_HEIGHT,
            1.0 / n(OuterRefractionHeight),
        ),
        (u::REFRACTION_THRESHOLD0, n(RefractionDistance0)),
        (u::REFRACTION_THRESHOLD1, n(RefractionDistance1)),
        (u::BLUR_RADIUS, n(BlurRadius) * k),
        (u::EDGE_BLEED_BLUR_RADIUS, bleed_blur * k),
        (u::EDGE_BLEED_AMOUNT, n(BleedAmount)),
        (u::EDGE_BLEED_INV_HEIGHT, 1.0 / n(BleedHeight)),
        (u::SHADOW_AMOUNT, n(ShadowAmount)),
        (u::SHADOW_INV_HEIGHT, 1.0 / n(ShadowHeight)),
        (u::SHADOW_OFFSET, -sx),
        (u::SHADOW_OFFSET + 1, -sy),
        (u::SHADOW_BLUR_RADIUS, shadow_blur * k),
        (u::SHADOW_INV_RADIUS, 1.0 / n(ShadowRadius)),
        (u::SHADOW_CONTRIBUTION, svc),
        (u::SHADOW_FACE_OPACITY, shade),
        (u::BLUR_ALPHA0, n(BlurOpacity0)),
        (u::BLUR_ALPHA0 + 1, n(BlurOpacity0) - n(BlurOpacity1)),
        (u::BLUR_ALPHA0 + 2, n(BlurOpacity1) - n(BlurOpacity2)),
        (u::BLUR_ALPHA0 + 3, n(BlurOpacity2) - n(BlurOpacity3)),
        (u::BLUR_DIST0, n(BlurDistance0)),
        (u::BLUR_DIST0 + 1, n(BlurDistance1)),
        (u::BLUR_DIST0 + 2, n(BlurDistance2)),
        (u::BLUR_DIST0 + 3, n(BlurDistance3)),
        (u::EDGE_BLEED_DIST0, n(BleedDistance0)),
        (u::EDGE_BLEED_DIST1, n(BleedDistance1)),
        (u::EDGE_BLEED_OPACITY, clamp01(n(BleedOpacity))),
        (u::FACE_OPACITY, clamp01(n(FaceOpacity))),
        (u::BLEED_DARKEN, if darken { 1.0 } else { -1.0 }),
        (u::BLEED_DARKEN + 1, f64::from(!darken)),
        (u::SHADOW_DIST_OFFSET, n(ShadowDistanceOffset)),
        (u::SHADOW_OPACITY, clamp01(n(ShadowOpacity))),
        (u::REFRACTION_OPACITY, n(RefractionOpacity)),
        (
            u::HOLDING_TONE_OPACITY,
            if n(SdrHoldingToneEnabled) != 0.0 {
                1.0 - hdr
            } else {
                0.0
            },
        ),
        (u::SDR_SHADOW_DIST0, g0),
        (
            u::SDR_SHADOW_INV,
            if (g1 - g0).abs() < 1e-4 {
                10000.0
            } else {
                1.0 / (g1 - g0)
            },
        ),
        (u::RING_SHADOW_OFFSET + 1, -n(RingShadowOffset)),
        (u::RING_SHADOW_STROKE_WIDTH, n(RingShadowStrokeWidth)),
        (u::RING_SHADOW_RADIUS, n(RingShadowBlurRadius)),
        (u::RING_SHADOW_OPACITY, clamp01(n(RingShadowOpacity))),
        (u::RING_SHADOW_MASK, n(RingShadowMask)),
        (u::KEY_FILL_HIGHLIGHT_DIR, th.sin()),
        (u::KEY_FILL_HIGHLIGHT_DIR + 1, -th.cos()),
        (u::KEY_FILL_HIGHLIGHT_HEIGHT, n(KeyFillHighlightHeight)),
        (u::KEY_FILL_HIGHLIGHT_SPREAD, spread.cos()),
        (
            u::KEY_FILL_HIGHLIGHT_AMOUNT,
            if amt != 0.0 { 1.0 / amt - 2.0 } else { 0.0 },
        ),
        (u::KEY_FILL_HIGHLIGHT_EFFECT_OFFSET, eo),
        (u::KEY_FILL_HIGHLIGHT_COLOR_BIAS, bias),
        (
            u::BLUR_FILL_BLUR_RADIUS,
            if fill { n(BlurFillBlurRadius) * k } else { 0.0 },
        ),
        (u::BLUR_FILL_LIGHTEN_OPACITY, l),
        (u::BLUR_FILL_DARKEN_OPACITY, d),
        (u::BLUR_FILL_NORMAL_OPACITY, f),
        (u::ABERRATION_AMOUNT, n(AberrationAmount)),
        (u::ABERRATION_DIR, phi.cos()),
        (u::ABERRATION_DIR + 1, phi.sin()),
        (u::INV_ABERRATION_HEIGHT, 1.0 / n(AberrationHeight)),
        (u::ABERRATION_OFFSET, n(AberrationOffset)),
        (u::SDR_WHITE_VALUE, n(SdrHoldingToneWhite)),
        (
            u::CLAMP_LIMIT,
            gamma_clamp(n(Clamp), scene.options.target_gamma),
        ),
        (
            u::FACE_COLOR_MATRIX_MAX_LUMA_COMPLEMENT,
            1.0 - clamp01(max_luma),
        ),
        (u::PRESERVE_HUE, f64::from(n(ClampPreserveHue) != 0.0)),
        (u::BLUR_FILL_ENABLED, f64::from(fill)),
        (
            u::STROKE_MODE,
            f64::from(eo < 0.0 && (n(KeyFillHighlightHeight) + eo).abs() < 0.001),
        ),
        (u::HIGHLIGHT_EXTENSION, f64::from(eo < 0.0)),
        (u::WANTS_HIGHLIGHT_BIAS_CORRECTION, f64::from(bias != 0.0)),
        (u::FLAG_C, f64::from(fl.c)),
        (u::FLAG_R, f64::from(fl.r)),
        (u::FLAG_E, f64::from(fl.e)),
        (u::EDR_SCALE, 1.0),
        (u::SHAPE_CENTER, first.frame[0] + first.frame[2] / 2.0),
        (u::SHAPE_CENTER + 1, first.frame[1] + first.frame[3] / 2.0),
        (u::CAPTURE_ORIGIN, capture.origin_points[0]),
        (u::CAPTURE_ORIGIN + 1, capture.origin_points[1]),
        (u::POINTS_TO_TEXELS, s),
        (u::DEVICE_SCALE, scene.scale),
        (u::ELEMENT_COUNT, count as f64),
        (u::SMOOTHNESS, scene.smoothness),
        (u::CANVAS_SIZE, scene.canvas[0]),
        (u::CANVAS_SIZE + 1, scene.canvas[1]),
        (u::ORIGIN_PX, scene.origin_px[0]),
        (u::ORIGIN_PX + 1, scene.origin_px[1]),
    ] {
        values[offset] = val as f32;
    }
    let sdf = sdf_args(first);
    values[u::SDF_ARG..u::SDF_ARG + 4].copy_from_slice(&sdf.arg);
    values[u::SDF_ARG2..u::SDF_ARG2 + 4].copy_from_slice(&sdf.arg2);
    values[u::SDF_TR..u::SDF_TR + 4].copy_from_slice(&sdf.tr);
    if let Some(x) = scene.shape_transform
        && x[2] > 0.0
        && x[3] > 0.0
        && (x[2] != 1.0 || x[3] != 1.0)
    {
        values[u::SHAPE_XFORM..].copy_from_slice(&x.map(|p| p as f32));
    }
    for (index, &e) in scene.elements[..count].iter().enumerate() {
        let mut rest = e;
        let base = u::ELEMENTS + index * u::ELEMENT_STRIDE;
        if e.is_stretched() {
            rest.frame[2] /= e.stretch[0];
            rest.frame[3] /= e.stretch[1];
            values[base + 2..base + 4].copy_from_slice(&e.stretch.map(|p| p as f32));
        }
        values[base] = (e.frame[0] + e.frame[2] / 2.0) as f32;
        values[base + 1] = (e.frame[1] + e.frame[3] / 2.0) as f32;
        let a = sdf_args(rest);
        values[base + 4..base + 8].copy_from_slice(&a.arg);
        values[base + 8..base + 12].copy_from_slice(&a.arg2);
    }
    for val in &mut values[u::FACE_CM0..u::SHADOW_CM0 + 12] {
        *val = half_round(*val);
    }
    for val in &mut values[u::BLUR_ALPHA0..u::ABERRATION_DIR + 2] {
        *val = half_round(*val);
    }
    Some(values)
}

pub fn pack_tint(t: Tint, gamma: f64, offscreen8: bool) -> [f32; 36] {
    let mut v = [0.0; 36];
    v[..20].copy_from_slice(&t.matrix.map(|value| value as f32));
    v[20] = gamma_clamp(t.clamp, gamma) as f32;
    v[22..25].copy_from_slice(&t.distances.map(|x| x as f32));
    v[25..28].copy_from_slice(&t.alphas.map(|x| x as f32));
    v[28] = t.fill_offset as f32;
    v[29..33].copy_from_slice(&t.bezier.map(|x| x as f32));
    v[33] = f32::from(offscreen8);
    if offscreen8 {
        for value in &mut v[..=20] {
            *value = half_round(*value);
        }
    }
    v
}

pub fn pack_foreground(f: Foreground, scale: f64, width: i64, height: i64) -> [f32; 22] {
    let mut v = [0.0; 22];
    v[..18].copy_from_slice(
        &[
            scale / width as f64,
            0.0,
            0.0,
            scale / height as f64,
            f.refraction_amount,
            1.0 / f.refraction_height,
            f.refraction_offset,
            f.aberration_amount,
            1.0 / f.aberration_height,
            f.aberration_offset,
            f.aberration_angle.cos(),
            f.aberration_angle.sin(),
            f.edge_start,
            f.edge_end,
            clamp01(f.edge_opacity_start),
            clamp01(f.edge_opacity_end),
            f.refraction_angle.cos(),
            f.refraction_angle.sin(),
        ]
        .map(|x| x as f32),
    );
    v
}

pub fn pack_rim(r: Rim, effect_offset: f64, gamma: f64) -> [f32; 52] {
    let mut v = [0.0; 52];
    v[..20].copy_from_slice(&r.matrix.map(|value| value as f32));
    v[20] = gamma_clamp(r.clamp, gamma) as f32;
    v[22..42].copy_from_slice(
        &[
            r.key_height,
            r.key_spread.cos(),
            1.0 / r.key_amount - 2.0,
            r.key_angle.sin(),
            -r.key_angle.cos(),
            r.fill_height,
            r.fill_spread.cos(),
            1.0 / r.fill_amount - 2.0,
            r.fill_angle.sin(),
            -r.fill_angle.cos(),
            r.curvature,
            effect_offset,
            r.diffuse_height_scale * r.key_height,
            (r.diffuse_spread_scale * r.key_spread).cos(),
            1.0 / (r.diffuse_amount_scale * r.key_amount) - 2.0,
            r.diffuse_height_scale * r.fill_height,
            (r.diffuse_spread_scale * r.fill_spread).cos(),
            1.0 / (r.diffuse_amount_scale * r.fill_amount) - 2.0,
            1.0,
            0.0,
        ]
        .map(|x| x as f32),
    );
    for (base, [r, g, b, a]) in [(42, r.key_color), (46, r.fill_color)] {
        v[base..base + 4].copy_from_slice(&[r * a, g * a, b * a, a].map(|x| x as f32));
    }
    v[50] = r.opacity as f32;
    v
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PyramidPlan {
    pub c: f64,
    pub cpx: f64,
    pub downsample_capture: bool,
    pub y_up: bool,
    pub window_texels: [i64; 2],
    pub cap_origin: [i64; 2],
    pub cap_size: [i64; 2],
    pub l0_origin: [i64; 2],
    pub dst0: [i64; 2],
    pub no_base_mip: bool,
    pub mips: i64,
    pub n_top: i64,
    pub radius_l0: f64,
    pub apron: f64,
    pub grid: i64,
    pub capture_half: bool,
    pub extent: [f64; 2],
}

impl PyramidPlan {
    pub fn skips_pyramid(self) -> bool {
        self.radius_l0 <= 0.0
    }
    pub fn pyramid_bounds(self) -> [i64; 2] {
        self.extent
            .map(|x| (((x / self.grid as f64 - 1e-6).ceil()) as i64).saturating_mul(self.grid))
    }
    pub fn lossy_bounds([x, y]: [i64; 2]) -> bool {
        x % 16 == 0 && y % 4 == 0
    }
    pub fn capture_lossy_by_rule(self) -> bool {
        !self.capture_half && Self::lossy_bounds(self.cap_size)
    }
    pub fn pyramid_lossy_by_rule(self) -> bool {
        let bounds = self.pyramid_bounds();
        Self::lossy_bounds(if self.no_base_mip {
            bounds.map(|x| x / 2)
        } else {
            bounds
        })
    }
    pub fn tex_coord_base(self) -> [i64; 2] {
        std::array::from_fn(|axis| self.l0_origin[axis].saturating_sub(self.cap_origin[axis]))
    }
    fn canvas_origin(self, [x, y]: [i64; 2], height: i64) -> [i64; 2] {
        [
            x,
            if self.y_up {
                self.window_texels[1]
                    .saturating_sub(y)
                    .saturating_sub(height)
            } else {
                y
            },
        ]
    }
    pub fn cap_origin_canvas(self) -> [i64; 2] {
        self.canvas_origin(self.cap_origin, self.cap_size[1])
    }
    pub fn l0_origin_canvas(self) -> [i64; 2] {
        self.canvas_origin(self.l0_origin, self.dst0[1])
    }
    pub fn stored_size(self) -> [i64; 2] {
        if self.no_base_mip {
            self.dst0.map(|x| x / 2)
        } else {
            self.dst0
        }
    }
    pub fn geometry(self) -> Capture {
        let (origin, [width, height], scale) = if self.skips_pyramid() {
            (self.cap_origin_canvas(), self.cap_size, self.c)
        } else {
            (
                self.l0_origin_canvas(),
                self.stored_size(),
                if self.no_base_mip {
                    self.c / 2.0
                } else {
                    self.c
                },
            )
        };
        Capture {
            origin_points: origin.map(|x| x as f64 / self.c),
            width,
            height,
            texels_per_point: scale,
        }
    }
    pub fn max_blur_radius_points(i: &Inputs) -> f64 {
        use Number::*;
        let mut r = i.num(BlurRadius);
        if i.num(BleedOpacity) > 0.0 {
            r = max(r, 0.5 * i.num(BleedBlurRadius));
        }
        if i.num(ShadowOpacity) * shadow_vibrancy_contribution(i) > 0.0 {
            r = max(r, 0.5 * i.num(ShadowBlurRadius));
        }
        if blur_fill_opacities(i).iter().any(|&x| x > 0.0) {
            r = max(r, i.num(BlurFillBlurRadius));
        }
        max(0.0, r)
    }
    pub fn new(scene: &Scene) -> Self {
        use Number::*;
        let opts = scene.options;
        let i = &scene.inputs;
        let c = scene.scale * scene.backdrop_scale;
        let cpx = 1.0 / scene.backdrop_scale;
        let downsample_capture = cpx > 2.0 + 1e-9;
        let eps = 1e-6;
        let y_up = opts.pyramid_y_up;
        let mut u = scene.union_frame();
        if opts.pyramid_covers_stretch
            && let Some([x, y, sx, sy]) = scene.shape_transform
            && sx > 0.0
            && sy > 0.0
        {
            u = [
                x + (u[0] - x) * sx,
                y + (u[1] - y) * sy,
                u[2] * sx,
                u[3] * sy,
            ];
        }
        if y_up {
            u[1] = scene.canvas[1] - u[1] - u[3];
        }
        let margin = scene.margin_width + opts.pyramid_extra_outset;
        let spans: [(i64, i64, i64); 2] = std::array::from_fn(|axis| {
            let window = (scene.canvas[axis] * c + eps).floor() as i64;
            let low = (((u[axis] - margin - opts.pyramid_reach) * c - eps).ceil() as i64).max(0);
            let high = (((u[axis] + u[axis + 2] + margin + opts.pyramid_reach) * c + eps).floor()
                as i64)
                .min(window);
            (window, low, high)
        });
        let interior = min(
            min(i.num(BlurOpacity0), i.num(BlurOpacity1)),
            min(i.num(BlurOpacity2), i.num(BlurOpacity3)),
        );
        let shadow_vibrancy = i.num(ShadowOpacity) * shadow_vibrancy_contribution(i) > 0.0;
        let no_base_mip = if opts.pyramid_no_base_mip >= 0 {
            opts.pyramid_no_base_mip == 1
        } else {
            !shadow_vibrancy && 1.6 * c * i.num(BlurRadius) * interior >= 2.0
        };
        let capture_half = match opts.pyramid_capture_format {
            CaptureFormat::Byte => false,
            CaptureFormat::Half => true,
            CaptureFormat::Auto => {
                downsample_capture && !no_base_mip && i.num(MaxHeadroom) < 9999.0
            }
        };
        let radius_l0 = 1.6 * c * Self::max_blur_radius_points(i);
        let n_top = if radius_l0 > 2.0 {
            (((radius_l0.log2() - 1e-9).ceil()) as i64).max(1)
        } else {
            1
        };
        let mips = n_top.saturating_add(1 - i64::from(no_base_mip)).max(1);
        let grid = ((min(2.0f64.powf(n_top as f64 + 1.0), 64.0)
            / 2.0f64.powf((cpx.log2() + 1e-9).floor()))
        .round() as i64)
            .max(1);
        let apron = opts.pyramid_apron_k * radius_l0;
        let q = if no_base_mip { 128 } else { 64 };
        let levels = spans.map(|(_, low, high)| {
            let origin =
                (((low as f64 - apron) / grid as f64 + eps).floor() as i64).saturating_mul(grid);
            let extent = high as f64 + apron - origin as f64;
            (
                origin,
                extent,
                ((extent / q as f64 - eps).ceil() as i64)
                    .saturating_mul(q)
                    .max(q),
            )
        });
        Self {
            c,
            cpx,
            downsample_capture,
            y_up,
            window_texels: spans.map(|span| span.0),
            cap_origin: spans.map(|span| span.1),
            cap_size: spans.map(|(_, low, high)| high.saturating_sub(low).max(1)),
            l0_origin: levels.map(|level| level.0),
            dst0: levels.map(|level| level.2),
            no_base_mip,
            mips,
            n_top,
            radius_l0,
            apron,
            grid,
            capture_half,
            extent: levels.map(|level| level.1),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scene(recipe: Recipe, scale: f64, side: f64) -> Scene {
        recipe.scene(
            [400.0, 300.0],
            scale,
            &[([100.0, 75.0, 200.0, side], 12.0)],
            1.0,
        )
    }

    #[test]
    fn half_rounding_matches_binary16() {
        for (value, expected) in [
            (1.0, 1.0),
            (0.1, 0.099_975_586),
            (-0.3, -0.300_048_83),
            (2049.0, 2048.0),
            (2051.0, 2052.0),
            (65504.0, 65504.0),
            (65519.0, 65504.0),
            (65520.0, f32::INFINITY),
            (1e-8, 0.0),
            (3e-8, f32::from_bits(0x3380_0000)),
            (1e-5, f32::from_bits(0x3728_0000)),
            (-0.0, -0.0),
        ] {
            assert_eq!(half_round(value).to_bits(), expected.to_bits());
        }
    }

    #[test]
    fn recipe_saturates_size_ramps_and_keeps_subdued_rules() {
        use Number::*;
        let recipe = Recipe::default();
        let input = recipe.inputs(150.0, 2.0);
        assert_eq!(input.num(BleedOpacity), 0.5 * 86.0 / 96.0);
        assert_eq!(input.num(BleedAmount), 52.5);
        assert_eq!(input.num(InnerRefractionAmount), -60.0);
        assert_eq!(recipe.inputs(400.0, 2.0).num(ShadowRadius), 24.0);
        assert_eq!(recipe.inputs(40.0, 2.0).num(BlurOpacity0), 0.0);
        let regular = scene(recipe, 2.0, 150.0);
        assert_eq!(regular.margin_width, 52.5);
        assert_eq!(regular.backdrop_scale, 0.5);
        let quiet = scene(
            Recipe {
                subdued: true,
                ..recipe
            },
            2.0,
            150.0,
        );
        assert_eq!(quiet.margin_width, 16.0);
        assert_eq!(quiet.rim.map(|rim| rim.opacity), Some(0.0));
        assert_eq!(quiet.backdrop_scale, 0.25);
    }

    #[test]
    fn backdrop_scale_switches_at_recipe_boundaries() {
        for (dark, key_window, last, first) in [
            (false, true, 152.125, 152.141),
            (true, true, 156.734, 156.75),
            (false, false, 144.265, 144.282),
            (true, false, 153.484, 153.5),
        ] {
            let recipe = Recipe {
                dark,
                key_window,
                ..Recipe::default()
            };
            assert_eq!(scene(recipe, 2.0, last).backdrop_scale, 0.5);
            assert_eq!(scene(recipe, 2.0, first).backdrop_scale, 0.25);
            assert_eq!(scene(recipe, 3.0, last).backdrop_scale, 1.0 / 3.0);
            assert_eq!(scene(recipe, 3.0, first).backdrop_scale, 0.25);
        }
    }

    #[test]
    fn pyramid_geometry_and_uniforms_match_reference_scene() {
        let scene = scene(Recipe::default(), 2.0, 150.0);
        let plan = PyramidPlan::new(&scene);
        assert_eq!(plan.c, 1.0);
        assert_eq!(plan.cap_origin, [46, 21]);
        assert_eq!(plan.cap_size, [308, 258]);
        assert!(plan.no_base_mip);
        assert_eq!(plan.stored_size().map(|x| x % 64), [0; 2]);
        assert_eq!(plan.geometry().texels_per_point, 0.5);
        assert_eq!(flags(&scene.inputs).name(), "all");
        let uniforms = pack(&scene, plan.geometry()).expect("непустая сцена");
        assert_eq!(uniforms[uniforms::ELEMENT_COUNT], 1.0);
        assert_eq!(
            &uniforms[uniforms::ELEMENTS..uniforms::ELEMENTS + 2],
            &[200.0, 150.0]
        );
        let colors = &uniforms[uniforms::FACE_CM0..uniforms::SHADOW_CM0 + 12];
        assert!(colors.iter().all(|&x| x == half_round(x)));
    }

    #[test]
    fn clear_recipe_and_tint_follow_display_scale() {
        use Number::*;
        let clear = Recipe {
            style: Style::Clear,
            tint: Some(Recipe::system_blue_tint(false, 1.0)),
            ..Recipe::default()
        };
        let small = clear.inputs(40.0, 2.0);
        assert_eq!(small.num(InnerRefractionAmount), -26.0);
        assert_eq!(small.num(OuterRefractionAmount), 8.0);
        assert_eq!(small.num(ShadowHeight), 16.0);
        let quiet = Recipe {
            dark: true,
            key_window: false,
            ..clear
        }
        .inputs(120.0, 2.0);
        assert_eq!(quiet.num(BlurRadius), 10.0);
        assert_eq!(quiet.num(BlurOpacity2), 1.0);
        assert_eq!(quiet.face_fill, Some([1.0, 1.0, 1.0, 0.05]));
        for (display, edge) in [(1.0, 1.0), (2.0, 0.5), (3.0, 1.6 / 3.0)] {
            let scene = scene(clear, display, 60.0);
            assert_eq!(scene.tint.map(|tint| tint.fill_offset), Some(-edge));
            assert_eq!(scene.margin_width, edge);
        }
    }

    #[test]
    fn pyramid_compression_uses_stored_bounds() {
        let small = Recipe {
            dark: true,
            key_window: false,
            ..Recipe::default()
        }
        .scene([340.0; 2], 2.0, &[([93.5, 93.5, 153.0, 153.0], 24.0)], 1.0);
        let plan = PyramidPlan::new(&small);
        assert!(plan.no_base_mip);
        assert_eq!(plan.pyramid_bounds(), [208; 2]);
        assert!(!plan.pyramid_lossy_by_rule());
        let large = Recipe::default().scene(
            [1080.0; 2],
            2.0,
            &[([240.0, 240.0, 600.0, 600.0], 24.0)],
            1.0,
        );
        let plan = PyramidPlan::new(&large);
        assert_eq!(plan.c, 0.5);
        assert_eq!(plan.stored_size(), [768; 2]);
        assert_eq!(plan.mips, 7);
        assert!(!plan.capture_half);
    }

    #[test]
    fn dense_capture_snaps_to_power_of_two_grid() {
        let scene = scene(Recipe::default(), 3.0, 150.0);
        let plan = PyramidPlan::new(&scene);
        assert_eq!(plan.c, 1.0);
        assert_eq!(plan.grid, 32);
        assert_eq!(plan.tex_coord_base(), [-78, -85]);
        assert_eq!(scene.inputs.num(Number::KeyFillHighlightHeight), 1.6 / 3.0);
    }
}
