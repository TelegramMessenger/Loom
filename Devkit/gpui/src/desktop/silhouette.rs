use super::{
    shade::Content,
    shader::{Arguments, positive},
};
use std::array::from_fn;

const FINEST: f32 = 32.;
const TAILS: f32 = 3.;

pub fn finest(arguments: &Arguments) -> f32 {
    let [radius, sigma, ..] = arguments[0];
    FINEST / radius.abs().max(sigma).max(f32::MIN_POSITIVE)
}

fn spread(content: &Content<'_>, radius: f32, shrink: bool) -> Vec<Vec<u8>> {
    let (columns, rows) = (content.columns, content.pixels.len() / content.columns);
    let margin = radius.ceil() as usize;
    let width = columns + 2 * margin;
    let mut levels = vec![Vec::new(); (2 * margin + 1).ilog2() as usize + 1];
    let mut planes = Vec::new();
    for reach in radius as usize..=margin {
        let mut plane = vec![if shrink { 255 } else { 0 }; content.pixels.len()];
        let border = if shrink { reach } else { 0 };
        if columns > 2 * border && rows > 2 * border {
            if shrink {
                for row in plane
                    .chunks_exact_mut(columns)
                    .skip(border)
                    .take(rows - 2 * border)
                {
                    row[border..columns - border].fill(0);
                }
            }
            for down in 0..=reach {
                let half = (reach * (reach + 1) - down * down).isqrt();
                levels[(2 * half + 1).ilog2() as usize].push((planes.len(), border, down, half));
            }
        }
        planes.push(plane);
    }
    if levels.iter().all(Vec::is_empty) {
        return planes;
    }
    let mut row = vec![0; width];
    let mut next = vec![0; width];
    for (y, pixels) in content.pixels.chunks_exact(columns).enumerate() {
        row[..margin].fill(0);
        row[margin + columns..].fill(0);
        let middle = &mut row[margin..margin + columns];
        for (v, pixel) in middle.iter_mut().zip(pixels) {
            *v = if shrink { 255 - pixel[3] } else { pixel[3] };
        }
        if middle.iter().all(|&v| v == 0) {
            continue;
        }
        for (level, offsets) in levels.iter().enumerate() {
            let span = 1 << level;
            if level > 0 {
                for ((v, a), b) in next.iter_mut().zip(&row).zip(&row[span / 2..]) {
                    *v = (*a).max(*b);
                }
                std::mem::swap(&mut row, &mut next);
            }
            for &(index, border, down, half) in offsets {
                let left = &row[margin + border - half..];
                let right = &row[margin + border + half + 1 - span..];
                let mut scatter = |to: usize| {
                    if (border..rows - border).contains(&to) {
                        let start = to * columns;
                        let out = &mut planes[index][start + border..start + columns - border];
                        for ((out, a), b) in out.iter_mut().zip(left).zip(right) {
                            *out = (*out).max(*a).max(*b);
                        }
                    }
                };
                scatter(y + down);
                if down > 0 && down <= y {
                    scatter(y - down);
                }
            }
        }
    }
    planes
}

fn add(sums: &mut [f32], row: &[f32], share: f32) {
    for (sum, v) in sums.iter_mut().zip(row) {
        *sum += v * share;
    }
}

