use crate::list::Error;
use loom_runtime::{
    model::Value,
    session::{EvaluatedProperty, Session},
    values::Values,
};

#[derive(Clone, Copy, Default)]
pub struct PageFont<'a> {
    pub style: Option<&'a str>,
    pub size: Option<f64>,
    pub weight: Option<&'a str>,
    pub monospaced: Option<bool>,
    pub digits: bool,
    pub design: Option<&'a str>,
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
