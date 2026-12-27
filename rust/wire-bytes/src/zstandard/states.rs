use super::{bits_at, low};
use std::borrow::Cow;
use std::sync::LazyLock;

#[derive(Clone, Copy)]
pub struct Step(u64);

impl Step {
    fn new(base: u32, extra_bits: u8) -> Self {
        Self(u64::from(base) << 32 | u64::from(extra_bits))
    }

    fn leading_to(self, next: u16, next_bits: u8) -> Self {
        Self(self.0 | u64::from(next) << 16 | u64::from(next_bits) << 8)
    }

    #[inline(always)]
    pub fn base(self) -> usize {
        (self.0 >> 32) as usize
    }

    #[inline(always)]
    pub fn next(self) -> usize {
        usize::from((self.0 >> 16) as u16)
    }

    #[inline(always)]
    pub fn next_bits(self) -> u8 {
        (self.0 >> 8) as u8
    }

    #[inline(always)]
    pub fn extra_bits(self) -> u8 {
        self.0 as u8
    }
}

#[derive(Clone)]
pub struct States {
    pub log: u8,
    pub steps: Vec<Step>,
}

pub struct Codes {
    symbols: Vec<Step>,
    largest_log: u8,
}

pub struct Kind {
    codes: Codes,
    standard: States,
}

pub static WEIGHTS: LazyLock<Codes> = LazyLock::new(|| Codes::new(0, &[0; 256], 6));
pub static LENGTHS: LazyLock<Kind> = LazyLock::new(|| {
    Kind::new(
        Codes::new(
            0,
            &[
                0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8,
                9, 10, 11, 12, 13, 14, 15, 16,
            ],
            9,
        ),
        &[
            4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1,
            1, 1, 1, -1, -1, -1, -1,
        ],
        6,
    )
});
pub static MATCHES: LazyLock<Kind> = LazyLock::new(|| {
    Kind::new(
        Codes::new(
            3,
            &[
                0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
            ],
            9,
        ),
        &[
            1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
            1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1,
        ],
        6,
    )
});
pub static OFFSETS: LazyLock<Kind> = LazyLock::new(|| {
    Kind::new(
        Codes::new(1, &std::array::from_fn::<u8, 32, _>(|bits| bits as u8), 8),
        &[
            1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1,
            -1,
        ],
        5,
    )
});

impl Codes {
    fn new(first: u32, extra_bits: &[u8], largest_log: u8) -> Self {
        let mut next = first;
        let symbols = extra_bits
            .iter()
            .map(|extra_bits| {
                let base = next;
                next = next.wrapping_add(1 << extra_bits);
                Step::new(base, *extra_bits)
            })
            .collect();
        Self {
            symbols,
            largest_log,
        }
    }

    fn states(&self, shares: &[i16], log: u8) -> States {
        let size = 1usize << log;
        let mut symbols = vec![0; size];
        let mut top = size;
        for (symbol, share) in shares.iter().enumerate() {
            if *share < 0 {
                top -= 1;
                symbols[top] = symbol;
            }
        }
        let stride = (size >> 1) + (size >> 3) + 3;
        let mut cell = 0;
        for (symbol, share) in shares.iter().enumerate() {
            for _ in 0..*share {
                symbols[cell] = symbol;
                loop {
                    cell = (cell + stride) & (size - 1);
                    if cell < top {
                        break;
                    }
                }
            }
        }
        let mut visits: Vec<u16> = shares.iter().map(|share| share.unsigned_abs()).collect();
        let steps = symbols
            .into_iter()
            .map(|symbol| {
                let visit = visits[symbol];
                visits[symbol] += 1;
                let next_bits = log - visit.ilog2() as u8;
                self.symbols[symbol].leading_to((visit << next_bits) - size as u16, next_bits)
            })
            .collect();
        States { log, steps }
    }

    pub fn read(&self, bytes: &mut &[u8]) -> Option<States> {
        let log = (bytes.first()? & 15) + 5;
        if log > self.largest_log {
            return None;
        }
        let end = bytes.len() * 8;
        let mut position = 4;
        let mut shares: Vec<i16> = Vec::with_capacity(self.symbols.len() + 3);
        let mut remaining = 1usize << log;
        while remaining > 0 {
            if shares.len() >= self.symbols.len() || position >= end {
                return None;
            }
            let short = (remaining + 1).ilog2() as u8;
            let spare = (2 << short) - 2 - remaining;
            let word = bits_at(bytes, position);
            let mut value = low(word, short);
            position += usize::from(short);
            if value >= spare {
                value = low(word, short + 1);
                if value >> short == 1 {
                    value -= spare;
                }
                position += 1;
            }
            shares.push(value as i16 - 1);
            remaining -= value.abs_diff(1);
            if value != 1 {
                continue;
            }
            loop {
                if shares.len() >= self.symbols.len() || position >= end {
                    return None;
                }
                let zeros = low(bits_at(bytes, position), 2);
                position += 2;
                shares.resize(shares.len() + zeros, 0);
                if zeros < 3 {
                    break;
                }
            }
        }
        if shares.len() > self.symbols.len() || position > end {
            return None;
        }
        *bytes = &bytes[position.div_ceil(8)..];
        Some(self.states(&shares, log))
    }
}

impl Kind {
    fn new(codes: Codes, shares: &[i16], log: u8) -> Self {
        Self {
            standard: codes.states(shares, log),
            codes,
        }
    }

    pub fn read(
        &'static self,
        mode: u8,
        last: &mut Option<Cow<'static, States>>,
        bytes: &mut &[u8],
    ) -> Option<()> {
        match mode & 3 {
            0 => *last = Some(Cow::Borrowed(&self.standard)),
            1 => {
                let symbol = usize::from(*bytes.split_off_first()?);
                *last = Some(Cow::Owned(States {
                    log: 0,
                    steps: vec![*self.codes.symbols.get(symbol)?],
                }));
            }
            2 => *last = Some(Cow::Owned(self.codes.read(bytes)?)),
            _ => {
                last.as_ref()?;
            }
        }
        Some(())
    }
}
