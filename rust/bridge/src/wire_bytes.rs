#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes};
use loom_wire_bytes::{
    adler32, crc32, decode_zstandard, decode_zstandard_into, inflate_raw, inflate_raw_into,
    inflate_zlib, inflate_zlib_into, xxhash64,
};

pub(crate) fn unpack(kind: u32, input: Option<&[u8]>, expected: usize) -> LoomBridgeAnswer {
    bytes(|| match kind {
        0 => inflate_raw(input?, expected),
        1 => inflate_zlib(input?, expected),
        2 => decode_zstandard(input?, expected),
        _ => None,
    })
}

pub(crate) fn unpack_into(kind: u32, input: &[u8], output: &mut [u8]) -> bool {
    let unpacked = match kind {
        0 => inflate_raw_into(input, output),
        1 => inflate_zlib_into(input, output),
        2 => decode_zstandard_into(input, output),
        _ => None,
    };
    unpacked.is_some()
}

pub(crate) fn checksum(kind: u32, bytes: &[u8], sum: &mut [u64]) -> bool {
    sum[0] = match kind {
        0 => crc32(bytes).into(),
        1 => adler32(bytes).into(),
        2 => xxhash64(bytes),
        _ => return false,
    };
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{DONE, REFUSED, free};
    use loom_wire_bytes::ROOM;

    const STORED: [u8; 8] = [1, 3, 0, 0xFC, 0xFF, b'a', b'b', b'c'];

    #[test]
    fn a_buffer_has_the_room_that_the_header_names() {
        let mut header = include_str!("../include/loom_wire_bytes.h").lines();
        let named = format!("#define LOOM_WIRE_BYTES_ROOM {ROOM}");
        assert!(header.any(|line| line == named));
        let mut buffer = [7; ROOM + 4];
        for length in 0..=buffer.len() {
            let is_whole = unpack_into(0, &STORED, &mut buffer[..length]);
            assert_eq!(is_whole, length == ROOM + 3, "{length}");
            for kind in 1..5 {
                assert!(!unpack_into(kind, &STORED, &mut buffer[..length]));
            }
        }
        assert_eq!(buffer[..3], *b"abc");
    }

    #[test]
    fn the_header_names_the_same_words_of_a_document() {
        use loom_wire_bytes::document::*;
        let header = include_str!("../include/loom_wire_bytes.h");
        let kinds = [
            ("NULL", NULL),
            ("FALSE", FALSE),
            ("TRUE", TRUE),
            ("INT", INT),
            ("LONG_INT", LONG_INT),
            ("DOUBLE", DOUBLE),
            ("STRING", STRING),
            ("LIST", LIST),
            ("RECORD", RECORD),
        ];
        for (name, kind) in kinds {
            let named = format!("#define LOOM_WIRE_BYTES_JSON_{name} {kind}u");
            assert!(header.lines().any(|line| line == named), "{name}");
        }
        assert_eq!(header.matches("BYTES_JSON_").count(), kinds.len());
    }

    #[test]
    fn an_answer_has_exactly_the_expected_size() {
        for (kind, expected) in [(0, 2), (0, 4), (0, usize::MAX), (1, 3), (2, 3), (3, 3)] {
            assert_eq!(unpack(kind, Some(&STORED), expected).state, REFUSED);
        }
        assert_eq!(unpack(0, None, 3).state, REFUSED);
        let answer = unpack(0, Some(&STORED), 3);
        assert_eq!((answer.length, answer.state), (3, DONE));
        assert!(free(answer.id));
    }

    #[test]
    fn each_kind_of_checksum_has_its_own_number() {
        let sum = |kind| {
            let mut sum = [7];
            checksum(kind, b"123456789", &mut sum).then_some(sum[0])
        };
        let sums = [0, 1, 2, 3].map(sum);
        assert_eq!(sums[..2], [Some(0xCBF4_3926), Some(0x091E_01DE)]);
        assert_eq!(sums[2..], [Some(xxhash64(b"123456789")), None]);
    }
}
