#![forbid(unsafe_code)]
use loom_runtime::{binary::DecodeProfile, document::decode, model::Value};

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
        .collect()
}

#[test]
fn swift_documents_and_truncated_tables() {
    let cases = [
        (
            "4c4f4f4d0400030001610162000000000003030001000005010003000100000502000000000200010200000700",
            3,
            0,
        ),
        (
            "4c4f4f4d0600040001780161016201020203000101080003020200010301000302090101000103000100010000000000070000",
            1,
            1,
        ),
        (
            "4c4f4f4d0a000200017800000101030200010801000003000609120b0701000003060607090101000103000100010000000000070000",
            1,
            1,
        ),
    ];
    for (hex, nodes, expressions) in cases {
        let input = bytes(hex);
        let d = decode(&input, DecodeProfile::Standard).unwrap();
        assert_eq!(d.tree.nodes.len(), nodes);
        assert_eq!(d.program.expressions.len(), expressions);
        for length in 0..input.len() {
            assert!(
                decode(&input[..length], DecodeProfile::Standard).is_err(),
                "{length} of {hex}"
            );
        }
        if input[4] >= 7 {
            let mut explicit = input.clone();
            explicit.push(0);
            assert!(decode(&explicit, DecodeProfile::Standard).is_ok());
        }
        let mut extra = input;
        extra.push(1);
        assert!(decode(&extra, DecodeProfile::Standard).is_err());
    }
}

#[test]
fn shaped_record_shares_keys_and_preserves_typed_fields() {
    let input = bytes(
        "4c4f4f4d0600040001780161016201020203000101080003020200010301000302090101000103000100010000000000070000",
    );
    let d = decode(&input, DecodeProfile::Bundled).unwrap();
    let Value::Record(record) = d.slots[0].initial else {
        panic!()
    };
    let (keys, values) = d.constants.record(record).unwrap();
    assert_eq!(
        keys.iter()
            .map(|id| d.constants.string(*id).unwrap())
            .collect::<Vec<_>>(),
        ["a", "b"]
    );
    assert_eq!(values, &[Value::Int(1), Value::Bool(true)]);
}
