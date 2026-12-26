use crate::number::{add, difference, product, subtract, sum};
use std::marker::PhantomData;
use std::ops::{Add, Mul, Sub};

pub trait Field<const N: usize>:
    Copy + PartialEq + Add<Output = Self> + Sub<Output = Self> + Mul<Output = Self>
{
    const PRIME: [u64; N];
    const ZERO: Self;
    const ONE: Self;

    fn new(words: [u64; N]) -> Self;
    fn squared(self) -> Self;

    fn doubled(self) -> Self {
        self + self
    }

    fn tripled(self) -> Self {
        self + self + self
    }

    fn inverse(self) -> Self {
        let mut result = Self::ONE;
        for bit in (0..N * 64).rev() {
            result = result.squared();
            let word = Self::PRIME[bit / 64] - if bit < 64 { 2 } else { 0 };
            if word >> (bit % 64) & 1 == 1 {
                result = result * self;
            }
        }
        result
    }
}

pub trait Prime<const N: usize>: Copy + PartialEq {
    const WORDS: [u64; N];
    const ONE: [u64; N];
    const SQUARED_RADIX: [u64; N];

    fn fold(words: &mut [u64; N], last: u64, over: u64) -> u64;
}

#[derive(Clone, Copy, PartialEq)]
pub struct Folded<P, const N: usize>([u64; N], PhantomData<P>);

impl<P: Prime<N>, const N: usize> Folded<P, N> {
    fn settled(words: [u64; N], carry: u64) -> Self {
        let mut value = words;
        if (carry != 0 || words[N - 1] >= P::WORDS[N - 1])
            && u64::from(subtract(&mut value, &P::WORDS)) > carry
        {
            value = words;
        }
        Self(value, PhantomData)
    }
}

impl<P: Prime<N>, const N: usize> Add for Folded<P, N> {
    type Output = Self;

    fn add(mut self, other: Self) -> Self {
        let carry = add(&mut self.0, &other.0);
        Self::settled(self.0, u64::from(carry))
    }
}

impl<P: Prime<N>, const N: usize> Sub for Folded<P, N> {
    type Output = Self;

    fn sub(mut self, other: Self) -> Self {
        if subtract(&mut self.0, &other.0) {
            add(&mut self.0, &P::WORDS);
        }
        self
    }
}

impl<P: Prime<N>, const N: usize> Mul for Folded<P, N> {
    type Output = Self;

    fn mul(self, other: Self) -> Self {
        let (mut words, mut top) = ([0; N], 0);
        for factor in other.0 {
            let (mut high, mut over) = (0, 0);
            for (word, limb) in words.iter_mut().zip(self.0) {
                *word = product(limb, factor, *word, &mut high);
            }
            let last = sum(high, top, &mut over);
            top = P::fold(&mut words, last, over);
        }
        Self::settled(words, top)
    }
}

impl<P: Prime<N>, const N: usize> Field<N> for Folded<P, N> {
    const PRIME: [u64; N] = P::WORDS;
    const ZERO: Self = Self([0; N], PhantomData);
    const ONE: Self = Self(P::ONE, PhantomData);

    fn new(words: [u64; N]) -> Self {
        Self(words, PhantomData) * Self(P::SQUARED_RADIX, PhantomData)
    }

    fn squared(self) -> Self {
        let mut whole = [[0; N]; 2];
        let parts = whole.as_flattened_mut();
        for row in 0..N {
            let mut high = 0;
            for index in row + 1..N {
                let place = row + index;
                parts[place] = product(self.0[row], self.0[index], parts[place], &mut high);
            }
            parts[row + N] = high;
        }
        let (mut above, mut carry) = (0, 0);
        for (index, limb) in self.0.into_iter().enumerate() {
            let square = u128::from(limb) * u128::from(limb);
            for (place, part) in [
                (2 * index, square as u64),
                (2 * index + 1, (square >> 64) as u64),
            ] {
                let word = parts[place];
                parts[place] = sum(word << 1 | above, part, &mut carry);
                above = word >> 63;
            }
        }
        let [mut words, high] = whole;
        let mut top = 0;
        for _ in 0..N {
            top = P::fold(&mut words, top, 0);
        }
        let carry = add(&mut words, &high);
        Self::settled(words, top + u64::from(carry))
    }
}

#[derive(Clone, Copy, PartialEq)]
pub struct Prime256;

impl Prime<4> for Prime256 {
    const WORDS: [u64; 4] = [u64::MAX, 0xffff_ffff, 0, 0xffff_ffff_0000_0001];
    const ONE: [u64; 4] = [1, 0xffff_ffff_0000_0000, u64::MAX, 0xffff_fffe];
    const SQUARED_RADIX: [u64; 4] = [
        3,
        0xffff_fffb_ffff_ffff,
        0xffff_ffff_ffff_fffe,
        0x4_ffff_fffd,
    ];

    fn fold(words: &mut [u64; 4], last: u64, over: u64) -> u64 {
        let [low, second, third, fourth] = *words;
        let part = u128::from(low) * 0xffff_ffff_0000_0001;
        let mut carry = 0;
        *words = [
            sum(second, low << 32, &mut carry),
            sum(third, low >> 32, &mut carry),
            sum(fourth, part as u64, &mut carry),
            sum(last, (part >> 64) as u64, &mut carry),
        ];
        over + carry
    }
}

#[derive(Clone, Copy, PartialEq)]
pub struct Prime384;

