use super::{Capture, Group, Held, Pictures, Shape, rect, stage};
use crate::desktop::{glass::Glass, stage::Stage};
use safer_ffi::prelude::*;
use std::collections::HashMap;
use tiny_skia::Pixmap;

const MAX_SIDE: u32 = 4096;
const MAX_PIXELS: usize = 1 << 21;
const MAX_FRAME_PIXELS: usize = 1 << 22;

struct Lens {
    plain: Glass,
    lensed: Glass,
}

struct Pending {
    start: usize,
    end: usize,
    key: Vec<u32>,
    pictures: Pictures,
    map: Option<Pixmap>,
}

#[derive(Default)]
pub(super) struct Lenses {
    pending: Option<Pending>,
    held: HashMap<Vec<u32>, Held<Lens>>,
    pixels: usize,
}

impl Lenses {
    pub(super) fn begin(&mut self) {
        self.pending = None;
        self.pixels = 0;
    }

    pub(super) fn sweep(&mut self) {
        self.held.retain(|_, held| std::mem::take(&mut held.painted));
    }
}

#[ffi_export]
pub fn loom_glass_content_begin() -> bool {
    stage(|s| {
        if s.visible_clip(None).is_none() || !matches!(s.frame.items.last().map(|item| &item.shape), Some(Shape::Glass(_))) {
            return false;
        }
        s.layers.open.push(Capture { start: s.frame.items.len(), outer: None });
        true
    })
}

fn replace(s: &mut Stage, start: usize, glass: Glass) {
    s.frame.items[start - 1].shape = Shape::Glass(glass);
    s.frame.items.truncate(start);
    s.layers.forget(start);
}

fn prepare(s: &mut Stage, start: usize, x: f32, y: f32, width: u32, height: u32) -> Option<Pending> {
    if !x.is_finite() || !y.is_finite() || !(1..=MAX_SIDE).contains(&width) || !(1..=MAX_SIDE).contains(&height) || !(s.scale > 0. && s.scale.is_finite()) {
        return None;
    }
    let pixels = width as usize * height as usize;
    if pixels > MAX_PIXELS || s.layers.lenses.pixels + pixels > MAX_FRAME_PIXELS || start >= s.frame.items.len() {
        return None;
    }
    let Shape::Glass(plain) = &s.frame.items.get(start.checked_sub(1)?)?.shape else { return None };
    let mut group = Group::gather(&s.frame.items[start..], start, &s.frame.stops, &s.layers.drawn)?;
    if group.parts.is_empty() {
        return None;
    }
    group.bounds = rect(x, y, width as f32 / s.scale, height as f32 / s.scale);
    let mut key = std::mem::take(&mut s.layers.scratch_key);
    group.write_key(&mut key, s.scale, 0., &s.layers.drawn);
    key.extend([x.to_bits(), y.to_bits(), width, height]);
    s.layers.lenses.pixels += pixels;
    if let Some(held) = s.layers.lenses.held.get_mut(&key)
        && &held.image.plain == plain
    {
        held.painted = true;
        let glass = held.image.lensed.clone();
        s.layers.put_scratch_key(key);
        replace(s, start, glass);
        return None;
    }
    let map = group.draw_sized([width, height], s.scale, &s.layers.drawn, &mut s.layers.sources, &mut s.layers.glyphs, true)?;
    Some(Pending { start, end: s.frame.items.len(), key, pictures: group.pictures(), map: Some(map) })
}

#[ffi_export]
pub fn loom_glass_content_end(x: f32, y: f32, width: u32, height: u32) -> bool {
    stage(|s| {
        let Some(&Capture { start, outer: None }) = s.layers.open.last() else { return false };
        if start == 0 || !matches!(s.frame.items.get(start - 1).map(|item| &item.shape), Some(Shape::Glass(_))) {
            return false;
        }
        s.layers.open.pop();
        s.layers.lenses.pending = prepare(s, start, x, y, width, height);
        if !s.layers.is_open() {
            s.layers.forget(start);
        }
        s.layers.lenses.pending.is_some()
    })
}

#[ffi_export]
pub fn loom_glass_content_read(mut rgba: c_slice::Mut<'_, u8>) -> bool {
    stage(|s| {
        let Some(map) = s.layers.lenses.pending.as_mut().and_then(|pending| pending.map.take()) else { return false };
        if map.data().len() != rgba.len() {
            s.layers.lenses.pending = None;
            return false;
        }
        rgba.copy_from_slice(map.data());
        true
    })
}

#[ffi_export]
pub fn loom_glass_content_apply(program: c_slice::Ref<'_, u8>) -> bool {
    stage(|s| {
        let Some(Pending { start, end, key, pictures, .. }) = s.layers.lenses.pending.take() else { return false };
        if s.frame.items.len() != end {
            return false;
        }
        let Some(glass) = Glass::with_content(&program) else { return false };
        let Some(Shape::Glass(plain)) = s.frame.items.get(start - 1).map(|item| &item.shape) else { return false };
        s.layers.lenses.held.insert(key, Held { image: Lens { plain: plain.clone(), lensed: glass.clone() }, pictures, painted: true });
        replace(s, start, glass);
        true
    })
}

