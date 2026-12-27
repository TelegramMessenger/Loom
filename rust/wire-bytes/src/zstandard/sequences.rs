use super::states::{LENGTHS, MATCHES, OFFSETS, States};
use super::{bits_at, bits_before_marker, low, take_bits};
use crate::copy::repeat;
use std::borrow::Cow;

const SHORT: usize = 16;

#[derive(Default)]
pub struct Tables {
    lengths: Option<Cow<'static, States>>,
    offsets: Option<Cow<'static, States>>,
    matches: Option<Cow<'static, States>>,
    recent: Recent,
}

struct Recent([usize; 3]);

impl Default for Recent {
    fn default() -> Self {
        Self([1, 4, 8])
    }
}

impl Recent {
    #[inline(always)]
    fn offset(&mut self, code: usize, is_after_literals: bool) -> usize {
        let [first, second, third] = self.0;
        self.0 = match code + usize::from(!is_after_literals) {
            _ if code > 3 => [code - 3, first, second],
            1 => return first,
            2 => [second, first, third],
            3 => [third, first, second],
            _ => [first - 1, first, second],
        };
        self.0[0]
    }
}

#[cold]
#[inline(never)]
fn copy_long(output: &mut [u8], literals: &[u8]) {
    output.copy_from_slice(literals);
}

impl Tables {
    pub fn execute(
        &mut self,
        mut block: &[u8],
        mut literals: &[u8],
        output: &mut [u8],
        first: usize,
        limit: usize,
    ) -> Option<usize> {
        let end = first + limit;
        let mut target = first;
        let lead = usize::from(*block.first()?);
        let width = match lead {
            0..128 => 1,
            128..255 => 2,
            _ => 3,
        };
        let count = match *block.split_off(..width)? {
            [_, low] => ((lead - 128) << 8) + usize::from(low),
            [_, low, high] => 0x7F00 + usize::from(low) + (usize::from(high) << 8),
            _ => lead,
        };
        if count > 0 {
            let modes = *block.split_off_first()?;
            if modes & 3 != 0 {
                return None;
            }
            LENGTHS.read(modes >> 6, &mut self.lengths, &mut block)?;
            OFFSETS.read(modes >> 4, &mut self.offsets, &mut block)?;
            MATCHES.read(modes >> 2, &mut self.matches, &mut block)?;
            target = self.copy_matches(count, block, &mut literals, output, target, end)?;
        } else if !block.is_empty() {
            return None;
        }
        if literals.len() > end - target {
            return None;
        }
        output[target..target + literals.len()].copy_from_slice(literals);
        Some(target + literals.len() - first)
    }

    fn copy_matches(
        &mut self,
        count: usize,
        stream: &[u8],
        literals: &mut &[u8],
        output: &mut [u8],
        mut target: usize,
        end: usize,
    ) -> Option<usize> {
        let lengths = self.lengths.as_deref()?;
        let offsets = self.offsets.as_deref()?;
        let matches = self.matches.as_deref()?;
        let (length_steps, offset_steps, match_steps) = (
            lengths.steps.as_slice(),
            offsets.steps.as_slice(),
            matches.steps.as_slice(),
        );
        let mut left = bits_before_marker(stream)?;
        let mut length_step = length_steps[take_bits(stream, &mut left, lengths.log)?];
        let mut offset_step = offset_steps[take_bits(stream, &mut left, offsets.log)?];
        let mut match_step = match_steps[take_bits(stream, &mut left, matches.log)?];
        for remaining in (0..count).rev() {
            left = left.checked_sub(usize::from(
                offset_step.extra_bits() + match_step.extra_bits(),
            ))?;
            let word = bits_at(stream, left);
            let matched = match_step.base() + low(word, match_step.extra_bits());
            let code =
                offset_step.base() + low(word >> match_step.extra_bits(), offset_step.extra_bits());
            let mut length = length_step.base();
            if remaining > 0 {
                left = left.checked_sub(usize::from(
                    length_step.extra_bits()
                        + length_step.next_bits()
                        + match_step.next_bits()
                        + offset_step.next_bits(),
                ))?;
                let mut word = bits_at(stream, left);
                let next_offset = offset_step.next() + low(word, offset_step.next_bits());
                word >>= offset_step.next_bits();
                let next_match = match_step.next() + low(word, match_step.next_bits());
                word >>= match_step.next_bits();
                let next_length = length_step.next() + low(word, length_step.next_bits());
                word >>= length_step.next_bits();
                length += low(word, length_step.extra_bits());
                offset_step = offset_steps[next_offset];
                match_step = match_steps[next_match];
                length_step = length_steps[next_length];
            } else {
                length += take_bits(stream, &mut left, length_step.extra_bits())?;
            }
            let offset = self.recent.offset(code, length > 0);
            if length > literals.len()
                || length + matched > end - target
                || offset == 0
                || offset > target + length
            {
                return None;
            }
            match literals.first_chunk::<SHORT>() {
                Some(chunk) if length <= SHORT => {
                    output[target..target + SHORT].copy_from_slice(chunk);
                }
                _ => copy_long(&mut output[target..target + length], &literals[..length]),
            }
            *literals = &literals[length..];
            target += length;
            repeat(output, target, offset, matched);
            target += matched;
        }
        (left == 0).then_some(target)
    }
}
