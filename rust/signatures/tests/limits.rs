use loom_signatures::{Curve, integers, record, verify, verify_rsa};
use loom_wire_bytes::sha256;
use std::path::Path;

mod json;
use json::Value;

const RSA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01];
const SHA256: &[u8] = &[0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01];
const DATA: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01];
const SIGNED: &[u8] = &[0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02];
const NULL: &[u8] = &[0x05, 0x00];
const SQUARE: &str = "//3///////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/8/Oz/L59p95t/6a/Pv9/vr/+9/+/v7+/v7+/v7+/v7+/v7+/v7+/v7+/v7+/v7+/v7+/w==";

fn read(path: &str) -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join(path);
    Value::parse(&std::fs::read_to_string(path).unwrap())
}

fn der(tag: u8, content: &[u8]) -> Vec<u8> {
    let mut bytes = vec![tag];
    match content.len() {
        count @ 0..0x80 => bytes.push(count as u8),
        count @ 0x80..0x100 => bytes.extend([0x81, count as u8]),
        count => bytes.extend([0x82, (count >> 8) as u8, count as u8]),
    }
    bytes.extend(content);
    bytes
}

fn list(tag: u8, parts: &[&[u8]]) -> Vec<u8> {
    der(tag, &parts.concat())
}

fn name(identifier: &[u8]) -> Vec<u8> {
    list(0x30, &[&der(0x06, identifier), NULL])
}

fn issuer() -> Vec<u8> {
    list(0x30, &[&der(0x0c, b"Issuer")])
}

struct Signer {
    content: Vec<u8>,
    key: Vec<u8>,
    value: Vec<u8>,
    identity: Vec<u8>,
}

impl Signer {
    fn recorded() -> Self {
        let root = read("../../Tests/Fixtures/cms-signatures.json");
        let certificate = root["certificates"]["rsa2048"].base64();
        let message = root["messages"]["good-plain-rsa2048"]["message"].base64();
        let start = [&[0x30, 0x82, 0x01, 0x22][..], &name(RSA)].concat();
        let at = certificate
            .windows(start.len())
            .position(|bytes| bytes == start)
            .unwrap();
        Self {
            content: root["digest"].base64(),
            key: certificate[at..at + 294].to_vec(),
            value: message[message.len() - 256..].to_vec(),
            identity: list(0x30, &[&issuer(), &[0x02, 0x01, 0x05]]),
        }
    }

    fn certificate(&self, extra: &[u8]) -> Vec<u8> {
        let names = [issuer(), der(0x30, &[]), der(0x30, &[])].concat();
        let version = der(0xa0, &[0x02, 0x01, 0x02]);
        let serial = [0x02, 0x01, 0x05];
        let body = [&version, &serial[..], &name(RSA), &names, &self.key, extra];
        list(0x30, &[&list(0x30, &body), &name(RSA), &[0x03, 0x01, 0x00]])
    }

    fn message(
        &self,
        certificate: &[u8],
        attributes: &[u8],
        value: &[u8],
        extra: &[u8],
    ) -> Vec<u8> {
        let one = [0x02, 0x01, 0x01];
        let value = der(0x04, value);
        let signer = [
            &one[..],
            &self.identity,
            &name(SHA256),
            attributes,
            &name(RSA),
            &value,
        ];
        let content = der(0xa0, &der(0x04, &self.content));
        let body = [
            &one[..],
            &list(0x31, &[&name(SHA256)]),
            &list(0x30, &[&der(0x06, DATA), &content]),
            &der(0xa0, certificate),
            extra,
            &list(0x31, &[&list(0x30, &signer)]),
        ];
        let body = der(0xa0, &list(0x30, &body));
        list(0x30, &[&der(0x06, SIGNED), &body])
    }

    fn accepts_revocations(&self, content: &[u8]) -> bool {
        let own = self.certificate(&[]);
        let message = self.message(&own, &[], &self.value, &der(0xa1, content));
        let is_valid = verify(&message, &self.content, &own);
        assert_eq!(record(&message).is_some(), is_valid);
        is_valid
    }

