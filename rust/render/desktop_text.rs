use super::{Error, TableRange, resources};
use loom_render::page_text::TextRequest;
use loom_render::text::{Value, for_each_run};

pub(super) fn weight(name: &str) -> Option<f32> {
    Some(match name {
        "ultraLight" | "ultralight" => 100.,
        "thin" => 200.,
        "light" => 300.,
        "regular" => 400.,
        "medium" => 500.,
        "semibold" => 600.,
        "bold" => 700.,
        "heavy" => 800.,
        "black" => 900.,
        _ => return None,
    })
}

pub(super) fn monospaced() -> &'static str {
    if cfg!(target_os = "windows") {
        "Consolas"
    } else if cfg!(target_os = "macos") {
        ".AppleSystemUIFontMonospaced"
    } else {
        "DejaVu Sans Mono"
    }
}

fn named(value: Value, values: loom_render::text::Values<'_>) -> Result<&str, Error> {
    match value {
        Value::String(id) => values.string(id).map_err(|_| Error::Index),
        _ => Ok(""),
    }
}

pub(super) fn spans<'a>(
    request: &TextRequest<'a>,
    base: resources::Face<'a>,
    whole: TableRange,
    theme: &mut loom_render::runtime::Theme,
    mut missing: impl FnMut(&str, &str) -> Result<(), Error>,
) -> Result<Vec<resources::Span<'a>>, Error> {
    let values = request.values;
    let mut result = Vec::new();
    let prop = |key| {
        request
            .properties
            .iter()
            .rev()
            .find(|p| p.key == key && p.action.is_none())
            .map_or(Value::Null, |p| p.value)
    };
    let base_kern = values
        .double(prop(271))
        .filter(|x| x.is_finite())
        .unwrap_or(0.)
        .clamp(-100., 100.) as f32;
    let mut append = |range: TableRange, attrs| {
        let mut face = base;
        let mut kern = base_kern;
        let mut ink = "";
        let mut link = false;
        let mut mono = false;
        let mut rounded = false;
        let mut code = false;
        let mut name = "";
        let mut size = None;
        match attrs {
            Value::Null | Value::String(_) => {}
            Value::Record(id) => {
                let (keys, fields) = values.record(id).map_err(|_| Error::Index)?;
                for (&key, &value) in keys.iter().zip(fields) {
                    if value == Value::Null {
                        continue;
                    }
                    match values.string(key).map_err(|_| Error::Index)? {
                        "text" => {}
                        "name" => name = named(value, values)?,
                        "kern" => {
                            if let Some(n) = values.double(value).filter(|n| n.is_finite()) {
                                kern = n.clamp(-100., 100.) as f32;
                            }
                        }
                        "size" => {
                            size = values
                                .double(value)
                                .filter(|n| n.is_finite())
                                .map(|n| n.clamp(1., 200.) as f32)
                        }
                        "mono" => mono = values.truth(value).map_err(|_| Error::Index)?,
                        "rounded" => rounded = values.truth(value).map_err(|_| Error::Index)?,
                        "code" => code = values.truth(value).map_err(|_| Error::Index)?,
                        "color" => ink = named(value, values)?,
                        "link" => link = !named(value, values)?.is_empty(),
                        "spoiler" if values.truth(value).map_err(|_| Error::Index)? => {
                            missing("span", "spoiler")?;
                            face.color &= 0xffffff00;
                        }
                        "weight" => {
                            let Value::String(id) = value else {
                                return Err(Error::Resource);
                            };
                            face.weight = weight(values.string(id).map_err(|_| Error::Index)?)
                                .ok_or(Error::Resource)?;
                        }
                        attr @ ("italic" | "strike" | "underline") => {
                            if values.truth(value).map_err(|_| Error::Resource)? {
                                face.flags |= match attr {
                                    "italic" => 1,
                                    "underline" => 2,
                                    _ => 4,
                                };
                            }
                        }
                        attr => missing("span", attr)?,
                    }
                }
            }
            _ => return Err(Error::Resource),
        }
        if mono {
            face.family = monospaced();
            face.flags &= !8;
        }
        if !name.is_empty() && name.len() <= 128 {
            face.family = name;
        }
        if rounded {
            face.family = if cfg!(target_os = "macos") {
                ".AppleSystemUIFontRounded"
            } else {
                ".SystemUIFont"
            };
        }
        face.size = size.unwrap_or_else(|| {
            if code {
                (face.size - 1.).max(1.)
            } else {
                face.size
            }
        });
        let hidden = face.color & 255 == 0;
        if !ink.is_empty() || link {
            if ink.is_empty() {
                if let Value::Record(id) = prop(67) {
                    let (keys, fields) = values.record(id).map_err(|_| Error::Index)?;
                    for (&k, &v) in keys.iter().zip(fields) {
                        if values.string(k).map_err(|_| Error::Index)? == "linkColor" {
                            ink = named(v, values)?;
                        }
                    }
                }
                if ink.is_empty() {
                    ink = "link";
                }
            }
            let color = theme.ink(ink, true);
            face.color = loom_render::runtime::packed(
                theme.color(color, if link { "accent" } else { "text" }),
                1.,
            );
            if hidden {
                face.color &= 0xffffff00;
            }
        }
        result.push(resources::Span {
            bytes: range,
            face,
            gap: 0.,
            kern,
            attachment: None,
        });
        Ok(())
    };
    match request.spans {
        Value::Null => append(whole, Value::Null)?,
        Value::Spans(id) => {
            let parsed = values.spans(id).map_err(|_| Error::Index)?;
            for_each_run(&request.text, parsed.runs, &mut append)?;
        }
        Value::List(range) => {
            let mut offset = 0usize;
            for &part in values.list(range).map_err(|_| Error::Index)? {
                let id = match part {
                    Value::String(id) => id,
                    Value::Record(id) => {
                        let (keys, fields) = values.record(id).map_err(|_| Error::Index)?;
                        let Some(Value::String(id)) =
                            keys.iter().zip(fields).find_map(|(&k, v)| {
                                (values.string(k).ok() == Some("text")).then_some(*v)
                            })
                        else {
                            return Err(Error::Resource);
                        };
                        id
                    }
                    _ => return Err(Error::Resource),
                };
                let piece = values.string(id).map_err(|_| Error::Index)?;
                if !request
                    .text
                    .get(offset..)
                    .is_some_and(|tail| tail.starts_with(piece))
                {
                    return Err(Error::Resource);
                }
                append(
                    TableRange {
                        start: offset as u32,
                        count: piece.len() as u32,
                    },
                    part,
                )?;
                offset += piece.len();
            }
            if offset != request.text.len() {
                return Err(Error::Resource);
            }
        }
        _ => return Err(Error::Resource),
    }
    Ok(result)
}
