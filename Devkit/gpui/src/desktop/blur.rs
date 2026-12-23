use std::ops::Range;

pub const REACH: f32 = 3.;
const CELLS_PER_SIGMA: f32 = 4.;
const MAX_CELLS: f32 = 512.;

pub const SOURCE_SIDE: u32 = 512;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shape {
    pub frame: [f32; 2],
    pub picture: [f32; 4],
}

pub struct Blurred {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

impl Shape {
    pub fn new(frame: [f32; 2], picture: [f32; 4], sigma: f32) -> Option<Self> {
        let rounded = |v: f32| (v / sigma * 256.).round() / 256.;
        let shape = Self { frame: frame.map(rounded), picture: picture.map(rounded) };
        let sizes = [shape.frame[0], shape.frame[1], shape.picture[2], shape.picture[3]];
        let drawable = sigma > 0. && sizes.iter().all(|v| *v > 0.) && shape.picture.iter().chain(&shape.frame).all(|v| v.is_finite());
        (drawable && shape.frame[0].max(shape.frame[1]) + 2. * REACH <= 2. * MAX_CELLS).then_some(shape)
    }
}

pub fn reduce(source: &[[u8; 4]], size: (u32, u32), premultiplied: bool) -> (u32, u32, Vec<u8>) {
    reduce_to(SOURCE_SIDE, source, size, premultiplied)
}

pub fn reduce_to(most: u32, source: &[[u8; 4]], size: (u32, u32), premultiplied: bool) -> (u32, u32, Vec<u8>) {
    if size.0 > 0 && size.1 > 0 && size.0.max(size.1) <= most {
        let pixels = &source[..size.0 as usize * size.1 as usize];
        let out = if premultiplied {
            pixels.as_flattened().to_vec()
        } else {
            pixels.iter().map(|pixel| {
                let a = u32::from(pixel[3]);
                let channel = |c: u8| ((u32::from(c) * a + 127) / 255) as u8;
                [channel(pixel[0]), channel(pixel[1]), channel(pixel[2]), pixel[3]]
            }).collect::<Vec<_>>().into_flattened()
        };
        return (size.0, size.1, out);
    }
    if premultiplied { reduce_pixels::<true>(most, source, size) } else { reduce_pixels::<false>(most, source, size) }
}

fn reduce_pixels<const PREMULTIPLIED: bool>(most: u32, source: &[[u8; 4]], size: (u32, u32)) -> (u32, u32, Vec<u8>) {
    let largest = size.0.max(size.1).max(most);
    let shrink = |side: u32| ((u64::from(side) * u64::from(most) / u64::from(largest)) as u32).max(1);
    let (width, height) = (shrink(size.0), shrink(size.1));
    let (src_w, src_h, out_w, out_h) = (size.0 as usize, size.1 as usize, width as usize, height as usize);
    let (col_q, col_r) = (src_w / out_w, src_w % out_w);
    let (row_q, row_r) = (src_h / out_h, src_h % out_h);
    let mut out = vec![[0_u8; 4]; out_w * out_h];
    let mut row_start = 0_usize;
    let mut row_acc = 0_usize;
    for y in 0..out_h {
        row_acc += row_r;
        let row_len = if row_acc >= out_h {
            row_acc -= out_h;
            row_q + 1
        } else {
            row_q
        };
        let row_end = row_start + row_len;
        let row_count = row_len as u32;
        let mut col_start = 0_usize;
        let mut col_acc = 0_usize;
        for dst in &mut out[y * out_w..(y + 1) * out_w] {
            col_acc += col_r;
            let col_len = if col_acc >= out_w {
                col_acc -= out_w;
                col_q + 1
            } else {
                col_q
            };
            let col_end = col_start + col_len;
            let (mut s0, mut s1, mut s2, mut s3) = (0_u32, 0_u32, 0_u32, 0_u32);
            for row in row_start..row_end {
                let row_pixels = &source[row * src_w + col_start..row * src_w + col_end];
                if PREMULTIPLIED {
                    for &pixel in row_pixels {
                        s0 += u32::from(pixel[0]);
                        s1 += u32::from(pixel[1]);
                        s2 += u32::from(pixel[2]);
                        s3 += u32::from(pixel[3]);
                    }
                } else {
                    let all_opaque = row_pixels.first().is_some_and(|p| p[3] == 255)
                        && row_pixels.iter().all(|p| p[3] == 255);
                    if all_opaque {
                        for &pixel in row_pixels {
                            s0 += u32::from(pixel[0]);
                            s1 += u32::from(pixel[1]);
                            s2 += u32::from(pixel[2]);
                        }
                        s3 += 255 * row_pixels.len() as u32;
                    } else {
                        for &pixel in row_pixels {
                            let alpha = u32::from(pixel[3]);
                            s0 += (u32::from(pixel[0]) * alpha + 127) / 255;
                            s1 += (u32::from(pixel[1]) * alpha + 127) / 255;
                            s2 += (u32::from(pixel[2]) * alpha + 127) / 255;
                            s3 += alpha;
                        }
                    }
                }
            }
            let count = row_count * col_len as u32;
            let half = count / 2;
            let denom = count.max(1);
            *dst = [
                ((s0 + half) / denom) as u8,
                ((s1 + half) / denom) as u8,
                ((s2 + half) / denom) as u8,
                ((s3 + half) / denom) as u8,
            ];
            col_start = col_end;
        }
        row_start = row_end;
    }
    (width, height, out.into_flattened())
}

#[inline]
fn overlap(low: f32, high: f32, index: usize) -> f32 {
    (high.min(index as f32 + 1.) - low.max(index as f32)).max(0.)
}

#[inline]
fn cell_span(index: usize, step: f32, limit: f32, start: f32, length: f32, scale: f32, count: usize) -> Option<(f32, f32, f32)> {
    let low = (index as f32 * step - REACH).max(0.).max(start);
    let high = ((index as f32 + 1.) * step - REACH).min(limit).min(start + length);
    (high > low).then(|| {
        let (low, high) = ((low - start) * scale, ((high - start) * scale).min(count as f32));
        (low, high, (high - low) / (step * scale))
    })
}

fn kernel(sigma: f32) -> Vec<f32> {
    let radius = (sigma * REACH).ceil() as usize;
    let inv_two_sigma_sq = -0.5 / (sigma * sigma);
    let mut weights = vec![0_f32; radius * 2 + 1];
    weights[radius] = 1.;
    let mut sum = 1_f32;
    for i in 1..=radius {
        let w = ((i * i) as f32 * inv_two_sigma_sq).exp();
        weights[radius - i] = w;
        weights[radius + i] = w;
        sum += w + w;
    }
    let inv_sum = 1. / sum;
    for w in &mut weights {
        *w *= inv_sum;
    }
    weights
}

fn smooth_horizontal(src: &[[f32; 4]], dst: &mut [[f32; 4]], width: usize, y_range: Range<usize>, kernel: &[f32]) {
    let radius = kernel.len() / 2;
    let klen = kernel.len();
    for y in y_range {
        let base = y * width;
        let src_row = &src[base..base + width];
        let dst_row = &mut dst[base..base + width];
        let left_end = width.min(radius);
        for (x, out) in dst_row[..left_end].iter_mut().enumerate() {
            let k_start = radius - x;
            let take = (width + k_start).min(klen) - k_start;
            let (mut s0, mut s1, mut s2, mut s3) = (0_f32, 0_f32, 0_f32, 0_f32);
            for (cell, &w) in src_row[..take].iter().zip(&kernel[k_start..k_start + take]) {
                s0 += cell[0] * w;
                s1 += cell[1] * w;
                s2 += cell[2] * w;
                s3 += cell[3] * w;
            }
            *out = [s0, s1, s2, s3];
        }
        let inner_end = width.saturating_sub(radius);
        if left_end < inner_end {
            for (x, out) in dst_row[left_end..inner_end].iter_mut().enumerate() {
                let window = &src_row[x..x + klen];
                let (mut s0, mut s1, mut s2, mut s3) = (0_f32, 0_f32, 0_f32, 0_f32);
                for (cell, &w) in window.iter().zip(kernel) {
                    s0 += cell[0] * w;
                    s1 += cell[1] * w;
                    s2 += cell[2] * w;
                    s3 += cell[3] * w;
                }
                *out = [s0, s1, s2, s3];
            }
        }
        let right_start = inner_end.max(left_end);
        for x in right_start..width {
            let s_start = x.saturating_sub(radius);
            let k_start = radius - (x - s_start);
            let take = (width - s_start).min(klen - k_start);
            let (mut s0, mut s1, mut s2, mut s3) = (0_f32, 0_f32, 0_f32, 0_f32);
            for (cell, &w) in src_row[s_start..s_start + take].iter().zip(&kernel[k_start..k_start + take]) {
                s0 += cell[0] * w;
                s1 += cell[1] * w;
                s2 += cell[2] * w;
                s3 += cell[3] * w;
            }
            dst_row[x] = [s0, s1, s2, s3];
        }
    }
}

#[inline]
fn quantize_pixel(r: f32, g: f32, b: f32, a: f32) -> [u8; 4] {
    let alpha = (a.clamp(0., 255.) + 0.5) as u8;
    let max_c = alpha as f32;
    [
        (r.clamp(0., max_c) + 0.5) as u8,
        (g.clamp(0., max_c) + 0.5) as u8,
        (b.clamp(0., max_c) + 0.5) as u8,
        alpha,
    ]
}

fn smooth_vertical_to_bytes(
    src: &[[f32; 4]],
    acc: &mut [[f32; 4]],
    pixels: &mut [u8],
    width: usize,
    height: usize,
    y_range: Range<usize>,
    kernel: &[f32],
) {
    let radius = kernel.len() / 2;
    let src_f = src.as_flattened();
    let row_f = width * 4;
    let out_rows = pixels.as_chunks_mut::<4>().0;
    let w0 = kernel[radius];
    for y in 0..height {
        let dst_row = &mut out_rows[y * width..(y + 1) * width];
        if y >= y_range.start + radius && y + radius < y_range.end {
            let mid = &src_f[y * row_f..(y + 1) * row_f];
            let mut x = 0_usize;
            while x + 4 <= width {
                let c = x * 4;
                let mut tile = [0_f32; 16];
                let mid_tile = &mid[c..c + 16];
                for j in 0..16 {
                    tile[j] = mid_tile[j] * w0;
                }
                for i in 1..=radius {
                    let w = kernel[radius + i];
                    let a_base = (y - i) * row_f + c;
                    let b_base = (y + i) * row_f + c;
                    let ar = &src_f[a_base..a_base + 16];
                    let br = &src_f[b_base..b_base + 16];
                    for j in 0..16 {
                        tile[j] += (ar[j] + br[j]) * w;
                    }
                }
                dst_row[x] = quantize_pixel(tile[0], tile[1], tile[2], tile[3]);
                dst_row[x + 1] = quantize_pixel(tile[4], tile[5], tile[6], tile[7]);
                dst_row[x + 2] = quantize_pixel(tile[8], tile[9], tile[10], tile[11]);
                dst_row[x + 3] = quantize_pixel(tile[12], tile[13], tile[14], tile[15]);
                x += 4;
            }
            for rx in x..width {
                let c = rx * 4;
                let (mut s0, mut s1, mut s2, mut s3) = (mid[c] * w0, mid[c + 1] * w0, mid[c + 2] * w0, mid[c + 3] * w0);
                for i in 1..=radius {
                    let w = kernel[radius + i];
                    let a_base = (y - i) * row_f + c;
                    let b_base = (y + i) * row_f + c;
                    s0 += (src_f[a_base] + src_f[b_base]) * w;
                    s1 += (src_f[a_base + 1] + src_f[b_base + 1]) * w;
                    s2 += (src_f[a_base + 2] + src_f[b_base + 2]) * w;
                    s3 += (src_f[a_base + 3] + src_f[b_base + 3]) * w;
                }
                dst_row[rx] = quantize_pixel(s0, s1, s2, s3);
            }
            continue;
        }
        let sy_start = y.saturating_sub(radius).max(y_range.start);
        let sy_end = (y + radius + 1).min(height).min(y_range.end);
        if sy_start >= sy_end {
            dst_row.fill([0; 4]);
            continue;
        }
        let k_offset = radius + sy_start - y;
        let first_w = kernel[k_offset];
        let first_src = &src[sy_start * width..(sy_start + 1) * width];
        for (total, cell) in acc.iter_mut().zip(first_src) {
            *total = [cell[0] * first_w, cell[1] * first_w, cell[2] * first_w, cell[3] * first_w];
        }
        for (step, sy) in (sy_start + 1..sy_end).enumerate() {
            let w = kernel[k_offset + 1 + step];
            let src_row = &src[sy * width..(sy + 1) * width];
            for (total, cell) in acc.iter_mut().zip(src_row) {
                total[0] += cell[0] * w;
                total[1] += cell[1] * w;
                total[2] += cell[2] * w;
                total[3] += cell[3] * w;
            }
        }
        for (dst, cell) in dst_row.iter_mut().zip(acc.iter()) {
            *dst = quantize_pixel(cell[0], cell[1], cell[2], cell[3]);
        }
    }
}

fn rasterize<const PREMULTIPLIED: bool>(
    source: &[[u8; 4]],
    columns: usize,
    rows: usize,
    width: usize,
    height: usize,
    h: f32,
    py: f32,
    ph: f32,
    scale_y: f32,
    step_y: f32,
    x_first: usize,
    x_spans: &[(f32, f32, f32)],
    cells: &mut [[f32; 4]],
) -> Range<usize> {
    let mut y_min = height;
    let mut y_max = 0_usize;
    let inv_255 = 1. / 255.;
    for y in 0..height {
        let Some((top, bottom, part_y)) = cell_span(y, step_y, h, py, ph, scale_y, rows) else { continue };
        let sy_start = top as usize;
        let sy_end = (bottom.ceil() as usize).min(rows);
        let row_out = &mut cells[y * width..(y + 1) * width];
        let mut wrote = false;
        for (offset, &(left, right, part_x)) in x_spans.iter().enumerate() {
            let sx_start = left as usize;
            let sx_end = (right.ceil() as usize).min(columns);
            let total = (right - left) * (bottom - top);
            if total <= 0. || sx_start >= sx_end || sy_start >= sy_end {
                continue;
            }
            let (mut s0, mut s1, mut s2, mut s3) = (0_f32, 0_f32, 0_f32, 0_f32);
            let span_cols = sx_end - sx_start;
            let left_w = overlap(left, right, sx_start);
            let right_w = if span_cols > 1 { overlap(left, right, sx_end - 1) } else { 0. };
            let mid_x_start = sx_start + 1;
            let mid_x_end = sx_end.saturating_sub(1);
            for sy in sy_start..sy_end {
                let row_w = overlap(top, bottom, sy);
                let sr = &source[sy * columns..];
                let p0 = sr[sx_start];
                let (mut r0, mut r1, mut r2, mut r3) = if PREMULTIPLIED {
                    (
                        f32::from(p0[0]) * left_w,
                        f32::from(p0[1]) * left_w,
                        f32::from(p0[2]) * left_w,
                        f32::from(p0[3]) * left_w,
                    )
                } else {
                    let a0 = u32::from(p0[3]);
                    (
                        (u32::from(p0[0]) * a0) as f32 * left_w,
                        (u32::from(p0[1]) * a0) as f32 * left_w,
                        (u32::from(p0[2]) * a0) as f32 * left_w,
                        a0 as f32 * left_w,
                    )
                };
                if mid_x_start < mid_x_end {
                    let (mut m0, mut m1, mut m2, mut m3) = (0_u64, 0_u64, 0_u64, 0_u64);
                    for &p in &sr[mid_x_start..mid_x_end] {
                        if PREMULTIPLIED {
                            m0 += u64::from(p[0]);
                            m1 += u64::from(p[1]);
                            m2 += u64::from(p[2]);
                            m3 += u64::from(p[3]);
                        } else {
                            let a = u64::from(p[3]);
                            m0 += u64::from(p[0]) * a;
                            m1 += u64::from(p[1]) * a;
                            m2 += u64::from(p[2]) * a;
                            m3 += a;
                        }
                    }
                    r0 += m0 as f32;
                    r1 += m1 as f32;
                    r2 += m2 as f32;
                    r3 += m3 as f32;
                }
                if span_cols > 1 {
                    let p1 = sr[sx_end - 1];
                    if PREMULTIPLIED {
                        r0 += f32::from(p1[0]) * right_w;
                        r1 += f32::from(p1[1]) * right_w;
                        r2 += f32::from(p1[2]) * right_w;
                        r3 += f32::from(p1[3]) * right_w;
                    } else {
                        let a1 = u32::from(p1[3]);
                        r0 += (u32::from(p1[0]) * a1) as f32 * right_w;
                        r1 += (u32::from(p1[1]) * a1) as f32 * right_w;
                        r2 += (u32::from(p1[2]) * a1) as f32 * right_w;
                        r3 += a1 as f32 * right_w;
                    }
                }
                s0 += r0 * row_w;
                s1 += r1 * row_w;
                s2 += r2 * row_w;
                s3 += r3 * row_w;
            }
            let factor = part_x * part_y / total;
            let fc = if PREMULTIPLIED { factor } else { factor * inv_255 };
            row_out[x_first + offset] = [s0 * fc, s1 * fc, s2 * fc, s3 * factor];
            wrote = true;
        }
        if wrote {
            y_min = y_min.min(y);
            y_max = y + 1;
        }
    }
    if y_min < y_max { y_min..y_max } else { 0..0 }
}

pub fn blur(source: &[[u8; 4]], size: (u32, u32), premultiplied: bool, shape: Shape) -> Option<Blurred> {
    let Shape { frame: [w, h], picture: [px, py, pw, ph] } = shape;
    let (columns, rows) = (size.0 as usize, size.1 as usize);
    if columns == 0 || rows == 0 || source.len() < columns * rows {
        return None;
    }
    let reach = REACH;
    let cell = (1. / CELLS_PER_SIGMA).max((w.max(h) + 2. * reach) / MAX_CELLS);
    let (width, height) = (((w + 2. * reach) / cell).ceil() as usize, ((h + 2. * reach) / cell).ceil() as usize);
    let (step_x, step_y) = ((w + 2. * reach) / width as f32, (h + 2. * reach) / height as f32);
    let (scale_x, scale_y) = (columns as f32 / pw, rows as f32 / ph);
    let mut x_first = width;
    let mut x_spans = Vec::with_capacity(width);
    for x in 0..width {
        if let Some(span) = cell_span(x, step_x, w, px, pw, scale_x, columns) {
            if x_first == width {
                x_first = x;
            }
            x_spans.push(span);
        } else if x_first != width {
            break;
        }
    }
    let len = width * height;
    if x_spans.is_empty() {
        return Some(Blurred {
            width: width as u32,
            height: height as u32,
            pixels: vec![0; len * 4],
        });
    }
    let mut cells = vec![[0.; 4]; len];
    let y_range = if premultiplied {
        rasterize::<true>(source, columns, rows, width, height, h, py, ph, scale_y, step_y, x_first, &x_spans, &mut cells)
    } else {
        rasterize::<false>(source, columns, rows, width, height, h, py, ph, scale_y, step_y, x_first, &x_spans, &mut cells)
    };
    if y_range.is_empty() {
        return Some(Blurred {
            width: width as u32,
            height: height as u32,
            pixels: vec![0; len * 4],
        });
    }
    let mut scratch = vec![[0.; 4]; len];
    let kx = kernel(1. / step_x);
    let ky = kernel(1. / step_y);
    smooth_horizontal(&cells, &mut scratch, width, y_range.clone(), &kx);
    let mut pixels = vec![0_u8; len * 4];
    smooth_vertical_to_bytes(&scratch, &mut cells[..width], &mut pixels, width, height, y_range, &ky);
    Some(Blurred { width: width as u32, height: height as u32, pixels })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(b: &Blurred, x: f32, y: f32, sigma: f32) -> [u8; 4] {
        let reach = REACH * sigma;
        let across = |v: f32, count: u32| (((v + reach) / (100. + 2. * reach) * count as f32) as u32).min(count - 1);
        let i = (across(y, b.height) * b.width + across(x, b.width)) as usize * 4;
        [b.pixels[i], b.pixels[i + 1], b.pixels[i + 2], b.pixels[i + 3]]
    }

    #[test]
    fn a_flat_picture_keeps_its_color_and_fades_at_the_edge() {
        let source = vec![[200, 100, 50, 255]; 64];
        let shape = Shape::new([100., 100.], [0., 0., 100., 100.], 10.).unwrap();
        let b = blur(&source, (8, 8), false, shape).unwrap();
        assert_eq!(at(&b, 50., 50., 10.), [200, 100, 50, 255]);
        let edge = at(&b, 0.1, 50., 10.)[3];
        assert!((110..=145).contains(&edge), "{edge}");
        assert!(at(&b, -28., 50., 10.)[3] < 4);
        assert!(at(&b, 20., 50., 10.)[3] > 245);
    }

    #[test]
    fn two_halves_meet_softly_and_the_crop_is_kept() {
        let source: Vec<_> = (0..256).map(|i| if i % 16 < 8 { [255, 0, 0, 255] } else { [0, 0, 255, 255] }).collect();
        let whole = Shape::new([100., 100.], [0., 0., 100., 100.], 5.).unwrap();
        let b = blur(&source, (16, 16), false, whole).unwrap();
        let middle = at(&b, 50., 50., 5.);
        assert!((100..=155).contains(&middle[0]) && (100..=155).contains(&middle[2]), "{middle:?}");
        assert_eq!(at(&b, 25., 50., 5.), [255, 0, 0, 255]);
        let cropped = blur(&source, (16, 16), false, Shape::new([100., 100.], [-200., -100., 300., 300.], 5.).unwrap()).unwrap();
        assert_eq!(at(&cropped, 50., 50., 5.), [0, 0, 255, 255]);
    }

    #[test]
    fn clear_pixels_do_not_darken_their_neighbors() {
        let source: Vec<_> = (0..256).map(|i| if i % 16 < 8 { [255, 255, 255, 255] } else { [0, 0, 0, 0] }).collect();
        let b = blur(&source, (16, 16), false, Shape::new([100., 100.], [0., 0., 100., 100.], 5.).unwrap()).unwrap();
        for pixel in b.pixels.as_chunks::<4>().0 {
            assert!(pixel[0].abs_diff(pixel[3]) <= 1, "{pixel:?}");
        }
    }

    #[test]
    fn the_result_stays_small_and_bad_shapes_are_refused() {
        let source = vec![[1, 2, 3, 255]; 4];
        let shape = Shape::new([900., 40.], [0., 0., 900., 40.], 1.).unwrap();
        let b = blur(&source, (2, 2), false, shape).unwrap();
        assert!(b.width <= 513 && b.height <= 513);
        assert!(blur(&source, (3, 2), false, shape).is_none());
        for (frame, sigma) in [([90., 40.], 0.), ([90., 40.], f32::NAN), ([0., 5.], 1.), ([f32::INFINITY, 5.], 1.), ([9000., 5.], 1.)] {
            assert_eq!(Shape::new(frame, [0., 0., 90., 40.], sigma), None);
        }
    }

    #[test]
    fn a_scaled_view_asks_for_the_same_blur() {
        let shape = Shape::new([380., 380.], [-10., 0., 400., 380.], 44.);
        for scale in [0.5, 1.03, 2., 2.7] {
            assert_eq!(Shape::new([380. * scale; 2], [-10. * scale, 0., 400. * scale, 380. * scale], 44. * scale), shape);
        }
    }

    #[test]
    fn unscaled_images_keep_only_the_requested_pixels() {
        let source = [[255, 100, 0, 128], [3, 5, 7, 0], [1, 2, 3, 4]];
        assert_eq!(reduce(&source, (2, 1), true), (2, 1, vec![255, 100, 0, 128, 3, 5, 7, 0]));
        assert_eq!(reduce(&source, (2, 1), false), (2, 1, vec![128, 50, 0, 128, 0, 0, 0, 0]));
    }

    #[test]
    fn odd_dimensions_keep_the_last_block_and_alpha_rounding() {
        let source: Vec<_> = (0..513 * 2).map(|i| {
            if i % 513 == 512 { [0, 0, 0, 0] } else if i < 513 { [100, 0, 50, 128] } else { [0, 50, 60, 64] }
        }).collect();
        for (premultiplied, interior, edge) in [(true, [50, 25, 55, 96], [25, 13, 28, 48]), (false, [25, 7, 20, 96], [13, 3, 10, 48])] {
            let (width, height, result) = reduce(&source, (513, 2), premultiplied);
            assert_eq!((width, height, result.len()), (512, 1, 512 * 4));
            assert!(result[..511 * 4].as_chunks::<4>().0.iter().all(|pixel| *pixel == interior));
            assert_eq!(result[511 * 4..], edge);
        }
    }

    #[test]
    fn requested_reduction_limit_controls_both_paths() {
        let source = [[255, 0, 0, 128], [0, 200, 0, 128], [0, 0, 100, 255], [0, 0, 0, 0]];
        assert_eq!(reduce_to(2, &source, (2, 2), true), (2, 2, source.as_flattened().to_vec()));
        assert_eq!(reduce_to(1, &source, (2, 2), true), (1, 1, vec![64, 50, 25, 128]));
        assert_eq!(reduce_to(1, &source, (2, 2), false), (1, 1, vec![32, 25, 25, 128]));
    }

    #[test]
    fn a_large_picture_is_reduced_evenly() {
        let source: Vec<_> = (0..1500 * 700).map(|i| if i % 1500 < 750 { [200, 0, 0, 200] } else { [0, 0, 100, 255] }).collect();
        let (width, height, pixels) = reduce(&source, (1500, 700), true);
        assert_eq!((width, height, pixels.len()), (512, 238, 512 * 238 * 4));
        assert_eq!(pixels[..4], [200, 0, 0, 200]);
        assert_eq!(pixels[511 * 4..512 * 4], [0, 0, 100, 255]);
        assert_eq!(reduce(&source[..6], (3, 2), true).2, source[..6].as_flattened());
        assert_eq!(reduce(&[[255, 100, 0, 128]], (1, 1), false).2, [128, 50, 0, 128]);
    }

    fn pattern_pixels(w: usize, h: usize, mixed_alpha: bool) -> Vec<[u8; 4]> {
        let mut state = 0x1234_5678_9abc_def0_u64;
        (0..w * h)
            .map(|i| {
                state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
                let a = if mixed_alpha {
                    if i % 7 == 0 { 0 } else if i % 5 == 0 { 255 } else { (state >> 32) as u8 }
                } else {
                    255
                };
                [(state >> 56) as u8, (state >> 48) as u8, (state >> 40) as u8, a]
            })
            .collect()
    }

    fn reference_reduce_to(most: u32, source: &[[u8; 4]], size: (u32, u32), premultiplied: bool) -> (u32, u32, Vec<u8>) {
        let shrink = |side: u32| ((u64::from(side) * u64::from(most) / u64::from(size.0.max(size.1).max(most))) as u32).max(1);
        let (width, height) = (shrink(size.0), shrink(size.1));
        let span = |index: u32, count: u32, side: u32| {
            let at = |i: u32| (u64::from(i) * u64::from(side) / u64::from(count)) as usize;
            at(index)..at(index + 1)
        };
        let mut out = Vec::with_capacity(width as usize * height as usize * 4);
        for y in 0..height {
            let rows = span(y, height, size.1);
            for x in 0..width {
                let cols = span(x, width, size.0);
                let mut sum = [0_u32; 4];
                for row in rows.clone() {
                    for pixel in &source[row * size.0 as usize + cols.start..row * size.0 as usize + cols.end] {
                        if premultiplied {
                            for (total, channel) in sum.iter_mut().zip(pixel) {
                                *total += u32::from(*channel);
                            }
                        } else {
                            let alpha = u32::from(pixel[3]);
                            for (total, channel) in sum.iter_mut().zip(&pixel[..3]) {
                                *total += (u32::from(*channel) * alpha + 127) / 255;
                            }
                            sum[3] += alpha;
                        }
                    }
                }
                let count = rows.len() as u32 * cols.len() as u32;
                out.extend(sum.map(|total| ((total + count / 2) / count.max(1)) as u8));
            }
        }
        (width, height, out)
    }

    fn reference_blur(source: &[[u8; 4]], size: (u32, u32), premultiplied: bool, shape: Shape) -> Blurred {
        let Shape { frame: [w, h], picture: [px, py, pw, ph] } = shape;
        let (columns, rows) = (size.0 as usize, size.1 as usize);
        let cell = (1. / CELLS_PER_SIGMA).max((w.max(h) + 2. * REACH) / MAX_CELLS);
        let (width, height) = (((w + 2. * REACH) / cell).ceil() as usize, ((h + 2. * REACH) / cell).ceil() as usize);
        let (step_x, step_y) = ((w + 2. * REACH) / width as f32, (h + 2. * REACH) / height as f32);
        let (scale_x, scale_y) = (columns as f32 / pw, rows as f32 / ph);
        let mut cells = vec![[0.; 4]; width * height];
        for y in 0..height {
            let Some((top, bottom, part_y)) = cell_span(y, step_y, h, py, ph, scale_y, rows) else { continue };
            for x in 0..width {
                let Some((left, right, part_x)) = cell_span(x, step_x, w, px, pw, scale_x, columns) else { continue };
                let (mut sum, mut total) = ([0.; 4], 0.);
                for sy in top as usize..(bottom.ceil() as usize).min(rows) {
                    let row = overlap(top, bottom, sy);
                    for sx in left as usize..(right.ceil() as usize).min(columns) {
                        let weight = row * overlap(left, right, sx);
                        let pixel = source[sy * columns + sx].map(f32::from);
                        let alpha = if premultiplied { 1. } else { pixel[3] / 255. };
                        for i in 0..3 {
                            sum[i] += pixel[i] * alpha * weight;
                        }
                        sum[3] += pixel[3] * weight;
                        total += weight;
                    }
                }
                if total > 0. {
                    cells[y * width + x] = sum.map(|v| v / total * part_x * part_y);
                }
            }
        }
        let make_kernel = |sigma: f32| {
            let radius = (sigma * REACH).ceil() as i32;
            let raw: Vec<f32> = (-radius..=radius)
                .map(|i| (-((i * i) as f32) / (2. * sigma * sigma)).exp() / ((2. * std::f32::consts::PI).sqrt() * sigma))
                .collect();
            let sum: f32 = raw.iter().sum();
            raw.into_iter().map(|v| v / sum).collect::<Vec<_>>()
        };
        let pass = |input: &[[f32; 4]], k: &[f32], across: bool| {
            let radius = (k.len() / 2) as isize;
            let mut out = vec![[0.; 4]; input.len()];
            for y in 0..height {
                for x in 0..width {
                    let mut sum = [0.; 4];
                    for (i, &wt) in k.iter().enumerate() {
                        let offset = i as isize - radius;
                        let (sx, sy) = if across { (x as isize + offset, y as isize) } else { (x as isize, y as isize + offset) };
                        if sx < 0 || sy < 0 || sx >= width as isize || sy >= height as isize {
                            continue;
                        }
                        let c = input[sy as usize * width + sx as usize];
                        for j in 0..4 {
                            sum[j] += c[j] * wt;
                        }
                    }
                    out[y * width + x] = sum;
                }
            }
            out
        };
        let h_out = pass(&cells, &make_kernel(1. / step_x), true);
        let v_out = pass(&h_out, &make_kernel(1. / step_y), false);
        let pixels = v_out
            .into_iter()
            .flat_map(|cell| {
                let alpha = cell[3].round().clamp(0., 255.);
                cell.map(|v| v.round().clamp(0., alpha) as u8)
            })
            .collect();
        Blurred { width: width as u32, height: height as u32, pixels }
    }

    #[test]
    fn reduce_matches_reference_across_sizes_and_alpha_modes() {
        for &(w, h) in &[(1, 1), (2, 2), (3, 5), (17, 13), (513, 2), (1000, 333)] {
            for &mixed in &[false, true] {
                let source = pattern_pixels(w, h, mixed);
                for &premultiplied in &[false, true] {
                    for &most in &[1, 2, 7, 16, 64, 512] {
                        let actual = reduce_to(most, &source, (w as u32, h as u32), premultiplied);
                        let expected = reference_reduce_to(most, &source, (w as u32, h as u32), premultiplied);
                        assert_eq!(actual, expected, "{w}x{h} mixed={mixed} prem={premultiplied} most={most}");
                    }
                }
            }
        }
    }

    #[test]
    fn blur_matches_reference_across_shapes_sigmas_and_edge_cases() {
        for &(w, h) in &[(1, 1), (2, 2), (3, 5), (17, 13), (64, 48)] {
            let source = pattern_pixels(w, h, true);
            for &premultiplied in &[false, true] {
                for &sigma in &[0.25_f32, 0.5, 1., 5., 40., 200.] {
                    for &picture in &[
                        [0., 0., w as f32, h as f32],
                        [-10., -5., w as f32 + 20., h as f32 + 10.],
                        [5., 5., w as f32 * 0.6, h as f32 * 0.6],
                        [w as f32 + 100., h as f32 + 100., 50., 50.],
                    ] {
                        let Some(shape) = Shape::new([w as f32, h as f32], picture, sigma) else { continue };
                        let actual = blur(&source, (w as u32, h as u32), premultiplied, shape).unwrap();
                        let expected = reference_blur(&source, (w as u32, h as u32), premultiplied, shape);
                        assert_eq!((actual.width, actual.height), (expected.width, expected.height));
                        let diff = actual.pixels.iter().zip(&expected.pixels).map(|(&a, &b)| a.abs_diff(b)).max().unwrap_or(0);
                        assert!(diff <= 1, "diff={diff} for {w}x{h} prem={premultiplied} sigma={sigma} pic={picture:?}");
                    }
                }
            }
        }
        let shape = Shape::new([16., 16.], [0., 0., 16., 16.], 2.).unwrap();
        assert!(blur(&[], (0, 5), false, shape).is_none());
        assert!(blur(&[], (5, 0), false, shape).is_none());
        let off = Shape::new([16., 16.], [200., 200., 16., 16.], 2.).unwrap();
        let blank = blur(&[[255, 0, 0, 255]; 4], (2, 2), false, off).unwrap();
        assert!(blank.pixels.iter().all(|&v| v == 0));
    }

    #[test]
    fn blur_handles_alpha_gradients_and_checkerboards() {
        let checkerboard: Vec<_> = (0..16 * 16)
            .map(|i| {
                let (x, y) = (i % 16, i / 16);
                if (x + y) % 2 == 0 { [255, 255, 255, 255] } else { [0, 0, 0, 0] }
            })
            .collect();
        let gradient: Vec<_> = (0..16 * 16)
            .map(|i| {
                let a = ((i % 16) * 17) as u8;
                [200, 120, 40, a]
            })
            .collect();
        let shape = Shape::new([32., 32.], [0., 0., 32., 32.], 3.).unwrap();
        for source in [&checkerboard, &gradient] {
            for &premultiplied in &[false, true] {
                let actual = blur(source, (16, 16), premultiplied, shape).unwrap();
                let expected = reference_blur(source, (16, 16), premultiplied, shape);
                assert_eq!((actual.width, actual.height), (expected.width, expected.height));
                let diff = actual.pixels.iter().zip(&expected.pixels).map(|(&a, &b)| a.abs_diff(b)).max().unwrap_or(0);
                assert!(diff <= 1, "diff={diff} prem={premultiplied}");
            }
        }
    }
}
