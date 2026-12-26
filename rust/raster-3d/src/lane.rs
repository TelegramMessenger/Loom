use std::ops::{Range, RangeInclusive};

pub const BAND_HEIGHT: usize = 16;
pub const SAMPLES_X: [f32; 4] = [0.375, 0.875, 0.125, 0.625];
pub const SAMPLES_Y: [f32; 4] = [0.125, 0.375, 0.625, 0.875];
pub const SOLID_OPACITY: f32 = 0.999;
pub const LEFT: u8 = 1;
pub const RIGHT: u8 = 2;
pub const BELOW: u8 = 4;
pub const ABOVE: u8 = 8;
pub const NEAR: u8 = 16;
pub const FAR: u8 = 32;
pub const OUTSIDE: u8 = 63;
pub const WIDE: u8 = 64;
pub const INVALID: u8 = 128;
const GUARD_BAND: f32 = 8.0;
const SUBPIXELS: f32 = 256.0;
const WHOLE_DOUBLES: f64 = 4_503_599_627_370_496.0;
const WHOLE_FLOATS: f32 = 8_388_608.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Vertex {
    pub clip: [f32; 4],
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub color: [f32; 4],
    pub uv: [f32; 2],
    pub screen: [f32; 4],
    pub code: u8,
    pub glyph: i32,
}

impl Vertex {
    pub fn new(
        clip: [f32; 4],
        world: [f32; 3],
        normal: [f32; 3],
        color: [f32; 4],
        uv: [f32; 2],
        half: [f32; 2],
    ) -> Self {
        let mut vertex = Self {
            clip,
            world,
            normal,
            color,
            uv,
            screen: [0.0; 4],
            code: 0,
            glyph: -1,
        };
        if !clip
            .iter()
            .chain(&world)
            .chain(&normal)
            .all(|x| x.is_finite())
        {
            vertex.code = INVALID;
            return vertex;
        }
        let [x, y, z, w] = clip;
        if x.abs() <= w && y.abs() <= w && z >= 0.0 && z <= w {
            vertex.project(half);
            return vertex;
        }
        vertex.code = (u8::from(x < -w) * LEFT)
            | (u8::from(x > w) * RIGHT)
            | (u8::from(y < -w) * BELOW)
            | (u8::from(y > w) * ABOVE)
            | (u8::from(z < 0.0) * NEAR)
            | (u8::from(z > w) * FAR);
        let reach = w * GUARD_BAND;
        if x.abs() > reach || y.abs() > reach {
            vertex.code |= WIDE;
        }
        if vertex.code & (NEAR | WIDE) == 0 {
            vertex.project(half);
        }
        vertex
    }

    pub fn project(&mut self, half: [f32; 2]) {
        let [x, y, z, w] = self.clip;
        if w.partial_cmp(&0.0) != Some(std::cmp::Ordering::Greater) {
            self.code = INVALID;
            return;
        }
        let inverse = 1.0 / w;
        self.screen = [
            nearest((x * inverse + 1.0) * half[0] * SUBPIXELS) / SUBPIXELS,
            nearest((1.0 - y * inverse) * half[1] * SUBPIXELS) / SUBPIXELS,
            z * inverse,
            inverse,
        ];
        if !self.screen.iter().all(|component| component.is_finite()) {
            self.code = INVALID;
        }
    }

    pub fn mixed(self, other: Self, share: f32) -> Self {
        fn interpolate<const N: usize>(a: [f32; N], b: [f32; N], share: f32) -> [f32; N] {
            std::array::from_fn(|index| a[index] + (b[index] - a[index]) * share)
        }
        Self {
            clip: interpolate(self.clip, other.clip, share),
            world: interpolate(self.world, other.world, share),
            normal: interpolate(self.normal, other.normal, share),
            color: interpolate(self.color, other.color, share),
            uv: interpolate(self.uv, other.uv, share),
            code: 0,
            ..self
        }
    }
}

