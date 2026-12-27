use std::ops::Range;

pub(crate) const FACTOR: u64 = 0x9E37_79B9_7F4A_7C15;
const INVERSE: u64 = 0xF1DE_83E1_9937_733D;

#[derive(Clone, Copy, Default)]
pub(crate) struct Hash(pub(crate) u64);

impl Hash {
    pub(crate) fn of(word: &[u16]) -> Self {
        let mut hash = Self::default();
        for &letter in word {
            hash.add(letter);
        }
        hash
    }

    pub(crate) fn slot(self) -> usize {
        (self.0 >> 32) as usize
    }

    pub(crate) fn mark(self) -> u8 {
        ((self.0 >> 56) as u8).max(1)
    }

    pub(crate) fn add(&mut self, letter: u16) {
        self.0 = self
            .0
            .wrapping_add(u64::from(letter) + 1)
            .wrapping_mul(FACTOR);
    }

    pub(crate) fn remove(&mut self, letter: u16) {
        self.0 = self
            .0
            .wrapping_mul(INVERSE)
            .wrapping_sub(u64::from(letter) + 1);
    }

    pub(crate) fn followed_by(self, tail: Tail) -> Self {
        Self(self.0.wrapping_mul(tail.scale).wrapping_add(tail.shift))
    }
}

#[derive(Clone, Copy)]
pub(crate) struct Tail {
    scale: u64,
    shift: u64,
}

impl Tail {
    pub(crate) fn of(letters: &[u16]) -> Self {
        Self {
            scale: letters
                .iter()
                .fold(1, |scale: u64, _| scale.wrapping_mul(FACTOR)),
            shift: Hash::of(letters).0,
        }
    }
}

#[derive(Clone, Copy, Default)]
pub(crate) struct Span {
    start: u32,
    end: u32,
}

impl Span {
    pub(crate) fn new(start: usize, end: usize) -> Self {
        Self {
            start: start as u32,
            end: end as u32,
        }
    }

    pub(crate) fn range(self) -> Range<usize> {
        self.start as usize..self.end as usize
    }
}

#[cfg(test)]
mod tests {
    use super::{Hash, Tail};

    struct Dice(u64);

    impl Dice {
        fn next(&mut self) -> u64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            self.0
        }

        fn number(&mut self, limit: usize) -> usize {
            (self.next() as usize) % limit
        }

        fn word(&mut self, letters: &[u16], limit: usize) -> Vec<u16> {
            let len = self.number(limit);
            (0..len)
                .map(|_| letters[self.number(letters.len())])
                .collect()
        }
    }

    #[test]
    fn rolling_hash_is_the_hash_of_the_whole_word() {
        let mut dice = Dice(0x5EED);
        let alphabet: Vec<u16> = "abжé'".encode_utf16().collect();
        for _ in 0..500 {
            let word = dice.word(&alphabet, 12);
            let end = dice.word(&alphabet, 6);
            let cut = dice.number(word.len() + 1);
            let mut hash = Hash::of(&word);
            for &letter in word[cut..].iter().rev() {
                hash.remove(letter);
            }
            assert_eq!(hash.0, Hash::of(&word[..cut]).0);
            let mut joined = word[..cut].to_vec();
            joined.extend_from_slice(&end);
            assert_eq!(hash.followed_by(Tail::of(&end)).0, Hash::of(&joined).0);
        }
    }
}