fn soften(
    plane: &mut [f32],
    columns: usize,
    sigma: f32,
    out: &mut [[u8; 4]],
    color: impl Fn(f32) -> [u8; 4],
) {
    let reach = (TAILS * sigma).ceil() as usize;
    let mut weights: Vec<_> = (0..=2 * reach)
        .map(|i| (-0.5 * ((i as f32 - reach as f32) / sigma).powi(2)).exp())
        .collect();
    let inv_total = 1. / weights.iter().sum::<f32>();
    for weight in &mut weights {
        *weight *= inv_total;
    }
    let mut sums = vec![0.; columns];
    let mut bounds = Vec::with_capacity(plane.len() / columns);
    for row in plane.chunks_exact_mut(columns) {
        let Some(first) = row.iter().position(|&v| v != 0.) else {
            bounds.push(0..0);
            continue;
        };
        let end = row.iter().rposition(|&v| v != 0.).unwrap() + 1;
        let range = first.saturating_sub(reach)..(end + reach).min(columns);
        sums[range.clone()].fill(0.);
        for (i, &share) in weights.iter().enumerate() {
            let start = first.max(i.saturating_sub(reach));
            let skip = start + reach - i;
            if start < end && skip < columns {
                add(&mut sums[skip..], &row[start..end], share);
            }
        }
        row[range.clone()].copy_from_slice(&sums[range.clone()]);
        bounds.push(range);
    }
    for (y, pixels) in out.chunks_exact_mut(columns).enumerate() {
        sums.fill(0.);
        let start = y.saturating_sub(reach);
        let end = (y + reach + 1).min(bounds.len());
        for (from, range) in (start..end).zip(&bounds[start..end]) {
            if !range.is_empty() {
                let row = &plane[from * columns..];
                add(
                    &mut sums[range.clone()],
                    &row[range.clone()],
                    weights[from + reach - y],
                );
            }
        }
        for (pixel, &alpha) in pixels.iter_mut().zip(&sums) {
            *pixel = color(alpha);
        }
    }
}

