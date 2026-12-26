use super::states::WEIGHTS;
use super::{bits_before_marker, take_bits};

const LARGEST_LENGTH: u32 = 11;
const LARGEST_WEIGHTS: usize = 255;

pub struct Huffman {
    log: u32,
    table: Vec<u16>,
}

impl Huffman {
    pub fn read(section: &mut &[u8]) -> Option<Self> {
        let header = usize::from(*section.split_off_first()?);
        if header < 128 {
            return Self::new(unpacked_weights(section.split_off(..header)?)?);
        }
        let count = header - 127;
        let bytes = section.split_off(..count.div_ceil(2))?;
        let halves = bytes.iter().flat_map(|byte| [byte >> 4, byte & 15]);
        Self::new(halves.take(count).collect())
    }

    fn new(mut weights: Vec<u8>) -> Option<Self> {
        if weights
            .iter()
            .any(|weight| u32::from(*weight) > LARGEST_LENGTH)
        {
            return None;
        }
        let sum: u32 = weights.iter().map(|weight| cells(*weight) as u32).sum();
        let log = sum.checked_ilog2()? + 1;
        let rest = (1 << log) - sum;
        if log > LARGEST_LENGTH || !rest.is_power_of_two() {
            return None;
        }
        weights.push(rest.trailing_zeros() as u8 + 1);
        if !weights.contains(&1) {
            return None;
        }
        let mut starts = [0; LARGEST_LENGTH as usize + 2];
        for weight in &weights {
            starts[usize::from(*weight) + 1] += cells(*weight);
        }
        for weight in 1..starts.len() {
            starts[weight] += starts[weight - 1];
        }
        let mut table = vec![0; 1 << log];
        for (symbol, weight) in weights
            .iter()
            .enumerate()
            .filter(|(_, weight)| **weight > 0)
        {
            let start = &mut starts[usize::from(*weight)];
            let length = log as u16 + 1 - u16::from(*weight);
            table[*start..*start + cells(*weight)].fill((symbol as u16) << 8 | length);
            *start += cells(*weight);
        }
        Some(Self { log, table })
    }

    pub fn decode(&self, section: &[u8], output: &mut [u8], in_four: bool) -> Option<()> {
        if !in_four {
            return self.finish(section, bits_before_marker(section)? as isize, output);
        }
        if section.len() < 10 || output.len() < 6 {
            return None;
        }
        let share = output.len().div_ceil(4);
        let (sizes, mut rest) = section.split_at(6);
        let mut size = sizes
            .as_chunks::<2>()
            .0
            .iter()
            .map(|size| usize::from(u16::from_le_bytes(*size)));
        let first = rest.split_off(..size.next()?)?;
        let second = rest.split_off(..size.next()?)?;
        let third = rest.split_off(..size.next()?)?;
        let fourth = rest;
        let mut first_left = bits_before_marker(first)? as isize;
        let mut second_left = bits_before_marker(second)? as isize;
        let mut third_left = bits_before_marker(third)? as isize;
        let mut fourth_left = bits_before_marker(fourth)? as isize;
        let (first_output, output) = output.split_at_mut(share);
        let (second_output, output) = output.split_at_mut(share);
        let (third_output, fourth_output) = output.split_at_mut(share);
        let mut done = 0;
        while done + 8 <= fourth_output.len() {
            self.five(first, &mut first_left, &mut first_output[done..]);
            self.five(second, &mut second_left, &mut second_output[done..]);
            self.five(third, &mut third_left, &mut third_output[done..]);
            self.five(fourth, &mut fourth_left, &mut fourth_output[done..]);
            if first_left | second_left | third_left | fourth_left < 0 {
                return None;
            }
            done += 5;
        }
        self.finish(first, first_left, &mut first_output[done..])?;
        self.finish(second, second_left, &mut second_output[done..])?;
        self.finish(third, third_left, &mut third_output[done..])?;
        self.finish(fourth, fourth_left, &mut fourth_output[done..])
    }

    fn finish(&self, stream: &[u8], mut left: isize, mut output: &mut [u8]) -> Option<()> {
        while output.len() >= 8 {
            self.five(stream, &mut left, output);
            if left < 0 {
                return None;
            }
            output = &mut output[5..];
        }
        for byte in output {
            let entry = self.table[(top(stream, left) >> (64 - self.log)) as usize];
            *byte = (entry >> 8) as u8;
            left -= (entry & 0xFF) as isize;
            if left < 0 {
                return None;
            }
        }
        (left == 0).then_some(())
    }

    #[inline(always)]
    fn five(&self, stream: &[u8], left: &mut isize, output: &mut [u8]) {
        let shift = 64 - self.log;
        let mut word = top(stream, *left);
        let mut symbols = [0; 8];
        let mut used = 0;
        for symbol in &mut symbols[..5] {
            let entry = self.table[(word >> shift) as usize];
            *symbol = (entry >> 8) as u8;
            word <<= entry & 0xFF;
            used += entry & 0xFF;
        }
        output[..8].copy_from_slice(&symbols);
        *left -= used as isize;
    }
}

fn cells(weight: u8) -> usize {
    (1 << weight) >> 1
}

#[inline(always)]
fn top(stream: &[u8], left: isize) -> u64 {
    let left = left as usize;
    let bytes = &stream[..left.div_ceil(8)];
    let word = match bytes.last_chunk() {
        Some(word) => u64::from_le_bytes(*word),
        None => bytes
            .iter()
            .fold(0, |word, byte| word >> 8 | u64::from(*byte) << 56),
    };
    word << (left.wrapping_neg() & 7)
}

fn unpacked_weights(mut bytes: &[u8]) -> Option<Vec<u8>> {
    let states = WEIGHTS.read(&mut bytes)?;
    let mut left = bits_before_marker(bytes)?;
    let mut state = take_bits(bytes, &mut left, states.log)?;
    let mut other = take_bits(bytes, &mut left, states.log)?;
    let mut weights = Vec::with_capacity(LARGEST_WEIGHTS + 1);
    while weights.len() < LARGEST_WEIGHTS - 1 {
        let step = states.steps[state];
        weights.push(step.base as u8);
        let Some(low) = take_bits(bytes, &mut left, step.next_bits) else {
            weights.push(states.steps[other].base as u8);
            return Some(weights);
        };
        (state, other) = (other, usize::from(step.next) + low);
    }
    None
}
