use std::ops::Range;

pub(crate) const BLOCK: usize = 64;
const LANES: usize = 8;

#[derive(Clone, Copy, Debug)]
pub(crate) struct Spread {
    pub low: f64,
    pub high: f64,
}

impl Spread {
    pub const EMPTY: Self = Self { low: f64::INFINITY, high: f64::NEG_INFINITY };

    pub fn of(values: &[f64]) -> Self {
        let (mut low, mut high) = ([f64::INFINITY; LANES], [f64::NEG_INFINITY; LANES]);
        let (chunks, rest) = values.as_chunks::<LANES>();
        for chunk in chunks {
            for lane in 0..LANES {
                let value = chunk[lane];
                low[lane] = if value < low[lane] { value } else { low[lane] };
                high[lane] = if value > high[lane] { value } else { high[lane] };
            }
        }
        let mut spread = Self::EMPTY;
        for lane in 0..LANES {
            spread.add(Self { low: low[lane], high: high[lane] });
        }
        for &value in rest {
            spread.add(Self { low: value, high: value });
        }
        spread
    }

    pub fn signed(values: &[f64]) -> Self {
        let mut spread = Self::of(values);
        if spread.low == 0.0 || spread.high == 0.0 {
            let zero = values.iter().copied().find(|value| *value == 0.0).unwrap_or(0.0);
            if spread.low == 0.0 {
                spread.low = zero;
            }
            if spread.high == 0.0 {
                spread.high = zero;
            }
        }
        spread
    }

    pub fn add(&mut self, other: Self) {
        if other.low < self.low {
            self.low = other.low;
        }
        if other.high > self.high {
            self.high = other.high;
        }
    }
}

pub(crate) fn position(values: &[f64], target: f64) -> usize {
    let (chunks, rest) = values.as_chunks::<LANES>();
    for (index, chunk) in chunks.iter().enumerate() {
        if chunk.iter().fold(false, |found, value| found | (*value == target)) {
            return index * LANES + chunk.iter().position(|value| *value == target).unwrap_or(0);
        }
    }
    let start = values.len() - rest.len();
    start + rest.iter().position(|value| *value == target).unwrap_or(0)
}

pub(crate) fn summaries(values: &[f64]) -> Vec<Spread> {
    values.chunks(BLOCK).map(Spread::signed).collect()
}

pub(crate) fn extrema(values: &[f64], blocks: &[Spread], range: Range<usize>) -> (usize, usize) {
    let start = range.start;
    let head = values[start];
    if range.len() < 2 * LANES || head.is_nan() {
        let (mut low, mut high) = ((start, head), (start, head));
        for (index, &value) in values[range].iter().enumerate().skip(1) {
            if value < low.1 {
                low = (start + index, value);
            } else if value > high.1 {
                high = (start + index, value);
            }
        }
        return (low.0, high.0);
    }
    let mut spread = Spread::EMPTY;
    let (mut low, mut high) = (range.clone(), range.clone());
    let mut index = start;
    while index < range.end {
        let end = range.end.min((index / BLOCK + 1) * BLOCK);
        let part = if end - index == BLOCK { blocks[index / BLOCK] } else { Spread::of(&values[index..end]) };
        if part.low < spread.low {
            spread.low = part.low;
            low = index..end;
        }
        if part.high > spread.high {
            spread.high = part.high;
            high = index..end;
        }
        index = end;
    }
    (low.start + position(&values[low.clone()], spread.low), high.start + position(&values[high.clone()], spread.high))
}