    fn accepts_certificate(&self, extra: &[u8]) -> bool {
        let own = self.certificate(extra);
        verify(
            &self.message(&own, &[], &self.value, &[]),
            &self.content,
            &own,
        )
    }
}

fn filled(size: usize, make: impl Fn(&[u8]) -> Vec<u8>) -> Vec<u8> {
    let around = make(&vec![0; size / 2]).len() - size / 2;
    let bytes = make(&vec![0; size - around]);
    assert_eq!(bytes.len(), size);
    bytes
}

fn endless(depth: usize) -> Vec<u8> {
    [&[0x30, 0x80].repeat(depth), NULL, &[0, 0].repeat(depth)].concat()
}

fn nested(depth: usize) -> Vec<u8> {
    (0..depth).fold(NULL.to_vec(), |value, _| der(0x30, &value))
}

#[test]
fn messages_end_at_32768_bytes() {
    let signer = Signer::recorded();
    let own = signer.certificate(&[]);
    for (size, is_valid) in [(32768, true), (32769, false)] {
        let message = filled(size, |pad| {
            let extra = der(0xa1, &der(0x04, pad));
            signer.message(&own, &[], &signer.value, &extra)
        });
        assert_eq!(verify(&message, &signer.content, &own), is_valid, "{size}");
        assert_eq!(record(&message).is_some(), is_valid, "{size}");
    }
}

#[test]
fn certificates_end_at_16384_bytes() {
    let signer = Signer::recorded();
    for (size, is_valid) in [(16384, true), (16385, false)] {
        let own = filled(size, |pad| signer.certificate(&der(0x04, pad)));
        let message = signer.message(&own, &[], &signer.value, &[]);
        assert_eq!(verify(&message, &signer.content, &own), is_valid, "{size}");
        assert!(record(&message).is_some(), "{size}");
    }
}

#[test]
fn signature_values_and_attributes_have_their_sizes() {
    let signer = Signer::recorded();
    let own = signer.certificate(&[]);
    for (size, is_read) in [(0, false), (1, true), (1024, true), (1025, false)] {
        let message = signer.message(&own, &[], &vec![1; size], &[]);
        assert_eq!(record(&message).is_some(), is_read, "{size}");
    }
    for (size, is_read) in [(4096, true), (4097, false)] {
        let attributes = filled(size, |pad| der(0xa0, &der(0x04, pad)));
        let message = signer.message(&own, &attributes, &signer.value, &[]);
        assert_eq!(record(&message).is_some(), is_read, "{size}");
    }
}

#[test]
fn lists_end_at_64_elements() {
    let signer = Signer::recorded();
    assert!(signer.accepts_revocations(&NULL.repeat(64)));
    assert!(!signer.accepts_revocations(&NULL.repeat(65)));
    let unread = [&[0x30, 0x80][..], &NULL.repeat(65), &[0, 0]].concat();
    assert!(signer.accepts_revocations(&unread));
    assert!(signer.accepts_certificate(&unread));
    assert!(signer.accepts_certificate(&NULL.repeat(64 - 7)));
    assert!(!signer.accepts_certificate(&NULL.repeat(65 - 7)));
}

#[test]
fn lengths_take_at_most_three_bytes() {
    let signer = Signer::recorded();
    let three = [0x04, 0x83, 0, 0, 1, 0];
    let four = [0x04, 0x84, 0, 0, 0, 1, 0];
    assert!(signer.accepts_revocations(&three));
    assert!(!signer.accepts_revocations(&four));
    assert!(signer.accepts_certificate(&three));
    assert!(!signer.accepts_certificate(&four));
}

#[test]
fn elements_nest_to_a_depth_of_16() {
    let signer = Signer::recorded();
    assert!(signer.accepts_revocations(&endless(12)));
    assert!(!signer.accepts_revocations(&endless(13)));
    assert!(signer.accepts_revocations(&nested(200)));
    assert!(signer.accepts_certificate(&nested(200)));
    assert!(signer.accepts_certificate(&endless(14)));
    assert!(!signer.accepts_certificate(&endless(15)));
}

