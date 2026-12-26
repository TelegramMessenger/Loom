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
    const PRIME: u64 = 65521;
    const WIDTH: usize = 32;
    const ROWS: usize = u16::MAX as usize / u8::MAX as usize;
    let mut low = 1;
    let mut high = 0;
    for part in bytes.chunks(ROWS * WIDTH) {
        let mut columns = [0u16; WIDTH];
        let mut before = [0u32; WIDTH];
        let (rows, tail) = part.as_chunks::<WIDTH>();
        for row in rows {
            for index in 0..WIDTH {
                before[index] += u32::from(columns[index]);
                columns[index] += u16::from(row[index]);
            }
        }
        high += low * (rows.len() * WIDTH) as u64;
        for index in 0..WIDTH {
            let column = u64::from(columns[index]);
            high += u64::from(before[index]) * WIDTH as u64 + column * (WIDTH - index) as u64;
            low += column;
        }
        for byte in tail {
            low += u64::from(*byte);
            high += low;
        }
        low %= PRIME;
        high %= PRIME;
    }
    (high << 16 | low) as u32
}
