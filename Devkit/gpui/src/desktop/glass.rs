use super::{stage, text};
use gpui::{
    BackdropEffect, Font, FontWeight, Hsla, RenderGlyphParams, SUBPIXEL_VARIANTS_X, SharedString,
    TextRun, WindowTextSystem, black, font, point, px, white,
};
use safer_ffi::prelude::*;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

const MAX_LABEL: usize = 1 << 10;
const MAX_MASK_SIDE: i64 = 4096;

pub struct Glass {
    program: Box<[u8]>,
    pub effect: Rc<BackdropEffect>,
}

impl PartialEq for Glass {
    fn eq(&self, other: &Self) -> bool {
        self.program == other.program
    }
}

#[ffi_export]
pub fn loom_glass(program: c_slice::Ref<'_, u8>) -> bool {
    let Some(effect) = crate::glass::decode(&program) else {
        eprintln!("Loom glass: rejected a program of {} bytes", program.len());
        return false;
    };
    stage::glass(Glass {
        program: program.to_vec().into_boxed_slice(),
        effect: Rc::new(effect),
    });
    true
}

thread_local! {
    static WINDOW_EFFECTS: Cell<Option<bool>> = const { Cell::new(None) };
}

pub fn set_window_effects(supported: bool) {
    WINDOW_EFFECTS.set(Some(supported));
}

#[ffi_export]
pub fn loom_glass_supported() -> bool {
    WINDOW_EFFECTS
        .get()
        .unwrap_or(cfg!(not(target_os = "windows")))
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default, Debug, PartialEq)]
pub struct LoomLabelMask {
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
    pub advance: f32,
}

struct Glyph {
    origin: [i64; 2],
    size: [i64; 2],
    coverage: Vec<u8>,
}

struct Label<'a> {
    text: &'a str,
    face: Font,
    size: f32,
    scale: f32,
    origin: [f32; 2],
    light: bool,
}

fn compose(glyphs: &[Glyph]) -> Option<([i64; 2], [i64; 2], Vec<u8>)> {
    let low = [0, 1].map(|axis| glyphs.iter().map(|glyph| glyph.origin[axis]).min());
    let high = [0, 1].map(|axis| {
        glyphs
            .iter()
            .map(|glyph| glyph.origin[axis] + glyph.size[axis])
            .max()
    });
    let low = [low[0]?, low[1]?];
    let extent = [high[0]? - low[0], high[1]? - low[1]];
    if extent.iter().any(|side| *side > MAX_MASK_SIDE) {
        return None;
    }
    let [width, height] = extent;
    let mut mask = vec![0u8; (width * height) as usize];
    for glyph in glyphs {
        for (row, source) in glyph
            .coverage
            .chunks_exact(glyph.size[0] as usize)
            .enumerate()
        {
            let start = ((glyph.origin[1] - low[1] + row as i64) * width + glyph.origin[0] - low[0])
                as usize;
            for (under, &over) in mask[start..].iter_mut().zip(source) {
                let [a, b] = [u32::from(over), u32::from(*under)];
                *under = (a + (b * (255 - a) + 127) / 255) as u8;
            }
        }
    }
    Some((low, extent, mask))
}

