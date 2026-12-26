use crate::strips::{Block, across, down};

const LANES: usize = 16;
const LARGEST_FLOAT_KERNEL: usize = 8191;

type Bytes = Block<u8, LANES>;

pub fn box_blur(pixels: &mut [u8], width: usize, height: usize, bytes_per_row: usize, kernel: usize, passes: usize) {
    let Some(row) = width.checked_mul(4) else { return };
    let Some(bytes) = height.checked_mul(bytes_per_row) else { return };
    if row == 0
        || height == 0
        || bytes_per_row < row
        || kernel < 3
        || kernel > u32::MAX as usize
        || pixels.len() < bytes
    {
        return;
    }
    let mean = Mean::new(kernel | 1);
    if bytes_per_row == row {
        return blur_packed(pixels[..bytes].as_chunks_mut().0, width, mean, passes);
    }
    let mut packed = Vec::with_capacity(width * height);
    for line in pixels[..bytes].chunks_exact(bytes_per_row) {
        packed.extend_from_slice(line[..row].as_chunks::<4>().0);
    }
    blur_packed(&mut packed, width, mean, passes);
    for (line, blurred) in pixels[..bytes].chunks_exact_mut(bytes_per_row).zip(packed.chunks_exact(width)) {
        line[..row].copy_from_slice(blurred.as_flattened());
    }
}

fn blur_packed(pixels: &mut [[u8; 4]], width: usize, mean: Mean, passes: usize) {
    for _ in 0..passes {
        across::<u8, LANES>(pixels, width, (0, 0), |source, target| mean.blur(source, target));
        down::<u8, LANES>(pixels, width, (0, 0), |source, target| mean.blur(source, target));
    }
}

#[derive(Clone, Copy, Debug)]
enum Mean {
    Short { kernel: usize, factor: u16, shift: u32 },
    Float { kernel: usize },
    Wide { kernel: usize },
}

impl Mean {
    fn new(kernel: usize) -> Self {
        if kernel > LARGEST_FLOAT_KERNEL {
            return Self::Wide { kernel };
        }
        let shift = kernel.ilog2();
        let factor = (1usize << (16 + shift)).div_ceil(kernel);
        let is_exact = |quotient: usize| {
            let first = quotient * kernel;
            let mean = |sum: usize| (sum * factor) >> (16 + shift);
            mean(first) == quotient && mean(first + kernel - 1) == quotient
        };
        let largest = 255 * kernel + kernel / 2;
        if largest <= usize::from(u16::MAX) && factor <= usize::from(u16::MAX) && (0..256).all(is_exact) {
            Self::Short { kernel, factor: factor as u16, shift }
        } else {
            Self::Float { kernel }
        }
    }

    fn blur(self, source: &[Bytes], target: &mut [Bytes]) {
        match self {
            Self::Short { kernel, factor, shift } => {
                let half = (kernel / 2) as u16;
                let mean = |sum: u16| ((u32::from(sum.wrapping_add(half)) * u32::from(factor)) >> 16) as u16 >> shift;
                slide(
                    source,
                    target,
                    kernel,
                    u16::from,
                    u16::wrapping_add,
                    u16::wrapping_sub,
                    u16::wrapping_mul,
                    |sum| mean(sum) as u8,
                );
            }
            Self::Float { kernel } => {
                let inverse = 1.0 / kernel as f32;
                slide(
                    source,
                    target,
                    kernel,
                    i32::from,
                    i32::wrapping_add,
                    i32::wrapping_sub,
                    i32::wrapping_mul,
                    |sum| (sum as f32 * inverse + 8_388_608.0).to_bits() as u8,
                );
            }
            Self::Wide { kernel } => {
                let (half, whole) = (kernel as u64 / 2, kernel as u64);
                slide(
                    source,
                    target,
                    kernel,
                    u64::from,
                    u64::wrapping_add,
                    u64::wrapping_sub,
                    u64::wrapping_mul,
                    |sum| ((sum + half) / whole) as u8,
                );
            }
        }
    }
}

trait Count: Copy + Default {
    fn count(value: usize) -> Self;
}

impl Count for u16 {
    fn count(value: usize) -> Self {
        value as u16
    }
}

impl Count for i32 {
    fn count(value: usize) -> Self {
        value as i32
    }
}

impl Count for u64 {
    fn count(value: usize) -> Self {
        value as u64
    }
}

#[allow(clippy::too_many_arguments)]
#[inline(always)]
fn slide<Sum: Count>(
    source: &[Bytes],
    target: &mut [Bytes],
    kernel: usize,
    wide: impl Fn(u8) -> Sum,
    plus: impl Fn(Sum, Sum) -> Sum,
    minus: impl Fn(Sum, Sum) -> Sum,
    times: impl Fn(Sum, Sum) -> Sum,
    mean: impl Fn(Sum) -> u8,
) {
    let (half, last) = (kernel / 2, source.len() - 1);
    let mut sums = [[Sum::default(); 4]; LANES];
    let mut add = |block: &Bytes, count: usize| {
        for (sum, &value) in sums.as_flattened_mut().iter_mut().zip(block.as_flattened()) {
            *sum = plus(*sum, times(wide(value), Sum::count(count)));
        }
    };
    add(&source[0], half + 1);
    source[1..=half.min(last)].iter().for_each(|block| add(block, 1));
    add(&source[last], half.saturating_sub(last));
    for (index, out) in target.iter_mut().enumerate() {
        let entering = source[(index + half + 1).min(last)].as_flattened();
        let leaving = source[index.saturating_sub(half)].as_flattened();
        let lanes = out.as_flattened_mut().iter_mut().zip(sums.as_flattened_mut()).zip(entering).zip(leaving);
        for (((out, sum), &entering), &leaving) in lanes {
            *out = mean(*sum);
            *sum = minus(plus(*sum, wide(entering)), wide(leaving));
        }
    }
}
