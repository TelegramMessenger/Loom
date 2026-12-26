pub(super) const WORD: usize = 64;

pub(super) fn words(width: usize) -> usize {
    width.div_ceil(WORD)
}

#[inline(always)]
pub(super) fn planes<const COUNT: usize>(bytes: &[u8], first: u32) -> [u64; COUNT] {
    let mut planes = [0; COUNT];
    let (words, _) = bytes.as_chunks::<8>();
    let one = u64::from(bytes[0]) * 0x0101_0101_0101_0101;
    if words.iter().fold(0, |different, word| different | (u64::from_le_bytes(*word) ^ one)) == 0 {
        let every = u64::MAX >> (WORD - bytes.len());
        return std::array::from_fn(|plane| if one >> first >> plane & 1 != 0 { every } else { 0 });
    }
    for (index, bytes) in words.iter().enumerate() {
        let bytes = u64::from_le_bytes(*bytes) >> first;
        for (plane, word) in planes.iter_mut().enumerate() {
            let flags = bytes >> plane & 0x0101_0101_0101_0101;
            *word |= (flags.wrapping_mul(0x0102_0408_1020_4080) >> 56) << (index * 8);
        }
    }
    planes
}

pub(super) fn run_end(row: &[u64], from: usize) -> usize {
    let mut word = from / WORD;
    let open = (!row[word] >> (from % WORD)).trailing_zeros() as usize;
    if open < WORD - from % WORD {
        return from + open;
    }
    loop {
        word += 1;
        match row.get(word) {
            Some(&u64::MAX) => {}
            Some(bits) => return word * WORD + bits.trailing_ones() as usize,
            None => return word * WORD,
        }
    }
}

#[derive(Clone, Copy)]
pub(super) struct Span {
    first: usize,
    last: usize,
    head: u64,
    tail: u64,
}

impl Span {
    pub(super) fn new(start: usize, end: usize) -> Self {
        let (first, last) = (start / WORD, (end - 1) / WORD);
        let (head, tail) = (u64::MAX << (start % WORD), u64::MAX >> (WORD - 1 - (end - 1) % WORD));
        if first == last { Self { first, last, head: head & tail, tail: 0 } } else { Self { first, last, head, tail } }
    }

    pub(super) fn fills(self, row: &[u64]) -> bool {
        row[self.first] & self.head == self.head
            && (self.first == self.last
                || row[self.last] & self.tail == self.tail
                    && row[self.first + 1..self.last].iter().all(|&word| word == u64::MAX))
    }

    pub(super) fn clear(self, row: &mut [u64]) {
        row[self.first] &= !self.head;
        if self.first != self.last {
            row[self.first + 1..self.last].fill(0);
            row[self.last] &= !self.tail;
        }
    }
}
