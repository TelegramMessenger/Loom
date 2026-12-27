mod huffman;
mod sequences;
mod states;

use crate::copy::OVERRUN;
use crate::inflate::ROOM;
use crate::xxhash64;
use huffman::Huffman;
use std::ops::DerefMut;

const LARGEST_BLOCK: usize = 1 << 17;
const SMALLEST_BLOCK: usize = 4;
const USUAL_RATIO: usize = 32;
const GROWTH: usize = 8;

#[derive(Default)]
struct Tables {
    literals: Option<Huffman>,
    sequences: sequences::Tables,
}

trait Output: DerefMut<Target = [u8]> {
    fn make_room(&mut self, _wanted: usize, _expected: usize) {}
}

impl Output for &mut [u8] {}

impl Output for Vec<u8> {
    fn make_room(&mut self, wanted: usize, expected: usize) {
        if self.len() < wanted.min(expected) + OVERRUN {
            let size = wanted.max(self.len() * GROWTH).min(expected);
            let mut output = vec![0; size + OVERRUN];
            output[..self.len()].copy_from_slice(self);
            *self = output;
        }
    }
}

struct Decoder<'a, O> {
    input: &'a [u8],
    expected: usize,
    output: O,
    produced: usize,
    literals: Vec<u8>,
}

#[inline(always)]
fn word(bytes: &[u8], start: usize) -> u64 {
    match bytes[start..].first_chunk() {
        Some(word) => u64::from_le_bytes(*word),
        None => match bytes.last_chunk() {
            Some(word) => u64::from_le_bytes(*word) >> ((start + 8 - bytes.len()) * 8),
            None => number(&bytes[start..]) as u64,
        },
    }
}

fn number(bytes: &[u8]) -> usize {
    bytes
        .iter()
        .rev()
        .fold(0, |word, byte| word << 8 | usize::from(*byte))
}

#[inline(always)]
fn bits_at(bytes: &[u8], bit: usize) -> u64 {
    word(bytes, bit >> 3) >> (bit & 7)
}

#[inline(always)]
fn low(word: u64, count: u8) -> usize {
    (word & ((1 << count) - 1)) as usize
}

#[inline(always)]
fn take_bits(stream: &[u8], left: &mut usize, count: u8) -> Option<usize> {
    *left = left.checked_sub(usize::from(count))?;
    Some(low(bits_at(stream, *left), count))
}

fn bits_before_marker(bytes: &[u8]) -> Option<usize> {
    let last = bytes.last().filter(|last| **last != 0)?;
    Some(bytes.len() * 8 - 1 - last.leading_zeros() as usize)
}

fn usual_room(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    if input.is_empty() || expected / (LARGEST_BLOCK / SMALLEST_BLOCK) > input.len() {
        return None;
    }
    let size = expected.min(input.len() * USUAL_RATIO + LARGEST_BLOCK);
    Some(vec![0; size + OVERRUN])
}

pub fn frames(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    let mut output = decode(input, expected, usual_room(input, expected)?)?;
    output.truncate(expected);
    Some(output)
}

pub fn frames_into(input: &[u8], output: &mut [u8]) -> Option<()> {
    let expected = output.len().checked_sub(ROOM)?;
    if input.is_empty() {
        return None;
    }
    decode(input, expected, output).map(drop)
}

fn decode<O: Output>(input: &[u8], expected: usize, output: O) -> Option<O> {
    let mut decoder = Decoder {
        input,
        expected,
        output,
        produced: 0,
        literals: Vec::new(),
    };
    while !decoder.input.is_empty() {
        decoder.read_frame()?;
    }
    (decoder.produced == expected).then_some(decoder.output)
}

