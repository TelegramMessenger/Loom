use crate::list::Error;
use loom_runtime::{
    model::Value,
    session::{EvaluatedProperty, Session},
    values::Values,
};

pub fn weight(name: &str) -> Option<f32> {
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

pub fn symbol(values: Values<'_>, value: Value) -> Option<(f64, Option<f32>)> {
    let Value::Record(id) = value else {
        return None;
    };
    let (keys, fields) = values.record(id).ok()?;
    let (mut size, mut weight) = (0., None);
    for (&key, &field) in keys.iter().zip(fields) {
        match values.string(key).ok()? {
            "size" => {
                size = values
                    .double(field)
                    .filter(|n| n.is_finite())
                    .map_or(0., |n| n.clamp(0., 1024.));
            }
            "weight" => {
                if let Value::String(id) = field {
                    let name = values.string(id).ok()?;
                    weight = (!name.is_empty()).then(|| self::weight(name).unwrap_or(400.));
                }
            }
            _ => {}
        }
    }
    Some((size, weight))
}

#[derive(Clone, Copy)]
pub enum LineHeight {
    Multiple(f64),
    Points(f64),
}

impl LineHeight {
    pub fn points(self, size: f64) -> f64 {
        match self {
            Self::Multiple(multiple) => multiple * size,
            Self::Points(points) => points,
        }
    }
}

#[derive(Clone, Copy, Default)]
pub struct PageFont<'a> {
    pub style: Option<&'a str>,
    pub size: Option<f64>,
    pub weight: Option<&'a str>,
    pub monospaced: Option<bool>,
    pub digits: bool,
    pub design: Option<&'a str>,
    pub line_height: Option<LineHeight>,
    pub features: Option<Value>,
}

impl<'a> PageFont<'a> {
    fn local(props: &[EvaluatedProperty], values: Values<'a>) -> Result<Self, Error> {
        let mut font = Self::default();
        for p in props.iter().filter(|p| p.action.is_none()) {
            let string = || match p.value {
                Value::String(id) => values.string(id).map(Some).map_err(|_| Error::Index),
                _ => Ok(None),
            };
            match p.key {
                24 => match p.value {
                    Value::Null | Value::String(_) => font.style = string()?,
                    _ => font.size = values.double(p.value).filter(|d| d.is_finite()),
                },
                25 => font.size = values.double(p.value).filter(|d| d.is_finite()),
                26 => font.weight = string()?,
                53 => {
                    font.digits = string()? == Some("digits");
                    font.monospaced = match p.value {
                        Value::Null => None,
                        _ if font.digits => Some(false),
                        _ => Some(values.truth(p.value).map_err(|_| Error::Index)?),
                    };
                }
                107 | 108 => {
                    font.line_height = values
                        .double(p.value)
                        .filter(|n| n.is_finite() && *n > 0.)
                        .map(|n| {
                            if p.key == 107 {
                                LineHeight::Multiple((n * 1000.).round().clamp(1., 32767.) / 1000.)
                            } else {
                                LineHeight::Points((n * 16.).round().clamp(1., 32767.) / 16.)
                            }
                        });
                }
                256 => {
                    font.features = match p.value {
                        Value::String(_) | Value::List(_) => Some(p.value),
                        _ => None,
                    };
                }
                172 => {
                    font.design = match string()? {
                        Some("mono") => Some("monospaced"),
                        design @ Some("default" | "rounded" | "serif" | "monospaced" | "app") => {
                            design
                        }
                        _ => None,
                    };
                }
                _ => {}
            }
        }
        Ok(font)
    }

    fn inherit(&mut self, parent: Self) {
        if self.style.is_none() {
            self.size = self.size.or(parent.size);
            self.weight = self.weight.or(parent.weight);
            self.style = parent.style;
        }
        if self.monospaced.is_none() {
            self.monospaced = parent.monospaced;
            self.digits = parent.digits;
        }
        self.design = self.design.or(parent.design);
        self.line_height = self.line_height.or(parent.line_height);
        self.features = self.features.or(parent.features);
    }

    pub fn read(session: &'a Session<'_>, index: u32) -> Result<Self, Error> {
        let mut next = Some(index);
        let mut font = Self::default();
        let instances = session.instances();
        for _ in 0..instances.len() {
            let Some(index) = next else { break };
            let item = instances.get(index as usize).ok_or(Error::Index)?;
            let props = item
                .properties
                .slice(session.properties())
                .ok_or(Error::Index)?;
            font.inherit(Self::local(props, session.values())?);
            next = item.parent;
        }
        if next.is_some() {
            Err(Error::Index)
        } else {
            Ok(font)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_local_style_resets_size_and_weight_but_inherits_design() {
        let parent = PageFont {
            size: Some(30.),
            line_height: Some(LineHeight::Multiple(1.5)),
            weight: Some("heavy"),
            design: Some("rounded"),
            monospaced: Some(false),
            digits: true,
            ..Default::default()
        };
        let mut font = PageFont {
            style: Some("caption"),
            ..Default::default()
        };
        font.inherit(parent);
        assert_eq!((font.size, font.weight), (None, None));
        assert_eq!(font.line_height.unwrap().points(11.), 16.5);
        assert_eq!((font.design, font.digits), (Some("rounded"), true));
        let mut child = PageFont {
            size: Some(15.),
            monospaced: Some(false),
            ..Default::default()
        };
        child.inherit(parent);
        assert_eq!(
            (child.size, child.weight, child.digits),
            (Some(15.), Some("heavy"), false)
        );
    }
}
