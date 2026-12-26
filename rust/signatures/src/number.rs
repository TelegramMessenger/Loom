pub fn sum(left: u64, right: u64, carry: &mut u64) -> u64 {
    let total = u128::from(left) + u128::from(right) + u128::from(*carry);
    *carry = (total >> 64) as u64;
    total as u64
}

pub fn difference(left: u64, right: u64, borrow: &mut u64) -> u64 {
    let (part, first) = left.overflowing_sub(right);
    let (result, second) = part.overflowing_sub(*borrow);
    *borrow = u64::from(first | second);
    result
}

pub fn product(left: u64, right: u64, term: u64, carry: &mut u64) -> u64 {
    let total = u128::from(left) * u128::from(right) + u128::from(term) + u128::from(*carry);
    *carry = (total >> 64) as u64;
    total as u64
}

pub fn read(bytes: &[u8], words: &mut [u64]) -> Option<()> {
    if bytes.len() > words.len() * 8 {
        return None;
    }
    words.fill(0);
    for (index, &byte) in bytes.iter().rev().enumerate() {
        words[index / 8] |= u64::from(byte) << (index % 8 * 8);
    }
    Some(())
}

pub fn is_less(left: &[u64], right: &[u64]) -> bool {
    left.iter().rev().lt(right.iter().rev())
}

pub fn add(value: &mut [u64], other: &[u64]) -> bool {
    let mut carry = 0;
    for (word, &other) in value.iter_mut().zip(other) {
        *word = sum(*word, other, &mut carry);
    }
    carry != 0
}

pub fn subtract(value: &mut [u64], other: &[u64]) -> bool {
    let mut borrow = 0;
    for (word, &other) in value.iter_mut().zip(other) {
        *word = difference(*word, other, &mut borrow);
    }
    borrow != 0
}

pub trait Words: Clone + PartialEq + AsRef<[u64]> + AsMut<[u64]> {}

impl<T: Clone + PartialEq + AsRef<[u64]> + AsMut<[u64]>> Words for T {}

fn small<W: Words>(like: &W, value: u64) -> W {
    let mut words = like.clone();
    words.as_mut().fill(0);
    words.as_mut()[0] = value;
    words
}

pub struct Modulus<W> {
    pub words: W,
    one: W,
    square: W,
    inverse: u64,
}

impl<W: Words> Modulus<W> {
    pub fn new(words: W) -> Option<Self> {
        let mut modulus = Self::plain(words)?;
        let mut square = modulus.one.clone();
        for _ in 0..square.as_ref().len() {
            modulus.double(&mut square);
        }
        for _ in 0..6 {
            square = modulus.multiply(&square, &square);
        }
        modulus.square = square;
        Some(modulus)
    }

    pub fn plain(words: W) -> Option<Self> {
        let limbs = words.as_ref();
        let (&first, &last) = (limbs.first()?, limbs.last()?);
        if limbs.len() < 2 || first & 1 == 0 || last == 0 {
            return None;
        }
        let mut inverse = 1u64;
        for _ in 0..6 {
            inverse = inverse.wrapping_mul(2u64.wrapping_sub(first.wrapping_mul(inverse)));
        }
        let top = 63 - last.leading_zeros();
        let mut one = small(&words, 0);
        one.as_mut()[limbs.len() - 1] = 1 << top;
        let mut modulus = Self {
            square: one.clone(),
            one: one.clone(),
            inverse: inverse.wrapping_neg(),
            words,
        };
        for _ in top..64 {
            modulus.double(&mut one);
        }
        modulus.one = one;
        Some(modulus)
    }

    fn double(&self, value: &mut W) {
        let other = value.clone();
        let carry = add(value.as_mut(), other.as_ref());
        self.settle(value, carry);
    }

    fn settle(&self, value: &mut W, carry: bool) {
        if carry || !is_less(value.as_ref(), self.words.as_ref()) {
            subtract(value.as_mut(), self.words.as_ref());
        }
    }

    pub fn reduce(&self, mut value: W) -> W {
        self.settle(&mut value, false);
        value
    }

    pub fn multiply(&self, left: &W, right: &W) -> W {
        let (right, words) = (right.as_ref(), self.words.as_ref());
        let count = words.len();
        let right = &right[..count];
        let mut result = small(left, 0);
        let total = &mut result.as_mut()[..count];
        let mut extra = 0;
        for &digit in left.as_ref() {
            let (mut carry, mut second) = (0, 0);
            let low = product(digit, right[0], total[0], &mut carry);
            let factor = low.wrapping_mul(self.inverse);
            product(factor, words[0], low, &mut second);
            for index in 1..count {
                let low = product(digit, right[index], total[index], &mut carry);
                total[index - 1] = product(factor, words[index], low, &mut second);
            }
            let last = u128::from(extra) + u128::from(carry) + u128::from(second);
            total[count - 1] = last as u64;
            extra = (last >> 64) as u64;
        }
        self.settle(&mut result, extra != 0);
        result
    }

    pub fn enter(&self, value: &W) -> W {
        self.multiply(value, &self.square)
    }

    pub fn inverse(&self, value: &W) -> W {
        let zero = small(value, 0);
        let (mut a, mut b) = (value.clone(), self.words.clone());
        let (mut x, mut y) = (small(value, 1), zero.clone());
        while a != zero {
            while a.as_ref()[0] & 1 == 0 {
                let zeros = a.as_ref()[0].trailing_zeros().min(63);
                shift(a.as_mut(), zeros, 0);
                self.halve(x.as_mut(), zeros);
            }
            if is_less(a.as_ref(), b.as_ref()) {
                std::mem::swap(&mut a, &mut b);
                std::mem::swap(&mut x, &mut y);
            }
            subtract(a.as_mut(), b.as_ref());
            if subtract(x.as_mut(), y.as_ref()) {
                add(x.as_mut(), self.words.as_ref());
            }
        }
        y
    }

    fn halve(&self, value: &mut [u64], times: u32) {
        let factor = value[0].wrapping_mul(self.inverse) & ((1 << times) - 1);
        let mut carry = 0;
        for (word, &limb) in value.iter_mut().zip(self.words.as_ref()) {
            *word = product(factor, limb, *word, &mut carry);
        }
        shift(value, times, carry);
    }

    pub fn power(&self, base: &W, exponent: u64) -> W {
        let mut result = self.one.clone();
        for bit in (0..64 - exponent.leading_zeros()).rev() {
            result = self.multiply(&result, &result);
            if exponent >> bit & 1 == 1 {
                result = self.multiply(&result, base);
            }
        }
        result
    }
}

fn shift(value: &mut [u64], times: u32, mut above: u64) {
    for word in value.iter_mut().rev() {
        let next = *word;
        *word = next >> times | above << (64 - times);
        above = next;
    }
}
