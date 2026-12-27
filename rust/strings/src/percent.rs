use std::borrow::Cow;

pub fn percent_encoded<'a>(text: &'a str, part: &str) -> Option<Cow<'a, str>> {
    let signs: &[u8] = match part {
        "path" => b"-._~!$&'()*+,;=@/",
        "segment" => b"-._~!$&'()*+,;=:@",
        "query" | "fragment" => b"-._~!$&'()*+,;=:@/?",
        "host" if text.starts_with('[') && text.ends_with(']') => b"-._~!$&'()*+,;=:[]",
        "host" => b"-._~!$&'()*+,;=",
        "unreserved" => b"-._~",
        _ => return None,
    };
    let slash = if part == "path" { text.find('/').unwrap_or(text.len()) } else { text.len() };
    let stays = |i: usize, b: u8| b.is_ascii_alphanumeric() || signs.contains(&b) || b == b':' && i > slash;
    let changed = text.bytes().enumerate().filter(|&(i, b)| !stays(i, b)).count();
    if changed == 0 {
        return Some(Cow::Borrowed(text));
    }
    let digit = |half: u8| char::from(b"0123456789ABCDEF"[usize::from(half)]);
    let mut out = String::with_capacity(text.len() + 2 * changed);
    for (i, b) in text.bytes().enumerate() {
        if stays(i, b) {
            out.push(b.into());
        } else {
            out.extend(['%', digit(b >> 4), digit(b & 15)]);
        }
    }
    Some(Cow::Owned(out))
}
