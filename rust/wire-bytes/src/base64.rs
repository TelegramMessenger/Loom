const WRONG: u32 = 0x80;
static DIGITS: [u32; 256] = digits();

const fn digits() -> [u32; 256] {
    let letters = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut table = [WRONG; 256];
    let mut value = 0;
    while value < letters.len() {
        table[letters[value] as usize] = value as u32;
        value += 1;
    }
    table
}

fn unpack(group: [u8; 4]) -> ([u8; 3], u32) {
    let [a, b, c, d] = group.map(|letter| DIGITS[usize::from(letter)]);
    let bits = a << 18 | b << 12 | c << 6 | d;
    (
        [(bits >> 16) as u8, (bits >> 8) as u8, bits as u8],
        a | b | c | d,
    )
}

pub fn decode(source: &[u8]) -> Option<Vec<u8>> {
    let (groups, []) = source.as_chunks::<4>() else {
        return None;
    };
    let mut output = vec![0; groups.len() * 3];
    let size = decode_into(groups, &mut output)?;
    output.truncate(size);
    Some(output)
}

pub fn decode_into(groups: &[[u8; 4]], output: &mut [u8]) -> Option<usize> {
    if output.len() != groups.len() * 3 {
        return None;
    }
    let Some((last, whole)) = groups.split_last() else {
        return Some(0);
    };
    let mut seen = 0;
    for (group, bytes) in whole.iter().zip(output.as_chunks_mut::<3>().0) {
        let (unpacked, digits) = unpack(*group);
        *bytes = unpacked;
        seen |= digits;
    }
    let (letters, padding) = match *last {
        [a, b, b'=', b'='] => ([a, b, b'A', b'A'], 2),
        [a, b, c, b'='] => ([a, b, c, b'A'], 1),
        letters => (letters, 0),
    };
    let (unpacked, digits) = unpack(letters);
    if (seen | digits) & WRONG != 0 || unpacked[3 - padding..].iter().any(|byte| *byte != 0) {
        return None;
    }
    output[whole.len() * 3..].copy_from_slice(&unpacked);
    Some(output.len() - padding)
}
