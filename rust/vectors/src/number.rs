pub(crate) fn least<T: PartialOrd>(a: T, b: T) -> T {
    if b < a { b } else { a }
}

pub(crate) fn most<T: PartialOrd>(a: T, b: T) -> T {
    if b >= a { b } else { a }
}

const TENS: [f64; 20] =
    [1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19];
const ONES: u64 = 0x0101_0101_0101_0101;

pub fn read_number(bytes: &[u8], at: &mut usize) -> Option<f64> {
    let begin = *at;
    let sign = bytes.get(begin).copied();
    let start = begin + usize::from(matches!(sign, Some(b'-' | b'+')));
    let value = match read_short(bytes, start) {
        Some((value, end)) => {
            *at = end;
            value
        }
        None => return read_long(bytes, begin, start, at),
    };
    Some(if sign == Some(b'-') { -value } else { value })
}

fn read_short(bytes: &[u8], start: usize) -> Option<(f64, usize)> {
    let digits = u64::from_le_bytes(*bytes.get(start..)?.first_chunk()?) ^ (ONES * 0x30);
    let others = (((digits & (ONES * 0x7f)) + ONES * 0x76) | digits) & (ONES * 0x80);
    let whole = others.trailing_zeros() / 8;
    if whole == 8 {
        return None;
    }
    let (mut count, mut length, mut joined) = (whole, whole, digits);
    if (digits >> (whole * 8)) as u8 == b'.' ^ 0x30 {
        length = (others & (others - 1)).trailing_zeros() / 8;
        if length == 8 {
            return None;
        }
        count = length - 1;
        let front = (1 << (whole * 8)) - 1;
        joined = (digits & front) | ((digits >> 8) & !front);
    }
    if count == 0 || (digits >> (length * 8)) as u8 | 0x20 == b'E' ^ 0x30 {
        return None;
    }
    let pairs = joined << (64 - count * 8);
    let pairs = pairs * 10 + (pairs >> 8);
    let high = (pairs & 0x0000_00ff_0000_00ff).wrapping_mul(0x000f_4240_0000_0064);
    let low = ((pairs >> 16) & 0x0000_00ff_0000_00ff).wrapping_mul(0x0000_2710_0000_0001);
    let significand = (high.wrapping_add(low) >> 32) as u32;
    Some((f64::from(significand) / TENS[(count - whole) as usize], start + length as usize))
}

#[cold]
#[inline(never)]
fn read_long(bytes: &[u8], begin: usize, start: usize, at: &mut usize) -> Option<f64> {
    let digit = |place: usize| bytes.get(place).map(|byte| byte.wrapping_sub(b'0')).filter(|digit| *digit <= 9);
    let (mut end, mut significand) = (start, 0u64);
    while let Some(next) = digit(end) {
        significand = significand.wrapping_mul(10).wrapping_add(next.into());
        end += 1;
    }
    let (mut count, mut fraction) = (end - start, 0);
    if bytes.get(end) == Some(&b'.') {
        end += 1;
        while let Some(next) = digit(end) {
            significand = significand.wrapping_mul(10).wrapping_add(next.into());
            end += 1;
            fraction += 1;
        }
        count += fraction;
    }
    if count == 0 {
        return None;
    }
    let plain = end;
    if matches!(bytes.get(end), Some(b'e' | b'E')) {
        let mut exponent = end + 1;
        exponent += usize::from(matches!(bytes.get(exponent), Some(b'-' | b'+')));
        if digit(exponent).is_some() {
            end = exponent + 1;
            while digit(end).is_some() {
                end += 1;
            }
        }
    }
    *at = end;
    if end == plain && count <= 19 && significand <= 1 << 53 {
        let value = significand as f64 / TENS[fraction];
        return Some(if bytes[begin] == b'-' { -value } else { value });
    }
    std::str::from_utf8(&bytes[begin..end]).ok()?.parse().ok().filter(|value: &f64| value.is_finite())
}