#[test]
fn rsa_keys_have_their_sizes_and_exponents() {
    let digest = sha256::digest(&Signer::recorded().content);
    let keys = read("tests/keys-at-the-limits.json");
    for key in keys.items() {
        let [modulus, exponent, signature] = [1, 2, 3].map(|index| key[index].base64());
        let is_valid = verify_rsa(&signature, &digest, &modulus, &exponent);
        assert_eq!(is_valid, key[4].flag(), "{}", key[0].text());
    }
    assert_eq!(keys.items().len(), 8);
}

#[test]
fn keys_outside_their_curve_or_size_are_refused() {
    let one = [&[0; 31][..], &[1]].concat();
    let outside = [&[4][..], &one, &one].concat();
    let (low, high) = (
        [&[4][..], &[0; 64]].concat(),
        [&[4][..], &[0xff; 64]].concat(),
    );
    let points = [vec![], vec![0], low, high, outside];
    for (point, digest) in points
        .iter()
        .zip([[1; 32], [1; 32], [1; 32], [1; 32], [0; 32]])
    {
        assert!(!Curve::P256.verify(&[1], &[1], &digest, point));
    }
    let moduli = [
        vec![],
        vec![15],
        vec![0xff; 127],
        vec![0xff; 1025],
        vec![0xfe; 256],
    ];
    for modulus in &moduli {
        assert!(!verify_rsa(
            &vec![0; modulus.len()],
            &[1; 32],
            modulus,
            &[1, 0, 1]
        ));
    }
    for exponent in [&[][..], &[0], &[1], &[2], &[1; 9]] {
        assert!(!verify_rsa(&[1; 256], &[1; 32], &[0xff; 256], exponent));
    }
}

#[test]
fn forgeries_with_weak_exponents_are_refused() {
    let digest = [&[1; 31][..], &[2]].concat();
    let prefix = b"\x30\x31\x30\x0d\x06\x09\x60\x86\x48\x01\x65\x03\x04\x02\x01\x05\x00\x04\x20";
    let encoded = [&[0, 1][..], &[0xff; 202], &[0], prefix, &digest].concat();
    let digest = digest.try_into().unwrap();
    for exponent in [&[1][..], &[0, 0, 0, 0, 0, 0, 0, 0, 1]] {
        assert!(!verify_rsa(&encoded, &digest, &[0xff; 256], exponent));
    }
    let root = [[0; 128], [0xff; 128]].concat();
    let square = Value::parse(&format!("\"{SQUARE}\"")).base64();
    assert!(!verify_rsa(&root, &digest, &square, &[2]));
}

#[test]
fn integers_are_the_shortest_and_positive() {
    let right = [0x30, 7, 2, 1, 5, 2, 2, 0, 0x80];
    assert_eq!(integers(&right), Some((&[5][..], &[0x80][..])));
    let wrong: [&[u8]; 6] = [
        &[0x30, 7, 2, 1, 5, 2, 2, 0, 0x7f],
        &[0x30, 6, 2, 1, 5, 2, 1, 0x80],
        &[0x30, 5, 2, 1, 5, 2, 0],
        &[0x30, 0x81, 6, 2, 1, 5, 2, 1, 5],
        &[0x30, 6, 2, 1, 5, 2, 1, 5, 0],
        &[0x30, 9, 2, 1, 5, 2, 1, 5, 2, 1, 5],
    ];
    for bytes in wrong {
        assert_eq!(integers(bytes), None);
    }
}

#[test]
fn a_damaged_key_identifier_is_skipped() {
    let mut signer = Signer::recorded();
    signer.identity = der(0x80, b"key");
    let extension =
        |value: &[u8]| list(0x30, &[&[0x06, 0x03, 0x55, 0x1d, 0x0e], &der(0x04, value)]);
    let (right, other) = (extension(b"\x04\x03key"), extension(b"\x04\x03yek"));
    let damaged = [extension(b"\x02\x03key"), extension(b"\x04\x09key")];
    let accepts = |both: [&[u8]; 2]| signer.accepts_certificate(&der(0xa3, &list(0x30, &both)));
    for damaged in &damaged {
        assert!(accepts([damaged, &right]));
        assert!(accepts([&right, damaged]));
        assert!(!accepts([damaged, &other]));
    }
    assert!(!accepts([&other, &right]));
}
