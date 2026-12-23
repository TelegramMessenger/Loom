use super::blend::area;
use gpui::{
    BackdropEffect, Bounds, EffectBinding, EffectBlend, EffectContents, EffectFormat, EffectImage,
    EffectShader, EffectStep, EffectTarget, EffectTexture, Pixels, ScaledPixels, Window,
};
use std::{cell::RefCell, rc::Rc};

const SHADER: EffectShader = EffectShader {
    label: "group",
    source: include_str!("group.wgsl"),
    half_source: None,
};
const SIDE_STEP: u32 = 64;
const IDLE_FRAMES: u8 = 60;
pub const MAX_DEPTH: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Group {
    Keep { clears: bool },
    Mask,
    Over(f32),
    Erase,
    Outside,
}

impl Group {
    pub fn finish(kind: u32, opacity: f32) -> Option<Self> {
        [Self::Mask, Self::Over(opacity), Self::Erase, Self::Outside].get(kind as usize).copied()
    }

    pub fn reads(self) -> usize {
        match self {
            Self::Keep { .. } => 0,
            Self::Mask => 2,
            Self::Over(_) | Self::Erase | Self::Outside => 1,
        }
    }

    fn fragment(self) -> &'static str {
        match self {
            Self::Keep { .. } => "keep_frag",
            Self::Mask => "mask_frag",
            Self::Over(_) => "over_frag",
            Self::Erase => "erase_frag",
            Self::Outside => "outside_frag",
        }
    }
}

struct Spare {
    image: Rc<EffectImage>,
    idle: u8,
}

#[derive(Default)]
struct Kept {
    stack: Vec<Rc<EffectImage>>,
    drawn: Vec<Rc<EffectImage>>,
    spares: Vec<Spare>,
}

thread_local! {
    static KEPT: RefCell<Kept> = RefCell::default();
}

impl Kept {
    fn take(&mut self, size: [u32; 2]) -> Rc<EffectImage> {
        if let Some(found) = self.spares.iter().position(|spare| spare.image.texture.size == size) {
            return self.spares.swap_remove(found).image;
        }
        let texture = EffectTexture { size, format: EffectFormat::Rgba8Unorm, mip_levels: 1 };
        Rc::new(EffectImage { texture, contents: EffectContents::Kept })
    }

}

pub fn begin_frame() {
    KEPT.with_borrow_mut(|kept| {
        let images = kept.stack.drain(..).chain(kept.drawn.drain(..));
        kept.spares.extend(images.map(|image| Spare { image, idle: 0 }));
        kept.spares.retain_mut(|spare| {
            spare.idle = spare.idle.saturating_add(1);
            spare.idle < IDLE_FRAMES
        });
    });
}

pub fn reset() {
    KEPT.with_borrow_mut(|kept| *kept = Kept::default());
}

fn draw(fragment: &'static str, bindings: Vec<EffectBinding>, target: EffectTarget, area: Option<Bounds<ScaledPixels>>) -> EffectStep {
    EffectStep::Draw {
        shader: SHADER,
        vertex: "group_vert",
        fragment,
        bindings,
        target,
        blend: EffectBlend::Replace,
        vertices: 0..3,
        area,
    }
}

impl Group {
    pub fn paint(self, bounds: Bounds<Pixels>, window: &mut Window) {
        let Some(area) = area(bounds, window.scale_factor()) else { return };
        let [x, y, w, h] = [area.origin.x, area.origin.y, area.size.width, area.size.height].map(ScaledPixels::as_f32);
        let look = if let Self::Over(opacity) = self { opacity } else { 1. };
        let mut bindings = vec![EffectBinding::Frame, EffectBinding::Uniform([x, y, w, h, look, 0., 0., 0.].into())];
        let steps = KEPT.with_borrow_mut(|kept| {
            if let Self::Keep { clears } = self {
                let image = kept.take([w, h].map(|side| (side as u32).max(1).next_multiple_of(SIDE_STEP)));
                kept.stack.push(Rc::clone(&image));
                let clear = clears.then(|| draw("clear_frag", bindings.clone(), EffectTarget::Frame, Some(area)));
                bindings.push(EffectBinding::Image(image));
                let keep = draw(self.fragment(), bindings, EffectTarget::Kept, None);
                return Some([keep].into_iter().chain(clear).collect());
            }
            let first = kept.stack.len().checked_sub(self.reads())?;
            let images: Vec<_> = kept.stack.drain(first..).collect();
            for image in images {
                bindings.push(EffectBinding::Image(Rc::clone(&image)));
                kept.drawn.push(image);
            }
            Some(vec![draw(self.fragment(), bindings, EffectTarget::Frame, Some(area))])
        });
        if let Some(steps) = steps {
            window.paint_backdrop_effect(Rc::new(BackdropEffect { bounds: area, textures: Vec::new(), steps }));
        }
    }
}
