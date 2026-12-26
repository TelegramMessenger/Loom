#![forbid(unsafe_code)]

use loom_tools::lsp::{
    frames::{self, Frames, Item},
    text::{Position, Text},
};

fn append(frames: &mut Frames, bytes: &[u8]) -> Vec<Item> {
    let mut items = Vec::new();
    frames.append(bytes, |item| items.push(item));
    items
}

#[test]
fn messages_are_cut_from_the_stream_wherever_it_is_split() {
    let mut first = Vec::new();
    let emoji = r#"{"id":1,"method":"ё🙂"}"#;
    frames::write(&mut first, emoji.as_bytes()).unwrap();
    let mut second = Vec::new();
    frames::write(&mut second, br#"{"id":2}"#).unwrap();
    let stream = [first, second.clone()].concat();
    let expected = append(&mut Frames::default(), &stream);
    assert_eq!(expected.len(), 2);
    for cut in 0..=stream.len() {
        let mut frames = Frames::default();
        let mut got = append(&mut frames, &stream[..cut]);
        got.extend(append(&mut frames, &stream[cut..]));
        assert_eq!(got, expected, "{cut}")
    }
    let mut large = Frames::default();
    assert_eq!(
        append(&mut large, b"Content-Length: 9000000\r\n\r\n"),
        [Item::TooLarge(9_000_000)]
    );
    assert_eq!(append(&mut large, &vec![65; 8_999_999]), []);
    assert_eq!(
        append(&mut large, &[b"A".as_slice(), &second].concat()),
        expected[1..]
    );
    for header in [
        "Content-Length: -1\r\n\r\n",
        "Content-Length: x\r\n\r\n",
        "Other: 1\r\n\r\n",
        &"a".repeat(5000),
    ] {
        let mut frames = Frames::default();
        assert_eq!(append(&mut frames, header.as_bytes()), [Item::Broken]);
        assert!(append(&mut frames, &second).is_empty());
    }
}

#[test]
fn edits_as_ranges_give_the_same_text_as_the_whole_text() {
    let mut state = 2861u64;
    let mut next = |limit: usize| {
        state = state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (state >> 33) as usize % limit
    };
    let pieces = [
        "a",
        "é",
        "e\u{301}",
        "🙂",
        "\n",
        "\r\n",
        "\r",
        "👩‍👧",
        "\"",
        " ",
        "Text",
    ];
    let mut content = Text::new(String::new());
    let mut expected = Vec::new();
    for _ in 0..3000 {
        let start = next(expected.len() + 1);
        let end = expected.len().min(start + next(4));
        let from = content.position(start);
        let to = content.position(end);
        let first = content.offset(from);
        let last = content.offset(to);
        let new = (0..next(3))
            .map(|_| pieces[next(pieces.len())])
            .collect::<String>();
        if first > last {
            continue;
        }
        expected.splice(first..last, new.encode_utf16());
        expected = String::from_utf16_lossy(&expected).encode_utf16().collect();
        assert!(content.replace(from, to, &new));
        assert_eq!(
            content.as_str().encode_utf16().collect::<Vec<_>>(),
            expected
        );
        assert_eq!(content.units(), expected.len());
        if expected.len() > 60 {
            content = Text::new(String::new());
            expected.clear()
        }
    }
    let content = Text::new("ab\ncd".into());
    assert_eq!(
        content.offset(Position {
            line: 0,
            character: 99
        }),
        2
    );
    assert_eq!(
        content.offset(Position {
            line: 9,
            character: 0
        }),
        5
    );
}
