use std::cmp::Ordering::{self, Equal, Greater, Less};

use crate::binary::Constants;
use crate::model::Value::{self, *};
use crate::values::{Arena, COLLECTION_LIMIT, Error, Result, STRING_BYTES, Values};

fn mixed_order(i: i64, d: f64) -> Ordering {
    let rounded = i as f64;
    if rounded != d {
        return rounded.partial_cmp(&d).unwrap_or(Equal);
    }
    if d >= 9223372036854775808.0 {
        return Less;
    }
    i.cmp(&(d as i64))
}

impl Values<'_> {
    pub(crate) fn compare(self, a: Value, b: Value) -> Result<Option<Ordering>> {
        Ok(Some(match (a, b) {
            (Int(x), Int(y)) => x.cmp(&y),
            (Int(i), Double(d)) => mixed_order(i, d),
            (Double(d), Int(i)) => mixed_order(i, d).reverse(),
            (String(x), String(y)) => {
                let (x, y) = (self.string(x)?, self.string(y)?);
                if x == y {
                    return Ok(Some(Equal));
                }
                if self.arena.forms.is_none() {
                    if loom_strings::equal(x, y) {
                        Equal
                    } else if loom_strings::less(x, y) {
                        Less
                    } else {
                        Greater
                    }
                } else {
                    self.canonical(x)?.cmp(&self.canonical(y)?)
                }
            }
            _ => {
                let (Some(x), Some(y)) = (self.double(a), self.double(b)) else {
                    return Ok(None);
                };
                x.partial_cmp(&y).unwrap_or(Equal)
            }
        }))
    }

    pub(crate) fn equal(self, a: Value, b: Value) -> Result<bool> {
        if let (String(x), String(y)) = (a, b) {
            return Ok(x == y || self.string(x)? == self.string(y)?);
        }
        self.equivalent(a, b)
    }

    pub(crate) fn equivalent(self, a: Value, b: Value) -> Result<bool> {
        self.equality(a, b, true, &mut (1 << 20), 0)
    }

    fn equality(
        self,
        a: Value,
        b: Value,
        numeric: bool,
        left: &mut usize,
        depth: usize,
    ) -> Result<bool> {
        if depth > 128 || *left == 0 {
            return Err(Error::Limit("comparison"));
        }
        *left -= 1;
        let (xs, ys) = match (a, b) {
            (String(x), String(y)) => {
                if x == y {
                    return Ok(true);
                }
                let (xs, ys) = (self.string(x)?, self.string(y)?);
                if xs == ys {
                    return Ok(true);
                }
                if xs.is_ascii() && ys.is_ascii() {
                    return Ok(false);
                }
                return Ok(if self.arena.forms.is_none() {
                    loom_strings::equal(xs, ys)
                } else {
                    self.key(x)? == self.key(y)?
                });
            }
            (Int(i), Double(d)) | (Double(d), Int(i)) if numeric => {
                return Ok(d.is_finite() && mixed_order(i, d) == Equal);
            }
            (Spans(x), Spans(y)) => {
                let (x, y) = (self.spans(x)?, self.spans(y)?);
                if self.key(x.text)? != self.key(y.text)?
                    || x.runs.len() != y.runs.len()
                    || x.plain != y.plain
                {
                    return Ok(false);
                }
                for (a, b) in x.runs.iter().zip(y.runs) {
                    if let (String(x), String(y)) = (
                        self.lookup(a.attributes, "link")?,
                        self.lookup(b.attributes, "link")?,
                    ) && self.string(x)? != self.string(y)?
                    {
                        return Ok(false);
                    }
                    if (a.location, a.length) != (b.location, b.length)
                        || !self.equality(a.attributes, b.attributes, false, left, depth + 1)?
                    {
                        return Ok(false);
                    }
                }
                return Ok(true);
            }
            (List(x), List(y)) => (self.list(x)?, self.list(y)?),
            (Record(x), Record(y)) => {
                let (kx, xs) = self.record(x)?;
                let (ky, ys) = self.record(y)?;
                if kx.len() != ky.len() {
                    return Ok(false);
                }
                for (&x, &y) in kx.iter().zip(ky) {
                    if self.key(x)? != self.key(y)? {
                        return Ok(false);
                    }
                }
                (xs, ys)
            }
            _ => return Ok(a == b),
        };
        if xs.len() != ys.len() {
            return Ok(false);
        }
        for (&x, &y) in xs.iter().zip(ys) {
            if !self.equality(x, y, false, left, depth + 1)? {
                return Ok(false);
            }
        }
        Ok(true)
    }

    pub(crate) fn decides(self, op: u8, v: Value) -> Result<bool> {
        match op {
            11 => Ok(!self.truth(v)?),
            12 => self.truth(v),
            13 => Ok(v != Null),
            _ => Err(Error::InvalidReference),
        }
    }

    pub(crate) fn field_position(
        self,
        keys: &[crate::model::StringId],
        field: &str,
    ) -> Result<Option<usize>> {
        let field = self.canonical(field)?;
        let (mut start, mut end) = (0, keys.len());
        while start < end {
            let mid = start + (end - start) / 2;
            match self.key(keys[mid])?.cmp(&field) {
                Less => start = mid + 1,
                Greater => end = mid,
                Equal => return Ok(Some(mid)),
            }
        }
        Ok(None)
    }

    pub(crate) fn lookup(self, base: Value, field: &str) -> Result<Value> {
        Ok(match base {
            Record(id) => {
                let (keys, values) = self.record(id)?;
                self.field_position(keys, field)?
                    .map_or(Null, |i| values[i])
            }
            List(range) => {
                let items = self.list(range)?;
                match field {
                    "count" => Int(items.len() as i64),
                    "first" => items.first().copied().unwrap_or(Null),
                    "last" => items.last().copied().unwrap_or(Null),
                    "isEmpty" => Bool(items.is_empty()),
                    _ => Null,
                }
            }
            String(id) => match field {
                "isEmpty" => Bool(self.string(id)?.is_empty()),
                "count" => Int(character_count(self.string(id)?)?),
                "upper" | "lower" => return Err(Error::Unsupported("text transform")),
                _ => Null,
            },
            _ => Null,
        })
    }
}