fn rasterize(system: &WindowTextSystem, label: Label) -> (LoomLabelMask, Vec<u8>) {
    let line = label.text.replace(['\n', '\r'], " ");
    let color: Hsla = if label.light { white() } else { black() };
    let run = TextRun {
        len: line.len(),
        font: label.face,
        color,
        background_color: None,
        underline: None,
        strikethrough: None,
    };
    let shaped = system.shape_line(SharedString::from(line), px(label.size), &[run], None);
    let advance = f32::from(shaped.width);
    let variants = f32::from(SUBPIXEL_VARIANTS_X);
    let mut glyphs = Vec::new();
    for run in &shaped.runs {
        for glyph in run.glyphs.iter() {
            let x = ((label.origin[0] + f32::from(glyph.position.x)) * label.scale * variants)
                .round()
                / variants;
            let y = ((label.origin[1] + f32::from(glyph.position.y)) * label.scale).round();
            let params = RenderGlyphParams {
                font_id: run.font_id,
                glyph_id: glyph.id,
                font_size: shaped.font_size,
                subpixel_variant: point(((x - x.floor()) * variants) as u8, 0),
                scale_factor: label.scale,
                is_emoji: false,
                subpixel_rendering: false,
                dilation: 0,
            };
            let Ok((bounds, coverage)) = system.glyph_coverage(&params, color) else {
                continue;
            };
            let size = [bounds.size.width.0, bounds.size.height.0].map(i64::from);
            if size[0] > 0 && size[1] > 0 && coverage.len() as i64 == size[0] * size[1] {
                glyphs.push(Glyph {
                    origin: [
                        x.floor() as i64 + i64::from(bounds.origin.x.0),
                        y as i64 + i64::from(bounds.origin.y.0),
                    ],
                    size,
                    coverage,
                });
            }
        }
    }
    let mut mask = LoomLabelMask {
        advance,
        ..Default::default()
    };
    let Some((low, extent, pixels)) = compose(&glyphs) else {
        return (mask, Vec::new());
    };
    mask.x = low[0] as i32;
    mask.y = low[1] as i32;
    mask.width = extent[0] as u32;
    mask.height = extent[1] as u32;
    (mask, pixels)
}

thread_local! {
    static MASK: RefCell<Vec<u8>> = RefCell::default();
}

pub fn reset() {
    MASK.set(Vec::new());
    crate::glass::reset();
}

#[ffi_export]
pub fn loom_label_mask(
    text: char_p::Ref<'_>,
    family: char_p::Ref<'_>,
    size: f32,
    weight: f32,
    scale: f32,
    x: f32,
    y: f32,
    light: bool,
) -> LoomLabelMask {
    let text = text.to_str();
    let (mask, pixels) = match text::system() {
        Some(system) if text.len() <= MAX_LABEL && !text.is_empty() => {
            let mut face = font(SharedString::from(family.to_str().to_owned()));
            face.weight = FontWeight(text::finite(weight).clamp(100., 900.));
            let label = Label {
                text,
                face,
                size: text::finite(size).clamp(1., 400.),
                scale: text::finite(scale).clamp(0.5, 8.),
                origin: [text::finite(x), text::finite(y)],
                light,
            };
            rasterize(&system, label)
        }
        _ => Default::default(),
    };
    MASK.set(pixels);
    mask
}

