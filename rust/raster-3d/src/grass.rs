#![forbid(unsafe_code)]

use std::ops::Range;

pub const GLYPH_WIDTH: usize = 40;
pub const GLYPH_HEIGHT: usize = 64;
pub const GLYPH_TEXELS: usize = 3411;
pub const SPAN_ROWS: usize = 32;
pub use crate::lane::{BAND_HEIGHT, SAMPLES_X, SAMPLES_Y};
pub const CARD_NORMAL: [f32; 4] = [0.0, 1.0, 0.0, 0.0];

const MIPS: [(usize, usize, usize); 7] = [
    (40, 64, 0),
    (20, 32, 2560),
    (10, 16, 3200),
    (5, 8, 3360),
    (2, 4, 3400),
    (1, 2, 3408),
    (1, 1, 3410),
];
const EMPTY_SPAN: [f32; 2] = [f32::INFINITY, f32::NEG_INFINITY];
const CLOCK_WRAP: f64 = 4096.0;

fn add<const N: usize>(a: [f32; N], b: [f32; N]) -> [f32; N] {
    std::array::from_fn(|index| a[index] + b[index])
}

fn sub<const N: usize>(a: [f32; N], b: [f32; N]) -> [f32; N] {
    std::array::from_fn(|index| a[index] - b[index])
}

fn scale<const N: usize>(a: [f32; N], factor: f32) -> [f32; N] {
    a.map(|value| value * factor)
}

fn dot(a: [f32; 3], b: [f32; 3]) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn cross(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

fn normalized(vector: [f32; 3]) -> [f32; 3] {
    let length = dot(vector, vector).sqrt();
    vector.map(|value| value / length)
}

fn transform(columns: [[f32; 4]; 4], v: [f32; 4]) -> [f32; 4] {
    std::array::from_fn(|i| {
        columns[0][i] * v[0] + columns[1][i] * v[1] + columns[2][i] * v[2] + columns[3][i] * v[3]
    })
}

fn xyz(v: [f32; 4]) -> [f32; 3] {
    [v[0], v[1], v[2]]
}

fn xyzw(v: [f32; 3], w: f32) -> [f32; 4] {
    [v[0], v[1], v[2], w]
}

fn inverse(a: [f32; 3], b: [f32; 3], c: [f32; 3]) -> [[f32; 3]; 3] {
    let first = cross(b, c);
    let second = cross(c, a);
    let third = cross(a, b);
    let determinant = dot(a, first);
    let factor = if determinant.abs() > 1e-12 {
        1.0 / determinant
    } else {
        0.0
    };
    std::array::from_fn(|i| [first[i] * factor, second[i] * factor, third[i] * factor])
}

#[derive(Clone, Copy)]
pub struct Glyph<'a> {
    texels: &'a [u32; GLYPH_TEXELS],
}

impl<'a> Glyph<'a> {
    pub fn new(texels: &'a [u32; GLYPH_TEXELS]) -> Self {
        Self { texels }
    }

    fn sample(&self, level: usize, uv: [f32; 2]) -> f32 {
        let (width, height, start) = MIPS[level];
        let x = (uv[0] * width as f32 - 0.5).clamp(0.0, (width - 1) as f32);
        let y = (uv[1] * height as f32 - 0.5).clamp(0.0, (height - 1) as f32);
        let (left, top) = (x as usize, y as usize);
        let (dx, dy) = (x - left as f32, y - top as f32);
        let [tl, tr, bl, br] = self.texels[start + top * width + left]
            .to_le_bytes()
            .map(f32::from);
        let upper = tl * (1.0 - dx) + tr * dx;
        let lower = bl * (1.0 - dx) + br * dx;
        (upper * (1.0 - dy) + lower * dy) / 255.0
    }

    pub fn ink(&self, uv: [f32; 2], dx: [f32; 2], dy: [f32; 2]) -> f32 {
        let across = texel_length_squared(dx);
        let down = texel_length_squared(dy);
        if !uv.into_iter().all(f32::is_finite) || !across.is_finite() || !down.is_finite() {
            return 0.0;
        }
        let texel = across.max(down).sqrt();
        let minor = across.min(down).sqrt().max(1.0);
        let taps = (((texel / minor).min(4.0) + 0.5) as usize).max(1);
        let lod = minor.max(texel / taps as f32).log2().min(6.0);
        let level = lod as usize;
        let mix = lod - level as f32;
        let axis = if across > down { dx } else { dy };
        let mut sum = 0.0;
        for tap in 0..taps {
            let point = add(uv, scale(axis, (tap as f32 + 0.5) / taps as f32 - 0.5));
            sum += self.blended(level, mix, point);
        }
        let alpha = sum / taps as f32;
        let sharp = ((alpha - 0.45) * 1.6 / texel.clamp(0.04, 1.0) + 0.5).clamp(0.0, 1.0);
        sharp + ((alpha * 1.25).min(1.0) - sharp) * (texel - 1.5).clamp(0.0, 1.0)
    }

