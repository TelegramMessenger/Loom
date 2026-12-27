use crate::binary::Constants;
use crate::model::Value::{self, Null, String};
use crate::values::{Arena, Error, Result, STRING_BYTES, Values};

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Keys {
    Symbols,
    Names,
    Touch,
}

impl Keys {
    pub(crate) const HERE: Self = if cfg!(any(target_os = "macos", target_os = "ios")) {
        Self::Symbols
    } else if cfg!(target_os = "android") {
        Self::Touch
    } else {
        Self::Names
    };
}

fn without_shortcut(text: &str) -> Option<&str> {
    if !text.ends_with([')', '）']) {
        return None;
    }
    let (shown, hint) = text.split_at(text.rfind(['(', '（'])?);
    hint.contains(|c| matches!(c, '←'..='⏿'))
        .then(|| shown.trim_end_matches(char::is_whitespace))
}

fn modifier(c: char) -> u8 {
    match c {
        '⌘' | '⌃' => 1,
        '⌥' => 2,
        '⇧' => 4,
        _ => 0,
    }
}

pub(crate) fn label(
    c: &Constants<'_>,
    arena: &mut Arena,
    input: Value,
    keys: Keys,
) -> Result<Value> {
    let String(id) = input else {
        return Ok(Null);
    };
    let text = Values {
        constants: c,
        arena,
    }
    .string(id)?;
    if keys == Keys::Symbols {
        return Ok(input);
    }
    if keys == Keys::Touch
        && let Some(shown) = without_shortcut(text)
    {
        let shown = shown.to_owned();
        return arena.string(shown);
    }
    if !text.chars().any(|c| {
        modifier(c) != 0
            || matches!(
                c,
                '↩' | '⌤' | '⌫' | '⌦' | '⎋' | '⇥' | '⎵' | '⇪' | '⇞' | '⇟' | '↖' | '↘'
            )
    }) {
        return Ok(input);
    }
    if text
        .chars()
        .any(|c| !c.is_ascii() && !matches!(c, '←'..='⏿'))
    {
        return Err(Error::Unsupported("shortcut character boundaries"));
    }
    let mut chars = text.chars().peekable();
    let mut out = std::string::String::with_capacity(text.len());
    while let Some(ch) = chars.next() {
        let mut flags = modifier(ch);
        if flags == 0 {
            let key = match ch {
                '↩' | '⌤' => "Enter",
                '⌫' => "Backspace",
                '⌦' => "Delete",
                '⎋' => "Esc",
                '⇥' => "Tab",
                '⎵' => "Space",
                '⇪' => "Caps Lock",
                '⇞' => "Page Up",
                '⇟' => "Page Down",
                '↖' => "Home",
                '↘' => "End",
                _ => {
                    out.push(ch);
                    continue;
                }
            };
            out.push_str(key);
        } else {
            while let Some(&next) = chars.peek() {
                if modifier(next) == 0 {
                    break;
                }
                flags |= modifier(next);
                chars.next();
            }
            let mut first = true;
            for (flag, key) in [(1, "Ctrl"), (2, "Alt"), (4, "Shift")] {
                if flags & flag == 0 {
                    continue;
                }
                if !first {
                    out.push('+');
                }
                first = false;
                out.push_str(key);
            }
            let mut rest = chars.clone();
            if let Some(key) = rest.next() {
                let second = rest.next();
                if !key.is_whitespace()
                    && (key != '+' || second.is_none())
                    && (key != ',' || !second.is_some_and(char::is_whitespace))
                {
                    out.push('+');
                }
            }
        }
        if out.len() > STRING_BYTES {
            return Ok(Null);
        }
    }
    if out == text {
        return Ok(input);
    }
    arena.string(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shown(text: &str, keys: Keys) -> std::string::String {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let input = arena.string(text.to_owned()).unwrap();
        let String(id) = label(&constants, &mut arena, input, keys).unwrap() else {
            panic!()
        };
        Values {
            constants: &constants,
            arena: &arena,
        }
        .string(id)
        .unwrap()
        .to_owned()
    }

    #[test]
    fn a_phone_shows_no_shortcut_behind_a_label() {
        for (text, label) in [
            ("Search (⌘K)", "Search"),
            ("搜索（⌘K）", "搜索"),
            ("Search", "Search"),
            ("Photos (12)", "Photos (12)"),
            ("⌘C", "Ctrl+C"),
            ("Send with ⌘ + Enter", "Send with Ctrl + Enter"),
        ] {
            assert_eq!(shown(text, Keys::Touch), label);
        }
        assert_eq!(shown("Search (⌘K)", Keys::Names), "Search (Ctrl+K)");
        assert_eq!(shown("Search (⌘K)", Keys::Symbols), "Search (⌘K)");
    }
}
