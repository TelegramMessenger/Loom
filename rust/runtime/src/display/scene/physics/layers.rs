use crate::display::effects::Fields;
use crate::model::Value;
use crate::values::{Result, Values};
use std::sync::Arc;

const NAMED: usize = 29;
const WANTED: usize = 64;

#[derive(Clone, Debug, Default, PartialEq)]
pub(super) enum Layers {
    #[default]
    Unset,
    Bits(u32),
    Named(Arc<[Arc<str>]>),
}

impl Layers {
    pub(super) fn read(value: Option<Value>, values: Values<'_>) -> Result<Self> {
        Ok(match value {
            Some(Value::String(id)) => Self::Named([values.string(id)?.into()].into()),
            Some(Value::List(range)) => {
                let mut named = Vec::new();
                for &item in values.list(range)?.iter().take(WANTED) {
                    if let Value::String(id) = item {
                        named.push(values.string(id)?.into());
                    }
                }
                Self::Named(named.into())
            }
            Some(value) => values.double(value).filter(|n| n.is_finite()).map_or(Self::Unset, |n| Self::Bits(n as u32)),
            None => Self::Unset,
        })
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub(super) struct Sides {
    layer: Layers,
    with: Layers,
    category: u32,
    mask: u32,
    collide: bool,
}

impl Sides {
    pub(super) fn read(f: &Fields<'_>) -> Result<Self> {
        let bits = |name, fallback| -> Result<u32> {
            Ok(match Layers::read(f.find(name)?, f.values)? {
                Layers::Bits(bits) => bits,
                _ => fallback,
            })
        };
        Ok(Self {
            layer: Layers::read(f.find("layer")?, f.values)?,
            with: Layers::read(f.find("collidesWith")?, f.values)?,
            category: bits("category", 1)?,
            mask: bits("mask", u32::MAX)?,
            collide: super::flag(f, "collide", true)?,
        })
    }

    #[cfg(test)]
    pub(super) fn all() -> Self {
        Self { category: 1, mask: u32::MAX, collide: true, ..Self::default() }
    }

    pub(super) fn bits(&self, names: &mut LayerNames) -> (u32, u32) {
        let category = names.bits(&self.layer).unwrap_or(self.category);
        let mask = names.bits(&self.with).unwrap_or(self.mask);
        (category, if self.collide { mask } else { 0 })
    }
}

#[derive(Default)]
pub(super) struct LayerNames(Vec<Arc<str>>);

impl LayerNames {
    pub(super) fn declared(layers: &Layers) -> Self {
        match layers {
            Layers::Named(names) => Self(names.iter().take(NAMED).cloned().collect()),
            _ => Self::default(),
        }
    }

    pub(super) fn bits(&mut self, layers: &Layers) -> Option<u32> {
        let wanted = match layers {
            Layers::Unset => return None,
            Layers::Bits(bits) => return Some(*bits),
            Layers::Named(names) => names,
        };
        let mut bits = 0;
        for name in wanted.iter() {
            let known = self.0.iter().position(|n| n == name);
            if known.is_none() && self.0.len() < NAMED {
                self.0.push(name.clone());
            }
            if let Some(at) = known.or_else(|| self.0.iter().position(|n| n == name)) {
                bits |= 1 << at;
            }
        }
        Some(bits)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn named(names: &[&str]) -> Layers {
        Layers::Named(names.iter().map(|&n| n.into()).collect())
    }

    #[test]
    fn names_declared_by_the_world_come_first_and_new_ones_follow() {
        let mut names = LayerNames::declared(&named(&["player", "ghost"]));
        assert_eq!(names.bits(&named(&["ghost"])), Some(0b10));
        assert_eq!(names.bits(&named(&["ground", "player"])), Some(0b101));
        assert_eq!(names.bits(&named(&["ground"])), Some(0b100));
        assert_eq!(names.bits(&named(&[])), Some(0));
        assert_eq!(names.bits(&Layers::Bits(12)), Some(12));
        assert_eq!(names.bits(&Layers::Unset), None);
    }

    #[test]
    fn a_world_knows_at_most_twenty_nine_layers() {
        let many: Vec<_> = (0..40).map(|n| format!("layer{n}")).collect();
        let many: Vec<_> = many.iter().map(String::as_str).collect();
        let mut names = LayerNames::declared(&named(&many));
        assert_eq!(names.bits(&named(&["layer28"])), Some(1 << 28));
        assert_eq!(names.bits(&named(&["layer29"])), Some(0));
        let mut fresh = LayerNames::default();
        assert_eq!(fresh.bits(&named(&many)), Some((1 << 29) - 1));
    }
}