    fn blended(&self, level: usize, mix: f32, uv: [f32; 2]) -> f32 {
        let alpha = self.sample(level, uv);
        if mix > 0.0 {
            alpha + (self.sample(level + 1, uv) - alpha) * mix
        } else {
            alpha
        }
    }

    pub fn covers(&self, uv: [f32; 2], filter: GlyphFilter) -> bool {
        if !uv.into_iter().all(f32::is_finite) {
            return false;
        }
        let alpha = self.blended(filter.level, filter.mix, uv);
        let sharp = ((alpha - 0.45) * filter.sharpness + 0.5).clamp(0.0, 1.0);
        sharp + ((alpha * 1.25).min(1.0) - sharp) * filter.fade >= 0.4
    }
}

fn texel_length_squared(delta: [f32; 2]) -> f32 {
    let x = delta[0] * GLYPH_WIDTH as f32;
    let y = delta[1] * GLYPH_HEIGHT as f32;
    x * x + y * y
}

#[derive(Clone, Copy, Debug)]
pub struct GlyphFilter {
    level: usize,
    mix: f32,
    sharpness: f32,
    fade: f32,
}

impl GlyphFilter {
    pub fn new(dx: [f32; 2], dy: [f32; 2]) -> Self {
        let texel = texel_length_squared(dx)
            .sqrt()
            .max(texel_length_squared(dy).sqrt());
        let lod = texel.max(1.0).log2().min(6.0);
        let level = lod as usize;
        Self {
            level,
            mix: lod - level as f32,
            sharpness: 1.6 / texel.clamp(0.04, 1.0),
            fade: (texel - 1.5).clamp(0.0, 1.0),
        }
    }

    pub fn level(self) -> usize {
        self.level
    }
}

pub struct GrassSpans {
    spans: [[f32; 2]; SPAN_ROWS],
    pub share: f32,
}

impl GrassSpans {
    pub fn new(glyph: Glyph<'_>, level: usize) -> Option<Self> {
        if level >= MIPS.len() {
            return None;
        }
        let mut spans = [EMPTY_SPAN; SPAN_ROWS];
        for (offset, &(width, height, _)) in MIPS[level..].iter().take(2).enumerate() {
            let step = (1 << (level + offset)) as f32;
            for y in 0..height {
                let ink = |x: &usize| {
                    glyph.ink(
                        [
                            (*x as f32 + 0.5) / width as f32,
                            (y as f32 + 0.5) / height as f32,
                        ],
                        [step / GLYPH_WIDTH as f32, 0.0],
                        [0.0, step / GLYPH_HEIGHT as f32],
                    ) > 0.25
                };
                let Some(first) = (0..width).find(ink) else {
                    continue;
                };
                let last = (first..width).rfind(ink).unwrap_or(first);
                let from = if first == 0 {
                    f32::NEG_INFINITY
                } else {
                    (first as f32 - 0.51) / width as f32
                };
                let to = if last == width - 1 {
                    f32::INFINITY
                } else {
                    (last as f32 + 1.51) / width as f32
                };
                let top = Self::row((y as f32 - 0.51) / height as f32);
                let bottom = if y == height - 1 {
                    SPAN_ROWS - 1
                } else {
                    Self::row((y as f32 + 1.51) / height as f32)
                };
                for span in &mut spans[top..=bottom] {
                    *span = [span[0].min(from), span[1].max(to)];
                }
            }
        }
        let share = spans
            .iter()
            .map(|span| (span[1].min(1.0) - span[0].max(0.0)).max(0.0))
            .sum::<f32>()
            / SPAN_ROWS as f32;
        Some(Self { spans, share })
    }

    fn row(value: f32) -> usize {
        (value * SPAN_ROWS as f32).clamp(0.0, (SPAN_ROWS - 1) as f32) as usize
    }

    pub fn span(&self, from: f32, to: f32) -> [f32; 2] {
        self.spans[Self::row(from.min(to))..=Self::row(from.max(to))]
            .iter()
            .fold(EMPTY_SPAN, |total, span| {
                [total[0].min(span[0]), total[1].max(span[1])]
            })
    }
}

pub struct GrassRows {
    bounds: Range<usize>,
    slack: f32,
    base: [f32; 4],
    dx: [f32; 4],
    dy: [f32; 4],
    slope: [f32; 4],
    reach: [f32; 4],
}

