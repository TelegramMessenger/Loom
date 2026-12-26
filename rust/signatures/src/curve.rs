use p256::ecdsa::signature::hazmat::PrehashVerifier;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Curve {
    P256,
    P384,
    P521,
}

impl Curve {
    pub fn named(identifier: &[u8]) -> Option<Self> {
        match identifier {
            [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07] => Some(Self::P256),
            [0x2b, 0x81, 0x04, 0x00, 0x22] => Some(Self::P384),
            [0x2b, 0x81, 0x04, 0x00, 0x23] => Some(Self::P521),
            _ => None,
        }
    }

    pub fn verify(self, r: &[u8], s: &[u8], digest: &[u8], point: &[u8]) -> bool {
        match self {
            Self::P256 => check::<32, 64, p256::ecdsa::Signature, _>(
                r,
                s,
                digest,
                point,
                p256::ecdsa::VerifyingKey::from_sec1_bytes,
            ),
            Self::P384 => check::<48, 96, p384::ecdsa::Signature, _>(
                r,
                s,
                digest,
                point,
                p384::ecdsa::VerifyingKey::from_sec1_bytes,
            ),
            Self::P521 => check::<66, 132, p521::ecdsa::Signature, _>(
                r,
                s,
                digest,
                point,
                p521::ecdsa::VerifyingKey::from_sec1_bytes,
            ),
        }
        .unwrap_or(false)
    }
}

fn check<'a, const SIZE: usize, const PAIR: usize, S, K>(
    r: &[u8],
    s: &[u8],
    digest: &[u8],
    point: &'a [u8],
    read: impl Fn(&'a [u8]) -> Result<K, p256::ecdsa::Error>,
) -> Option<bool>
where
    S: for<'b> TryFrom<&'b [u8]>,
    K: PrehashVerifier<S>,
{
    if point.len() != 1 + 2 * SIZE || point[0] != 4 {
        return None;
    }
    let mut pair = [0; PAIR];
    let (first, second) = pair.split_at_mut(SIZE);
    place(first, r)?;
    place(second, s)?;
    let signature = S::try_from(&pair[..]).ok()?;
    Some(read(point).ok()?.verify_prehash(digest, &signature).is_ok())
}

fn place(field: &mut [u8], value: &[u8]) -> Option<()> {
    let start = field.len().checked_sub(value.len())?;
    field[start..].copy_from_slice(value);
    Some(())
}
