use loom_asset_values::{Limits, Refusal, decode, json, save, save_blob, store};

fn unhex(text: &str) -> Vec<u8> {
    (0..text.len()).step_by(2).map(|place| u8::from_str_radix(&text[place..place + 2], 16).unwrap()).collect()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn text(rest: &mut &[u8]) -> Vec<u8> {
    let (size, after) = rest.split_first_chunk().unwrap();
    let (text, after) = after.split_at(u32::from_le_bytes(*size) as usize);
    *rest = after;
    text.to_vec()
}

fn saved(limit: usize, payload: &[u8]) -> String {
    match save(decode(payload, Limits::STORE_BLOB).unwrap(), limit) {
        Ok(bytes) => hex(&bytes),
        Err(Refusal::Quota) => "quota".into(),
        Err(Refusal::Value) => "value".into(),
    }
}

#[test]
fn swift_wrote_the_same_bytes() {
    for line in include_str!("save.tsv").lines() {
        let mut fields = line.split('\t');
        let (kind, input, expected) = (fields.next().unwrap(), unhex(fields.next().unwrap()), fields.next().unwrap());
        let answer = if kind == "0" {
            let (limit, payload) = input.split_first_chunk().unwrap();
            saved(u64::from_le_bytes(*limit) as usize, payload)
        } else {
            let mut rest = &input[..];
            let mut entries = Vec::new();
            while !rest.is_empty() {
                entries.push((String::from_utf8(text(&mut rest)).unwrap(), text(&mut rest)));
            }
            let entries: Vec<_> = entries.iter().map(|(key, value)| (key.as_str(), &value[..])).collect();
            save_blob(&entries).map_or("value".into(), |bytes| hex(&bytes))
        };
        assert_eq!(answer, expected, "{line}");
    }
}

#[test]
fn a_saved_value_is_read_again() {
    let bytes = [7, 2, 1, b'a', 3, 1, 1, b'b', 6, 2, 0, 5, 2, b'h', b'i'];
    let reply = store(&bytes, false, Limits::STORE_REGISTRY).unwrap();
    let values = decode(&reply, Limits::STORE_REGISTRY).unwrap();
    assert_eq!(save(values, bytes.len()), Ok(bytes.to_vec()));
    assert_eq!(save(values, bytes.len() - 1), Err(Refusal::Quota));
}

#[test]
fn a_store_file_holds_only_what_the_reader_reads() {
    let (a, b) = ("a", "b");
    let value: &[u8] = &[0];
    let file = save_blob(&[(a, value), (b, value)]).unwrap();
    assert!(store(&file, true, Limits::STORE_BLOB).is_some());
    let long = "k".repeat(257);
    assert_eq!(save_blob(&[(b, value), (a, value)]), None);
    assert_eq!(save_blob(&[(a, value), (a, value)]), None);
    assert_eq!(save_blob(&[(&long, value)]), None);
}

fn written(reply: Option<Vec<u8>>) -> Result<usize, Refusal> {
    let reply = reply.unwrap();
    save(decode(&reply, Limits::STORE_BLOB).unwrap(), usize::MAX).map(|bytes| bytes.len())
}

#[test]
fn a_value_has_at_most_100_000_nodes() {
    let nulls = |count: [u8; 3]| {
        let size = count.iter().rev().fold(0, |size, &byte| size << 7 | usize::from(byte & 0x7f));
        let bytes = [&[6][..], &count, &vec![0; size]].concat();
        written(store(&bytes, false, Limits::STORE_BLOB))
    };
    assert_eq!(nulls([0x9f, 0x8d, 0x06]), Ok(4 + 99_999));
    assert_eq!(nulls([0xa0, 0x8d, 0x06]), Err(Refusal::Value));
}

#[test]
fn a_value_is_at_most_16_deep() {
    let nested = |lists: usize| written(store(&[[6, 1].repeat(lists), vec![0]].concat(), false, Limits::STORE_BLOB));
    assert_eq!(nested(16), Ok(33));
    assert_eq!(nested(17), Err(Refusal::Value));
}

#[test]
fn a_string_and_a_key_have_at_most_a_mebibyte() {
    let read = |text: String| written(json(text.as_bytes(), Limits::PLUGIN_METADATA, false, false));
    let long = |size: usize| "x".repeat(size);
    assert_eq!(read(format!("\"{}\"", long(1_048_576))), Ok(1 + 3 + 1_048_576));
    assert_eq!(read(format!("\"{}\"", long(1_048_577))), Err(Refusal::Value));
    assert_eq!(read(format!("{{\"{}\":null}}", long(1_048_576))), Ok(2 + 3 + 1_048_576 + 1));
    assert_eq!(read(format!("{{\"{}\":null}}", long(1_048_577))), Err(Refusal::Value));
}

#[test]
fn a_store_file_has_at_most_5_000_keys_of_256_bytes() {
    let names: Vec<_> = (0..5001).map(|index| format!("{index:05}")).collect();
    let value: &[u8] = &[0];
    let entries: Vec<_> = names.iter().map(|name| (name.as_str(), value)).collect();
    let file = save_blob(&entries[..5000]).unwrap();
    assert!(store(&file, true, Limits::STORE_BLOB).is_some());
    assert_eq!(save_blob(&entries), None);
    assert!(save_blob(&[(&"k".repeat(256), value)]).is_some());
    assert_eq!(save_blob(&[(&"k".repeat(257), value)]), None);
}
