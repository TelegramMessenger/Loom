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
    if length > LONG || distance == 1 {
        return repeat_long(&mut output[start - distance..start + length], distance);
    }
    let window = &mut output[start - distance..start + length + OVERRUN];
    if distance >= WIDTH {
        window.copy_within(..WIDTH, distance);
        window.copy_within(WIDTH..2 * WIDTH, distance + WIDTH);
        let mut place = 2 * WIDTH;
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

fn repeat_word(window: &mut [u8], distance: usize) {
    let end = window.len() - OVERRUN;
    let Some(first) = window.first_chunk() else {
        return;
    };
    let unit = u64::from_le_bytes(*first) & ((1 << (distance * 8)) - 1);
    let word = unit.wrapping_mul(REPEATS[distance]).to_le_bytes();
    let mut place = distance;
    while place < end {
        window[place..place + 8].copy_from_slice(&word);
        place += STEPS[distance];
    }
}