pub fn nearest(value: f32) -> f32 {
    if value.abs() >= WHOLE_FLOATS || value.is_nan() {
        return value.round();
    }
    let whole = value as i32 as f32;
    let rest = value - whole;
    if rest >= 0.5 {
        whole + 1.0
    } else if rest <= -0.5 {
        whole - 1.0
    } else {
        whole
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    Left,
    Right,
    Open,
    Closed,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Edge {
    pub side: Side,
    pub start: f64,
    pub slope: f64,
}

impl Edge {
    pub fn new(a: [f64; 2], b: [f64; 2]) -> Self {
        let across = a[1] - b[1];
        let down = b[0] - a[0];
        let offset = b[1] * a[0] - b[0] * a[1];
        if across == 0.0 {
            Self {
                side: if down > 0.0 { Side::Closed } else { Side::Open },
                start: offset,
                slope: down,
            }
        } else {
            Self {
                side: if across > 0.0 {
                    Side::Left
                } else {
                    Side::Right
                },
                start: -offset / across,
                slope: -down / across,
            }
        }
    }

    pub fn whole(value: f64) -> i64 {
        value.ceil() as i64
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Triangle {
    pub min_x: i32,
    pub max_x: i32,
    pub min_y: i32,
    pub max_y: i32,
    pub edges: [Edge; 3],
    pub depth: [f32; 3],
    pub weight: [f32; 3],
    pub weight_x: [f32; 3],
    pub weight_y: [f32; 3],
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Span {
    pub from: [i32; 4],
    pub to: [i32; 4],
    pub depth: [f32; 4],
}

impl Span {
    pub fn columns(self) -> RangeInclusive<i32> {
        let [a, b, c, d] = self.from;
        let [e, f, g, h] = self.to;
        a.min(b).min(c.min(d))..=e.max(f).max(g.max(h))
    }

    pub fn at(self, triangle: &Triangle, x: i32) -> [f32; 4] {
        let across = triangle.depth[1] * delta(x, triangle.min_x);
        self.depth.map(|base| base + across)
    }

    pub fn tested(
        self,
        x: i32,
        depth: [f32; 4],
        before: [f32; 4],
        include_equal: bool,
    ) -> [bool; 4] {
        std::array::from_fn(|sample| {
            x >= self.from[sample]
                && x <= self.to[sample]
                && if include_equal {
                    depth[sample] <= before[sample]
                } else {
                    depth[sample] < before[sample]
                }
        })
    }
}

fn delta(value: i32, start: i32) -> f32 {
    (i64::from(value) - i64::from(start)) as f32
}

pub fn rows(triangle: &Triangle, top: i32, bottom: i32) -> Range<i32> {
    let first = top.max(triangle.min_y);
    first..first.max(bottom.min(triangle.max_y.saturating_add(1)))
}

fn first_after(value: f64, low: f64, high: f64) -> i32 {
    let above = if value > low { value } else { low };
    let crossing = if above < high { above } else { high };
    if crossing < 0.0 || crossing > f64::from(i32::MAX) {
        return crossing.ceil() as i32;
    }
    let near = crossing + WHOLE_DOUBLES;
    let next = if near - WHOLE_DOUBLES < crossing {
        near + 1.0
    } else {
        near
    };
    next.to_bits() as i32
}

pub fn span(triangle: &Triangle, y: i32) -> Span {
    let low = f64::from(triangle.min_x);
    let high = f64::from(triangle.max_x) + 1.0;
    let mut span = Span {
        from: [0; 4],
        to: [0; 4],
        depth: [0.0; 4],
    };
    let [origin, slope_x, slope_y] = triangle.depth;
    let base = origin + slope_y * delta(y, triangle.min_y);
    for sample in 0..4 {
        let line = f64::from(y) + f64::from(SAMPLES_Y[sample]);
        let mut left = low;
        let mut right = high;
        for edge in triangle.edges {
            let value = edge.start + edge.slope * line;
            let crossing = value - f64::from(SAMPLES_X[sample]);
            match edge.side {
                Side::Left if crossing > left => left = crossing,
                Side::Right if crossing < right => right = crossing,
                Side::Open if value <= 0.0 => right = f64::NEG_INFINITY,
                Side::Closed if value < 0.0 => right = f64::NEG_INFINITY,
                _ => {}
            }
        }
        span.from[sample] = first_after(left, low, high);
        span.to[sample] = first_after(right, low, high).saturating_sub(1);
        span.depth[sample] = (SAMPLES_X[sample] * slope_x + SAMPLES_Y[sample] * slope_y) + base;
    }
    span
}

pub fn center_span(triangle: &Triangle, y: i32) -> Option<(RangeInclusive<i32>, f32)> {
    let low = f64::from(triangle.min_x);
    let high = f64::from(triangle.max_x) + 1.0;
    let (mut from, mut to) = (triangle.min_x, triangle.max_x);
    let line = f64::from(y) + 0.5;
    for edge in triangle.edges {
        let value = edge.start + edge.slope * line;
        match edge.side {
            Side::Left => from = from.max(first_after(value - 0.5, low, high)),
            Side::Right => to = to.min(first_after(value - 0.5, low, high).saturating_sub(1)),
            Side::Open if value <= 0.0 => return None,
            Side::Closed if value < 0.0 => return None,
            _ => {}
        }
    }
    (from <= to).then(|| {
        let base = triangle.depth[0] + triangle.depth[2] * (delta(y, triangle.min_y) + 0.5);
        (from..=to, base)
    })
}

pub fn center_depth(triangle: &Triangle, base: f32, x: i32) -> f32 {
    base + triangle.depth[1] * (delta(x, triangle.min_x) + 0.5)
}

pub fn row_weight(triangle: &Triangle, y: i32) -> [f32; 3] {
    let down = delta(y, triangle.min_y);
    std::array::from_fn(|axis| triangle.weight[axis] + triangle.weight_y[axis] * down)
}

pub fn weight_at(triangle: &Triangle, origin: [f32; 3], x: i32) -> [f32; 3] {
    let across = delta(x, triangle.min_x);
    std::array::from_fn(|axis| origin[axis] + triangle.weight_x[axis] * across)
}

pub fn row_weights(triangle: &Triangle, origin: [f32; 3], x: i32) -> [[f32; 4]; 3] {
    let across = delta(x, triangle.min_x);
    std::array::from_fn(|axis| {
        std::array::from_fn(|lane| origin[axis] + triangle.weight_x[axis] * (lane as f32 + across))
    })
}

pub fn shares(triangle: &Triangle, x: i32, y: i32) -> ([[f32; 4]; 3], [f32; 4]) {
    let across = delta(x, triangle.min_x);
    let down = delta(y, triangle.min_y);
    let raw: [[f32; 4]; 3] = std::array::from_fn(|axis| {
        std::array::from_fn(|lane| {
            triangle.weight[axis]
                + triangle.weight_x[axis] * (lane as f32 + across)
                + triangle.weight_y[axis] * down
        })
    });
    let sum = std::array::from_fn(|lane| raw[0][lane] + raw[1][lane] + raw[2][lane]);
    let normalized = std::array::from_fn(|axis| {
        std::array::from_fn(|lane| {
            if sum[lane] > 0.0 {
                raw[axis][lane] / sum[lane]
            } else {
                1.0 / 3.0
            }
        })
    });
    (normalized, sum)
}

pub fn interpolate<const N: usize>(
    weights: [[f32; 4]; 3],
    corners: [[f32; N]; 3],
) -> [[f32; 4]; N] {
    std::array::from_fn(|axis| {
        std::array::from_fn(|lane| {
            weights[0][lane] * corners[0][axis]
                + weights[1][lane] * corners[1][axis]
                + weights[2][lane] * corners[2][axis]
        })
    })
}

fn row_mut<T>(buffer: &mut [T], offset: usize, len: usize) -> &mut [T] {
    &mut buffer[offset..][..len]
}

fn test_row(
    span: Span,
    triangle: &Triangle,
    depth: &[[f32; 4]],
    x: i32,
    include_equal: bool,
) -> ([f32; 4], [bool; 4]) {
    let z = span.at(triangle, x);
    (z, span.tested(x, z, depth[x as usize], include_equal))
}

fn mark(near: [bool; 4], z: [f32; 4], id: u32, depth: &mut [f32; 4], owner: &mut [u32; 4]) {
    for (sample, closer) in near.into_iter().enumerate() {
        if closer {
            depth[sample] = z[sample];
            owner[sample] = id;
        }
    }
}

#[inline]
fn cover_quad(z: [f32; 4], id: u32, depth: &mut [f32; 4], owner: &mut [u32; 4]) {
    let closer: [bool; 4] = std::array::from_fn(|sample| z[sample] < depth[sample]);
    *depth = std::array::from_fn(|sample| {
        if closer[sample] {
            z[sample]
        } else {
            depth[sample]
        }
    });
    *owner = std::array::from_fn(|sample| if closer[sample] { id } else { owner[sample] });
}

pub fn cover_row(
    triangle: &Triangle,
    y: i32,
    id: u32,
    depth: &mut [[f32; 4]],
    owner: &mut [[u32; 4]],
) {
    let span = span(triangle, y);
    let [a, b, c, d] = span.from;
    let [e, f, g, h] = span.to;
    let first = a.max(b).max(c.max(d));
    let last = e.min(f).min(g.min(h));
    let slope = triangle.depth[1];
    if first <= last {
        let columns = first as usize..=last as usize;
        let pixels = depth[columns.clone()].iter_mut().zip(&mut owner[columns]);
        if slope == 0.0 {
            let z = span.at(triangle, first);
            for (depth, owner) in pixels {
                cover_quad(z, id, depth, owner);
            }
        } else {
            let across = i64::from(first) - i64::from(triangle.min_x);
            for (offset, (depth, owner)) in pixels.enumerate() {
                let shift = slope * ((across + offset as i64) as f32);
                cover_quad(span.depth.map(|base| base + shift), id, depth, owner);
            }
        }
    }
    for sample in 0..4 {
        let mut cover_edge = |x: i32| {
            let i = x as usize;
            let z = span.depth[sample] + triangle.depth[1] * delta(x, triangle.min_x);
            if z < depth[i][sample] {
                depth[i][sample] = z;
                owner[i][sample] = id;
            }
        };
        if first > last {
            for x in span.from[sample]..=span.to[sample] {
                cover_edge(x);
            }
        } else {
            for x in span.from[sample]..first {
                cover_edge(x);
            }
            for x in last..span.to[sample] {
                cover_edge(x + 1);
            }
        }
    }
}

pub fn cover(
    triangle: &Triangle,
    id: u32,
    band: Range<i32>,
    width: usize,
    depth: &mut [[f32; 4]],
    owner: &mut [[u32; 4]],
) {
    for y in rows(triangle, band.start, band.end) {
        let row = (i64::from(y) - i64::from(band.start)) as usize * width;
        cover_row(
            triangle,
            y,
            id,
            row_mut(depth, row, width),
            row_mut(owner, row, width),
        );
    }
}

pub fn cover_center_row(
    triangle: &Triangle,
    y: i32,
    id: u32,
    depth: &mut [f32],
    owner: &mut [u32],
) {
    if let Some((columns, base)) = center_span(triangle, y) {
        for x in columns {
            let z = center_depth(triangle, base, x);
            let i = x as usize;
            if z < depth[i] {
                depth[i] = z.max(0.0);
                owner[i] = id;
            }
        }
    }
}

pub fn cover_cutout_row(
    triangle: &Triangle,
    y: i32,
    id: u32,
    depth: &mut [[f32; 4]],
    owner: &mut [[u32; 4]],
    mut covers: impl FnMut([f32; 3]) -> bool,
) {
    let span = span(triangle, y);
    let origin = row_weight(triangle, y);
    for x in span.columns() {
        let (z, closer) = test_row(span, triangle, depth, x, false);
        if closer.contains(&true) && covers(weight_at(triangle, origin, x)) {
            let i = x as usize;
            mark(closer, z, id, &mut depth[i], &mut owner[i]);
        }
    }
}

pub fn cover_glyph_row(
    triangle: &Triangle,
    y: i32,
    id: u32,
    depth: &mut [[f32; 4]],
    owner: &mut [[u32; 4]],
    mut covers: impl FnMut([[f32; 4]; 3], [bool; 4]) -> [bool; 4],
) {
    let span = span(triangle, y);
    let columns = span.columns();
    let last = *columns.end();
    let origin = row_weight(triangle, y);
    for start in columns.step_by(4) {
        let end = start.saturating_add(3).min(last);
        let mut open = [false; 4];
        for x in start..=end {
            open[(x - start) as usize] =
                test_row(span, triangle, depth, x, false).1.contains(&true);
        }
        if !open.contains(&true) {
            continue;
        }
        let mask = covers(row_weights(triangle, origin, start), open);
        for x in start..=end {
            if mask[(x - start) as usize] {
                let (z, closer) = test_row(span, triangle, depth, x, false);
                let i = x as usize;
                mark(closer, z, id, &mut depth[i], &mut owner[i]);
            }
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PanelSamples {
    pub seen: [bool; 4],
    pub colors: [u32; 4],
    pub info: [u32; 4],
}

pub fn lay_center_row(
    triangle: &Triangle,
    y: i32,
    depth: &mut [f32],
    pixels: &mut [[u8; 4]],
    info: &mut [[u8; 4]],
    mut paint: impl FnMut([[f32; 4]; 3], [u32; 4], [bool; 4]) -> PanelSamples,
) {
    let Some((columns, base)) = center_span(triangle, y) else {
        return;
    };
    let last = *columns.end();
    let origin = row_weight(triangle, y);
    for start in columns.step_by(4) {
        let count = (i64::from(last) - i64::from(start) + 1).min(4) as usize;
        let across = delta(start, triangle.min_x);
        let z: [f32; 4] =
            std::array::from_fn(|lane| base + triangle.depth[1] * ((lane as f32 + across) + 0.5));
        let mut under = [0; 4];
        let mut closer = [false; 4];
        for lane in 0..count {
            let index = start as usize + lane;
            if z[lane] < depth[index] {
                under[lane] = packed(pixels[index]);
                closer[lane] = true;
            }
        }
        if closer.contains(&true) {
            let result = paint(row_weights(triangle, origin, start), under, closer);
            for lane in 0..count {
                if result.seen[lane] && closer[lane] {
                    let index = start as usize + lane;
                    depth[index] = z[lane].max(0.0);
                    info[index] = unpacked(result.info[lane]);
                    pixels[index] = unpacked(result.colors[lane]);
                }
            }
        }
    }
}

pub fn blend_row(
    triangle: &Triangle,
    y: i32,
    depth: &[[f32; 4]],
    samples: &mut [[u32; 4]],
    mut opacity: impl FnMut([f32; 3]) -> f32,
    mut color: impl FnMut(i32) -> u32,
) {
    let span = span(triangle, y);
    let origin = row_weight(triangle, y);
    for x in span.columns() {
        let (_, covered) = test_row(span, triangle, depth, x, true);
        if covered.contains(&true) {
            let alpha = opacity(weight_at(triangle, origin, x));
            if alpha > 0.0 && alpha < SOLID_OPACITY {
                let source = unpacked(color(x));
                let pixel = &mut samples[x as usize];
                *pixel = mixed(*pixel, covered, |under| composite(source, alpha, under));
            }
        }
    }
}

pub fn lay_row(
    triangle: &Triangle,
    y: i32,
    depth: &[[f32; 4]],
    samples: &mut [[u32; 4]],
    mut color: impl FnMut([f32; 3]) -> [f32; 4],
    mut blend: impl FnMut([f32; 4], [u8; 4]) -> [u8; 4],
) {
    let span = span(triangle, y);
    let origin = row_weight(triangle, y);
    for x in span.columns() {
        let (_, covered) = test_row(span, triangle, depth, x, true);
        if covered.contains(&true) {
            let source = color(weight_at(triangle, origin, x));
            if source[3] > 0.0 {
                let pixel = &mut samples[x as usize];
                *pixel = mixed(*pixel, covered, |under| blend(source, under));
            }
        }
    }
}

pub fn composite(source: [u8; 4], opacity: f32, under: [u8; 4]) -> [u8; 4] {
    std::array::from_fn(|axis| {
        let component = if axis == 3 { 255 } else { source[axis] };
        let front = f32::from(component) * opacity + 0.5;
        let over = front + f32::from(under[axis]) * (1.0 - opacity);
        if axis == 3 {
            over.min(255.0) as u8
        } else {
            over as u8
        }
    })
}

pub fn mixed(
    colors: [u32; 4],
    covered: [bool; 4],
    mut mix: impl FnMut([u8; 4]) -> [u8; 4],
) -> [u32; 4] {
    if colors == [colors[0]; 4] {
        let over = packed(mix(unpacked(colors[0])));
        return std::array::from_fn(|lane| if covered[lane] { over } else { colors[lane] });
    }
    let mut made = colors;
    let mut under = None;
    let mut over = 0;
    for lane in 0..4 {
        if covered[lane] {
            if under != Some(colors[lane]) {
                under = Some(colors[lane]);
                over = packed(mix(unpacked(colors[lane])));
            }
            made[lane] = over;
        }
    }
    made
}

pub const fn packed(color: [u8; 4]) -> u32 {
    u32::from_le_bytes(color)
}

pub const fn unpacked(color: u32) -> [u8; 4] {
    color.to_le_bytes()
}

pub fn average(colors: [u32; 4]) -> u32 {
    if colors == [colors[0]; 4] {
        return colors[0];
    }
    const CHANNELS: u32 = 0x00ff_00ff;
    const ROUND: u32 = 0x0002_0002;
    let red_blue = colors.iter().map(|color| color & CHANNELS).sum::<u32>() + ROUND;
    let green_alpha = colors
        .iter()
        .map(|color| (color >> 8) & CHANNELS)
        .sum::<u32>()
        + ROUND;
    (red_blue >> 2) & CHANNELS | (green_alpha << 6) & 0xff00_ff00
}

pub fn write(color: u32, pixels: &mut [u8], offset: usize) {
    if let Some(pixel) = pixels.get_mut(offset..offset.saturating_add(4)) {
        pixel.copy_from_slice(&unpacked(color));
    }
}

fn color_level(part: f32) -> f32 {
    (if part > 0.0 { part.min(1.0) } else { 0.0 }) * 255.0 + 0.5
}

pub fn bytes(color: [f32; 4]) -> [u8; 4] {
    [
        color_level(color[0]) as u8,
        color_level(color[1]) as u8,
        color_level(color[2]) as u8,
        255,
    ]
}

pub fn quad_bytes(color: [[f32; 4]; 3]) -> [u32; 4] {
    std::array::from_fn(|lane| {
        let component = |axis: usize| {
            let level = color_level(color[axis][lane]);
            let near = level + WHOLE_FLOATS;
            let whole = if near - WHOLE_FLOATS > level {
                near - 1.0
            } else {
                near
            };
            whole.to_bits() as u8
        };
        packed([component(0), component(1), component(2), 255])
    })
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Attributes {
    pub shares: [[f32; 4]; 3],
    pub sum: [f32; 4],
    pub world: [[f32; 4]; 3],
    pub normal: [[f32; 4]; 3],
    pub color: [[f32; 4]; 4],
    pub uv: [[f32; 4]; 2],
}

impl Attributes {
    pub fn new(triangle: &Triangle, corners: [Vertex; 3], x: i32, y: i32) -> Self {
        let (shares, sum) = shares(triangle, x, y);
        Self {
            shares,
            sum,
            world: interpolate(shares, corners.map(|v| v.world)),
            normal: interpolate(shares, corners.map(|v| v.normal)),
            color: interpolate(shares, corners.map(|v| v.color)),
            uv: interpolate(shares, corners.map(|v| v.uv)),
        }
    }

    pub fn occlusion(self, reads_alpha: bool) -> [f32; 4] {
        if reads_alpha { [1.0; 4] } else { self.color[3] }
    }
}

pub fn modulate(base: &mut [[f32; 4]; 3], texels: [[f32; 4]; 3], seen: [bool; 4]) {
    for (axis, channel) in base.iter_mut().enumerate() {
        for (lane, part) in channel.iter_mut().enumerate() {
            if seen[lane] {
                *part *= texels[axis][lane];
            }
        }
    }
}

pub fn add_emission(lit: &mut [[f32; 4]; 3], glow: [[f32; 4]; 3]) {
    for (channel, glow) in lit.iter_mut().zip(glow) {
        for (part, glow) in channel.iter_mut().zip(glow) {
            *part += glow;
        }
    }
}

pub fn resolve_row(
    samples: &[[u32; 4]],
    pixels: &mut [[u8; 4]],
    mut linear: impl FnMut([[u8; 4]; 4]) -> Option<[u8; 4]>,
) {
    assert_eq!(samples.len(), pixels.len());
    for (&colors, pixel) in samples.iter().zip(pixels) {
        *pixel = linear(colors.map(unpacked)).unwrap_or_else(|| unpacked(average(colors)));
    }
}

pub fn shade_pixel(owners: [u32; 4], mut color: impl FnMut(u32) -> u32) -> [u32; 4] {
    let mut previous = None;
    let mut shade = 0;
    owners.map(|id| {
        if previous != Some(id) {
            previous = Some(id);
            shade = color(id);
        }
        shade
    })
}

pub fn shade_ascii_row(
    owner: &[u32],
    pixels: &mut [[u8; 4]],
    info: &mut [[u8; 4]],
    mut color: impl FnMut(u32, usize, [bool; 4]) -> ([u32; 4], [u32; 4]),
) {
    assert_eq!(owner.len(), pixels.len());
    assert_eq!(owner.len(), info.len());
    let mut x = 0;
    while x < owner.len() {
        let id = owner[x];
        let start = x;
        while x < (start + 4).min(owner.len()) && owner[x] == id {
            x += 1;
        }
        let count = x - start;
        let (colors, infos) = color(id, start, std::array::from_fn(|lane| lane < count));
        for lane in 0..count {
            pixels[start + lane] = unpacked(colors[lane]);
            info[start + lane] = unpacked(infos[lane]);
        }
    }
}

pub fn shade_row(
    owners: &[[u32; 4]],
    pixels: &mut [[u8; 4]],
    mut color: impl FnMut(usize, u32) -> u32,
) {
    assert_eq!(owners.len(), pixels.len());
    for (x, (&ids, pixel)) in owners.iter().zip(pixels).enumerate() {
        if ids != [0; 4] {
            *pixel = unpacked(average(shade_pixel(ids, |id| color(x, id))));
        }
    }
}

pub fn shade_samples_row(
    owners: &[[u32; 4]],
    samples: &mut [[u32; 4]],
    joins_pixels: bool,
    mut color: impl FnMut(usize, u32) -> u32,
    mut four: impl FnMut(usize, u32) -> [u32; 4],
) {
    assert_eq!(owners.len(), samples.len());
    let mut x = 0;
    let mut single = 0_usize;
    while x < owners.len() {
        let ids = owners[x];
        if joins_pixels && single == 0 && owners.len() - x >= 4 {
            let id = ids[0];
            if owners[x..x + 4] == [[id; 4]; 4] {
                for (samples, color) in samples[x..x + 4].iter_mut().zip(four(x, id)) {
                    *samples = [color; 4];
                }
                x += 4;
                continue;
            }
            single = 4;
        }
        samples[x] = shade_pixel(ids, |id| color(x, id));
        x += 1;
        single = single.saturating_sub(1);
    }
}

pub fn brush_visibility(owner: &[[u32; 4]], x: usize, id: u32) -> ([bool; 4], bool) {
    let mut seen = [true, false, false, false];
    let mut clashes = false;
    for (lane, ids) in owner
        .get(x..)
        .unwrap_or_default()
        .iter()
        .take(4)
        .enumerate()
    {
        seen[lane] = lane == 0 || ids.contains(&id);
        clashes |= ids
            .iter()
            .any(|&other| other != id && (other & 7) == (id & 7));
    }
    (seen, clashes)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn triangle(points: [[f64; 2]; 3], depth: [f32; 3]) -> Triangle {
        Triangle {
            min_x: 0,
            max_x: 3,
            min_y: 0,
            max_y: 3,
            edges: std::array::from_fn(|index| Edge::new(points[index], points[(index + 1) % 3])),
            depth,
            weight: [0.5, 0.25, 0.25],
            weight_x: [0.0; 3],
            weight_y: [0.0; 3],
        }
    }

    #[test]
    fn projection_clipping_and_subpixels() {
        let make = |clip| Vertex::new(clip, [0.0; 3], [0.0; 3], [1.0; 4], [0.0; 2], [10.0, 20.0]);
        assert_eq!(make([0.1, 0.25, 0.5, 1.0]).screen, [11.0, 15.0, 0.5, 1.0]);
        assert_eq!(make([2.0, 0.0, 0.5, 1.0]).code, RIGHT);
        assert_eq!(make([9.0, 0.0, -0.5, 1.0]).code, RIGHT | NEAR | WIDE);
        assert_eq!(make([f32::INFINITY, 0.0, 0.0, 1.0]).code, INVALID);
        assert_eq!(make([0.0; 4]).code, INVALID);
        assert_eq!(
            [nearest(-0.5), nearest(0.5), nearest(0.499)],
            [-1.0, 1.0, 0.0]
        );
    }

    #[test]
    fn shared_edges_partition_every_sample() {
        let a = triangle([[0.0, 0.0], [4.0, 0.0], [4.0, 4.0]], [0.5, 0.0, 0.0]);
        let b = triangle([[0.0, 0.0], [4.0, 4.0], [0.0, 4.0]], [0.5, 0.0, 0.0]);
        for t in [a, b] {
            assert!(rows(&t, 0, 4).all(|y| span(&t, y).columns().all(|x| (0..4).contains(&x))));
        }
        for y in 0..4 {
            let (first, second) = (span(&a, y), span(&b, y));
            for x in 0..4 {
                let aa = first.tested(x, first.at(&a, x), [1.0; 4], false);
                let bb = second.tested(x, second.at(&b, x), [1.0; 4], false);
                for lane in 0..4 {
                    assert_ne!(aa[lane], bb[lane], "({x}, {y}), {lane}");
                }
            }
        }
    }

    #[test]
    fn crossing_depth_and_cutouts_keep_owners_per_sample() {
        let points = [[0.0, 0.0], [4.0, 0.0], [0.0, 4.0]];
        let a = triangle(points, [0.0, 0.5, 0.0]);
        let b = triangle(points, [0.5, -0.5, 0.0]);
        let mut depth = [[1.0; 4]; 4];
        let mut owner = [[0; 4]; 4];
        cover_row(&a, 0, 7, &mut depth, &mut owner);
        cover_cutout_row(&b, 0, 8, &mut depth, &mut owner, |_| false);
        assert_eq!(owner[0], [7; 4]);
        cover_cutout_row(&b, 0, 8, &mut depth, &mut owner, |_| true);
        assert_eq!(owner[0], [7, 8, 7, 8]);
        let c = triangle(points, [-0.25, 0.0, 0.0]);
        let mut depth = [1.0; 4];
        let mut owner = [0; 4];
        cover_center_row(&c, 0, 9, &mut depth, &mut owner);
        assert_eq!(depth[0], 0.0);
        assert_eq!(owner[0], 9);
    }

    fn cover_scalar(
        triangle: &Triangle,
        y: i32,
        id: u32,
        depth: &mut [[f32; 4]],
        owner: &mut [[u32; 4]],
    ) {
        let [origin, slope_x, slope_y] = triangle.depth;
        let base = origin + slope_y * delta(y, triangle.min_y);
        for (x, (depth, owner)) in depth.iter_mut().zip(owner).enumerate() {
            let x = x as i32;
            if !(triangle.min_x..=triangle.max_x).contains(&x) {
                continue;
            }
            for sample in 0..4 {
                let px = f64::from(x) + f64::from(SAMPLES_X[sample]);
                let py = f64::from(y) + f64::from(SAMPLES_Y[sample]);
                let covered = triangle.edges.iter().all(|edge| {
                    let crossing = edge.start + edge.slope * py;
                    match edge.side {
                        Side::Left => px >= crossing,
                        Side::Right => px < crossing,
                        Side::Open => crossing > 0.0,
                        Side::Closed => crossing >= 0.0,
                    }
                });
                let z = ((SAMPLES_X[sample] * slope_x + SAMPLES_Y[sample] * slope_y) + base)
                    + slope_x * delta(x, triangle.min_x);
                if covered && z < depth[sample] {
                    depth[sample] = z;
                    owner[sample] = id;
                }
            }
        }
    }

    fn check_cover(triangle: &Triangle, y: i32, initial_depth: [[f32; 4]; 32]) {
        let mut expected_depth = initial_depth;
        let mut actual_depth = initial_depth;
        let mut expected_owner = [[7, 0, 4, 1]; 32];
        let mut actual_owner = expected_owner;
        for id in [11, 12] {
            cover_scalar(triangle, y, id, &mut expected_depth, &mut expected_owner);
            cover_row(triangle, y, id, &mut actual_depth, &mut actual_owner);
            assert_eq!(actual_owner, expected_owner, "{triangle:?}, строка {y}");
            assert_eq!(
                actual_depth.map(|pixel| pixel.map(f32::to_bits)),
                expected_depth.map(|pixel| pixel.map(f32::to_bits)),
                "{triangle:?}, строка {y}",
            );
        }
    }

    #[test]
    fn покрытие_совпадает_со_скалярным_на_случайных_строках() {
        let mut state = 17_u32;
        let mut next = || {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            state >> 16
        };
        for case in 0..4000 {
            let points = std::array::from_fn(|_| {
                [f64::from(next() % 257) / 8.0, f64::from(next() % 65) / 8.0]
            });
            let slope = match case % 4 {
                0 => 0.0,
                1 => -0.0,
                _ => (next() as i32 % 63 - 31) as f32 / 256.0,
            };
            let mut triangle = triangle(points, [0.5, slope, -0.03125]);
            triangle.max_x = 31;
            let before = std::array::from_fn(|_| {
                std::array::from_fn(|_| match next() % 7 {
                    0 => f32::NAN,
                    1 => f32::INFINITY,
                    2 => f32::NEG_INFINITY,
                    level => level as f32 / 8.0,
                })
            });
            check_cover(&triangle, (next() % 8) as i32, before);
        }
    }

    #[test]
    fn покрытие_проверяет_пустые_строки_границы_и_равную_глубину() {
        let mut triangle = triangle(
            [[0.125, 0.125], [32.0, 0.125], [0.125, 8.0]],
            [0.5, 0.0, 0.0],
        );
        triangle.max_x = 31;
        for y in [-1, 0, 7, 8] {
            check_cover(&triangle, y, [[0.5, 1.0, 0.25, f32::INFINITY]; 32]);
        }
        triangle.depth = [-0.0; 3];
        check_cover(&triangle, 0, [[0.0, 1.0, -0.0, f32::INFINITY]; 32]);
        triangle.depth = [0.5, -0.125, 0.0625];
        check_cover(&triangle, 0, [[0.5; 4]; 32]);
    }

    #[test]
    fn расстояние_до_начала_строки_округляется_один_раз() {
        let mut triangle = triangle(
            [[0.375, 0.0], [32.0, 0.0], [32.0, 8.0]],
            [0.0, 1.0 / 16_777_216.0, 0.0],
        );
        triangle.min_x = -16_777_216;
        triangle.max_x = 31;
        triangle.edges = [
            Edge {
                side: Side::Left,
                start: 0.375,
                slope: 0.0,
            },
            Edge {
                side: Side::Right,
                start: 32.0,
                slope: 0.0,
            },
            Edge {
                side: Side::Closed,
                start: 1.0,
                slope: 0.0,
            },
        ];
        check_cover(&triangle, 0, [[f32::INFINITY; 4]; 32]);
    }

    #[test]
    fn average_matches_rgba_channels() {
        let mut state = 7_u32;
        for iteration in 0..4000 {
            let mut bytes = || {
                state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                match state >> 28 {
                    0 => 255,
                    1 => 0,
                    _ => (state >> 20) as u8,
                }
            };
            let mut colors: [[u8; 4]; 4] =
                std::array::from_fn(|_| std::array::from_fn(|_| bytes()));
            for lane in 1..4 {
                if iteration >> lane & 1 == 1 {
                    colors[lane] = colors[lane - 1];
                }
            }
            let expected = std::array::from_fn(|axis| {
                ((colors.iter().map(|c| u16::from(c[axis])).sum::<u16>() + 2) / 4) as u8
            });
            assert_eq!(unpacked(average(colors.map(packed))), expected);
        }
    }

    #[test]
    fn perspective_shares_and_blend_rounding() {
        let mut tri = triangle([[0.0, 0.0], [4.0, 0.0], [0.0, 4.0]], [0.5, 0.0, 0.0]);
        tri.weight = [1.0, 2.0, 1.0];
        tri.weight_x = [-1.0; 3];
        let (normalized, sum) = shares(&tri, 0, 0);
        assert_eq!(sum, [4.0, 1.0, -2.0, -5.0]);
        assert_eq!(normalized.map(|weight| weight[0]), [0.25, 0.5, 0.25]);
        assert_eq!(normalized.map(|weight| weight[2]), [1.0 / 3.0; 3]);
        assert_eq!(
            composite([255, 0, 0, 1], 0.5, [0, 0, 255, 255]),
            [128, 0, 128, 255]
        );
        assert_eq!(bytes([f32::NAN, 0.5, 2.0, 0.0]), [0, 128, 255, 255]);
    }
}
