use super::{LoomTextFace, SHARED};
use gpui::{Font, FontStyle, FontWeight, PlatformTextSystem, SharedString};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    sync::{Arc, OnceLock, PoisonError, RwLock},
};
use ttf_parser::{Face, name_id};

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LoomRegisteredFont {
    metrics: LoomTextFace,
    weight: f32,
    italic: bool,
}

struct Registered {
    family: SharedString,
    info: LoomRegisteredFont,
    bytes: Vec<u8>,
}

static FONTS: OnceLock<RwLock<HashMap<String, Registered>>> = OnceLock::new();

#[ffi_export]
pub fn loom_text_register(path: char_p::Ref<'_>) {
    let Ok(bytes) = std::fs::read(path.to_str()) else { return };
    let Ok(face) = Face::parse(&bytes, 0) else { return };
    let name = |id| face.names().into_iter().filter(|n| n.name_id == id).find_map(|n| n.to_string());
    let Some(key) = name(name_id::POST_SCRIPT_NAME) else { return };
    let Some(family) = name(name_id::TYPOGRAPHIC_FAMILY).or_else(|| name(name_id::FAMILY)) else { return };
    let units = f32::from(face.units_per_em());
    let info = LoomRegisteredFont {
        metrics: LoomTextFace {
            ascent: f32::from(face.ascender()) / units,
            descent: -f32::from(face.descender()) / units,
            cap_height: f32::from(face.capital_height().unwrap_or(face.ascender())) / units,
            x_height: f32::from(face.x_height().unwrap_or_default()) / units,
        },
        weight: f32::from(face.weight().to_number()),
        italic: face.is_italic(),
    };
    let shared = SHARED.lock().unwrap_or_else(PoisonError::into_inner);
    let mut fonts = FONTS.get_or_init(RwLock::default).write().unwrap_or_else(PoisonError::into_inner);
    if fonts.contains_key(&key) {
        return;
    }
    if let Some(system) = shared.as_ref()
        && let Err(error) = system.add_fonts(vec![bytes.clone().into()])
    {
        eprintln!("Loom fonts: {error}");
        return;
    }
    fonts.insert(key, Registered { family: family.into(), info, bytes });
}

pub(super) fn install(system: &Arc<dyn PlatformTextSystem>) {
    let Some(fonts) = FONTS.get() else { return };
    let data = fonts.read().unwrap_or_else(PoisonError::into_inner).values().map(|font| font.bytes.clone().into()).collect();
    if let Err(error) = system.add_fonts(data) {
        eprintln!("Loom fonts: {error}");
    }
}

#[ffi_export]
pub fn loom_text_registered(name: char_p::Ref<'_>) -> LoomRegisteredFont {
    let Some(fonts) = FONTS.get() else { return LoomRegisteredFont::default() };
    fonts.read().unwrap_or_else(PoisonError::into_inner).get(name.to_str()).map(|font| font.info).unwrap_or_default()
}

pub(super) fn select(font: &mut Font) {
    let Some(fonts) = FONTS.get() else { return };
    if font.family.as_ref() == ".SystemUIFont" {
        return;
    }
    if let Some(chosen) = fonts.read().unwrap_or_else(PoisonError::into_inner).get(font.family.as_ref()) {
        font.family = chosen.family.clone();
        font.weight = FontWeight(chosen.info.weight);
        if chosen.info.italic {
            font.style = FontStyle::Italic;
        }
    }
}
