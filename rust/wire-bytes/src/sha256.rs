pub const DIGEST_LENGTH: usize = 32;
pub const BLOCK_LENGTH: usize = 64;

const INITIAL_STATE: [u32; 8] = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
];

const ROUND_CONSTANTS: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

fn compress(state: &mut [u32; 8], blocks: &[[u8; BLOCK_LENGTH]]) {
    let mut schedule = [0u32; 64];
    for block in blocks {
        for (word, bytes) in schedule.iter_mut().zip(block.as_chunks::<4>().0) {
            *word = u32::from_be_bytes(*bytes);
        }
        for index in 16..64 {
            let early = schedule[index - 15];
            let late = schedule[index - 2];
            let sigma0 = early.rotate_right(7) ^ early.rotate_right(18) ^ (early >> 3);
            let sigma1 = late.rotate_right(17) ^ late.rotate_right(19) ^ (late >> 10);
            schedule[index] = schedule[index - 16]
                .wrapping_add(sigma0)
                .wrapping_add(schedule[index - 7])
                .wrapping_add(sigma1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut h] = *state;
        for (word, constant) in schedule.iter().zip(&ROUND_CONSTANTS) {
            let sum1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let choice = g ^ (e & (f ^ g));
            let first = h
                .wrapping_add(sum1)
                .wrapping_add(choice)
                .wrapping_add(*constant)
                .wrapping_add(*word);
            let sum0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let majority = (a & b) | (c & (a | b));
            (h, g, f, e) = (g, f, e, d.wrapping_add(first));
            (d, c, b, a) = (c, b, a, first.wrapping_add(sum0).wrapping_add(majority));
        }
        for (word, sum) in state.iter_mut().zip([a, b, c, d, e, f, g, h]) {
            *word = word.wrapping_add(sum);
        }
    }
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Hasher {
    state: [u32; 8],
    buffer: [u8; BLOCK_LENGTH],
    byte_count: u64,
}

impl Default for Hasher {
    fn default() -> Self {
        Self::new()
    }
}

impl Hasher {
    pub fn new() -> Self {
        Self {
            state: INITIAL_STATE,
            buffer: [0; BLOCK_LENGTH],
            byte_count: 0,
        }
    }

    pub fn update(&mut self, mut bytes: &[u8]) {
        let used = self.used();
        self.byte_count = self.byte_count.wrapping_add(bytes.len() as u64);
        if used > 0 {
            let (first, rest) = bytes.split_at(bytes.len().min(BLOCK_LENGTH - used));
            self.buffer[used..used + first.len()].copy_from_slice(first);
            if used + first.len() < BLOCK_LENGTH {
                return;
            }
            compress(&mut self.state, &[self.buffer]);
            bytes = rest;
        }
        let (blocks, rest) = bytes.as_chunks::<BLOCK_LENGTH>();
        compress(&mut self.state, blocks);
        self.buffer[..rest.len()].copy_from_slice(rest);
    }

    pub fn finalize(&self) -> [u8; DIGEST_LENGTH] {
        let used = self.used();
        let mut state = self.state;
        let mut padded = [[0; BLOCK_LENGTH]; 2];
        padded[0][..used].copy_from_slice(&self.buffer[..used]);
        padded[0][used] = 0x80;
        let last = usize::from(used >= BLOCK_LENGTH - 8);
        padded[last][BLOCK_LENGTH - 8..]
            .copy_from_slice(&self.byte_count.wrapping_mul(8).to_be_bytes());
        compress(&mut state, &padded[..=last]);
        let mut output = [0; DIGEST_LENGTH];
        for (bytes, word) in output.as_chunks_mut::<4>().0.iter_mut().zip(state) {
            *bytes = word.to_be_bytes();
        }
        output
    }

    fn used(&self) -> usize {
        (self.byte_count % BLOCK_LENGTH as u64) as usize
    }
}

pub fn digest(message: &[u8]) -> [u8; DIGEST_LENGTH] {
    let mut hasher = Hasher::new();
    hasher.update(message);
    hasher.finalize()
}

pub fn hmac(key: &[u8], message: &[u8]) -> [u8; DIGEST_LENGTH] {
    let mut block = [0; BLOCK_LENGTH];
    if key.len() > BLOCK_LENGTH {
        block[..DIGEST_LENGTH].copy_from_slice(&digest(key));
    } else {
        block[..key.len()].copy_from_slice(key);
    }
    let mut inner = Hasher::new();
    inner.update(&block.map(|byte| byte ^ 0x36));
    inner.update(message);
    let mut outer = Hasher::new();
    outer.update(&block.map(|byte| byte ^ 0x5c));
    outer.update(&inner.finalize());
    outer.finalize()
}
