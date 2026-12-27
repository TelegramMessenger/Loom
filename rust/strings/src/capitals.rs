use std::borrow::Cow;

const EDGES: &[[u8; 4]] = include_bytes!("../unicode/capitals.bin").as_chunks().0;
const LETTER: u8 = 1;
const INSIDE: u8 = 2;
const FIXED: u8 = 3;

static FREQUENT: [u8; 0x600] = {
    let mut classes = [0; 0x600];
    let mut edge = 0;
    while edge + 1 < EDGES.len() {
        let mut at = u32::from_le_bytes(EDGES[edge]) >> 2;
        while at < u32::from_le_bytes(EDGES[edge + 1]) >> 2 && at < 0x600 {
            classes[at as usize] = EDGES[edge][0] & 3;
            at += 1;
        }
        edge += 1;
    }
    classes
};

fn class(c: char) -> u8 {
    let value = u32::from(c);
    match FREQUENT.get(value as usize) {
        Some(class) => *class,
        None => {
            let after = EDGES.partition_point(|edge| u32::from_le_bytes(*edge) >> 2 <= value);
            EDGES[after - 1][0] & 3
        }
    }
}

fn push_title(c: char, output: &mut String) {
    let single = match c {
        'a'..='z' => c.to_ascii_uppercase(),
        'ǆ' => 'ǅ',
        'ǉ' => 'ǈ',
        'ǌ' => 'ǋ',
        'ǳ' => 'ǲ',
        'ᾳ' => 'ᾼ',
        'ῃ' => 'ῌ',
        'ῳ' => 'ῼ',
        '\u{1f80}'..='\u{1faf}' => char::from_u32(c as u32 | 8).unwrap_or(c),
        'ŉ' => {
            output.push_str("ʼN");
            return;
        }
        _ => {
            let mut upper = c.to_uppercase();
            output.extend(upper.next());
            for rest in upper {
                match rest {
                    'Ι' => output.push('\u{345}'),
                    _ => output.extend(rest.to_lowercase()),
                }
            }
            return;
        }
    };
    output.push(single);
}

pub fn capitalized(text: &str) -> Cow<'_, str> {
    let mut output = String::new();
    let (mut copied, mut is_start) = (0, true);
    for (at, c) in text.char_indices() {
        match class(c) {
            LETTER => {
                if c.is_lowercase() == is_start && !matches!(c, 'ა'..='ჿ') {
                    if copied == 0 {
                        output.reserve(text.len());
                    }
                    output.push_str(&text[copied..at]);
                    if is_start {
                        push_title(c, &mut output);
                    } else {
                        output.extend(c.to_lowercase());
                    }
                    copied = at + c.len_utf8();
                }
                is_start = false;
            }
            INSIDE => {}
            FIXED => is_start = false,
            _ => is_start = true,
        }
    }
    if copied == 0 {
        return Cow::Borrowed(text);
    }
    output.push_str(&text[copied..]);
    Cow::Owned(output)
}
