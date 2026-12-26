use crate::number::{Modulus, difference, is_less, read, subtract};

const DIGEST_INFO: [u8; 19] = [
    0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05,
    0x00, 0x04, 0x20,
];

pub fn verify_rsa(signature: &[u8], digest: &[u8; 32], modulus: &[u8], exponent: &[u8]) -> bool {
    check(signature, digest, modulus, exponent).unwrap_or(false)
}

fn check(signature: &[u8], digest: &[u8; 32], modulus: &[u8], exponent: &[u8]) -> Option<bool> {
    let size = modulus.len();
    if !(128..=1024).contains(&size)
        || size == 128 && modulus[0] < 0x80
        || signature.len() != size
        || exponent.last()? & 1 == 0
    {
        return None;
    }
    let (mut words, mut power) = (vec![0; size.div_ceil(8)], [0]);
    let (mut value, mut expected) = (words.clone(), words.clone());
    read(modulus, &mut words)?;
    read(signature, &mut value)?;
    read(exponent, &mut power)?;
    if power == [1] || !is_less(&value, &words) {
        return None;
    }
    let mut block = vec![0xff; size];
    block[..2].copy_from_slice(&[0, 1]);
    block[size - 52] = 0;
    block[size - 51..size - 32].copy_from_slice(&DIGEST_INFO);
    block[size - 32..].copy_from_slice(digest);
    read(&block, &mut expected)?;
    let ring = Modulus::plain(words)?;
    let half = ring.power(&shifted(value.clone(), &ring.words), power[0] >> 1);
    Some(ring.multiply(&ring.multiply(&half, &half), &value) == expected)
}

fn shifted(mut rest: Vec<u64>, words: &[u64]) -> Vec<u64> {
    let count = words.len();
    let shift = words[count - 1].leading_zeros();
    let top =
        |high: u64, low: u64| ((u128::from(high) << 64 | u128::from(low)) << shift >> 64) as u64;
    let divisor = u128::from(top(words[count - 1], words[count - 2])) + 1;
    for _ in 0..count {
        let high = top(rest[count - 1], rest[count - 2]);
        let low = top(rest[count - 2], rest[count - 3]);
        let digit = ((u128::from(high) << 64 | u128::from(low)) / divisor) as u64;
        let (mut borrow, mut previous) = (0, 0);
        for (word, &limb) in rest.iter_mut().zip(words) {
            let part = u128::from(digit) * u128::from(limb) + u128::from(borrow);
            let mut under = 0;
            let next = difference(previous, part as u64, &mut under);
            previous = std::mem::replace(word, next);
            borrow = (part >> 64) as u64 + under;
        }
        let mut extra = previous.wrapping_sub(borrow);
        while extra != 0 || !is_less(&rest, words) {
            extra = extra.wrapping_sub(u64::from(subtract(&mut rest, words)));
        }
    }
    rest
}
