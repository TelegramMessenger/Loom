use super::{Media, Pixmap, STORE};
use safer_ffi::prelude::*;

const MAX_SIDE: f32 = 1024.;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct SymbolImage {
    pub id: u32,
    pub w: f32,
    pub h: f32,
}

#[cfg(not(target_os = "macos"))]
pub struct Icon {
    pub light: &'static str,
    pub regular: &'static str,
    pub bold: &'static str,
    pub solid: &'static str,
}

#[cfg(not(target_os = "macos"))]
#[path = "symbol_set.rs"]
mod set;

#[cfg(not(target_os = "macos"))]
mod drawn {
    use super::{Icon, Pixmap, set};
    use resvg::{
        tiny_skia::{Pixmap as Canvas, Transform},
        usvg::{Options, Resolvers, Tree},
    };

    const UNIT: f32 = 1. / 200.;
    const PIXELS: f32 = 4096.;

    pub fn find(name: &str) -> Option<(&'static Icon, bool)> {
        let at = set::NAMES.binary_search_by(|(known, ..)| (*known).cmp(name)).ok()?;
        let (_, icon, solid) = set::NAMES[at];
        Some((&set::ICONS[usize::from(icon)], solid))
    }

    fn outline(icon: &Icon, weight: f32) -> &'static str {
        match weight {
            w if w < 350. => icon.light,
            w if w < 550. => icon.regular,
            _ => icon.bold,
        }
    }

    fn thickening(weight: f32) -> f32 {
        match weight {
            w if w < 550. => 0.,
            w if w < 650. => 6.,
            w if w < 750. => 10.,
            _ => 14.,
        }
    }

    pub fn tree(path: &str, thickening: f32) -> Option<Tree> {
        let stroke = if thickening > 0. { format!(" stroke=\"#000\" stroke-width=\"{thickening}\" stroke-linejoin=\"round\"") } else { String::new() };
        let svg = format!("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 256 256\" width=\"256\" height=\"256\"><path d=\"{path}\"{stroke}/></svg>");
        Tree::from_str(&svg, &Options::default(), &Resolvers::default()).ok()
    }

    pub fn raster(name: &str, points: f32, weight: f32, scale: f32) -> Option<([f32; 2], Pixmap)> {
        let (icon, solid) = find(name)?;
        let (path, thick) = if solid { (icon.solid, thickening(weight)) } else { (outline(icon, weight), 0.) };
        let tree = tree(path, thick)?;
        let ink = tree.root().stroke_bounding_box().or_else(|| tree.root().bounding_box())?;
        let unit = points * UNIT;
        let (width, height) = (ink.width() * unit, ink.height() * unit);
        let (columns, rows) = ((width * scale).ceil().max(1.), (height * scale).ceil().max(1.));
        if columns > PIXELS || rows > PIXELS {
            return None;
        }
        let mut canvas = Canvas::new(columns as u32, rows as u32)?;
        let zoom = unit * scale;
        let (x, y) = ((columns - ink.width() * zoom) / 2. - ink.x() * zoom, (rows - ink.height() * zoom) / 2. - ink.y() * zoom);
        resvg::render(&tree, Transform::from_row(zoom, 0., 0., zoom, x, y), &mut canvas.as_mut());
        Pixmap::from_rgba(canvas.width(), canvas.height(), canvas.take()).map(|pixels| ([width, height], pixels))
    }
}

#[cfg(not(target_os = "macos"))]
fn raster(name: &str, points: f32, weight: f32, scale: f32, _: bool) -> Option<([f32; 2], Pixmap)> {
    drawn::raster(name, points, weight, scale)
}

#[cfg(target_os = "macos")]
fn raster(name: &str, points: f32, weight: f32, scale: f32, fills_pixels: bool) -> Option<([f32; 2], Pixmap)> {
    let symbol = gpui_platform::system_symbol(name, points, gpui::FontWeight(weight), scale, fills_pixels)?;
    Some(([symbol.size.width.into(), symbol.size.height.into()], Pixmap::from_image(symbol.image)))
}

#[ffi_export]
pub fn loom_image_symbol(name: char_p::Ref<'_>, points: f32, weight: f32, scale: f32, fills_pixels: bool) -> SymbolImage {
    if !(points > 0. && points <= MAX_SIDE && scale > 0. && scale <= 8.) {
        return SymbolImage::default();
    }
    let Some(([w, h], pixels)) = raster(name.to_str(), points, weight, scale, fills_pixels) else { return SymbolImage::default() };
    let id = STORE.with_borrow_mut(|s| s.place(Media { size: (pixels.width, pixels.height), pixels: Some(pixels), ..Media::default() }));
    SymbolImage { id: id + 1, w, h }
}

