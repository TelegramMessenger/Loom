#![forbid(unsafe_code)]

use loom_model_payload::{Error, Limits, decode};

fn words(bytes: &mut Vec<u8>, values: &[u32]) {
    for v in values {
        bytes.extend_from_slice(&v.to_le_bytes())
    }
}

fn name(bytes: &mut Vec<u8>, name: &str) {
    words(bytes, &[name.len() as u32]);
    bytes.extend_from_slice(name.as_bytes());
}

fn animated() -> Vec<u8> {
    let mut b = Vec::new();
    words(
        &mut b,
        &[
            0x334d4754,
            2,
            0,
            0,
            1,
            1,
            1,
            0,
            1,
            1,
            0,
            u32::MAX,
            0,
            0,
            0,
            0,
            0,
            0,
        ],
    );
    name(&mut b, "根");
    words(&mut b, &[u32::MAX]);
    let mut joint = [0.0f32; 26];
    for i in [6, 7, 8, 9, 10, 15, 20, 25] {
        joint[i] = 1.0
    }
    words(&mut b, &joint.map(f32::to_bits));
    name(&mut b, "\u{feff}walk");
    words(
        &mut b,
        &[
            1.0f32.to_bits(),
            1,
            1,
            0,
            2,
            1,
            0,
            1.0f32.to_bits(),
            0,
            0,
            0,
            0,
            0,
            0,
            0,
        ],
    );
    name(&mut b, "step");
    b
}

#[test]
fn unaligned_clips_keep_names_and_bits() {
    let payload = animated();
    let mut framed = vec![7, 8, 9];
    framed.extend_from_slice(&payload);
    let bytes = &framed[3..];
    let model = decode(bytes, Limits::PLUGIN).unwrap();
    assert_eq!(model.joints()[0].name, "根");
    assert_eq!(model.clips()[0].name, "\u{feff}walk");
    assert_eq!(model.clips()[0].events[0].name, "step");
    assert_eq!(model.encoded(), bytes);
    for length in 0..bytes.len() {
        assert!(decode(&bytes[..length], Limits::PLUGIN).is_err());
    }
    for policy in [
        Limits {
            joints: 0,
            ..Limits::PLUGIN
        },
        Limits {
            clips: 0,
            ..Limits::PLUGIN
        },
        Limits {
            keys_per_track: 1,
            ..Limits::PLUGIN
        },
        Limits {
            total_keys: 1,
            ..Limits::PLUGIN
        },
        Limits {
            events: 0,
            ..Limits::PLUGIN
        },
        Limits {
            name_bytes: 6,
            ..Limits::PLUGIN
        },
    ] {
        assert_eq!(decode(bytes, policy).unwrap_err(), Error::LimitExceeded);
    }
    assert_eq!(
        decode(
            bytes,
            Limits {
                duration: 0.5,
                ..Limits::PLUGIN
            }
        )
        .unwrap_err(),
        Error::Malformed
    );
}

#[test]
fn static_payload_uses_lowest_wire_version() {
    let mut payload = Vec::new();
    words(
        &mut payload,
        &[
            0x334d4754,
            3,
            0,
            0,
            1,
            0,
            0,
            0,
            1,
            1,
            0,
            u32::MAX,
            0,
            0,
            0,
            0,
            0,
            0,
        ],
    );
    let model = decode(&payload, Limits::PLUGIN).unwrap();
    let result = model.encoded();
    assert_eq!(&result[4..8], &1u32.to_le_bytes());
    assert_eq!(&result[8..20], &payload[8..20]);
    assert_eq!(&result[20..], &payload[32..]);
}