#[ffi_export]
pub fn loom_label_mask_read(mut pixels: c_slice::Mut<'_, u8>) -> bool {
    MASK.with_borrow(|mask| {
        let fits = !mask.is_empty() && mask.len() == pixels.len();
        if fits {
            pixels.copy_from_slice(mask);
        }
        fits
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn glyph(origin: [i64; 2], coverage: u8) -> Glyph {
        Glyph {
            origin,
            size: [2, 1],
            coverage: vec![coverage; 2],
        }
    }

    #[test]
    fn overlapping_glyphs_add_their_coverage() {
        let (low, extent, mask) = compose(&[glyph([-1, 3], 128), glyph([0, 3], 128)]).unwrap();
        assert_eq!((low, extent), ([-1, 3], [3, 1]));
        assert_eq!(mask, [128, 192, 128]);
        assert!(compose(&[]).is_none());
        assert!(compose(&[glyph([0, 0], 1), glyph([100_000, 0], 1)]).is_none());
    }

    #[test]
    fn a_window_without_effects_answers_that_glass_is_unsupported() {
        assert_eq!(loom_glass_supported(), cfg!(not(target_os = "windows")));
        set_window_effects(false);
        assert!(!loom_glass_supported());
        set_window_effects(true);
        assert!(loom_glass_supported());
    }

    #[test]
    fn the_last_surface_releases_glass_images_and_label_pixels() {
        use crate::desktop::surface;
        let _guard = crate::desktop::media::tests::exclusive();
        surface::opened();
        surface::opened();
        let image = Rc::downgrade(&crate::glass::tests::cached_image());
        MASK.set(vec![7, 9]);
        let mut pixels = [0; 2];
        surface::closed();
        assert!(image.upgrade().is_some());
        assert!(loom_label_mask_read((&mut pixels[..]).into()));
        surface::closed();
        assert!(image.upgrade().is_none());
        assert!(!loom_label_mask_read((&mut pixels[..]).into()));
    }

    #[test]
    fn mask_is_read_only_into_a_buffer_of_its_size() {
        MASK.set(vec![7, 9]);
        let mut small = [0u8; 1];
        assert!(!loom_label_mask_read((&mut small[..]).into()));
        let mut exact = [0u8; 2];
        assert!(loom_label_mask_read((&mut exact[..]).into()));
        assert_eq!(exact, [7, 9]);
    }
}

#[cfg(all(test, feature = "capture"))]
mod capture_tests {
    use super::*;
    use std::ffi::CString;

    thread_local! {
        static LABEL: RefCell<(LoomLabelMask, Vec<u8>)> = RefCell::default();
        static ACCEPTED: RefCell<Vec<bool>> = RefCell::default();
    }

    extern "C" fn frame(_: f32, _: f32, scale: f32, _: f64) {
        stage::loom_quad(0., 0., 32., 64., 0., 0., 0., 0., 0xff0000ff, 0., 0);
        stage::loom_quad(32., 0., 32., 64., 0., 0., 0., 0., 0x0000ffff, 0., 0);
        stage::loom_clip_push(0., 0., 64., 32.);
        let program = crate::glass::tests::shift_program((64. * scale) as u32, 16. * scale);
        let accepted =
            [&program[..], &program[..program.len() - 1]].map(|bytes| loom_glass(bytes.into()));
        ACCEPTED.set(accepted.to_vec());
        stage::loom_clip_pop();
        stage::loom_quad(4., 4., 8., 8., 0., 0., 0., 0., 0x00ff00ff, 0., 0);
        let mask = loom_label_mask(
            c"Glass".into(),
            c"IBM Plex Sans".into(),
            13.,
            500.,
            scale,
            10.,
            40.,
            false,
        );
        let mut pixels = vec![0u8; (mask.width * mask.height) as usize];
        if !pixels.is_empty() {
            assert!(loom_label_mask_read((&mut pixels[..]).into()));
        }
        LABEL.set((mask, pixels));
    }
    extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
    extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
    extern "C" fn key(_: u32, _: u32, _: u32) {}
    extern "C" fn step(_: u32) -> bool {
        false
    }

    #[test]
    fn a_shot_shows_glass_inside_its_clip_and_below_later_quads() {
        let _guard = crate::desktop::media::tests::exclusive();
        let path = std::env::temp_dir().join(format!("loom-glass-{}.png", std::process::id()));
        let target = CString::new(path.to_str().unwrap()).unwrap();
        let drawn = crate::desktop::window::loom_host_capture(
            target.as_c_str().into(),
            64.,
            64.,
            2.,
            frame,
            mouse,
            scroll,
            key,
            step,
        );
        assert!(drawn);
        let shot = image::open(&path).unwrap().to_rgba8();
        std::fs::remove_file(&path).unwrap();
        let pixel = |x: u32, y: u32| shot.get_pixel(x * 2, y * 2).0;
        assert_eq!(ACCEPTED.take(), [true, false]);
        assert_eq!(pixel(20, 20), [0, 0, 255, 255]);
        assert_eq!(pixel(20, 50), [255, 0, 0, 255]);
        assert_eq!(pixel(8, 8), [0, 255, 0, 255]);
        let (mask, pixels) = LABEL.take();
        assert!(
            mask.advance > 20. && mask.width > 40 && mask.height > 12,
            "{mask:?}"
        );
        assert!(
            (18..=24).contains(&mask.x) && (55..=72).contains(&mask.y),
            "{mask:?}"
        );
        assert!(pixels.contains(&255));
    }
}
