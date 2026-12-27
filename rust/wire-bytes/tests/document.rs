use loom_wire_bytes::document::{
    DOUBLE, FALSE, INT, LIST, LONG_INT, Limits, NULL, RECORD, STRING, TRUE, read,
};
use std::fmt::Write;

const LIMITS: Limits = Limits {
    nodes: 1_000_000,
    depth: 48,
    is_strict: false,
};

struct Document {
    bytes: Vec<u8>,
    words: Vec<u64>,
    next: usize,
    strings: usize,
    calls: usize,
}

impl Document {
    fn word(&mut self) -> u64 {
        self.next += 1;
        self.words[self.next - 1]
    }

    fn string(&self, at: usize) -> String {
        let (word, start) = (self.words[at], self.words[at + 1] as usize);
        assert_eq!(word & 15, STRING);
        let bytes = &self.bytes[start..][..(word >> 4) as usize];
        format!("{:?}", std::str::from_utf8(bytes).unwrap())
    }

    fn width(&self, layout: usize) -> usize {
        let place = self.words[0] as usize + layout.saturating_sub(1) * 3;
        if layout == 0 {
            0
        } else {
            self.words[place] as usize >> 12
        }
    }

    fn names(&self, mut layout: usize) -> Vec<String> {
        let mut names = Vec::new();
        while layout > 0 {
            let place = self.words[0] as usize + (layout - 1) * 3;
            names.push(self.string(place + 1));
            let shorter = self.words[place] as usize;
            assert_eq!(shorter >> 12, self.width(shorter & 0xFFF) + 1);
            layout = shorter & 0xFFF;
        }
        names.reverse();
        names
    }

    fn value(&mut self, text: &mut String) {
        let word = self.word();
        match word & 15 {
            NULL => text.push_str("null"),
            FALSE => text.push_str("false"),
            TRUE => text.push_str("true"),
            INT => write!(text, "{}", word as i64 >> 4).unwrap(),
            LONG_INT => write!(text, "{}", self.word() as i64).unwrap(),
            DOUBLE => write!(text, "{:?}", f64::from_bits(self.word())).unwrap(),
            STRING => {
                text.push_str(&self.string(self.next - 1));
                self.next += 1;
            }
            LIST => {
                text.push('[');
                for index in 0..word >> 4 {
                    text.push_str(if index == 0 { "" } else { "," });
                    self.value(text);
                }
                text.push(']');
            }
            RECORD => {
                text.push('{');
                let names = self.names(word as usize >> 4 & 0xFFF);
                let others = word as usize >> 16;
                self.strings += others;
                for index in 0..names.len() + others {
                    text.push_str(if index == 0 { "" } else { "," });
                    if let Some(name) = names.get(index) {
                        text.push_str(name);
                    } else {
                        text.push_str(&self.string(self.next));
                        self.next += 2;
                    }
                    text.push(':');
                    self.value(text);
                }
                text.push('}');
            }
            kind => panic!("{kind}"),
        }
    }
}

fn document(json: &str, limits: Limits) -> Option<Document> {
    let mut bytes = json.as_bytes().to_vec();
    let mut words = vec![7; 1];
    let mut calls = 1;
    let mut count = read(&mut bytes, limits, &mut words)?;
    while count > words.len() {
        assert_eq!(bytes, json.as_bytes());
        assert!(count <= json.len() + 2);
        words = vec![7; count];
        count = read(&mut bytes, limits, &mut words)?;
        calls += 1;
    }
    words.truncate(count);
    Some(Document {
        bytes,
        words,
        next: 1,
        strings: 0,
        calls,
    })
}

fn spelled(json: &str, limits: Limits) -> Option<(String, usize)> {
    let mut document = document(json, limits)?;
    let mut text = String::new();
    document.value(&mut text);
    assert_eq!(document.next, document.words[0] as usize);
    assert!(document.calls <= 2 || document.strings > 0 && document.calls == 3);
    Some((text, document.strings))
}

fn check(json: &str, expected: impl Into<Option<&'static str>>) {
    let text = spelled(json, LIMITS).map(|(text, _)| text);
    assert_eq!(text.as_deref(), expected.into(), "{json}");
}

#[test]
fn every_kind_of_value_comes_back() {
    check(
        " [null, true,false ,\"\", \"abc\"] ",
        "[null,true,false,\"\",\"abc\"]",
    );
    check("[0,-1,1.5,-0.0,2.50e1,1e3]", "[0,-1,1.5,0,25,1000]");
    check(
        "\u{FEFF}{\"b\":1,\"a\":{\"b\":2}}",
        "{\"b\":1,\"a\":{\"b\":2}}",
    );
    check("[[],{},[{}],]", "[[],{},[{}]]");
}

#[test]
fn numbers_at_the_edge_of_one_word_keep_every_bit() {
    let edge = 1i64 << 59;
    for number in [edge - 1, edge, -edge, -edge - 1, i64::MAX, i64::MIN] {
        let json = number.to_string();
        assert_eq!(spelled(&json, LIMITS), Some((json.clone(), 0)));
        let is_long = !(-edge..edge).contains(&number);
        let words = document(&json, LIMITS).unwrap().words;
        assert_eq!(words.len(), if is_long { 3 } else { 2 });
    }
}

