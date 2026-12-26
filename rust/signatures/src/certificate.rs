use crate::der::{self, Element, children, element};
use crate::{Curve, verify_rsa};

const KEY_IDENTIFIER: &[u8] = &[0x55, 0x1d, 0x0e];
const RSA_KEY: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01];
const CURVE_KEY: &[u8] = &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01];

#[derive(Clone, Copy)]
pub enum Key<'a> {
    Rsa {
        modulus: &'a [u8],
        exponent: &'a [u8],
    },
    Curve(Curve, &'a [u8]),
}

impl Key<'_> {
    pub fn verify_rsa(&self, signature: &[u8], digest: &[u8; 32]) -> bool {
        matches!(self, Self::Rsa { modulus, exponent } if verify_rsa(signature, digest, modulus, exponent))
    }

    pub fn verify_curve(&self, signature: &[u8], digest: &[u8; 32]) -> bool {
        let (Self::Curve(curve, point), Some((r, s))) = (self, der::integers(signature)) else {
            return false;
        };
        curve.verify(r, s, digest, point)
    }
}

pub struct Certificate<'a> {
    pub issuer: &'a [u8],
    pub serial: &'a [u8],
    pub key_identifier: Option<&'a [u8]>,
    pub key: Option<Key<'a>>,
}

impl<'a> Certificate<'a> {
    pub fn parse(bytes: &'a [u8]) -> Option<Self> {
        let root = element(bytes, 0, 0)?;
        if root.tag != 0x30 || root.end != bytes.len() {
            return None;
        }
        let parts = children(bytes, &root, 1)?;
        if !parts.iter().map(|part| part.tag).eq([0x30, 0x30, 0x03]) {
            return None;
        }
        let fields = children(bytes, &parts[0], 2)?;
        let fields = match &fields[..] {
            [version, rest @ ..] if version.tag == 0xa0 => rest,
            all => all,
        };
        let [serial, _, issuer, _, _, key, rest @ ..] = fields else {
            return None;
        };
        if serial.tag != 0x02 || issuer.tag != 0x30 || key.tag != 0x30 {
            return None;
        }
        let extensions = rest.iter().find(|field| field.tag == 0xa3);
        Some(Self {
            issuer: issuer.whole(bytes),
            serial: serial.content(bytes),
            key_identifier: extensions.and_then(|field| identifier(bytes, field)),
            key: read_key(bytes, key),
        })
    }
}

fn identifier<'a>(bytes: &'a [u8], extensions: &Element) -> Option<&'a [u8]> {
    let wrapped = children(bytes, extensions, 3)?;
    let [list] = wrapped[..] else { return None };
    children(bytes, &list, 4)?.iter().find_map(|item| {
        let parts = children(bytes, item, 5)?;
        let (name, value) = (parts.first()?, parts.last()?);
        if !name.is(bytes, 0x06, KEY_IDENTIFIER) || value.tag != 0x04 {
            return None;
        }
        let inner = element(bytes, value.from, 6)?;
        (inner.tag == 0x04 && inner.end == value.to).then(|| inner.content(bytes))
    })
}

fn read_key<'a>(bytes: &'a [u8], info: &Element) -> Option<Key<'a>> {
    let parts = children(bytes, info, 3)?;
    let [algorithm, value] = parts[..] else {
        return None;
    };
    if algorithm.tag != 0x30 || value.tag != 0x03 {
        return None;
    }
    let names = children(bytes, &algorithm, 4)?;
    let (name, parameters) = match names[..] {
        [name] => (name, None),
        [name, parameters] => (name, Some(parameters)),
        _ => return None,
    };
    let (0, value) = value.content(bytes).split_first()? else {
        return None;
    };
    if name.is(bytes, 0x06, RSA_KEY) {
        if parameters.is_some_and(|parameters| !parameters.is(bytes, 0x05, &[])) {
            return None;
        }
        let (modulus, exponent) = der::integers(value)?;
        Some(Key::Rsa { modulus, exponent })
    } else if name.is(bytes, 0x06, CURVE_KEY) {
        let named = parameters.filter(|parameters| parameters.tag == 0x06)?;
        Some(Key::Curve(Curve::named(named.content(bytes))?, value))
    } else {
        None
    }
}
