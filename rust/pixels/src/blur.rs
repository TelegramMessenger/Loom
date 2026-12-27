use crate::blocks::rounded;
use crate::number::{least, most};
use crate::power::Power;
use crate::strips::{Block, across, down, share, workers};

#[derive(Clone, Copy, Debug)]
pub struct Blur {
    pub radius: f32,
    pub radius_y: f32,
    pub within: Option<[f32; 4]>,
    pub extends_edges: bool,
    pub linear_light: bool,
    pub size: [f64; 2],
    pub scale: f64,
}

fn float_count(bytes: &[u8], width: usize, height: usize, stride: usize) -> Option<usize> {
    let row = width.checked_mul(4).filter(|&row| row > 0 && row <= stride)?;
    let count = row.checked_mul(height).filter(|&count| count > 0)?;
    if bytes.len() < row || height - 1 > (bytes.len() - row) / stride {
        return None;
    }
    Some(count)
}

pub fn floats(bytes: &[u8], width: usize, height: usize, stride: usize) -> Option<Vec<f32>> {
    let count = float_count(bytes, width, height, stride)?;
    let mut result = vec![0.0; count];
    read_rows(bytes, width * 4, stride, &mut result);
    Some(result)
}

pub fn floats_into(bytes: &[u8], width: usize, height: usize, stride: usize, result: &mut [f32]) -> bool {
    if float_count(bytes, width, height, stride) != Some(result.len()) {
        return false;
    }
    read_rows(bytes, width * 4, stride, result);
    true
}

fn read_rows(bytes: &[u8], row: usize, stride: usize, result: &mut [f32]) {
    for (input, output) in bytes.chunks(stride).zip(result.chunks_exact_mut(row)) {
        for (out, &byte) in output.iter_mut().zip(input) {
            *out = f32::from(byte) / 255.0;
        }
    }
}

pub fn bytes(floats: &[f32]) -> Vec<u8> {
    let mut bytes = vec![0; floats.len()];
    bytes_into(floats, &mut bytes);
    bytes
}

pub fn bytes_into(floats: &[f32], bytes: &mut [u8]) -> bool {
    if floats.len() != bytes.len() {
        return false;
    }
    let (blocks, rest) = floats.as_chunks();
    for (out, colors) in bytes.chunks_mut(64).zip(blocks) {
        out.copy_from_slice(rounded(colors).as_flattened());
    }
    let mut colors = [0.0; 64];
    colors[..rest.len()].copy_from_slice(rest);
    bytes[blocks.len() * 64..].copy_from_slice(&rounded(&colors).as_flattened()[..rest.len()]);
    true
}

fn is_full(pixels: &[f32], width: usize, height: usize) -> bool {
    !pixels.is_empty() && width.checked_mul(height).and_then(|count| count.checked_mul(4)) == Some(pixels.len())
}

pub fn blur(pixels: &mut [f32], width: usize, height: usize, look: &Blur) -> bool {
    if !is_full(pixels, width, height) {
        return false;
    }
    let scale = look.scale as f32;
    let side = |points: f64| most(1.0, (points * look.scale).ceil()) as f32;
    let sigma_x = look.radius * scale * width as f32 / side(look.size[0]);
    let sigma_y = look.radius_y * scale * height as f32 / side(look.size[1]);
    if !(most(sigma_x, sigma_y) > 0.01 || look.within.is_some()) {
        return true;
    }
    if look.linear_light {
        to_linear(pixels);
    }
    if let Some(within) = look.within {
        extend(pixels, width, height, within);
    }
    convolve(pixels, width, height, true, &kernel(sigma_x), look.extends_edges);
    convolve(pixels, width, height, false, &kernel(sigma_y), look.extends_edges);
    if look.linear_light {
        to_gamma(pixels);
    }
    true
}

pub fn kernel(sigma: f32) -> Vec<f32> {
    if !sigma.is_finite() || sigma <= 0.01 {
        return vec![1.0];
    }
    let reach = least(4096.0, most(1.0, (sigma * 3.0).ceil())) as i64;
    let spread = f64::from(2.0 * sigma * sigma);
    let weights: Vec<f32> = (-reach..=reach).map(|k| (-((k * k) as f64) / spread).exp() as f32).collect();
    let total = weights.iter().fold(0.0, |total: f32, weight| total + weight);
    weights.iter().map(|weight| weight / total).collect()
}

pub fn taps(sigma: f32) -> Vec<f32> {
    if !sigma.is_finite() || sigma <= 0.01 {
        return vec![0.0, 1.0];
    }
    let reach = (sigma * 3.0).ceil().clamp(1.0, 126.0) as usize;
    let spread = f64::from(2.0 * sigma * sigma);
    let mut total = 1.0;
    let mut taps = Vec::with_capacity(2 + 2 * reach.div_ceil(2));
    taps.extend([0.0, 1.0]);
    let weight = |k: usize| (-((k * k) as f64) / spread).exp() as f32;
    for k in (1..=reach).step_by(2) {
        let first = weight(k);
        let second = if k < reach { weight(k + 1) } else { 0.0 };
        let sum = first + second;
        if sum == 0.0 {
            break;
        }
        total += 2.0 * first;
        total += 2.0 * second;
        taps.extend([(k as f32 * first + (k + 1) as f32 * second) / sum, sum]);
    }
    for value in taps.iter_mut().skip(1).step_by(2) {
        *value /= total;
    }
    taps
}