#[test]
fn escaped_text_is_put_back_in_its_own_place() {
    check(
        r#"["\n\u00e9","x","\ud83d\ude00z"]"#,
        "[\"\\né\",\"x\",\"😀z\"]",
    );
    check(r#"{"\u0061":"\\","a":1}"#, "{\"a\":\"\\\\\",\"a\":1}");
    check(
        r#"[{"\t":1},{"\t":"\"q\""}]"#,
        "[{\"\\t\":1},{\"\\t\":\"\\\"q\\\"\"}]",
    );
}

#[test]
fn damaged_documents_are_refused() {
    for json in [
        "",
        " ",
        "[",
        "[1",
        "[1 2]",
        "[,]",
        "{\"a\"}",
        "{\"a\":}",
        "{\"a\":1",
        "{a:1}",
        "{,}",
        "1 1",
        "\"",
        "\"\\x\"",
        "\"\\ud800\"",
        "\"\n\"",
        "01",
        "1.",
        "+1",
        "nul",
        "1e400",
        "{\"a\":1 \"b\":2}",
    ] {
        check(json, None);
    }
    let mut words = [0; 8];
    assert_eq!(read(&mut b"\"\xFF\"".to_vec(), LIMITS, &mut words), None);
}

#[test]
fn strict_refuses_trailing_commas_and_keeps_fractions() {
    let strict = Limits {
        is_strict: true,
        ..LIMITS
    };
    for (json, strictly, loosely) in [
        ("[1,]", None, "[1]"),
        ("{\"a\":1,}", None, "{\"a\":1}"),
        ("[1.0,1e2]", Some("[1.0,100.0]"), "[1,100]"),
    ] {
        let text = spelled(json, strict).map(|(text, _)| text);
        assert_eq!(text.as_deref(), strictly);
        check(json, loosely);
    }
}

#[test]
fn values_and_depth_have_limits() {
    let reads = |json: &str, nodes, depth| {
        let limits = Limits {
            nodes,
            depth,
            ..LIMITS
        };
        spelled(json, limits).is_some()
    };
    assert!(reads("[1,{\"a\":2}]", 4, 2));
    assert!(!reads("[1,{\"a\":2}]", 3, 2));
    assert!(!reads("[1,{\"a\":2}]", 4, 1));
    assert!(reads("1", 1, 0));
    assert!(!reads("1", 0, 0));
    assert!(!reads("[]", 1, 0));
    for (depth, is_read) in [(48, true), (49, false)] {
        let json = "[".repeat(depth) + &"]".repeat(depth);
        assert_eq!(reads(&json, 100, 48), is_read);
    }
}

#[test]
fn keys_beyond_a_limit_of_the_layouts_are_written_with_their_record() {
    let others = |json: &str| {
        let (text, others) = spelled(json, LIMITS).unwrap();
        assert_eq!(text, json);
        others
    };
    let record = |keys: std::ops::Range<usize>| {
        let members: Vec<_> = keys.map(|key| format!("\"{key}\":{key}")).collect();
        format!("{{{}}}", members.join(","))
    };
    assert_eq!(others(&record(0..64)), 0);
    assert_eq!(others(&record(0..65)), 1);
    assert_eq!(others(&record(0..90)), 26);

    let siblings = |count| {
        let records: Vec<_> = (0..count).map(|key| record(key..key + 1)).collect();
        format!("[{}]", records.join(","))
    };
    assert_eq!(others(&siblings(16)), 0);
    assert_eq!(others(&siblings(17)), 1);

    let chains = |count| {
        let records: Vec<_> = (0..count)
            .map(|first| record(first * 100..first * 100 + 64))
            .collect();
        format!("[{}]", records.join(","))
    };
    assert_eq!(others(&chains(15)), 0);
    assert_eq!(others(&chains(16)), 1);
}

#[test]
fn a_buffer_that_is_too_short_leaves_the_text_as_it_is() {
    let names: Vec<_> = (0..2_000).map(|key| format!("\"{key}\":\"\\n\"")).collect();
    let json = format!("{{{}}}", names.join(","));
    let whole = document(&json, LIMITS).unwrap();
    let (first, last) = (3 + 1_999 * 2 + 1 + 1_024 * 3, whole.words.len());
    for (length, needed) in [
        (0, first),
        (first - 1, first),
        (first, last),
        (last - 1, last),
    ] {
        let mut bytes = json.as_bytes().to_vec();
        let mut words = vec![0; length];
        assert_eq!(read(&mut bytes, LIMITS, &mut words), Some(needed));
        assert_eq!(bytes, json.as_bytes());
    }
    let mut bytes = json.into_bytes();
    let mut words = vec![0; last];
    assert_eq!(read(&mut bytes, LIMITS, &mut words), Some(last));
    assert_eq!(words, whole.words);
    assert_eq!(bytes, whole.bytes);
}

#[test]
fn a_damaged_document_asks_for_no_more_words_than_its_limits_allow() {
    let few = Limits {
        nodes: 10,
        ..LIMITS
    };
    let count = |text: &str, limits| read(&mut text.repeat(100_000).into_bytes(), limits, &mut []);
    assert_eq!(count(",", few), Some(3 + 10 * 2));
    assert_eq!(count("[{", few), Some(3 + 10));
    assert_eq!(count(":", few), Some(3 + 1_024 * 3));
    assert_eq!(count(",", LIMITS), Some(100_000 + 2));
}

#[test]
fn short_numbers_are_read_like_the_standard_library_does() {
    let mut state = 7u64;
    let mut next = |limit: u64| {
        state = state
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1);
        (state >> 33) % limit
    };
    for _ in 0..200_000 {
        let (whole, part) = (next(1 << 31) >> next(31), next(1 << 31) >> next(31));
        let zeros = "0".repeat(next(12) as usize);
        let sign = ["", "-"][next(2) as usize];
        let end = [String::new(), format!("e{}", next(60) as i64 - 30)];
        let json = format!("{sign}{whole}.{zeros}{part}{}", end[next(2) as usize]);
        let limits = Limits {
            is_strict: true,
            ..LIMITS
        };
        let words = document(&json, limits).unwrap().words;
        assert_eq!(
            words[1..],
            [DOUBLE, json.parse::<f64>().unwrap().to_bits()],
            "{json}"
        );
    }
}
