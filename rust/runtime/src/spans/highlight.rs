use crate::model::Value;
use crate::values::{Result, Values};

struct Piece<'a> {
    text: &'a str,
    color: Option<&'a str>,
}
fn pieces(v: Values<'_>, value: Value) -> Result<Option<Vec<Piece<'_>>>> {
    let Value::List(range) = value else {
        return Ok(None);
    };
    let items = v.list(range)?;
    if items.is_empty() {
        return Ok(None);
    }
    let mut out = Vec::new();
    let mut bytes = 0;
    for &value in items {
        let Value::Record(id) = value else {
            return Ok(None);
        };
        let (keys, fields) = v.record(id)?;
        let (mut text, mut color) = (None, None);
        let (mut background, mut zero_padding) = (false, false);
        for (&key, &field) in keys.iter().zip(fields) {
            match (v.string(key)?, field) {
                ("text", Value::String(id)) => text = Some(v.string(id)?),
                ("color" | "background" | "backgroundPadding", Value::Null) => (),
                ("color", Value::String(id)) => {
                    color = Some(v.string(id)?).filter(|s| !s.is_empty())
                }
                ("background", Value::String(id)) => background = !v.string(id)?.is_empty(),
                ("backgroundPadding", Value::Int(0) | Value::Double(0.0)) => zero_padding = true,
                _ => return Ok(None),
            }
        }
        if background && !zero_padding {
            return Ok(None);
        }
        let Some(text) = text else { return Ok(None) };
        if !text.is_empty() {
            bytes += text.len();
            if bytes > 4096 {
                return Ok(None);
            }
            out.push(Piece { text, color });
        }
    }
    Ok(Some(out))
}

fn borders(pieces: &[Piece<'_>]) -> bool {
    let mut units = 0;
    let mut last_plain = false;
    for (i, piece) in pieces.iter().enumerate() {
        let border = i > 0 && pieces[i - 1].color != piece.color;
        if border && !last_plain {
            return false;
        }
        for (offset, c) in piece.text.char_indices() {
            last_plain = match c as u32 {
                0x20..=0x7e | 0xa0..=0xac | 0xae..=0xff | 0x410..=0x44f => true,
                0x3000..=0xefff | 0x1f000..=0x1ffff => false,
                _ => return false,
            };
            if border && offset == 0 && !last_plain {
                return false;
            }
            units += c.len_utf16();
            if units > 1024 {
                return false;
            }
        }
    }
    true
}
pub(crate) fn paint_only(v: Values<'_>, old: Value, new: Value) -> Result<bool> {
    let (Some(old), Some(new)) = (pieces(v, old)?, pieces(v, new)?) else {
        return Ok(false);
    };
    if !old
        .iter()
        .flat_map(|p| p.text.bytes())
        .eq(new.iter().flat_map(|p| p.text.bytes()))
    {
        return Ok(false);
    }
    Ok((old.len() <= 1 || borders(&old)) && (new.len() == 1 && old.len() > 1 || borders(&new)))
}