pub fn draw(content: &Content<'_>, arguments: &Arguments) -> Vec<u8> {
    let density = (content.density[0] * content.density[1]).sqrt();
    let [radius, sigma, gain, bias] = arguments[0];
    let shrink = radius < 0.;
    let [radius, sigma] = [radius.abs(), sigma].map(|v| (v * density).clamp(0., 2. * FINEST));
    let ([r, g, b, a], inverted, gain) = (arguments[1], arguments[2][0] > 0., positive(gain, 1.));
    let color = |alpha: f32| {
        let cover = (alpha / 255. * gain + bias).clamp(0., 1.);
        let cover = a * if inverted { 1. - cover } else { cover };
        let [r, g, b, a]: [u8; 4] = from_fn(|i| ([r, g, b, 1.][i] * cover * 255. + 0.5) as u8);
        [r.min(a), g.min(a), b.min(a), a]
    };
    let part = radius.fract();
    let blur = sigma > 0.01;
    let mut out = vec![0; content.pixels.len() * 4];
    let pixels = out.as_chunks_mut::<4>().0;
    let planes = if radius <= 0. {
        Vec::new()
    } else {
        spread(content, radius, shrink)
    };
    let alpha = |v: u8| if shrink { 255 - v } else { v };
    if !blur && part == 0. {
        let table: [_; 256] = from_fn(|i| color(i as f32));
        if let Some(plane) = planes.first() {
            for (pixel, &v) in pixels.iter_mut().zip(plane) {
                *pixel = table[alpha(v) as usize];
            }
        } else {
            for (pixel, source) in pixels.iter_mut().zip(content.pixels) {
                *pixel = table[source[3] as usize];
            }
        }
        return out;
    }
    let mut plane: Vec<f32> = if planes.is_empty() {
        content
            .pixels
            .iter()
            .map(|pixel| f32::from(pixel[3]))
            .collect()
    } else if part == 0. {
        planes[0].iter().map(|&v| f32::from(alpha(v))).collect()
    } else {
        let mixed = planes[0]
            .iter()
            .zip(planes.last().unwrap())
            .map(|(&near, &far)| {
                let v = f32::from(near) * (1. - part) + f32::from(far) * part;
                if shrink { 255. - v } else { v }
            });
        if !blur {
            for (pixel, v) in pixels.iter_mut().zip(mixed) {
                *pixel = color(v);
            }
            return out;
        }
        mixed.collect()
    };
    drop(planes);
    soften(&mut plane, content.columns, sigma, pixels, color);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const SIDE: usize = 41;
    const WHITE: [f32; 4] = [1.; 4];

    fn alphas(look: [f32; 4], tint: [f32; 4], invert: f32, inside: impl Fn(usize, usize) -> bool) -> Vec<[u8; 4]> {
        let pixels: Vec<_> = (0..SIDE * SIDE).map(|i| if inside(i % SIDE, i / SIDE) { [0, 90, 0, 255] } else { [0; 4] }).collect();
        let content = Content { pixels: &pixels, columns: SIDE, rows: SIDE, origin: [0.; 2], density: [2.; 2] };
        let mut arguments = [[0.; 4]; 8];
        arguments[..3].copy_from_slice(&[look, tint, [invert, 0., 0., 0.]]);
        draw(&content, &arguments).as_chunks::<4>().0.to_vec()
    }

    fn square(x: usize, y: usize) -> bool {
        (15..26).contains(&x) && (15..26).contains(&y)
    }

    fn area(shown: &[[u8; 4]]) -> f32 {
        shown.iter().map(|pixel| f32::from(pixel[3]) / 255.).sum()
    }

    #[test]
    fn a_radius_grows_and_shrinks_the_outline() {
        let at = |shown: &[[u8; 4]], x: usize, y: usize| shown[y * SIDE + x][3];
        let grown = alphas([4., 0., 0., 0.], WHITE, 0., square);
        assert_eq!([6, 7, 33, 34].map(|x| at(&grown, x, 20)), [0, 255, 255, 0]);
        assert_eq!((at(&grown, 9, 9), at(&grown, 8, 8)), (255, 0));
        let half = alphas([0.25, 0., 0., 0.], WHITE, 0., square);
        assert_eq!([13, 14, 15].map(|x| at(&half, x, 20)), [0, 128, 255]);
        let shrunk = alphas([-2., 0., 0., 0.], WHITE, 0., square);
        assert_eq!([18, 19, 21, 22].map(|x| at(&shrunk, x, 20)), [0, 255, 255, 0]);
        assert_eq!(area(&alphas([-3., 0., 0., 0.], WHITE, 0., square)), 0.);
        let full = alphas([-1., 0., 0., 0.], WHITE, 0., |_, _| true);
        assert_eq!([1, 2, 38, 39].map(|x| at(&full, x, 20)), [0, 255, 255, 0]);
    }

    #[test]
    fn a_large_disc_is_round() {
        let shown = alphas([8., 0., 0., 0.], WHITE, 0., |x, y| (x, y) == (20, 20));
        let wanted = std::f32::consts::PI * 16.5 * 16.5;
        assert!((area(&shown) - wanted).abs() < 0.03 * wanted, "{} {wanted}", area(&shown));
    }

    #[test]
    fn a_blur_keeps_the_area_and_a_threshold_restores_the_edge() {
        let soft = alphas([0., 1., 0., 0.], WHITE, 0., square);
        assert!((area(&soft) - 121.).abs() < 1., "{}", area(&soft));
        assert!((90..165).contains(&soft[20 * SIDE + 15][3]));
        let cut = alphas([0., 1., 255., 0.5 - 0.5 * 255.], WHITE, 0., square);
        assert!(cut[20 * SIDE + 15][3] == 255 && cut[20 * SIDE + 14][3] == 0 && cut[15 * SIDE + 15][3] == 0);
    }

    #[test]
    fn the_silhouette_takes_one_color_and_can_be_inverted() {
        let tint = [1., 0.5, 0., 0.5];
        let shown = alphas([0.; 4], tint, 0., square);
        assert_eq!((shown[20 * SIDE + 20], shown[0]), ([128, 64, 0, 128], [0; 4]));
        let inverted = alphas([0.; 4], tint, 1., square);
        assert_eq!((inverted[20 * SIDE + 20], inverted[0]), ([0; 4], [128, 64, 0, 128]));
    }

    #[test]
    fn a_large_radius_lowers_the_resolution() {
        let look = |radius: f32, sigma: f32| finest(&[[radius, sigma, 0., 0.], [0.; 4], [0.; 4], [0.; 4], [0.; 4], [0.; 4], [0.; 4], [0.; 4]]);
        assert_eq!((look(-64., 8.), look(2., 64.)), (0.5, 0.5));
        assert!(look(0., 0.) > 1e6);
    }
}
