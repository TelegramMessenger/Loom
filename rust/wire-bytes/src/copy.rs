pub const OVERRUN: usize = 16;

#[inline(always)]
pub fn repeat(output: &mut [u8], start: usize, distance: usize, length: usize) {
    let window = &mut output[start - distance..start + length + OVERRUN];
    if distance >= 8 {
        let step = if distance >= 16 { 16 } else { 8 };
        let mut place = 0;
        while place < length {
            if step == 16 {
                window.copy_within(place..place + 16, distance + place);
            } else {
                window.copy_within(place..place + 8, distance + place);
            }
            place += step;
        }
        return;
    }
    let mut word = [0; 8];
    for index in 0..8 {
        word[index] = window[index % distance];
    }
    let step = 8 - 8 % distance;
    let mut place = distance;
    while place < distance + length {
        window[place..place + 8].copy_from_slice(&word);
        place += step;
    }
}
