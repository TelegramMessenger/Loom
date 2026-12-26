static CRC: [[u32; 256]; 32] = crc_tables();

const fn crc_tables() -> [[u32; 256]; 32] {
    let mut tables = [[0; 256]; 32];
    let mut index = 0;
    while index < 32 * 256 {
        let mut value = if index < 256 {
            index as u32
        } else {
            tables[index / 256 - 1][index % 256]
        };
        let mut bit = 0;
        while bit < 8 {
            value = (value >> 1) ^ (0xEDB8_8320 * (value & 1));
            bit += 1;
        }
        tables[index / 256][index % 256] = value;
        index += 1;
    }
    tables
}

fn crc_of_word(word: [u8; 8], before: u32, farthest: usize) -> u32 {
    (u64::from_le_bytes(word) ^ u64::from(before))
        .to_le_bytes()
        .iter()
        .enumerate()
        .fold(0, |value, (place, byte)| {
            value ^ CRC[farthest - place][usize::from(*byte)]
        })
}

pub fn crc32(bytes: &[u8]) -> u32 {
    let mut lanes = [!0, 0, 0, 0];
    let mut rest = bytes;
    while rest.len() > 63 {
        let (words, _) = rest[..32].as_chunks::<8>();
        for (lane, word) in lanes.iter_mut().zip(words) {
            *lane = crc_of_word(*word, *lane, 31);
        }
        rest = &rest[32..];
    }
    let (words, tail) = rest.as_chunks::<8>();
    let mut value = 0;
    let mut lanes = lanes.into_iter();
    for word in words {
        value = crc_of_word(*word, value ^ lanes.next().unwrap_or(0), 7);
    }
    value ^= lanes.next().unwrap_or(0);
    for byte in tail {
        value = CRC[0][usize::from(value as u8 ^ byte)] ^ (value >> 8);
    }
    !value
}

pub fn adler32(bytes: &[u8]) -> u32 {
    const PRIME: u32 = 65521;
    let mut low = 1;
    let mut high = 0;
    for part in bytes.chunks(5552) {
        let count = part.len() as u32;
        let mut sum = 0u32;
        let mut weighted = 0u32;
        for (byte, weight) in part.iter().zip((1..=count).rev()) {
            sum += u32::from(*byte);
            weighted += u32::from(*byte) * weight;
        }
        high = (high + low * count + weighted % PRIME) % PRIME;
        low = (low + sum) % PRIME;
    }
    high << 16 | low
}
