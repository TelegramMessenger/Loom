use std::ops::Index;

pub enum Value {
    Text(String),
    Number(String),
    Flag(bool),
    List(Vec<Value>),
    Record(Vec<(String, Value)>),
}

impl Value {
    pub fn parse(text: &str) -> Self {
        let mut rest = text;
        let value = Self::read(&mut rest);
        assert!(rest.trim().is_empty());
        value
    }

    fn read(rest: &mut &str) -> Self {
        *rest = rest.trim_start();
        match rest.as_bytes()[0] {
            b'"' => Self::Text(Self::string(rest)),
            b'[' => Self::List(Self::sequence(rest, ']', Self::read)),
            b'{' => Self::Record(Self::sequence(rest, '}', |rest| {
                let name = Self::string(rest);
                *rest = rest.trim_start().strip_prefix(':').unwrap();
                (name, Self::read(rest))
            })),
            _ => {
                let end = rest.find([',', ']', '}', '\n']).unwrap_or(rest.len());
                let (word, after) = rest.split_at(end);
                *rest = after;
                match word.trim() {
                    "true" => Self::Flag(true),
                    "false" => Self::Flag(false),
                    number => Self::Number(number.to_owned()),
                }
            }
        }
    }

    fn sequence<T>(rest: &mut &str, end: char, read: impl Fn(&mut &str) -> T) -> Vec<T> {
        let mut items = Vec::new();
        *rest = rest[1..].trim_start();
        while !rest.starts_with(end) {
            items.push(read(rest));
            *rest = rest.trim_start();
            *rest = rest.strip_prefix(',').unwrap_or(rest).trim_start();
        }
        *rest = &rest[1..];
        items
    }

    fn string(rest: &mut &str) -> String {
        let mut text = String::new();
        let mut characters = rest.trim_start()[1..].chars();
        loop {
            match characters.next().unwrap() {
                '"' => break,
                '\\' => match characters.next().unwrap() {
                    'n' => text.push('\n'),
                    'u' => {
                        let code: String = characters.by_ref().take(4).collect();
                        text.push(char::from_u32(u32::from_str_radix(&code, 16).unwrap()).unwrap());
                    }
                    other => text.push(other),
                },
                other => text.push(other),
            }
        }
        *rest = characters.as_str();
        text
    }

    pub fn text(&self) -> &str {
        match self {
            Self::Text(text) | Self::Number(text) => text,
            _ => panic!("not a text"),
        }
    }

    pub fn describe(&self) -> &str {
        self.text()
    }

    pub fn flag(&self) -> bool {
        matches!(self, Self::Flag(true))
    }

    pub fn items(&self) -> &[Value] {
        match self {
            Self::List(items) => items,
            _ => panic!("not a list"),
        }
    }

    pub fn fields(&self) -> &[(String, Value)] {
        match self {
            Self::Record(fields) => fields,
            _ => panic!("not a record"),
        }
    }

    pub fn hex(&self) -> Vec<u8> {
        self.text()
            .as_bytes()
            .chunks(2)
            .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
            .collect()
    }

    pub fn base64(&self) -> Vec<u8> {
        let (mut bytes, mut sum, mut bits) = (Vec::new(), 0u32, 0);
        for byte in self.text().bytes().filter(|&byte| byte != b'=') {
            let digit = match byte {
                b'A'..=b'Z' => byte - b'A',
                b'a'..=b'z' => byte - b'a' + 26,
                b'0'..=b'9' => byte - b'0' + 52,
                b'+' => 62,
                _ => 63,
            };
            sum = sum << 6 | u32::from(digit);
            bits += 6;
            if bits >= 8 {
                bits -= 8;
                bytes.push((sum >> bits) as u8);
            }
        }
        bytes
    }
}

impl Index<&str> for Value {
    type Output = Value;

    fn index(&self, name: &str) -> &Value {
        &self
            .fields()
            .iter()
            .find(|field| field.0 == name)
            .unwrap()
            .1
    }
}

impl Index<usize> for Value {
    type Output = Value;

    fn index(&self, index: usize) -> &Value {
        &self.items()[index]
    }
}
