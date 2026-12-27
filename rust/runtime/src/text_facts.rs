use crate::builtins::{batch::Reply, graphemes::Cluster};
use crate::letters::{MAX_BYTES, is_single};
use crate::model::Value;
use crate::values::{Error, Result, Values};
use std::borrow::Cow;
use std::collections::HashMap;

const ONE_LETTER: u32 = 1 << 31;
const HOST: Error = Error::Unsupported("Swift grapheme boundaries");

pub(crate) type Spellings<'a> = HashMap<Cow<'a, str>, u32>;

pub(crate) fn clusters<'a>(
    text: &'a str,
    mut spellings: Option<&mut Spellings<'a>>,
) -> Result<Vec<Cluster>> {
    if text.len() > MAX_BYTES {
        return Err(HOST);
    }
    let mut result = Vec::with_capacity(text.len());
    let mut end = 0;
    for character in loom_strings::characters(text) {
        end += character.len() as u32;
        result.push(Cluster {
            end,
            spelling: match spellings.as_deref_mut() {
                Some(spellings) => spelling(character, spellings),
                None => 0,
            },
            whitespace: character.starts_with(char::is_whitespace),
        });
    }
    Ok(result)
}

fn one_letter(text: &str) -> Option<char> {
    let mut letters = text.chars();
    letters.next().filter(|_| letters.next().is_none())
}

fn spelling<'a>(character: &'a str, spellings: &mut Spellings<'a>) -> u32 {
    if let Some(letter) = one_letter(character).filter(|&letter| is_single(letter)) {
        return ONE_LETTER | letter as u32;
    }
    let character = loom_strings::canonical(character);
    if let Some(letter) = one_letter(&character) {
        return ONE_LETTER | letter as u32;
    }
    let next = spellings.len() as u32;
    *spellings.entry(character).or_insert(next)
}

pub(crate) fn supported(op: u8) -> bool {
    matches!(op, 0 | 11 | 20 | 24 | 31..=33 | 46 | 47 | 74 | 96)
}

pub(crate) fn reply(
    values: Values<'_>,
    op: u8,
    args: &[Value],
    remaining: &mut usize,
) -> Result<Reply> {
    let Some(Value::String(id)) = args.first() else {
        return Err(HOST);
    };
    let source = values.string(*id)?;
    let part = match op {
        11 | 46 | 47 | 74 => values.text(args.get(1).copied().unwrap_or(Value::Null))?,
        32 | 33 => match args.get(2) {
            Some(&value) => values.text(value)?,
            None => " ".to_owned(),
        },
        _ => String::new(),
    };
    let bytes = (source.len() + part.len())
        .checked_mul(size_of::<Cluster>())
        .ok_or(HOST)?;
    *remaining = remaining
        .checked_sub(bytes)
        .ok_or(Error::Limit("environment bytes"))?;
    let mut spellings = HashMap::new();
    let is_compared = matches!(op, 11 | 46 | 47 | 74);
    let source = clusters(source, is_compared.then_some(&mut spellings))?;
    let part = clusters(&part, is_compared.then_some(&mut spellings))?;
    Ok(Reply::Graphemes(source, part))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::binary::Constants;
    use crate::builtin_table::call;
    use crate::values::Arena;

    #[test]
    fn shared_utf16_ranges_become_character_boundaries_in_utf8() {
        for (s, expected) in [
            ("\r\nà", &[2, 4][..]),
            ("A\n\u{301}A", &[1, 2, 4, 5]),
            ("x\u{200d}yx", &[4, 5, 6]),
            ("👨‍👩‍👧🇺🇦é", &[18, 26, 28]),
            ("e\u{301}\u{2028}\u{301}", &[3, 6, 8]),
            ("น้ำใจ", &[9, 12, 15]),
            ("\u{600}1 \u{1100}\u{1161}\u{11a8}", &[3, 4, 13]),
            ("क्षम", &[9, 12]),
        ] {
            let data = clusters(s, None).unwrap();
            assert_eq!(data.iter().map(|c| c.end).collect::<Vec<_>>(), expected);
        }
        assert_eq!(clusters(&"é".repeat(MAX_BYTES), None).err(), Some(HOST));
    }

    #[test]
    fn shared_spellings_match_normalized_search_and_preserve_original_slices() {
        let c = Constants::default();
        let mut a = Arena::default();
        let text = a.push_text("e\u{301}☀️é").unwrap();
        let needle = a.push_text("é").unwrap();
        for op in [11, 46, 47] {
            assert_eq!(
                call(&c, &mut a, op, &[text, needle]).unwrap(),
                Value::Bool(true)
            );
        }
        assert_eq!(call(&c, &mut a, 0, &[text]).unwrap(), Value::Int(3));
        assert_eq!(
            call(&c, &mut a, 74, &[text, needle, Value::Int(1)]).unwrap(),
            Value::Int(2)
        );
        let first = call(&c, &mut a, 31, &[text, Value::Int(0), Value::Int(1)]).unwrap();
        let values = Values {
            constants: &c,
            arena: &a,
        };
        assert_eq!(values.text(first).unwrap(), "e\u{301}");
    }
}
