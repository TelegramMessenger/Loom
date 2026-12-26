use loom_signatures::{Curve, integers, record, verify, verify_rsa};
use sha2::{Digest, Sha256};
use std::path::Path;

mod json;
use json::Value;

fn fixture(name: &str) -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../Tests/Fixtures")
        .join(name);
    Value::parse(&std::fs::read_to_string(path).unwrap())
}

fn digest(bytes: &[u8]) -> [u8; 32] {
    Sha256::digest(bytes).into()
}

#[test]
fn messages_are_accepted_only_when_every_part_is_right() {
    let root = fixture("cms-signatures.json");
    let content = root["digest"].base64();
    let reversed: Vec<u8> = content.iter().rev().copied().collect();
    for (name, message) in root["messages"].fields() {
        let (signature, pinned) = (message["message"].base64(), message["certificate"].text());
        let is_valid = message["valid"].flag();
        for (other, certificate) in root["certificates"].fields() {
            if other != pinned && name == "signer-names-other-certificate" {
                continue;
            }
            let expected = is_valid && other == pinned;
            let certificate = certificate.base64();
            assert_eq!(
                verify(&signature, &content, &certificate),
                expected,
                "{name} with {other}"
            );
            assert!(!verify(&signature, &reversed, &certificate), "{name}");
        }
        assert!(!is_valid || record(&signature).is_some(), "{name}");
    }
}

#[test]
fn public_signature_vectors_get_their_answers() {
    let root = fixture("wycheproof-signatures.json");
    let mut count = 0;
    for group in root["groups"].items() {
        let (algorithm, key) = (group["algorithm"].text(), group["key"].base64());
        for test in group["tests"].items() {
            let (digest, signature) = (digest(&test[1].base64()), test[2].base64());
            let accepted = if algorithm == "rsa" {
                let (modulus, exponent) = integers(&key).unwrap();
                verify_rsa(&signature, &digest, modulus, exponent)
            } else {
                let curve = if algorithm == "p256" {
                    Curve::P256
                } else {
                    Curve::P384
                };
                integers(&signature).is_some_and(|(r, s)| curve.verify(r, s, &digest, &key))
            };
            assert_eq!(accepted, test[3].flag(), "{algorithm} {}", test[0].text());
            count += 1;
        }
    }
    assert_eq!(count, 144);
}

#[test]
fn degenerate_sums_on_p256_get_their_answers() {
    let root = fixture("p256-edge-signatures.json");
    for case in root.items() {
        let bytes = ["point", "digest", "r", "s"].map(|field| hex(case[field].text()));
        let [point, digest, r, s] = &bytes;
        assert_eq!(
            Curve::P256.verify(r, s, digest, point),
            case["valid"].flag(),
            "{}",
            case["name"].text()
        );
    }
    assert_eq!(root.items().len(), 39);
}

#[test]
fn unusual_moduli_and_large_curve_signatures_get_their_answers() {
    let root = fixture("signature-edge-cases.json");
    let (points, moduli) = (root["p521"].items(), root["rsa"].items());
    assert_eq!((points.len(), moduli.len()), (46, 8));
    for test in points {
        let (point, digest, signature) = (test[1].base64(), test[2].base64(), test[3].base64());
        let accepted =
            integers(&signature).is_some_and(|(r, s)| Curve::P521.verify(r, s, &digest, &point));
        assert_eq!(accepted, test[4].flag(), "{}", test[0].text());
    }
    for test in moduli {
        let name = test[0].text();
        let bytes = [1, 2, 3, 4].map(|index| test[index].base64());
        let [modulus, exponent, digest, signature] = &bytes;
        let digest = digest[..].try_into().unwrap();
        assert!(verify_rsa(signature, digest, modulus, exponent), "{name}");
        assert!(
            !verify_rsa(signature, digest, modulus, &previous(exponent)),
            "{name}"
        );
        assert!(
            !verify_rsa(&previous(signature), digest, modulus, exponent),
            "{name}"
        );
        assert!(
            !verify_rsa(signature, digest, &previous(modulus), exponent),
            "{name}"
        );
    }
}

fn hex(text: &str) -> Vec<u8> {
    (0..text.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&text[at..at + 2], 16).unwrap())
        .collect()
}

fn previous(value: &[u8]) -> Vec<u8> {
    let mut value = value.to_vec();
    let last = value.last_mut().unwrap();
    *last = last.wrapping_sub(1);
    value
}
