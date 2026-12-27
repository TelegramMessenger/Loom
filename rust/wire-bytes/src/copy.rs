pub const OVERRUN: usize = 48;
const WIDTH: usize = 16;
const LONG: usize = 128;

const REPEATS: [u64; 8] = [
    0,
    0x0101_0101_0101_0101,
    0x0001_0001_0001_0001,
    0x0001_0000_0100_0001,
    0x0000_0001_0000_0001,
    0x0000_0100_0000_0001,
    0x0001_0000_0000_0001,
    0x0100_0000_0000_0001,
];
const STEPS: [usize; 8] = [0, 8, 8, 6, 8, 5, 6, 7];

#[inline(always)]
pub fn repeat(output: &mut [u8], start: usize, distance: usize, length: usize) {
    if distance == 1 {
        if length <= 32 {
            let byte = output[start - 1];
            output[start..start + 16].copy_from_slice(&[byte; 16]);
            if length > 16 {
                output[start + 16..start + 32].copy_from_slice(&[byte; 16]);
            }
            return;
        }
        return repeat_long(&mut output[start - 1..start + length], 1);
    }
    if length > LONG {
        return repeat_long(&mut output[start - distance..start + length], distance);
    }
    let window = &mut output[start - distance..start + length + OVERRUN];
    if distance >= WIDTH {
        window.copy_within(..WIDTH, distance);
        let mut place = WIDTH;
        while place < length {
            window.copy_within(place..place + WIDTH, distance + place);
            place += WIDTH;
        }
    } else if distance >= 8 {
        let mut place = 0;
        while place < length {
            window.copy_within(place..place + 8, distance + place);
            place += 8;
        }
    } else {
        repeat_word(window, distance);
    }
}

#[cold]
#[inline(never)]
fn repeat_long(window: &mut [u8], distance: usize) {
    if distance == 1 {
        return window.fill(window[0]);
    }
    let mut filled = distance;
    while filled < window.len() {
        window.copy_within(..filled.min(window.len() - filled), filled);
        filled *= 2;
    }
}

#[inline(always)]
fn repeat_word(window: &mut [u8], distance: usize) {
    let end = window.len() - OVERRUN;
    let Some(first) = window.first_chunk() else {
        return;
    };
    let unit = u64::from_le_bytes(*first) & ((1 << (distance * 8)) - 1);
    let word = unit.wrapping_mul(REPEATS[distance]).to_le_bytes();
    if distance == 4 && end <= 36 {
        let quad = [
            word[0], word[1], word[2], word[3], word[0], word[1], word[2], word[3], word[0],
            word[1], word[2], word[3], word[0], word[1], word[2], word[3],
        ];
        window[4..20].copy_from_slice(&quad);
        if end > 20 {
            window[20..36].copy_from_slice(&quad);
        }
        return;
    }
    let mut place = distance;
    while place < end {
        window[place..place + 8].copy_from_slice(&word);
        place += STEPS[distance];
    }
}
