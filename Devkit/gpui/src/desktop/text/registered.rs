use super::{LoomTextFace, SHARED};
use gpui::{Font, FontStyle, FontWeight, PlatformTextSystem, SharedString};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    fs::File,
    io::Read,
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
    bytes: &'static [u8],
}

const MAX_FILE: u64 = 8 << 20;

static FONTS: OnceLock<RwLock<HashMap<String, Registered>>> = OnceLock::new();

fn contents(path: &str) -> Option<Vec<u8>> {
    let mut bytes = Vec::new();
    File::open(path).ok()?.take(MAX_FILE + 1).read_to_end(&mut bytes).ok()?;
    (bytes.len() as u64 <= MAX_FILE).then_some(bytes)
}

fn described(bytes: &[u8]) -> Option<(String, String, LoomRegisteredFont)> {
    let face = Face::parse(bytes, 0).ok()?;
    face.tables().glyf.map(|_| ()).or(face.tables().cff.map(|_| ()))?;
    let name = |id| face.names().into_iter().filter(|n| n.name_id == id).find_map(|n| n.to_string());
    let key = name(name_id::POST_SCRIPT_NAME)?;
    let family = name(name_id::TYPOGRAPHIC_FAMILY).or_else(|| name(name_id::FAMILY))?;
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
    Some((key, family, info))
}

#[ffi_export]
pub fn loom_text_register(path: char_p::Ref<'_>) {
    let Some(bytes) = contents(path.to_str()) else { return };
    let Some((key, family, info)) = described(&bytes) else { return };
    let shared = SHARED.lock().unwrap_or_else(PoisonError::into_inner);
    let mut fonts = FONTS.get_or_init(RwLock::default).write().unwrap_or_else(PoisonError::into_inner);
    if fonts.contains_key(&key) {
        return;
    }
    let bytes: &'static [u8] = bytes.leak();
    if let Some(system) = shared.as_ref()
        && let Err(error) = system.add_fonts(vec![bytes.into()])
    {
        eprintln!("Loom fonts: {error}");
        return;
    }
    fonts.insert(key, Registered { family: family.into(), info, bytes });
}

pub(super) fn install(system: &Arc<dyn PlatformTextSystem>) {
    let Some(fonts) = FONTS.get() else { return };
    let data = fonts.read().unwrap_or_else(PoisonError::into_inner).values().map(|font| font.bytes.into()).collect();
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

#[cfg(test)]
mod tests {
    use super::{MAX_FILE, contents, described, loom_text_registered};
    use std::ffi::CString;

    const FILE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/fonts/IBMPlexSans-Italic.ttf");

    #[test]
    fn a_damaged_file_is_no_font() {
        let whole = contents(FILE).unwrap();
        let (key, family, info) = described(&whole).unwrap();
        assert_eq!((key.as_str(), family.as_str(), info.italic), ("IBMPlexSans-Italic", "IBM Plex Sans", true));
        for part in [0, 1, 4, 12, 64, 300, 1000, whole.len() / 2] {
            assert!(described(&whole[..part]).is_none(), "{part}");
        }
        let head = whole[12..].chunks_exact(16).find(|table| &table[..4] == b"head").unwrap();
        let units = u32::from_be_bytes(head[8..12].try_into().unwrap()) as usize + 18;
        let mut flat = whole.clone();
        flat[units..units + 2].fill(0);
        assert!(described(&flat).is_none());
        for at in 0..2048 {
            let mut changed = whole.clone();
            changed[at] = !changed[at];
            if let Some((.., info)) = described(&changed) {
                let metrics = info.metrics;
                assert!([metrics.ascent, metrics.descent, metrics.cap_height, metrics.x_height].iter().all(|v| v.is_finite()), "{at}");
            }
        }
    }

    #[test]
    fn a_file_that_is_too_large_or_missing_is_no_font() {
        let path = std::env::temp_dir().join(format!("loom-font-{}", std::process::id()));
        std::fs::File::create(&path).unwrap().set_len(MAX_FILE + 1).unwrap();
        assert!(contents(path.to_str().unwrap()).is_none());
        std::fs::remove_file(&path).unwrap();
        assert!(contents(path.to_str().unwrap()).is_none());
    }

    #[test]
    fn the_name_of_a_font_never_opens_a_file() {
        let name = CString::new(FILE).unwrap();
        assert_eq!(loom_text_registered(name.as_c_str().into()).weight, 0.);
    }
}