impl<O: Output> Decoder<'_, O> {
    fn number(&mut self, count: usize) -> Option<usize> {
        self.input.split_off(..count).map(number)
    }

    fn read_frame(&mut self) -> Option<()> {
        let magic = self.number(4)?;
        if magic >> 4 == 0x0184_D2A5 {
            let size = self.number(4)?;
            self.input.split_off(..size)?;
            return Some(());
        }
        if magic != 0xFD2F_B528 {
            return None;
        }
        let descriptor = self.number(1)?;
        if descriptor & 0x08 != 0 {
            return None;
        }
        let is_single_segment = descriptor & 0x20 != 0;
        let mut window = LARGEST_BLOCK;
        if !is_single_segment {
            let scale = self.number(1)?;
            window = window.min((8 + (scale & 7)) << (7 + (scale >> 3)).min(14));
        }
        if self.number([0, 1, 2, 4][descriptor & 3])? != 0 {
            return None;
        }
        let size_width = [usize::from(is_single_segment), 2, 4, 8][descriptor >> 6];
        let mut size = self.number(size_width)?;
        if size_width == 2 {
            size += 256;
        }
        let start = self.produced;
        if size > self.expected - start {
            return None;
        }
        if is_single_segment {
            window = window.min(size);
        }
        self.read_blocks(window)?;
        if size_width != 0 && self.produced - start != size {
            return None;
        }
        if descriptor & 0x04 != 0 {
            let checksum = self.number(4)?;
            let hash = xxhash64::digest(&self.output[start..self.produced]);
            if checksum != hash as u32 as usize {
                return None;
            }
        }
        Some(())
    }

    fn read_blocks(&mut self, limit: usize) -> Option<()> {
        let start = self.produced;
        let mut tables = Tables::default();
        loop {
            let header = self.number(3)?;
            let size = header >> 3;
            if size > limit {
                return None;
            }
            self.output.make_room(self.produced + limit, self.expected);
            let kind = header >> 1 & 3;
            if kind < 2 && size > self.expected - self.produced {
                return None;
            }
            let target = self.produced..self.produced + size;
            match kind {
                0 => {
                    let bytes = self.input.split_off(..size)?;
                    self.output[target].copy_from_slice(bytes);
                    self.produced += size;
                }
                1 => {
                    let byte = self.input.split_off_first()?;
                    self.output[target].fill(*byte);
                    self.produced += size;
                }
                2 => {
                    let block = self.input.split_off(..size)?;
                    self.read_compressed(block, limit, start, &mut tables)?;
                }
                _ => return None,
            }
            if header & 1 == 1 {
                return Some(());
            }
        }
    }

    fn read_compressed(
        &mut self,
        mut block: &[u8],
        limit: usize,
        start: usize,
        tables: &mut Tables,
    ) -> Option<()> {
        let first = usize::from(*block.first()?);
        let format = first >> 2 & 3;
        let literals = if first & 2 == 0 {
            let width = [1, 2, 1, 3][format];
            let header = number(block.split_off(..width)?);
            let count = header >> if width == 1 { 3 } else { 4 };
            if count > limit {
                return None;
            }
            if first & 1 == 1 {
                let byte = block.split_off_first()?;
                self.literals.clear();
                self.literals.resize(count, *byte);
                self.literals.as_slice()
            } else {
                block.split_off(..count)?
            }
        } else {
            let width = [3, 3, 4, 5][format];
            let size_bits = [10, 10, 14, 18][format];
            let header = number(block.split_off(..width)?);
            let count = header >> 4 & ((1 << size_bits) - 1);
            if count > limit {
                return None;
            }
            let mut section = block.split_off(..header >> (4 + size_bits))?;
            if first & 1 == 0 {
                tables.literals = Some(Huffman::read(&mut section)?);
            }
            self.literals.resize(count, 0);
            tables
                .literals
                .as_ref()?
                .decode(section, &mut self.literals, format != 0)?;
            self.literals.as_slice()
        };
        self.produced += tables.sequences.execute(
            block,
            literals,
            &mut self.output[start..],
            self.produced - start,
            limit.min(self.expected - self.produced),
        )?;
        Some(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn room_follows_the_input_and_the_unpacked_bytes_and_not_the_stated_size() {
        let input = [7; 1000];
        let stated = input.len() * (LARGEST_BLOCK / SMALLEST_BLOCK);
        assert!(usual_room(&input, stated + LARGEST_BLOCK).is_none());
        let mut output = usual_room(&input, stated).unwrap();
        let first = input.len() * USUAL_RATIO + LARGEST_BLOCK + OVERRUN;
        assert_eq!(output.len(), first);
        output.fill(7);
        output.make_room(first - OVERRUN, stated);
        assert_eq!(output.len(), first);
        output.make_room(first, stated);
        assert_eq!(output.capacity(), first * GROWTH + OVERRUN);
        assert!(output[..first].iter().all(|byte| *byte == 7));
        output.make_room(stated + 1, stated);
        assert_eq!(output.capacity(), stated + OVERRUN);
    }
}