#[cfg(all(test, feature = "capture"))]
mod tests {
    use super::*;
    use crate::desktop::{glass::loom_glass, stage::{begin, loom_quad, reset}};
    use crate::glass::tests::shift_program;

    fn frame() {
        begin(rect(0., 0., 400., 300.), 1.);
    }

    fn lens(x: f32, color: u32) -> bool {
        assert!(loom_glass(shift_program(64, x).as_slice().into()));
        assert!(loom_glass_content_begin());
        loom_quad(x + 3., 12., 20., 8., 0., 0., 0., 0., color, 0., 0);
        loom_glass_content_end(x, 10., 64, 64)
    }

    fn sweep() -> usize {
        stage(|s| {
            s.layers.sweep(|_| {});
            s.layers.lenses.held.len()
        })
    }

    #[test]
    fn two_glasses_with_the_same_children_keep_their_own_programs() {
        reset();
        frame();
        for x in [40., 120.] {
            assert!(lens(x, 0xff0000ff));
            assert!(loom_glass_content_apply(shift_program(64, x + 1.).as_slice().into()));
        }
        assert_eq!(sweep(), 2);
        frame();
        assert!(!lens(40., 0xff0000ff));
        assert!(!lens(120., 0xff0000ff));
        assert_eq!(stage(|s| s.frame.items.len()), 2);
        assert_eq!(sweep(), 2);
        frame();
        assert!(lens(40., 0x00ff00ff));
        assert_eq!(sweep(), 0);
        reset();
    }

    #[test]
    fn a_fractional_display_scale_preserves_the_exact_texture_size_and_alpha() {
        reset();
        begin(rect(0., 0., 400., 300.), 1.5);
        assert!(loom_glass(shift_program(128, 2.).as_slice().into()));
        assert!(loom_glass_content_begin());
        loom_quad(40., 20., 10., 10., 0., 0., 0., 0., 0xff000080, 0., 0);
        assert!(loom_glass_content_end(50. / 1.5, 0., 128, 128));
        let mut pixels = vec![0; 128 * 128 * 4];
        assert!(loom_glass_content_read(pixels.as_mut_slice().into()));
        let at = (35 * 128 + 15) * 4;
        assert_eq!(&pixels[at..at + 4], &[128, 0, 0, 128]);
        assert_eq!(&pixels[..4], &[0; 4]);
        reset();
    }

    #[test]
    fn a_refused_program_keeps_the_original_glass_children_and_later_items() {
        reset();
        frame();
        assert!(!loom_glass_content_begin());
        assert!(lens(20., 0xff0000ff));
        let broken = shift_program(64, 2.);
        assert!(!loom_glass_content_apply(broken[..broken.len() - 1].into()));
        assert_eq!(stage(|s| s.frame.items.len()), 2);
        assert!(lens(120., 0x00ff00ff));
        loom_quad(0., 0., 30., 30., 0., 0., 0., 0., 0x0000ffff, 0., 0);
        assert!(!loom_glass_content_apply(broken.as_slice().into()));
        assert_eq!(stage(|s| s.frame.items.len()), 5);
        assert_eq!(sweep(), 0);
        reset();
    }

    #[test]
    fn oversized_captures_leave_the_children_on_stage_and_do_not_use_the_budget() {
        reset();
        frame();
        for (w, h) in [(0, 8), (4097, 8), (u32::MAX, u32::MAX), (4096, 4096)] {
            assert!(loom_glass(shift_program(64, 2.).as_slice().into()));
            assert!(loom_glass_content_begin());
            loom_quad(20., 20., 10., 10., 0., 0., 0., 0., 0xff00ffff, 0., 0);
            assert!(!loom_glass_content_end(0., 0., w, h));
        }
        assert_eq!(stage(|s| s.frame.items.len()), 8);
        assert_eq!(stage(|s| s.layers.lenses.pixels), 0);
        assert!(!stage(|s| s.layers.is_open()));
        reset();
    }

    #[test]
    fn a_child_clipped_outside_the_glass_does_not_cancel_its_siblings() {
        use crate::desktop::stage::{loom_clip_pop, loom_clip_push};
        reset();
        frame();
        assert!(loom_glass(shift_program(64, 2.).as_slice().into()));
        assert!(loom_glass_content_begin());
        loom_quad(20., 20., 20., 10., 0., 0., 0., 0., 0xffff00ff, 0., 0);
        loom_clip_push(140., 120., 40., 40.);
        loom_quad(140., 120., 20., 10., 0., 0., 0., 0., 0x00ffffff, 0., 0);
        loom_clip_pop();
        assert!(loom_glass_content_end(0., 0., 64, 64));
        let mut pixels = vec![0; 64 * 64 * 4];
        assert!(loom_glass_content_read(pixels.as_mut_slice().into()));
        let at = (24 * 64 + 25) * 4;
        assert_eq!(&pixels[at..at + 4], &[255, 255, 0, 255]);
        reset();
    }
}