impl Prime<6> for Prime384 {
    const WORDS: [u64; 6] = [
        0xffff_ffff,
        0xffff_ffff_0000_0000,
        0xffff_ffff_ffff_fffe,
        u64::MAX,
        u64::MAX,
        u64::MAX,
    ];
    const ONE: [u64; 6] = [0xffff_ffff_0000_0001, 0xffff_ffff, 1, 0, 0, 0];
    const SQUARED_RADIX: [u64; 6] = [
        0xffff_fffe_0000_0001,
        0x2_0000_0000,
        0xffff_fffe_0000_0000,
        0x2_0000_0000,
        1,
        0,
    ];

    fn fold(words: &mut [u64; 6], last: u64, over: u64) -> u64 {
        let fold = words[0].wrapping_add(words[0] << 32);
        let mut carry = ((u128::from(fold) * 0xffff_ffff_0000_0001) >> 64) as u64;
        let second = product(fold, 0xffff_ffff, 0, &mut carry);
        let (mut more, mut extra, mut borrow) = (0, 0, 0);
        let third = sum(carry, fold, &mut more);
        let last = sum(last, fold, &mut extra);
        *words = [
            difference(words[1], second, &mut borrow),
            difference(words[2], third, &mut borrow),
            difference(words[3], more, &mut borrow),
            difference(words[4], 0, &mut borrow),
            difference(words[5], 0, &mut borrow),
            difference(last, 0, &mut borrow),
        ];
        over + extra - borrow
    }
}

pub type Field256 = Folded<Prime256, 4>;
pub type Field384 = Folded<Prime384, 6>;

const MASK: u64 = (1 << 58) - 1;

#[derive(Clone, Copy)]
pub struct Field521([u64; 9]);

impl Field521 {
    fn carrying(words: [u64; 9]) -> Self {
        Self(std::array::from_fn(|index| match index {
            0 => (words[0] & MASK) + (words[8] >> 58 << 1),
            _ => (words[index] & MASK) + (words[index - 1] >> 58),
        }))
    }

    fn carried(self, extra: u64) -> (Self, u64) {
        let mut carry = extra;
        let mut words = self.0.map(|word| {
            let total = word + carry;
            carry = total >> 58;
            total & MASK
        });
        let top = carry << 1 | words[8] >> 57;
        words[8] &= MASK >> 1;
        (Self(words), top)
    }

    fn is_zero(self) -> bool {
        let (part, top) = self.carried(0);
        let (Self(words), last) = part.carried(top);
        let any = words[1..]
            .iter()
            .fold(words[0].wrapping_add(last), |any, word| any | word);
        any == 0
            || last == 0 && words[..8].iter().all(|&word| word == MASK) && words[8] == MASK >> 1
    }

    fn folding(mut words: [u64; 9], carry: u64) -> Self {
        let first = words[0] + ((carry & (MASK >> 1)) << 1);
        words[0] = first & MASK;
        words[1] += (first >> 58) + (carry >> 57);
        Self(words)
    }
}

impl PartialEq for Field521 {
    fn eq(&self, other: &Self) -> bool {
        (*self - *other).is_zero()
    }
}

impl Add for Field521 {
    type Output = Self;

    fn add(self, other: Self) -> Self {
        Self::carrying(std::array::from_fn(|index| self.0[index] + other.0[index]))
    }
}

impl Sub for Field521 {
    type Output = Self;

    fn sub(self, other: Self) -> Self {
        Self::carrying(std::array::from_fn(|index| {
            let four = if index == 8 {
                (MASK >> 1) * 4
            } else {
                MASK * 4
            };
            self.0[index] + four - other.0[index]
        }))
    }
}

impl Mul for Field521 {
    type Output = Self;

    fn mul(self, other: Self) -> Self {
        let twice = other.0.map(|word| word << 1);
        let mut carry = 0;
        let words = std::array::from_fn(|column| {
            let mut total = u128::from(carry);
            for index in 0..9 {
                let factor = if index <= column {
                    other.0[column - index]
                } else {
                    twice[column + 9 - index]
                };
                total += u128::from(self.0[index]) * u128::from(factor);
            }
            carry = (total >> 58) as u64;
            total as u64 & MASK
        });
        Self::folding(words, carry)
    }
}

impl Field<9> for Field521 {
    const PRIME: [u64; 9] = {
        let mut words = [u64::MAX; 9];
        words[8] = 0x1ff;
        words
    };
    const ZERO: Self = Self([0; 9]);
    const ONE: Self = Self([1, 0, 0, 0, 0, 0, 0, 0, 0]);

    fn new(words: [u64; 9]) -> Self {
        Self::carrying(std::array::from_fn(|index| {
            let (word, shift) = (index * 58 / 64, index * 58 % 64);
            let above = words.get(word + 1).copied().unwrap_or(0);
            ((u128::from(above) << 64 | u128::from(words[word])) >> shift) as u64 & MASK
        }))
    }

    fn squared(self) -> Self {
        let words = self.0;
        let (twice, four) = (words.map(|word| word << 1), words.map(|word| word << 2));
        let mut carry = 0;
        let words = std::array::from_fn(|column| {
            let mut total = u128::from(carry);
            for (index, &word) in words.iter().enumerate() {
                let (other, once, both) = match index <= column {
                    true => (column - index, &words, &twice),
                    false => (column + 9 - index, &twice, &four),
                };
                if index <= other {
                    let factor = if index == other { once } else { both };
                    total += u128::from(word) * u128::from(factor[other]);
                }
            }
            carry = (total >> 58) as u64;
            total as u64 & MASK
        });
        Self::folding(words, carry)
    }
}
