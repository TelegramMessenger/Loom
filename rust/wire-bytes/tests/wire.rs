mod answers;

use loom_wire_bytes::json::{Number, NumberMode, Scanner};
use loom_wire_bytes::{
    adler32, crc32, decode_base64, decode_zstandard, inflate_raw, inflate_zlib, sha256, xxhash64,
};

const ZLIB: &str =
    "eAEFwTERgCAAAMD3jsVNR0fuLEADBgvQgcUItqAGEdwp4p1B+IcFASs2HDiRkFFQ8aChY+ADRFy40fDix44JG68H5Q==";
const LONG_RUN: &str = "eNrtwQEBAAAAgJD+r+4ICgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAGoADwAB";
const BLOCK: &str =
    "jIuhEsRQEMI+9pmKpTuZmvTvizt7DgJZGI+XL2fQMby3UffBoozk4BYGNmuVgVCUK0tL7+nKNv5E/xT9AAAA//8=";
const FRAME: &str =
    "KLUv/QRorQEAAkYMF8CnNdB779Yz/27N37a1sn8YDMNDKHYKV1+O/F5cOPsrT378bpz48ODA29fT0c/NBwB9prF0";

fn cells() -> Vec<u8> {
    (0..96u32)
        .map(|index| {
            if index % 4 == 0 {
                (index * index / 16) as u8
            } else {
                0
            }
        })
        .collect()
}

fn stored(count: u16) -> Vec<u8> {
    let zeros = vec![0; usize::from(count)];
    [
        &[1],
        &count.to_le_bytes()[..],
        &(!count).to_le_bytes(),
        &zeros,
    ]
    .concat()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn refuses_other_sizes_cuts_and_tails(
    read: fn(&[u8], usize) -> Option<Vec<u8>>,
    source: &[u8],
    content: &[u8],
) {
    assert_eq!(read(source, content.len()).as_deref(), Some(content));
    for expected in [0, content.len() - 1, content.len() + 1, 1 << 34, usize::MAX] {
        assert_eq!(read(source, expected), None, "{expected}");
    }
    for end in 0..source.len() {
        assert_eq!(read(&source[..end], content.len()), None, "{end}");
    }
    assert_eq!(read(&[source, &[0]].concat(), content.len()), None);
}

#[test]
fn unpacks_only_whole_streams_of_the_expected_size() {
    let zlib = decode_base64(ZLIB.as_bytes()).unwrap();
    refuses_other_sizes_cuts_and_tails(inflate_zlib, &zlib, &cells());
    refuses_other_sizes_cuts_and_tails(inflate_raw, &zlib[2..zlib.len() - 4], &cells());
    let frame = decode_base64(FRAME.as_bytes()).unwrap();
    refuses_other_sizes_cuts_and_tails(decode_zstandard, &frame, &cells());
}

#[test]
fn memory_follows_the_input_and_not_the_stated_size() {
    let huge = 1usize << 34;
    let stated = [
        &[0x28, 0xB5, 0x2F, 0xFD, 0xC0, 0x58][..],
        &huge.to_le_bytes(),
        &[0x23, 0, 0, 0],
    ]
    .concat();
    let filler = [&[0x50, 0x2A, 0x4D, 0x18, 0, 0, 8, 0][..], &vec![0; 1 << 19]].concat();
    assert_eq!(decode_zstandard(&[stated, filler].concat(), huge), None);
    for stated in [5 * 1032, 5 * 1032 + 1, huge, usize::MAX] {
        assert_eq!(inflate_raw(&[1, 0, 0, 0xFF, 0xFF], stated), None);
    }
    let run = decode_base64(LONG_RUN.as_bytes()).unwrap();
    assert_eq!(inflate_zlib(&run, 1 << 16), Some(vec![0; 1 << 16]));
}

#[test]
fn long_and_short_streams_unpack_to_the_same_bytes() {
    let block = decode_base64(BLOCK.as_bytes()).unwrap();
    for count in [0, 5000] {
        let source = [block.as_slice(), &stored(count)].concat();
        let output = inflate_raw(&source, 135 + usize::from(count)).unwrap();
        assert_eq!(crc32(&output[..135]), 0xD019_5129);
        assert_eq!(output[135..], vec![0; usize::from(count)]);
    }
    assert_eq!(inflate_raw(&stored(400), 10), None);
}

#[test]
fn hashes_match_the_known_values() {
    assert_eq!(crc32(&[0xFF; 70_000]), 0x80F9_5A0A);
    assert_eq!(adler32(&[0xFF; 70_000]), 0x2A28_6E81);
    assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
    assert_eq!(adler32(b"123456789"), 0x091E_01DE);
    assert_eq!(
        xxhash64(b"Nobody inspects the spammish repetition"),
        0xFBCE_A83C_8A37_8BF1
    );
    assert_eq!(
        hex(&sha256::digest(&[b'a'; 1_000_000])),
        "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
    );
    assert_eq!(
        hex(&sha256::hmac(b"Jefe", b"what do ya want for nothing?")),
        "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
    );
}

#[test]
fn base64_refuses_wrong_letters_and_left_over_bits() {
    assert_eq!(
        decode_base64(b"+/+/AA==").as_deref(),
        Some(&[0xFB, 0xFF, 0xBF, 0][..])
    );
    for text in [
        "A", "A===", "====", "AB==", "AAB=", "=AAA", "A=AA", "AA=A", "AA==AAAA", "AA-A",
    ] {
        assert_eq!(decode_base64(text.as_bytes()), None, "{text}");
    }
}

#[test]
fn json_refuses_broken_text_and_numbers() {
    for text in [
        &b"\"\xFF\""[..],
        b"\"\xED\xA0\x80\"",
        b"\"\\ud800\"",
        b"\"\n\"",
        b"\"open",
        b"\"\\x\"",
    ] {
        assert_eq!(Scanner::new(text, false).read_string(false), None);
    }
    for text in ["-", "01", "1.", "1e", "1e400"] {
        assert_eq!(
            Scanner::new(text.as_bytes(), false).read_number(NumberMode::Exact),
            None
        );
    }
    let read = |text: &str, mode| Scanner::new(text.as_bytes(), false).read_number(mode);
    assert_eq!(
        read("-9223372036854775808.0", NumberMode::ExactIntegers),
        Some(Number::Int(i64::MIN))
    );
    assert_eq!(
        read("1e16", NumberMode::SafeIntegers),
        Some(Number::Double(1e16))
    );
    let zeros = |count| "0".repeat(count);
    for (text, expected) in [
        (format!("1.{}", zeros(16_382)), Some(1.0)),
        (format!("1.{}", zeros(16_383)), None),
        (format!("1.5e{}1", zeros(20_000)), Some(15.0)),
        (format!("9007199254740993e{}1", zeros(20_000)), None),
        (format!("1e{}23", zeros(20_000)), None),
    ] {
        assert_eq!(read(&text, NumberMode::Exact), expected.map(Number::Double));
    }
}

#[test]
fn recorded_inputs_keep_the_answers_of_swift() {
    for line in include_str!("recorded.txt").lines() {
        let mut parts = line.split(' ');
        let kind = parts.next().unwrap().as_bytes()[0];
        let option = parts.next().unwrap().parse().unwrap();
        let input = decode_base64(parts.next().unwrap().as_bytes()).unwrap();
        let expected = match parts.next().unwrap() {
            "refused" => None,
            sum => Some(sum.to_string()),
        };
        let found =
            answers::answer(kind, option, &input).map(|output| hex(&crc32(&output).to_be_bytes()));
        assert_eq!(found, expected, "{line}");
    }
}
