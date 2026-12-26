use rsa::{BoxedUint, Pkcs1v15Sign, PublicKey};

const DIGEST_INFO: [u8; 19] = [
    0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05,
    0x00, 0x04, 0x20,
];

pub fn verify_rsa(signature: &[u8], digest: &[u8; 32], modulus: &[u8], exponent: &[u8]) -> bool {
    let (Some(&first), Some(&last)) = (modulus.first(), modulus.last()) else {
        return false;
    };
    if !(128..=1024).contains(&modulus.len())
        || first == 0
        || modulus.len() == 128 && first < 0x80
        || last & 1 == 0
        || signature.len() != modulus.len()
        || !(1..=8).contains(&exponent.len())
    {
        return false;
    }
    let power = exponent
        .iter()
        .fold(0, |sum: u64, &byte| sum << 8 | u64::from(byte));
    if power & 1 == 0 || power == 1 {
        return false;
    }
    let bits = (modulus.len() * 8).next_multiple_of(64) as u32;
    let Ok(modulus) = BoxedUint::from_be_slice(modulus, bits) else {
        return false;
    };
    let key = PublicKey::new_unchecked(modulus, power.into());
    let scheme = Pkcs1v15Sign {
        hash_len: Some(32),
        prefix: Box::new(DIGEST_INFO),
    };
    key.verify(scheme, digest, signature).is_ok()
}
