use super::{Scene, Shape, Surface};
use gpui::{Bounds, Pixels};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Damage {
    None,
    Full,
    Pixels {
        left: u32,
        top: u32,
        right: u32,
        bottom: u32,
    },
}

pub(super) fn changed(old: &Scene, new: &Scene, surface: Surface) -> Damage {
    if old == new {
        return Damage::None;
    }
    let before = old.items();
    let after = new.items();
    if old.stops() != new.stops()
        || before.iter().chain(after).any(|item| {
            !matches!(
                item.shape,
                Shape::Quad(..) | Shape::Shadow(..) | Shape::Image(..) | Shape::Text(..)
            )
        })
    {
        return Damage::Full;
    }
    let prefix = before.iter().zip(after).take_while(|(a, b)| a == b).count();
    let before = &before[prefix..];
    let after = &after[prefix..];
    let suffix = before
        .iter()
        .rev()
        .zip(after.iter().rev())
        .take_while(|(a, b)| a == b)
        .count();
    let changed = before[..before.len() - suffix]
        .iter()
        .chain(&after[..after.len() - suffix]);
    let mut region: Option<Bounds<Pixels>> = None;
    for item in changed {
        let bounds = match &item.shape {
            Shape::Quad(bounds, ..) => super::super::as_painted(*bounds, surface.scale),
            Shape::Image(draw) => draw.bounds,
            Shape::Shadow(..) => match super::super::layer::drawn(item) {
                Some(b) => b,
                None => return Damage::Full,
            },
            _ => return Damage::Full,
        }
        .intersect(&item.clip);
        if !bounds.is_empty() {
            region = Some(region.map_or(bounds, |r| r.union(&bounds)));
        }
    }
    let Some(region) = region else {
        return Damage::None;
    };
    let device = |point| f64::from(f32::from(point)) * f64::from(surface.scale);
    let low = |point| (device(point).floor() - 1.).max(0.) as u32;
    let high = |point, size: f32| {
        (device(point).ceil() + 1.).min(f64::from((size * surface.scale).ceil())) as u32
    };
    Damage::Pixels {
        left: low(region.left()),
        top: low(region.top()),
        right: high(region.right(), surface.width),
        bottom: high(region.bottom(), surface.height),
    }
}