impl GrassRows {
    pub fn new(
        bounds: Range<usize>,
        base: [f32; 4],
        dx: [f32; 4],
        dy: [f32; 4],
        size: [f32; 2],
    ) -> Self {
        let largest = add(
            add(base.map(f32::abs), scale(dx.map(f32::abs), size[0])),
            scale(dy.map(f32::abs), size[1]),
        );
        let slack = largest[0].max(largest[1]).max(largest[2]) * 4e-6;
        let slope = Self::edges(dx);
        let down = Self::edges(dy);
        let mut reach = [f32::NEG_INFINITY; 4];
        for (x, y) in SAMPLES_X.into_iter().zip(SAMPLES_Y) {
            reach = std::array::from_fn(|i| reach[i].max(slope[i] * x + down[i] * y));
        }
        Self {
            bounds,
            slack,
            base,
            dx,
            dy,
            slope,
            reach: reach.map(|value| value + slack),
        }
    }

    fn edges(v: [f32; 4]) -> [f32; 4] {
        [v[0], v[2] - v[0], v[1], v[2] - v[1]]
    }

    fn cut(mut range: [f32; 2], start: [f32; 4], slope: [f32; 4]) -> [f32; 2] {
        for (start, slope) in start.into_iter().zip(slope) {
            let edge = -start / slope;
            if slope > 0.0 {
                range[0] = range[0].max(edge - 1.0);
            }
            if slope < 0.0 {
                range[1] = range[1].min(edge + 2.0);
            }
        }
        range
    }

