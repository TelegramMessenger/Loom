use crate::certificate::Certificate;
use crate::der::{Element, algorithm, children, element, is_canonical};
use crate::{MAX_CERTIFICATE_BYTES, MAX_SIGNATURE_BYTES};
use sha2::{Digest, Sha256};

const SIGNED_DATA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02];
const PLAIN_DATA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01];
const CONTENT_TYPE: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x03];
const MESSAGE_DIGEST: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x04];
const MD5: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x02, 0x05];
const SHA1: &[u8] = &[0x2b, 0x0e, 0x03, 0x02, 0x1a];
const SHA2: &[u8] = &[0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02];
const RSA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01];
const RSA_SHA256: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b];
const ECDSA_SHA256: &[u8] = &[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Algorithm {
    RsaSha256 = 1,
    EcdsaSha256 = 2,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Record {
    pub algorithm: Algorithm,
    pub signature: Vec<u8>,
    pub signed_attributes: Option<Vec<u8>>,
}

impl Record {
    pub const MAX_SIGNATURE_BYTES: usize = 1024;
    pub const MAX_ATTRIBUTE_BYTES: usize = 4096;

    pub fn encoded(&self) -> Vec<u8> {
        let attributes = self.signed_attributes.as_deref().unwrap_or_default();
        let mut out = b"CMS1".to_vec();
        out.push(self.algorithm as u8);
        for field in [&self.signature, attributes] {
            out.extend([(field.len() >> 8) as u8, field.len() as u8]);
            out.extend(field);
        }
        out
    }
}

struct Message<'a> {
    bytes: &'a [u8],
    digests: Element,
    content: Element,
    certificates: Vec<Element>,
    signer: Element,
    attributes: Option<Element>,
    unsigned: Option<Element>,
    record: Record,
}

pub fn record(message: &[u8]) -> Option<Record> {
    Message::parse(message).map(|message| message.record)
}

pub fn verify(signature: &[u8], digest: &[u8], certificate: &[u8]) -> bool {
    (1..=MAX_SIGNATURE_BYTES).contains(&signature.len())
        && (1..=MAX_CERTIFICATE_BYTES).contains(&certificate.len())
        && digest.len() == 32
        && Message::parse(signature)
            .and_then(|message| message.verify(digest, certificate))
            .unwrap_or(false)
}

fn sha256(bytes: &[u8]) -> [u8; 32] {
    Sha256::digest(bytes).into()
}

fn is_sha256(name: &[u8]) -> bool {
    name.strip_prefix(SHA2) == Some(&[1])
}

fn is_digest(name: &[u8]) -> bool {
    name == MD5 || name == SHA1 || matches!(name.strip_prefix(SHA2), Some([1..=4]))
}

impl<'a> Message<'a> {
    fn parse(bytes: &'a [u8]) -> Option<Self> {
        if bytes.len() > MAX_SIGNATURE_BYTES {
            return None;
        }
        let root = element(bytes, 0, 0)?;
        if root.tag != 0x30 || root.end != bytes.len() {
            return None;
        }
        let [name, wrapper] = children(bytes, &root, 1)?[..] else {
            return None;
        };
        if !name.is(bytes, 0x06, SIGNED_DATA) || wrapper.tag != 0xa0 {
            return None;
        }
        let [body] = children(bytes, &wrapper, 2)?[..] else {
            return None;
        };
        if body.tag != 0x30 {
            return None;
        }
        let fields = children(bytes, &body, 3)?;
        let [version, digests, content, sets @ .., signers] = &fields[..] else {
            return None;
        };
        if version.tag != 0x02
            || version.from == version.to
            || digests.tag != 0x31
            || content.tag != 0x30
            || signers.tag != 0x31
            || !matches!(
                sets,
                [] | [Element {
                    tag: 0xa0 | 0xa1,
                    ..
                }] | [Element { tag: 0xa0, .. }, Element { tag: 0xa1, .. }]
            )
            || sets.iter().any(|set| children(bytes, set, 4).is_none())
        {
            return None;
        }
        let [signer] = children(bytes, signers, 4)?[..] else {
            return None;
        };
        if signer.tag != 0x30 {
            return None;
        }
        let info = children(bytes, &signer, 5)?;
        let [version, identity, digest, rest @ ..] = &info[..] else {
            return None;
        };
        if version.tag != 0x02
            || version.from == version.to
            || ![0x30, 0x80, 0xa0].contains(&identity.tag)
            || digest.tag != 0x30
            || !algorithm(bytes, digest, 6).is_some_and(is_sha256)
        {
            return None;
        }
        let (attributes, rest) = match rest {
            [set, rest @ ..] if set.tag == 0xa0 => (Some(*set), rest),
            _ => (None, rest),
        };
        if attributes.is_some_and(|set| !set.definite) {
            return None;
        }
        let (kind, value, unsigned) = match rest {
            [kind, value] => (kind, value, None),
            [kind, value, unsigned] if unsigned.tag == 0xa1 => (kind, value, Some(*unsigned)),
            _ => return None,
        };
        if kind.tag != 0x30 || value.tag != 0x04 || !value.definite {
            return None;
        }
        let kind = match algorithm(bytes, kind, 6)? {
            RSA | RSA_SHA256 => Algorithm::RsaSha256,
            ECDSA_SHA256 => Algorithm::EcdsaSha256,
            _ => return None,
        };
        let signature = value.content(bytes);
        if !(1..=Record::MAX_SIGNATURE_BYTES).contains(&signature.len())
            || attributes.is_some_and(|set| set.end - set.start > Record::MAX_ATTRIBUTE_BYTES)
        {
            return None;
        }
        Some(Self {
            bytes,
            digests: *digests,
            content: *content,
            certificates: sets.iter().filter(|set| set.tag == 0xa0).copied().collect(),
            signer: *identity,
            attributes,
            unsigned,
            record: Record {
                algorithm: kind,
                signature: signature.to_vec(),
                signed_attributes: attributes.map(|set| {
                    let mut encoded = set.whole(bytes).to_vec();
                    encoded[0] = 0x31;
                    encoded
                }),
            },
        })
    }

    fn verify(&self, content: &[u8], certificate: &[u8]) -> Option<bool> {
        if self
            .unsigned
            .is_some_and(|unsigned| unsigned.from != unsigned.to)
            || !self.names_sha256()
            || self.embedded()? != content
        {
            return Some(false);
        }
        let key = self.signer_certificate(certificate)?.key?;
        let digest = match &self.record.signed_attributes {
            Some(attributes) if self.attests(&sha256(content))? => sha256(attributes),
            Some(_) => return Some(false),
            None => sha256(content),
        };
        Some(match self.record.algorithm {
            Algorithm::RsaSha256 => key.verify_rsa(&self.record.signature, &digest),
            Algorithm::EcdsaSha256 => key.verify_curve(&self.record.signature, &digest),
        })
    }

    fn names_sha256(&self) -> bool {
        let Some(names) = children(self.bytes, &self.digests, 4) else {
            return false;
        };
        let mut found = false;
        names.iter().all(|name| {
            let name = (name.tag == 0x30)
                .then(|| algorithm(self.bytes, name, 5))
                .flatten();
            found |= name.is_some_and(is_sha256);
            name.is_some_and(is_digest)
        }) && found
    }

    fn embedded(&self) -> Option<Vec<u8>> {
        let [name, wrapper] = children(self.bytes, &self.content, 4)?[..] else {
            return None;
        };
        if !name.is(self.bytes, 0x06, PLAIN_DATA) || wrapper.tag != 0xa0 {
            return None;
        }
        let [value] = children(self.bytes, &wrapper, 5)?[..] else {
            return None;
        };
        match value.tag {
            0x04 => Some(value.content(self.bytes).to_vec()),
            0x24 => {
                let parts = children(self.bytes, &value, 6)?;
                let are_plain = parts.iter().all(|part| part.tag == 0x04);
                are_plain.then(|| {
                    parts
                        .iter()
                        .flat_map(|part| part.content(self.bytes))
                        .copied()
                        .collect()
                })
            }
            _ => None,
        }
    }

    fn signer_certificate<'b>(&self, pinned: &'b [u8]) -> Option<Certificate<'b>> {
        let [set] = self.certificates[..] else {
            return None;
        };
        let embedded = children(self.bytes, &set, 4)?;
        let certificate = Certificate::parse(pinned).filter(|own| self.is_signed_by(own))?;
        let mut found = false;
        for element in embedded {
            let encoded = element.whole(self.bytes);
            if encoded == pinned {
                found = true;
            } else if self.is_signed_by(&Certificate::parse(encoded)?) {
                return None;
            }
        }
        found.then_some(certificate)
    }

    fn is_signed_by(&self, certificate: &Certificate) -> bool {
        if self.signer.tag == 0x80 {
            return certificate.key_identifier == Some(self.signer.content(self.bytes));
        }
        if self.signer.tag != 0x30 {
            return false;
        }
        match children(self.bytes, &self.signer, 6).as_deref() {
            Some([issuer, serial]) => {
                issuer.tag == 0x30
                    && issuer.whole(self.bytes) == certificate.issuer
                    && serial.is(self.bytes, 0x02, certificate.serial)
            }
            _ => false,
        }
    }

    fn attests(&self, digest: &[u8; 32]) -> Option<bool> {
        let set = self.attributes.filter(|set| set.minimal)?;
        let (mut types, mut digests) = (0, 0);
        for attribute in children(self.bytes, &set, 6)? {
            if attribute.tag != 0x30 || !is_canonical(self.bytes, &attribute, 0) {
                return None;
            }
            let [name, values] = children(self.bytes, &attribute, 7)?[..] else {
                return None;
            };
            if name.tag != 0x06 || name.from == name.to || values.tag != 0x31 {
                return None;
            }
            let values = children(self.bytes, &values, 8)?;
            let (count, tag, expected) = match name.content(self.bytes) {
                CONTENT_TYPE => (&mut types, 0x06, PLAIN_DATA),
                MESSAGE_DIGEST => (&mut digests, 0x04, &digest[..]),
                _ => continue,
            };
            if !matches!(values[..], [value] if value.is(self.bytes, tag, expected)) {
                return None;
            }
            *count += 1;
        }
        Some((types, digests) == (1, 1))
    }
}