pub(crate) fn character_count(text: &str) -> Result<i64> {
    if !text.is_ascii() {
        return Err(Error::Unsupported("grapheme boundaries"));
    }
    Ok((text.len() - text.matches("\r\n").count()) as i64)
}

pub(crate) fn binary(
    constants: &Constants<'_>,
    arena: &mut Arena,
    op: u8,
    a: Value,
    b: Value,
) -> Result<Value> {
    let values = Values { constants, arena };
    match op {
        5 => return Ok(Bool(values.equivalent(a, b)?)),
        6 => return Ok(Bool(!values.equivalent(a, b)?)),
        7..=10 => {
            let order = values.compare(a, b)?;
            return Ok(Bool(matches!(
                (op, order),
                (7, Some(Less))
                    | (8, Some(Less | Equal))
                    | (9, Some(Greater))
                    | (10, Some(Greater | Equal))
            )));
        }
        11..=13 => return Ok(if values.decides(op, a)? { a } else { b }),
        0 if matches!(a, String(_)) || matches!(b, String(_)) => {
            let mut x = values.text(a)?;
            let y = values.text(b)?;
            if x.len() + y.len() > STRING_BYTES {
                return Ok(Null);
            }
            x.push_str(&y);
            return arena.string(x);
        }
        _ => {}
    }
    if let (List(x), List(y), 0) = (a, b, op) {
        let (x, y) = (values.list(x)?, values.list(y)?);
        if x.len() + y.len() > COLLECTION_LIMIT {
            return Ok(Null);
        }
        return arena.list(&[x, y].concat());
    }
    if let (Int(x), Int(y)) = (a, b) {
        let exact = match op {
            0 => x.checked_add(y),
            1 => x.checked_sub(y),
            2 => x.checked_mul(y),
            3 if x.checked_rem(y) == Some(0) => x.checked_div(y),
            4 => return Ok(x.checked_rem(y).map_or(Null, Int)),
            _ => None,
        };
        if let Some(i) = exact {
            return Ok(Int(i));
        }
    }
    let (Some(x), Some(y)) = (values.double(a), values.double(b)) else {
        return Ok(Null);
    };
    Ok(match op {
        0 => Double(x + y),
        1 => Double(x - y),
        2 => Double(x * y),
        3 if y != 0.0 => Double(x / y),
        4 if y != 0.0 => Double(x % y),
        _ => Null,
    })
}