    pub fn columns(&self, y: usize, table: &GrassSpans) -> Range<usize> {
        let row = add(self.base, scale(self.dy, y as f32));
        let all = [self.bounds.start as f32, self.bounds.end as f32];
        let mut range = Self::cut(all, add(Self::edges(row), self.reach), self.slope);
        if range[0] >= range[1] {
            return 0..0;
        }
        let at = add(row, scale(add(self.dx, self.dy), 0.5));
        let a = add(at, scale(self.dx, range[0]));
        let b = add(at, scale(self.dx, range[1]));
        let near = a[2].min(b[2]);
        if near > self.slack && a[2].max(b[2]) < f32::INFINITY {
            let v = a[1] / a[2];
            let w = b[1] / b[2];
            let error = self.slack / near;
            let [left, right] = table.span(v.min(w) - error, v.max(w) + error);
            if left >= right {
                return 0..0;
            }
            let mut start = [1.0; 4];
            let mut slope = [0.0; 4];
            if left > f32::NEG_INFINITY {
                start[0] = at[0] - left * at[2] + self.slack;
                slope[0] = self.dx[0] - left * self.dx[2];
            }
            if right < f32::INFINITY {
                start[1] = right * at[2] - at[0] + self.slack;
                slope[1] = right * self.dx[2] - self.dx[0];
            }
            range = Self::cut(range, start, slope);
        }
        if range[0] >= range[1] {
            return 0..0;
        }
        (range[0] as usize).max(self.bounds.start)..(range[1] as usize).min(self.bounds.end)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct CardGeometry {
    pub origin: [f32; 3],
    pub across: [f32; 3],
    pub down: [f32; 3],
    pub tint: [f32; 4],
}

#[derive(Clone, Debug)]
pub struct ProjectedCard {
    pub geometry: CardGeometry,
    pub x: Range<usize>,
    pub y: Range<usize>,
    pub base: [f32; 4],
    pub dx: [f32; 4],
    pub dy: [f32; 4],
    pub filled: f32,
    pub filter: GlyphFilter,
    glyph_share: f32,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CardFragment {
    pub world: [f32; 4],
    pub base_color: [f32; 4],
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LaneFragment {
    pub shading: CardFragment,
    pub depths: [f32; 4],
    pub covered: [bool; 4],
}

impl ProjectedCard {
    pub fn new(
        geometry: CardGeometry,
        projection: [[f32; 4]; 4],
        half: [f32; 2],
        glyph_share: f32,
    ) -> Option<Self> {
        let size = scale(half, 2.0);
        if size
            .into_iter()
            .any(|axis| !axis.is_finite() || axis <= 0.0 || axis >= usize::MAX as f32)
            || !glyph_share.is_finite()
        {
            return None;
        }
        let a = transform(projection, xyzw(geometry.origin, 1.0));
        let u = transform(projection, xyzw(geometry.across, 0.0));
        let v = transform(projection, xyzw(geometry.down, 0.0));
        let b = add(a, u);
        let c = add(a, v);
        let d = add(b, v);
        if a[2].max(b[2]).max(c[2]).max(d[2]) < 0.0 {
            return None;
        }
        let mut low = [0.0_f32; 2];
        let mut high = size;
        let mut filled = 0.0;
        if a[3].min(b[3]).min(c[3]).min(d[3]) > 0.0 {
            let pixel = |p: [f32; 4]| {
                [
                    half[0] + p[0] / p[3] * half[0],
                    half[1] - p[1] / p[3] * half[1],
                ]
            };
            let [p, q, r, s] = [a, b, c, d].map(pixel);
            let least: [f32; 2] = std::array::from_fn(|i| p[i].min(q[i]).min(r[i].min(s[i])));
            let most: [f32; 2] = std::array::from_fn(|i| p[i].max(q[i]).max(r[i].max(s[i])));
            let extent = sub(most, least);
            let along = sub(q, p);
            let up = sub(r, p);
            filled = (along[0] * up[1] - along[1] * up[0]).abs() / (extent[0] * extent[1]);
            low = std::array::from_fn(|i| low[i].max(least[i]));
            high = std::array::from_fn(|i| high[i].min(most[i]));
        }
        if low[0] >= high[0] || low[1] >= high[1] {
            return None;
        }
        let screen = |p: [f32; 4]| [(p[0] + p[3]) * half[0], (p[3] - p[1]) * half[1], p[3]];
        let [x, y, start] = inverse(screen(u), screen(v), screen(a));
        let z = [u[2], v[2], a[2]];
        let (base, dx, dy) = (
            xyzw(start, dot(z, start)),
            xyzw(x, dot(z, x)),
            xyzw(y, dot(z, y)),
        );
        if x == [0.0; 3]
            || y == [0.0; 3]
            || [base, dx, dy].into_iter().flatten().any(|v| !v.is_finite())
        {
            return None;
        }
        let w = (a[3] + d[3]) * 0.5;
        let slope = |delta: [f32; 3]| {
            [
                (delta[0] - delta[2] * 0.5) * w * glyph_share,
                (delta[1] - delta[2] * 0.5) * w,
            ]
        };
        let filter = GlyphFilter::new(slope(x), slope(y));
        Some(Self {
            geometry,
            x: low[0] as usize..high[0].ceil() as usize,
            y: low[1] as usize..high[1].ceil() as usize,
            base,
            dx,
            dy,
            filled,
            filter,
            glyph_share,
        })
    }

    pub fn charge(&self, remaining: &mut usize) -> bool {
        let Some(cost) = self.x.len().checked_mul(self.y.len()) else {
            return false;
        };
        let Some(left) = remaining.checked_sub(cost) else {
            return false;
        };
        *remaining = left;
        true
    }

    pub fn bands(&self) -> Range<usize> {
        self.y.start / BAND_HEIGHT..(self.y.end.saturating_sub(1) / BAND_HEIGHT + 1)
    }

    pub fn narrow_rows(
        &self,
        narrow: usize,
        spans: &GrassSpans,
        size: [f32; 2],
    ) -> Option<GrassRows> {
        let width = self.x.len();
        (width > narrow
            && self.glyph_share == 1.0
            && width as f32 * (1.0 - self.filled * spans.share) > 6.0)
            .then(|| GrassRows::new(self.x.clone(), self.base, self.dx, self.dy, size))
    }

    fn fragment(&self, center: [f32; 4], glyph: Glyph<'_>) -> Option<CardFragment> {
        let uv = [center[0] / center[2], center[1] / center[2]];
        if !glyph.covers([0.5 + (uv[0] - 0.5) * self.glyph_share, uv[1]], self.filter) {
            return None;
        }
        let world = add(
            add(self.geometry.origin, scale(self.geometry.across, uv[0])),
            scale(self.geometry.down, uv[1]),
        );
        let base_color = scale(self.geometry.tint, 0.7 + (1.0 - uv[1]) * 0.4);
        Some(CardFragment {
            world: xyzw(world, 0.0),
            base_color,
        })
    }

    pub fn row(&self, y: usize) -> [f32; 4] {
        add(self.base, scale(self.dy, y as f32))
    }

    pub fn ascii_fragment(
        &self,
        row: [f32; 4],
        x: usize,
        depth: f32,
        glyph: Glyph<'_>,
    ) -> Option<(f32, CardFragment)> {
        let center = add(
            add(row, scale(self.dx, x as f32)),
            scale(add(self.dx, self.dy), 0.5),
        );
        if center[3] >= 0.0 && center[3] < depth && inside(center[0], center[1], center[2]) {
            self.fragment(center, glyph)
                .map(|fragment| (center[3], fragment))
        } else {
            None
        }
    }

    pub fn lanes(&self) -> CardLanes {
        CardLanes {
            delta: std::array::from_fn(|i| {
                add(scale(self.dx, SAMPLES_X[i]), scale(self.dy, SAMPLES_Y[i]))
            }),
            center: scale(add(self.dx, self.dy), 0.5),
        }
    }

    pub fn lane_fragment(
        &self,
        lanes: &CardLanes,
        row: [f32; 4],
        x: usize,
        depth: [f32; 4],
        glyph: Glyph<'_>,
    ) -> Option<LaneFragment> {
        let at = add(row, scale(self.dx, x as f32));
        let depths = std::array::from_fn(|i| lanes.delta[i][3] + at[3]);
        let covered = std::array::from_fn(|i| {
            let delta = lanes.delta[i];
            depths[i] < depth[i]
                && depths[i] >= 0.0
                && inside(delta[0] + at[0], delta[1] + at[1], delta[2] + at[2])
        });
        if !covered.into_iter().any(|covered| covered) {
            return None;
        }
        self.fragment(add(at, lanes.center), glyph)
            .map(|shading| LaneFragment {
                shading,
                depths,
                covered,
            })
    }
}

pub struct CardLanes {
    delta: [[f32; 4]; 4],
    center: [f32; 4],
}

fn inside(u: f32, v: f32, q: f32) -> bool {
    u >= 0.0 && u < q && v >= 0.0 && v < q
}

pub fn packed_color(color: [f32; 4]) -> u32 {
    let rgb = xyz(color).map(|part| (crate::shading::share(part) * 255.0 + 0.5) as u8);
    u32::from_le_bytes([rgb[0], rgb[1], rgb[2], 255])
}

pub fn coverage_budget(width: usize, height: usize) -> usize {
    width.saturating_mul(height).saturating_mul(16).max(65_536)
}

pub fn field_budget(available: usize, fields_left: usize) -> Option<usize> {
    available.checked_div(fields_left)
}

pub fn glyph_key(glyph: u32, weight: usize) -> Option<usize> {
    (weight < 3).then(|| (glyph & 255) as usize + weight * 256)
}

pub fn wants_animation(cards_added: usize, sway: f32, rate: f32) -> bool {
    cards_added > 0 && (sway > 0.0 || rate > 0.0)
}

pub fn coprime_step(count: usize) -> usize {
    let mut step = ((count as f64 * ((5.0_f64.sqrt() - 1.0) / 2.0)) as usize).max(1);
    while step > 1 {
        let (mut a, mut b) = (count, step);
        while b != 0 {
            (a, b) = (b, a % b);
        }
        if a == 1 {
            break;
        }
        step -= 1;
    }
    step
}

pub fn card_order(count: usize) -> impl Iterator<Item = usize> {
    let step = coprime_step(count);
    let mut index = 0;
    (0..count).map(move |_| {
        let current = index;
        let remaining = count - index;
        index = if step >= remaining {
            step - remaining
        } else {
            index + step
        };
        current
    })
}

pub fn bend(pushers: &[[f32; 3]], root: [f32; 3]) -> [f32; 3] {
    let mut bend = [0.0; 3];
    for &[x, z, radius] in pushers {
        let dx = root[0] - x;
        let dz = root[2] - z;
        let distance = (dx * dx + dz * dz).sqrt();
        if distance < radius && distance >= 1e-3 {
            let falloff = 1.0 - distance / radius;
            bend = add(
                bend,
                scale([dx / distance, 1.0, dz / distance], falloff * falloff),
            );
        }
    }
    bend
}

#[derive(Clone, Copy, Debug)]
pub struct GrassBlade {
    pub position: [f32; 3],
    pub height: f32,
    pub color: u32,
    pub glyph: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct GrassField {
    pub instance: [[f32; 4]; 4],
    pub color: u32,
    pub sway: f32,
    pub live_rate: f32,
    pub live_wind: f32,
    pub live_motion: f32,
    pub live_enabled: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct GrassPhases {
    pub time: f64,
    pub sway: f64,
    pub gust: f64,
    pub gust_turns: f64,
    pub wind: f64,
    pub direction: [f32; 3],
}

pub struct GrassMotion {
    field: GrassField,
    phases: GrassPhases,
    clock: f32,
    cycle: f32,
    scale: f32,
    color: [f32; 3],
}

fn rgb(color: u32) -> [f32; 3] {
    let [r, g, b, _] = color.to_le_bytes();
    [r, g, b].map(|channel| f32::from(channel) / 255.0)
}

impl GrassMotion {
    pub fn new(field: GrassField, phases: GrassPhases) -> Self {
        let clock = phases.time % CLOCK_WRAP;
        let pi = std::f64::consts::PI;
        let cycle = (phases.time * f64::from(field.live_rate) * 2.0 * pi
            + phases.gust_turns * f64::from(field.live_wind) * 1.5)
            % (2.0 * pi);
        let axis = xyz(field.instance[1]);
        Self {
            field,
            phases,
            clock: clock as f32,
            cycle: cycle as f32,
            scale: dot(axis, axis).sqrt(),
            color: rgb(field.color),
        }
    }

    fn gust_wave(&self, root: [f32; 3]) -> f32 {
        let phase = dot(root, self.phases.direction) * 0.8;
        let first = (2.0 * std::f64::consts::PI * 847.0 / CLOCK_WRAP) as f32;
        let second = (2.0 * std::f64::consts::PI * 1890.0 / CLOCK_WRAP) as f32;
        let wave = -0.3 / first * (first * self.clock - phase).cos()
            - 0.15 / second * (second * self.clock - phase * 1.7 + root[0] * 0.3).cos();
        (self.phases.wind * self.phases.gust) as f32 * wave
    }

    pub fn geometry(&self, blade: GrassBlade, eye: [f32; 3], pushers: &[[f32; 3]]) -> CardGeometry {
        let root = xyz(transform(self.field.instance, xyzw(blade.position, 1.0)));
        let to_eye = sub(eye, root);
        let height = blade.height * self.scale;
        let facing = if dot(to_eye, to_eye).sqrt() > 1e-4 {
            normalized(to_eye)
        } else {
            [0.0, 0.0, 1.0]
        };
        let side = cross([0.0, 1.0, 0.0], facing);
        let right = if dot(side, side).sqrt() > 1e-3 {
            normalized(side)
        } else {
            [1.0, 0.0, 0.0]
        };
        let up = normalized(cross(facing, right));
        #[allow(clippy::approx_constant)]
        let phase = (blade.glyph >> 24) as f32 / 255.0 * 6.2831;
        let sway = (self.phases.sway as f32 + root[0] * 0.7 + root[2] * 0.4 + phase).sin()
            * 0.12
            * self.field.sway
            * self.phases.gust as f32;
        let push = bend(pushers, root);
        let wave = if self.field.live_enabled {
            let motion = (push[0] * push[0] + push[2] * push[2]).sqrt() + push[1];
            (self.cycle
                + self.field.live_wind * 1.5 * self.gust_wave(root)
                + self.field.live_motion * motion * 3.0
                + phase)
                .sin()
        } else {
            0.0
        };
        let bent = [push[0], -push[1].min(1.0) * 0.45, push[2]];
        let rise = scale(
            add(add(scale(up, 1.0 + 0.08 * wave), scale(right, sway)), bent),
            height,
        );
        let across = scale(right, 0.625 * height);
        let blade_color = rgb(blade.color);
        let tint = std::array::from_fn(|i| self.color[i] * blade_color[i] * (1.0 + 0.12 * wave));
        CardGeometry {
            origin: sub(add(root, rise), scale(across, 0.5)),
            across,
            down: scale(rise, -1.0),
            tint: xyzw(tint, 1.0),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const IDENTITY: [[f32; 4]; 4] = [
        [1.0, 0.0, 0.0, 0.0],
        [0.0, 1.0, 0.0, 0.0],
        [0.0, 0.0, 1.0, 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ];

    fn vertical_texels() -> [u32; GLYPH_TEXELS] {
        let mut pixels: Vec<u8> = (0..GLYPH_HEIGHT)
            .flat_map(|y| {
                (0..GLYPH_WIDTH).map(move |x| {
                    if (17..=22).contains(&x) && (7..=57).contains(&y) {
                        255
                    } else {
                        0
                    }
                })
            })
            .collect();
        let mut texels = [0; GLYPH_TEXELS];
        for (level, &(width, height, start)) in MIPS.iter().enumerate() {
            let pixel = |x: usize, y: usize| pixels[y.min(height - 1) * width + x.min(width - 1)];
            for y in 0..height {
                for x in 0..width {
                    texels[start + y * width + x] = u32::from_le_bytes([
                        pixel(x, y),
                        pixel(x + 1, y),
                        pixel(x, y + 1),
                        pixel(x + 1, y + 1),
                    ]);
                }
            }
            if let Some(&(w, h, _)) = MIPS.get(level + 1) {
                let mut reduced = Vec::with_capacity(w * h);
                for y in 0..h {
                    for x in 0..w {
                        let sum = u16::from(pixel(2 * x, 2 * y))
                            + u16::from(pixel(2 * x + 1, 2 * y))
                            + u16::from(pixel(2 * x, 2 * y + 1))
                            + u16::from(pixel(2 * x + 1, 2 * y + 1));
                        reduced.push(((sum + 2) / 4) as u8);
                    }
                }
                pixels = reduced;
            }
        }
        texels
    }

    fn sideways(tilt: f32) -> Option<ProjectedCard> {
        let mut projection = IDENTITY;
        projection[0][0] = 1.0 / 100.0;
        projection[1][1] = 1.0 / 60.0;
        projection[2][2] = 0.001;
        let geometry = CardGeometry {
            origin: [40.0, 30.0, 4.0],
            across: [0.0, -50.0, 0.0],
            down: [-80.0, 80.0 * tilt, 0.0],
            tint: [1.0; 4],
        };
        ProjectedCard::new(geometry, projection, [100.0, 60.0], 1.0)
    }

    #[test]
    fn side_on_rows_keep_ascii_and_msaa_coverage() {
        let texels = vertical_texels();
        let glyph = Glyph::new(&texels);
        for tilt in [
            0.0,
            1e-16,
            -1e-16,
            1e-20,
            -1e-20,
            1e-38,
            -1e-38,
            1.0,
            1e20,
            -1e20,
            f32::INFINITY,
            f32::NAN,
        ] {
            let Some(card) = sideways(tilt) else {
                assert!(!tilt.is_finite());
                continue;
            };
            let table = GrassSpans::new(glyph, card.filter.level()).unwrap();
            let rows = GrassRows::new(card.x.clone(), card.base, card.dx, card.dy, [200.0, 120.0]);
            let lanes = card.lanes();
            let mut hits = 0;
            for y in card.y.clone() {
                let columns = rows.columns(y, &table);
                assert!(
                    columns.is_empty()
                        || columns.start >= card.x.start && columns.end <= card.x.end
                );
                let row = card.row(y);
                for x in card.x.clone() {
                    if card.ascii_fragment(row, x, 1.0, glyph).is_some()
                        || card
                            .lane_fragment(&lanes, row, x, [1.0; 4], glyph)
                            .is_some()
                    {
                        hits += 1;
                        assert!(columns.contains(&x), "{tilt}, {x}, {y}");
                    }
                }
            }
            if tilt.abs() <= 1.0 {
                assert!(hits > 100);
            }
        }
    }

    #[test]
    fn projected_rows_match_swift_reference() {
        let texels = vertical_texels();
        let glyph = Glyph::new(&texels);
        let fixtures = [
            (
                0.0,
                30..80,
                1065353216,
                [60..140, 60..140, 60..140, 60..140],
            ),
            (0.25, 9..80, 1060559726, [60..68, 75..128, 135..140, 0..0]),
            (-0.5, 30..120, 1057896676, [0..0, 0..0, 114..140, 84..113]),
            (1.0, 0..80, 1053092943, [107..123, 122..138, 137..140, 0..0]),
            (-1.0, 30..120, 1053092943, [0..0, 0..0, 126..140, 111..127]),
            (1e-20, 30..80, 1065353216, [0..0, 0..0, 60..140, 0..0]),
        ];
        for (tilt, bounds, filled, columns) in fixtures {
            let card = sideways(tilt).unwrap();
            assert_eq!(card.x, 60..140);
            assert_eq!(card.y, bounds);
            assert_eq!(card.filled.to_bits(), filled);
            let spans = GrassSpans::new(glyph, card.filter.level()).unwrap();
            assert_eq!(spans.share.to_bits(), 1046327851);
            let rows = GrassRows::new(card.x, card.base, card.dx, card.dy, [200.0, 120.0]);
            assert_eq!(
                [30, 45, 60, 75].map(|y| rows.columns(y, &spans)),
                columns,
                "{tilt}"
            );
        }
    }

    #[test]
    fn coverage_matches_swift_raster_passes() {
        let texels = vertical_texels();
        let glyph = Glyph::new(&texels);
        let fixtures = [
            (0.0, 510, 2040, 11_180_657_204_833_152_325_u64),
            (0.25, 511, 2044, 15_677_894_512_309_536_396),
            (-0.5, 511, 2044, 5_985_916_403_315_586_664),
            (1.0, 322, 1288, 17_537_070_203_566_792_647),
            (-1.0, 392, 1568, 5_803_128_821_249_737_009),
            (1e-20, 510, 2040, 11_180_657_204_833_152_325),
        ];
        for (tilt, expected_ascii, expected_lanes, expected_checksum) in fixtures {
            let card = sideways(tilt).unwrap();
            let spans = GrassSpans::new(glyph, card.filter.level()).unwrap();
            let rows = card.narrow_rows(6, &spans, [200.0, 120.0]);
            let lanes = card.lanes();
            let mut checksum = 14_695_981_039_346_656_037_u64;
            let (mut ascii_count, mut lane_count) = (0, 0);
            for y in 0..120 {
                let columns = if card.y.contains(&y) {
                    rows.as_ref()
                        .map_or_else(|| card.x.clone(), |rows| rows.columns(y, &spans))
                } else {
                    0..0
                };
                let row = card.row(y);
                for x in 0..200 {
                    let mut mask = 0;
                    if columns.contains(&x) {
                        if card.ascii_fragment(row, x, 1.0, glyph).is_some() {
                            mask = 1;
                            ascii_count += 1;
                        }
                        if let Some(fragment) = card.lane_fragment(&lanes, row, x, [1.0; 4], glyph)
                        {
                            for (lane, covered) in fragment.covered.into_iter().enumerate() {
                                if covered {
                                    mask |= 1 << (lane + 1);
                                    lane_count += 1;
                                }
                            }
                        }
                    }
                    checksum = (checksum ^ mask).wrapping_mul(1_099_511_628_211);
                }
            }
            assert_eq!(
                (ascii_count, lane_count, checksum),
                (expected_ascii, expected_lanes, expected_checksum),
                "{tilt}"
            );
        }
    }

    #[test]
    fn huge_and_tiny_row_coordinates_remain_in_the_box() {
        let texels = vertical_texels();
        let table = GrassSpans::new(Glyph::new(&texels), 0).unwrap();
        let largest = f32::MAX / 200.0 * 0.9999;
        for size in [largest, largest / 2.0, 1e-30] {
            for step in 0..60 {
                let edge = 198.0 + step as f32 * 0.1;
                let rows = GrassRows::new(
                    0..200,
                    scale([-edge * 0.4, 0.0, 0.0, 0.0], size),
                    scale([0.4, 1.0, 1.0, 0.0], size),
                    [0.0; 4],
                    [200.0, 120.0],
                );
                let columns = rows.columns(0, &table);
                assert!(columns.is_empty() || columns.end <= 200);
            }
        }
    }

    #[test]
    fn depth_lanes_and_budget_are_independent() {
        let texels = [u32::MAX; GLYPH_TEXELS];
        let glyph = Glyph::new(&texels);
        let card = sideways(0.0).unwrap();
        let cost = card.x.len() * card.y.len();
        let mut budget = cost - 1;
        assert!(!card.charge(&mut budget));
        assert_eq!(budget, cost - 1);
        budget += 1;
        assert!(card.charge(&mut budget));
        assert_eq!(budget, 0);

        let row = card.row(55);
        let lanes = card.lanes();
        let sample = card
            .lane_fragment(&lanes, row, 100, [0.0, 1.0, 0.0, 1.0], glyph)
            .unwrap();
        assert_eq!(sample.covered, [false, true, false, true]);
        assert!(
            card.ascii_fragment(row, 100, sample.depths[0], glyph)
                .is_none()
        );
        assert!(card.ascii_fragment(row, 100, 1.0, glyph).is_some());
        assert!(
            card.narrow_rows(6, &GrassSpans::new(glyph, 0).unwrap(), [200.0, 120.0])
                .is_none()
        );
    }

    #[test]
    fn grass_order_and_pushers() {
        for count in 0..256 {
            let mut order = card_order(count).collect::<Vec<_>>();
            order.sort_unstable();
            assert!(order.into_iter().eq(0..count));
        }
        assert_eq!(
            bend(
                &[[0.0, 0.0, 2.0], [1.0, 0.0, 2.0], [3.0, 0.0, 2.0]],
                [1.0, 10.0, 0.0]
            ),
            [0.25, 0.25, 0.0]
        );
        let field = GrassField {
            instance: IDENTITY,
            color: 0x00ff_ffff,
            sway: 0.0,
            live_rate: 0.0,
            live_wind: 0.0,
            live_motion: 0.0,
            live_enabled: false,
        };
        let phases = GrassPhases {
            time: 0.0,
            sway: 0.0,
            gust: 1.0,
            gust_turns: 0.0,
            wind: 1.0,
            direction: [0.94, 0.0, 0.34],
        };
        let blade = GrassBlade {
            position: [0.0; 3],
            height: 2.0,
            color: 0x0033_22ff,
            glyph: 47,
        };
        let geom = GrassMotion::new(field, phases).geometry(blade, [0.0; 3], &[]);
        assert_eq!(geom.origin, [-0.625, 2.0, 0.0]);
        assert_eq!(geom.across, [1.25, 0.0, 0.0]);
        assert_eq!(geom.down, [0.0, -2.0, 0.0]);
        assert_eq!(packed_color(geom.tint), 0xff33_22ff);
    }
}