#[ffi_export]
pub fn loom_image_symbol_close(id: u32) {
    STORE.with_borrow_mut(|s| {
        let index = id.wrapping_sub(1);
        if s.items.get(index as usize).is_some_and(|media| {
            media.handle == 0
                && media.ticket == 0
                && media.derived_ticket == 0
                && media.pixels.is_some()
        }) {
            s.release(index);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::super::{reset, tests::exclusive};
    use super::*;

    fn symbol(name: &str, points: f32, weight: f32, scale: f32) -> SymbolImage {
        loom_image_symbol(std::ffi::CString::new(name).unwrap().as_c_str().into(), points, weight, scale, false)
    }

    fn covered(id: u32) -> u64 {
        STORE.with_borrow(|s| s.items[id as usize - 1].pixels.as_ref().unwrap().bytes().as_chunks::<4>().0.iter().map(|p| u64::from(p[3])).sum())
    }

    #[test]
    fn a_system_symbol_has_its_size_scale_and_weight() {
        let _guard = exclusive();
        reset();
        let (plain, sharp, heavy) = (symbol("lock.fill", 20., 400., 1.), symbol("lock.fill", 20., 400., 2.), symbol("lock.fill", 20., 900., 2.));
        assert!(plain.id > 0 && plain.w > 5. && plain.h > 10.);
        assert_eq!([plain.w, plain.h], [sharp.w, sharp.h]);
        STORE.with_borrow(|s| {
            let size = |image: SymbolImage| s.items[image.id as usize - 1].size;
            assert_eq!(size(plain), (plain.w.ceil() as u32, plain.h.ceil() as u32));
            assert_eq!(size(sharp), ((sharp.w * 2.).ceil() as u32, (sharp.h * 2.).ceil() as u32));
        });
        assert!(covered(sharp.id) > 3 * covered(plain.id) && covered(heavy.id) != covered(sharp.id));
        reset();
    }

    #[test]
    fn an_unknown_name_or_size_has_no_picture() {
        let _guard = exclusive();
        reset();
        for (name, points, scale) in [("no.such.symbol", 20., 1.), ("lock.fill", 0., 1.), ("lock.fill", 5000., 1.), ("lock.fill", 20., f32::NAN)] {
            assert_eq!(symbol(name, points, 400., scale).id, 0);
        }
        reset();
    }

    #[cfg(not(target_os = "macos"))]
    #[test]
    fn the_names_are_sorted_and_every_picture_has_ink() {
        use super::{drawn, set};
        assert!(set::NAMES.windows(2).all(|pair| pair[0].0 < pair[1].0));
        for (name, icon, solid) in set::NAMES {
            let icon = &set::ICONS[usize::from(*icon)];
            let paths = if *solid { vec![icon.solid] } else { vec![icon.light, icon.regular, icon.bold] };
            for path in paths {
                let tree = drawn::tree(path, 0.).unwrap_or_else(|| panic!("{name} does not parse"));
                let ink = tree.root().bounding_box().unwrap_or_else(|| panic!("{name} has no ink"));
                assert!(ink.width() > 8. && ink.height() > 8. && ink.width() <= 256. && ink.height() <= 256., "{name}");
            }
        }
    }

    #[cfg(not(target_os = "macos"))]
    #[test]
    fn the_names_of_the_app_have_pictures() {
        let _guard = exclusive();
        reset();
        for name in [
            "lock.fill", "star.fill", "sparkles", "xmark", "chevron.down", "chevron.right", "chevron.left", "chevron.up", "lock.shield.fill", "magnifyingglass", "plus", "square.and.pencil",
            "eye.slash.fill", "arrow.clockwise", "checkmark.circle.fill", "music.note", "paperplane.fill", "play.fill", "stop.fill", "bell", "exclamationmark.triangle.fill", "folder.fill",
            "hammer.fill", "pencil", "puzzlepiece.extension", "bell.slash.fill", "cube.transparent", "ellipsis", "eye.slash", "pause.fill", "pin.fill", "speaker.slash.fill",
            "speaker.wave.2.fill", "trash", "bolt", "bubble.left", "info.circle", "phone", "qrcode", "doc.fill", "key.fill", "heart.fill", "sidebar.left", "sun.max", "moon",
        ] {
            let image = symbol(name, 15., 600., 2.);
            assert!(image.id > 0 && image.w > 1. && image.h > 1. && image.w < 40. && image.h < 40., "{name}");
            assert!(covered(image.id) > 0, "{name}");
        }
        reset();
    }

    #[cfg(not(target_os = "macos"))]
    #[test]
    fn heavier_weights_cover_more_and_lighter_ones_less() {
        let _guard = exclusive();
        reset();
        let by = |name: &str, weight: f32| covered(symbol(name, 40., weight, 2.).id);
        assert!(by("lock", 300.) < by("lock", 400.) && by("lock", 400.) < by("lock", 700.));
        assert!(by("lock.fill", 400.) < by("lock.fill", 700.) && by("lock.fill", 700.) < by("lock.fill", 900.));
        assert_eq!(by("lock", 400.), by("lock", 500.));
        assert_eq!(by("lock", 100.), by("lock", 300.));
        reset();
    }

    #[cfg(not(target_os = "macos"))]
    #[test]
    fn a_name_without_a_picture_stays_without() {
        let _guard = exclusive();
        reset();
        for name in ["", "Lock.fill", "lock.fill.fill", "chevron.right.fill", "xmark.octagon.fill", "loom.no.such.symbol", "icon.chatActions"] {
            assert_eq!(symbol(name, 20., 400., 1.).id, 0, "{name}");
        }
        reset();
    }
}