pub fn extend(pixels: &mut [f32], width: usize, height: usize, within: [f32; 4]) -> bool {
    if !is_full(pixels, width, height) {
        return false;
    }
    let edge = |value: f32, limit: usize, fallback: usize| {
        if value.is_finite() {
            most(0.0, least(limit as f32, value)) as usize
        } else if value > 0.0 {
            limit
        } else if value < 0.0 {
            0
        } else {
            fallback
        }
    };
    let (last_x, last_y) = (width - 1, height - 1);
    let left = edge((within[0] * width as f32).round(), last_x, 0);
    let top = edge((within[1] * height as f32).round(), last_y, 0);
    let right = left.max(edge((within[2] * width as f32 - 0.5).floor(), last_x, last_x));
    let bottom = top.max(edge((within[3] * height as f32 - 0.5).floor(), last_y, last_y));
    let row = width * 4;
    for line in pixels.chunks_exact_mut(row).skip(top).take(bottom - top + 1) {
        let (line, _) = line.as_chunks_mut::<4>();
        let (first, last) = (line[left], line[right]);
        line[..left].fill(first);
        line[right + 1..].fill(last);
    }
    for y in 0..top {
        pixels.copy_within(top * row..(top + 1) * row, y * row);
    }
    for y in bottom + 1..height {
        pixels.copy_within(bottom * row..(bottom + 1) * row, y * row);
    }
    true
}

pub fn convolve(
    pixels: &mut [f32],
    width: usize,
    height: usize,
    horizontal: bool,
    kernel: &[f32],
    extends_edges: bool,
) -> bool {
    if !is_full(pixels, width, height) {
        return false;
    }
    if kernel.len() > 1 {
        let before = kernel.len() / 2;
        let edges = (before, kernel.len() - 1 - before);
        let sum = |strip: &mut [Floats], length: usize| {
            if extends_edges {
                let end = before + length;
                let (first, last) = (strip[before], strip[end - 1]);
                strip[..before].fill(first);
                strip[end..].fill(last);
            } else {
                strip[..before].fill([[0.0; 4]; LANES]);
            }
            weighted_sums(strip, length, kernel);
        };
        let pixels = pixels.as_chunks_mut().0;
        if horizontal {
            across::<f32, LANES>(pixels, width, edges, sum);
        } else {
            down::<f32, LANES>(pixels, width, edges, sum);
        }
    }
    true
}

const LANES: usize = 4;

type Floats = Block<f32, LANES>;

fn weighted_sums(mut strip: &mut [Floats], length: usize, kernel: &[f32]) {
    for _ in 0..length / 4 {
        let sums = weighted_sum::<4>(strip, kernel);
        strip[..4].copy_from_slice(&sums);
        strip = &mut strip[4..];
    }
    for _ in 0..length % 4 {
        strip[0] = weighted_sum::<1>(strip, kernel)[0];
        strip = &mut strip[1..];
    }
}

fn weighted_sum<const N: usize>(source: &[Floats], kernel: &[f32]) -> [Floats; N] {
    let mut sums = [[[0.0; 4]; LANES]; N];
    for (blocks, weight) in source.windows(N).zip(kernel) {
        for (sum, block) in sums.iter_mut().zip(blocks) {
            for (channel, value) in sum.as_flattened_mut().iter_mut().zip(block.as_flattened()) {
                *channel += value * weight;
            }
        }
    }
    sums
}

fn each_color(pixels: &mut [f32], change: impl Fn(f32) -> f32 + Sync) {
    let count = pixels.len() / 4;
    let workers = workers(count * 8, count);
    share(pixels.chunks_mut(count.div_ceil(workers) * 4), workers, |part| {
        for [red, green, blue, alpha] in part.as_chunks_mut::<4>().0 {
            if *alpha > 0.0 {
                for channel in [red, green, blue] {
                    *channel = change(*channel / *alpha) * *alpha;
                }
            }
        }
    });
}

fn to_linear(pixels: &mut [f32]) {
    let power = Power::new(2.4);
    let linear = |value: f32| {
        if value <= 0.04045 { value / 12.92 } else { power.of(f64::from((value + 0.055) / 1.055), |power| power) }
    };
    let steps: Vec<f32> = (0..=255).map(|step| linear(step as f32 / 255.0)).collect();
    each_color(pixels, |value| {
        let value = least(1.0, value);
        let step = (most(0.0, value) * 255.0).round() as usize;
        if step as f32 / 255.0 == value { steps[step] } else { linear(value) }
    });
}

fn to_gamma(pixels: &mut [f32]) {
    let power = Power::new(1.0 / 2.4);
    each_color(pixels, |value| {
        let value = most(0.0, least(1.0, value));
        if value <= 0.0031308 { value * 12.92 } else { power.of(f64::from(value), |power| 1.055 * power - 0.055) }
    });
}
