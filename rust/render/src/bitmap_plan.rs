pub const OWNED_LIMIT: isize = 32 << 10;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Plan {
    pub bytes_per_row: isize,
    pub reuses_surface: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LinePlan {
    pub scale: f64,
    pub width: u64,
    pub height: u64,
}

pub fn plan(width: isize, height: isize, bits_per_component: isize) -> Option<Plan> {
    let bytes_per_pixel = if bits_per_component == 16 { 8 } else { 4 };
    if width <= 0 || height <= 0 || width > i32::MAX as isize / bytes_per_pixel {
        return None;
    }
    let bytes_per_row = row_bytes(width, bytes_per_pixel)?;
    let total = bytes_per_row.checked_mul(height)?;
    if bits_per_component != 8 && bits_per_component != 16 {
        return None;
    }
    Some(Plan {
        bytes_per_row,
        reuses_surface: total < OWNED_LIMIT,
    })
}

pub fn row_bytes(width: isize, bytes_per_pixel: isize) -> Option<isize> {
    Some(width.checked_mul(bytes_per_pixel)?.checked_add(63)? & !63)
}

pub fn canvas_width(width: isize, height: isize, sharing_stride: bool) -> isize {
    if !sharing_stride || width <= 0 || width >= OWNED_LIMIT / 4 || height <= 0 {
        return width;
    }
    match row_bytes(width, 4) {
        Some(row) if height <= (OWNED_LIMIT - 1) / row => row / 4,
        _ => width,
    }
}

pub fn side(points: f64, scale: f64) -> Option<u64> {
    Some(whole(1f64.max(points) * scale)?.max(1) as u64)
}

pub fn holds(byte_count: isize, width: isize, height: isize, bytes_per_row: isize) -> bool {
    width > 0 && height > 0 && bytes_per_row / 4 >= width && byte_count / bytes_per_row >= height
}

pub fn offset(
    point: [f64; 2],
    scale: f64,
    width: isize,
    height: isize,
    bytes_per_row: isize,
) -> Option<isize> {
    let x = point[0] * scale;
    let y = point[1] * scale;
    if !(x >= 0. && x < width as f64 && y >= 0. && y < height as f64) {
        return None;
    }
    whole(y)?
        .checked_mul(bytes_per_row)?
        .checked_add(whole(x)?.checked_mul(4)?)
}

pub fn line(width: f64, height: f64, scale: f64) -> Option<LinePlan> {
    let scale = 1f64.max(scale);
    let side = |points: f64| Some(whole((points * scale).ceil())?.max(1) as u64);
    Some(LinePlan {
        scale,
        width: side(width)?,
        height: side(height)?,
    })
}

fn whole(value: f64) -> Option<isize> {
    let limit = -(isize::MIN as f64);
    (value >= -limit && value < limit).then_some(value as isize)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rows_are_aligned_and_never_shorter_than_their_pixels() {
        for bytes_per_pixel in [4, 8] {
            for width in 1..=600 {
                let row = row_bytes(width, bytes_per_pixel).unwrap();
                assert_eq!(row % 64, 0);
                assert!(row >= width * bytes_per_pixel);
                assert!(row - width * bytes_per_pixel < 64);
            }
        }
        assert_eq!(row_bytes(16, 4), Some(64));
        assert_eq!(row_bytes(17, 4), Some(128));
        assert_eq!(row_bytes(9, 8), Some(128));
    }

    #[test]
    fn a_row_too_long_to_count_is_refused() {
        assert_eq!(row_bytes(isize::MAX / 4 + 1, 4), None);
        assert_eq!(row_bytes(isize::MAX / 4, 4), None);
        assert_eq!(row_bytes(-100, 4), Some(-384));
    }

    #[test]
    fn empty_overflowing_and_unknown_formats_are_refused() {
        assert_eq!(plan(0, 10, 8), None);
        assert_eq!(plan(10, 0, 8), None);
        assert_eq!(plan(-4, 10, 8), None);
        assert_eq!(plan(10, -4, 8), None);
        assert_eq!(plan(isize::MAX / 2, isize::MAX / 2, 8), None);
        assert_eq!(plan(1 << 20, isize::MAX / 4, 8), None);
        assert_eq!(plan(10, 10, 5), None);
        let widest = i32::MAX as isize;
        assert!(plan(widest / 4, 1, 8).is_some());
        assert_eq!(plan(widest / 4 + 1, 1, 8), None);
        assert!(plan(widest / 8, 1, 16).is_some());
        assert_eq!(plan(widest / 8 + 1, 1, 16), None);
    }

    #[test]
    fn a_line_of_text_fills_whole_pixels_and_is_never_empty() {
        let sharp = line(20.2, 9.5 + 2.6, 2.).unwrap();
        assert_eq!([sharp.width, sharp.height], [41, 25]);
        assert_eq!(sharp.scale, 2.);
        let plain = line(20.2, 9.5 + 2.6, 0.5).unwrap();
        assert_eq!(plain.scale, 1.);
        assert_eq!([plain.width, plain.height], [21, 13]);
        let empty = line(0., 0., 2.).unwrap();
        assert_eq!([empty.width, empty.height], [1, 1]);
        assert_eq!(line(f64::INFINITY, 1., 1.), None);
        assert_eq!(line(1., f64::NAN, 1.), None);
        assert_eq!(line(1., 1., f64::NAN).map(|plan| plan.scale), Some(1.));
    }

    #[test]
    fn only_small_surfaces_are_reused() {
        let small = plan(64, 127, 8).unwrap();
        assert_eq!(small.bytes_per_row, 256);
        assert!(small.reuses_surface);
        assert!(!plan(64, 128, 8).unwrap().reuses_surface);
        let deep = plan(64, 63, 16).unwrap();
        assert_eq!(deep.bytes_per_row, 512);
        assert!(deep.reuses_surface);
        assert!(!plan(64, 64, 16).unwrap().reuses_surface);
    }

    #[test]
    fn pictures_of_nearly_the_same_width_share_one_canvas() {
        for width in 193..=208 {
            assert_eq!(canvas_width(width, 22, true), 208);
            assert_eq!(canvas_width(width, 22, false), width);
        }
        assert_eq!(canvas_width(401, 50, true), 401);
        assert_eq!(canvas_width(401, 19, true), 416);
        assert_eq!(canvas_width(8192, 1, true), 8192);
        assert_eq!(canvas_width(0, 22, true), 0);
        assert_eq!(canvas_width(20, 0, true), 20);
        for width in (1..9000).step_by(37) {
            for height in [1, 3, 22, 64, 200, 511, 600] {
                let canvas = canvas_width(width, height, true);
                assert!(canvas >= width);
                assert_eq!(row_bytes(canvas, 4), row_bytes(width, 4));
                if canvas != width {
                    assert!(plan(canvas, height, 8).unwrap().reuses_surface);
                }
            }
        }
    }

    #[test]
    fn sides_cover_at_least_one_point_and_one_pixel() {
        assert_eq!(side(10., 2.), Some(20));
        assert_eq!(side(10.4, 2.), Some(20));
        assert_eq!(side(0., 2.), Some(2));
        assert_eq!(side(-3., 1.5), Some(1));
        assert_eq!(side(1., 0.25), Some(1));
        assert_eq!(side(f64::NAN, 2.), Some(2));
    }

    #[test]
    fn a_side_that_is_no_whole_number_is_refused() {
        assert_eq!(side(1., f64::NAN), None);
        assert_eq!(side(1., f64::INFINITY), None);
        assert_eq!(side(f64::MAX, 2.), None);
        assert_eq!(side(1., 9223372036854775808.), None);
        assert_eq!(side(1., -9223372036854775808.), Some(1));
        assert_eq!(side(1., -9223372036854777856.), None);
    }

    #[test]
    fn bytes_hold_a_picture_only_with_every_row_in_full() {
        assert!(holds(64 * 3, 16, 3, 64));
        assert!(holds(64 * 3 + 5, 9, 3, 64));
        assert!(!holds(64 * 3 - 1, 16, 3, 64));
        assert!(!holds(64 * 3, 17, 3, 64));
        assert!(!holds(64, 0, 1, 64));
        assert!(!holds(64, 1, 0, 64));
        assert!(!holds(64, 1, 1, 0));
    }

    #[test]
    fn a_point_finds_its_pixel_in_padded_rows() {
        let offset = |x: f64, y: f64| offset([x, y], 2., 20, 10, 128);
        assert_eq!(offset(0., 0.), Some(0));
        assert_eq!(offset(0.5, 0.), Some(4));
        assert_eq!(offset(3.9, 2.2), Some(4 * 128 + 7 * 4));
        assert_eq!(offset(9.9, 4.9), Some(9 * 128 + 19 * 4));
        assert_eq!(offset(10., 0.), None);
        assert_eq!(offset(0., 5.), None);
        assert_eq!(offset(-1., 0.), None);
        assert_eq!(offset(0., -1.), None);
        assert_eq!(offset(-0.25, 0.), None);
        assert_eq!(offset(0., -0.25), None);
        assert_eq!(offset(f64::NAN, 0.), None);
        assert_eq!(offset(0., f64::INFINITY), None);
        assert_eq!(offset(f64::MAX, 0.), None);
    }

    #[test]
    fn an_offset_too_large_to_count_is_refused() {
        assert_eq!(offset([0., 4.], 1., 8, 8, isize::MAX / 2), None);
        assert_eq!(offset([0., 1.], 1., 8, 8, isize::MAX), Some(isize::MAX));
        assert_eq!(offset([1., 1.], 1., 8, 8, isize::MAX), None);
    }
}
