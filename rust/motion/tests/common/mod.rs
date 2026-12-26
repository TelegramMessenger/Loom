#![allow(dead_code)]

use std::collections::BTreeMap;
use std::fs;
use std::path::Path;

#[derive(Debug)]
pub enum Json {
    Null,
    Flag(bool),
    Number(f64),
    Text(String),
    List(Vec<Json>),
    Record(BTreeMap<String, Json>),
}

impl Json {
    pub fn fixture(name: &str) -> Self {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Tests/Fixtures").join(name);
        let text = fs::read_to_string(path).unwrap();
        Reader { text: text.as_bytes(), place: 0 }.value()
    }

    pub fn find(&self, name: &str) -> Option<&Json> {
        match self {
            Self::Record(fields) => fields.get(name).filter(|value| !matches!(value, Self::Null)),
            _ => None,
        }
    }

    pub fn get(&self, name: &str) -> &Json {
        self.find(name).unwrap_or_else(|| panic!("{name}"))
    }

    pub fn list(&self) -> &[Json] {
        match self {
            Self::List(items) => items,
            _ => panic!("no list"),
        }
    }

    pub fn number(&self) -> f64 {
        match self {
            Self::Number(value) => *value,
            _ => panic!("no number"),
        }
    }

    pub fn numbers(&self) -> Vec<f64> {
        self.list().iter().map(Self::number).collect()
    }

    pub fn pair(&self) -> [f64; 2] {
        [self.list()[0].number(), self.list()[1].number()]
    }

    pub fn flag(&self) -> bool {
        matches!(self, Self::Flag(true))
    }

    pub fn text(&self) -> &str {
        match self {
            Self::Text(text) => text,
            _ => panic!("no text"),
        }
    }

    pub fn packed_numbers(&self, name: &str) -> Vec<f64> {
        let Some(packed) = self.find(name) else { return Vec::new() };
        let digit = |character: u8| match character {
            b'A'..=b'Z' => u32::from(character - b'A'),
            b'a'..=b'z' => u32::from(character - b'a') + 26,
            b'0'..=b'9' => u32::from(character - b'0') + 52,
            b'+' => 62,
            _ => 63,
        };
        let mut bytes = Vec::new();
        for group in packed.text().trim_end_matches('=').as_bytes().chunks(4) {
            let bits = group.iter().fold(0, |bits, character| bits << 6 | digit(*character)) << (6 * (4 - group.len()));
            bytes.extend_from_slice(&bits.to_be_bytes()[1..group.len()]);
        }
        bytes.as_chunks().0.iter().map(|chunk| f64::from_le_bytes(*chunk)).collect()
    }
}

struct Reader<'a> {
    text: &'a [u8],
    place: usize,
}

impl Reader<'_> {
    fn peek(&mut self) -> u8 {
        while self.text[self.place].is_ascii_whitespace() {
            self.place += 1;
        }
        self.text[self.place]
    }

    fn take(&mut self, wanted: u8) -> bool {
        let found = self.peek() == wanted;
        self.place += usize::from(found);
        found
    }

    fn word(&mut self, word: &str, value: Json) -> Json {
        assert!(self.text[self.place..].starts_with(word.as_bytes()));
        self.place += word.len();
        value
    }

    fn string(&mut self) -> String {
        assert!(self.take(b'"'));
        let mut bytes = Vec::new();
        while self.text[self.place] != b'"' {
            if self.text[self.place] == b'\\' {
                self.place += 1;
            }
            bytes.push(self.text[self.place]);
            self.place += 1;
        }
        self.place += 1;
        String::from_utf8(bytes).unwrap()
    }

    fn value(&mut self) -> Json {
        match self.peek() {
            b'"' => Json::Text(self.string()),
            b'n' => self.word("null", Json::Null),
            b't' => self.word("true", Json::Flag(true)),
            b'f' => self.word("false", Json::Flag(false)),
            b'[' => {
                self.place += 1;
                let mut items = Vec::new();
                while !self.take(b']') {
                    items.push(self.value());
                    self.take(b',');
                }
                Json::List(items)
            }
            b'{' => {
                self.place += 1;
                let mut fields = BTreeMap::new();
                while !self.take(b'}') {
                    let name = self.string();
                    assert!(self.take(b':'));
                    fields.insert(name, self.value());
                    self.take(b',');
                }
                Json::Record(fields)
            }
            _ => {
                let rest = &self.text[self.place..];
                let length = rest.iter().take_while(|byte| b"+-.eE0123456789".contains(byte)).count();
                self.place += length;
                Json::Number(std::str::from_utf8(&rest[..length]).unwrap().parse().unwrap())
            }
        }
    }
}

pub fn assert_near(value: f64, expected: f64, accuracy: f64) {
    assert!(value == expected || (value - expected).abs() <= accuracy, "{value} is not {expected}");
}

pub fn assert_all_near(values: &[f64], expected: &[f64], accuracy: f64) {
    assert_eq!(values.len(), expected.len());
    for (value, expected) in values.iter().zip(expected) {
        assert_near(*value, *expected, accuracy);
    }
}

pub fn assert_bits(value: f64, expected: f64, place: &str) {
    assert_eq!(value.to_bits(), expected.to_bits(), "{place}: {value} is not {expected}");
}
