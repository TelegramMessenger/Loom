#![forbid(unsafe_code)]

use loom_model_payload::{Error, Limits, decode_v1};

fn fixture() -> Vec<u8> {
    let header = [0x334d4754, 1, 1, 1, 1];
    let material = [0, 0, 0, 0x3f800000, 0, 0, 0, 3, 1];
    let texture = [1, 1, 0xaabbccdd];
    let mesh = [1, 1, 0, 0, 0x80000000, 1, 0, 0, 0, 0];
    [header.as_slice(), &material, &texture, &mesh]
        .concat()
        .into_iter()
        .flat_map(u32::to_le_bytes)
        .collect()
}

#[test]
fn exact_bounds_and_float_bits() {
    let bytes = fixture();
    let limits = Limits {
        materials: 1,
        textures: 1,
        meshes: 1,
        vertices: 1,
        triangles: 1,
        texture_dimension: 1,
        texture_bytes: 4,
        payload_bytes: bytes.len(),
    };
    let model = decode_v1(&bytes, limits).unwrap();
    assert_eq!(model.encoded(), bytes);
    assert_eq!(model.textures()[0].rgba, &[0xdd, 0xcc, 0xbb, 0xaa]);
    assert_eq!(
        model.meshes()[0].positions.integers().collect::<Vec<_>>(),
        [0x80000000, 1, 0]
    );
    for below in [
        Limits {
            materials: 0,
            ..limits
        },
        Limits {
            textures: 0,
            ..limits
        },
        Limits {
            meshes: 0,
            ..limits
        },
        Limits {
            vertices: 0,
            ..limits
        },
        Limits {
            triangles: 0,
            ..limits
        },
        Limits {
            texture_dimension: 0,
            ..limits
        },
        Limits {
            texture_bytes: 3,
            ..limits
        },
        Limits {
            payload_bytes: bytes.len() - 1,
            ..limits
        },
    ] {
        assert_eq!(decode_v1(&bytes, below).unwrap_err(), Error::LimitExceeded);
    }
}

#[test]
fn malformed_values_and_precedence() {
    let limits = Limits::STANDARD;
    let mut bytes = fixture();
    for end in 0..bytes.len() {
        assert_eq!(
            decode_v1(&bytes[..end], limits).unwrap_err(),
            Error::Malformed
        );
    }
    bytes[20..24].copy_from_slice(&f32::NAN.to_le_bytes());
    assert_eq!(decode_v1(&bytes, limits).unwrap_err(), Error::Malformed);
    bytes[56..60].copy_from_slice(&u32::MAX.to_le_bytes());
    assert_eq!(decode_v1(&bytes, limits).unwrap_err(), Error::LimitExceeded);
    let mut bytes = fixture();
    bytes[84..88].copy_from_slice(&f32::INFINITY.to_le_bytes());
    assert_eq!(decode_v1(&bytes, limits).unwrap_err(), Error::Malformed);
    let mut bytes = fixture();
    let end = bytes.len();
    bytes[end - 4..].copy_from_slice(&1u32.to_le_bytes());
    assert_eq!(decode_v1(&bytes, limits).unwrap_err(), Error::Malformed);
}
