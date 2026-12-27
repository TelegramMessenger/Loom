use super::super::super::swap;
use super::super::{Batch, DisplayList, Stage, runtime_batch, soft::panel};
use super::{Error, NativePage, Prepared, resources::DecodedPicture};
use loom_render::{
    Kind,
    drawing::Step,
    runtime::{Display, Grid},
    scene_pictures::{AtlasCell, GlyphAtlas, PanelTexture, ShaderGlyphAtlas},
};
use loom_render::{runtime::Snapshot, scene_pictures::ScenePictures};

#[derive(Default)]
pub(super) struct DesktopScenes {
    frames: ScenePictures,
    textures: Vec<DecodedPicture>,
    uploaded: bool,
    generation: u64,
}

impl DesktopScenes {
    pub fn generation(&self) -> u64 {
        self.generation
    }

    pub fn refining(&self) -> bool {
        self.frames.refining()
    }

    pub fn prepare(
        &mut self,
        capture: bool,
        snapshot: &Snapshot<'_, '_>,
        pictures: &mut super::resources::NamedPictures,
        handles: &mut Vec<(u32, u32)>,
        missing: &mut Option<String>,
    ) -> Result<(), Error> {
        let scale = snapshot.display.surface().ok_or(Error::Surface)?.1.backing;
        self.frames.glyph_mask = Some(glyph_mask);
        self.frames.glyph_atlas = Some(glyph_atlas);
        let updated =
            self.frames
                .prepare_with_sprites(
                    snapshot,
                    scale,
                    capture,
                    |instance, backing| {
                        texture(snapshot, instance, backing, capture, missing).map(Some)
                    },
                    |name| {
                        pictures
                            .sprite(name)
                            .and_then(|(w, h, rgba)| PanelTexture::sprite(w, h, rgba).ok())
                    },
                )?;
        if !updated && self.uploaded {
            return Ok(());
        }
        self.uploaded = false;
        handles.clear();
        let images = self.frames.images();
        for (index, image) in images.iter().enumerate() {
            let [w, h] = [image.width as u32, image.height as u32];
            if let Some(texture) = self.textures.get(index) {
                texture.replace(w, h, &image.pixels)?;
            } else {
                self.textures
                    .push(DecodedPicture::rgba(w, h, &image.pixels)?);
            }
            handles.push((image.instance, self.textures[index].handle()?));
        }
        self.textures.truncate(images.len());
        self.uploaded = true;
        self.generation = self.generation.wrapping_add(1);
        Ok(())
    }
}

struct PanelStage(Stage);

impl Drop for PanelStage {
    fn drop(&mut self) {
        swap(&mut self.0);
    }
}

fn texture(
    snapshot: &Snapshot<'_, '_>,
    instance: usize,
    backing: f64,
    capture: bool,
    missing: &mut Option<String>,
) -> Result<PanelTexture, Error> {
    let grid = Grid {
        factor: 1.,
        backing,
    };
    let display = Display::panel(snapshot.layout, instance, grid).ok_or(Error::Resource)?;
    let drawing = display.drawing().ok_or(Error::Resource)?;
    if drawing.commands.iter().any(|cmd| {
        matches!(
            cmd.step,
            Step::Control {
                kind: Kind::Scene3D,
                ..
            }
        )
    }) {
        return Err(Error::Resource);
    }
    let (size, _) = display.surface().ok_or(Error::Surface)?;
    let inner = Snapshot {
        display: &display,
        ..*snapshot
    };
    let mut page = NativePage::default();
    page.prepare_resources(&inner, capture)
        .map_err(|(name, error)| {
            *missing = Some(name);
            error
        })?;
    if page.guarded {
        return Err(Error::Resource);
    }
    let prepared = page.resources.scene(&inner, Prepared::default());
    let mut stage = PanelStage(Stage::default());
    swap(&mut stage.0);
    panel::loom_panel_begin(size.width as f32, size.height as f32);
    let mut batch = Batch::new(DisplayList::default(), false);
    runtime_batch::submit(prepared.frame(), &mut batch, None)?;
    let (width, height, pixels) = panel::finish_texture(backing as f32).ok_or(Error::Resource)?;
    PanelTexture::new(width, height, pixels).map_err(|_| Error::Resource)
}

fn glyph_mask(c: char, [width, height]: [usize; 2], bold: bool) -> Option<Vec<u8>> {
    use crate::desktop::{glass, text};
    if !(2..=256).contains(&width)
        || !(2..=256).contains(&height)
        || c.len_utf16() != 1
        || c.is_control()
    {
        return None;
    }
    if c == ' ' {
        return Some(vec![0; width * height]);
    }
    if c.is_whitespace()
        || matches!(c, '\u{e000}'..='\u{f8ff}' | '\u{200b}'..='\u{200f}' | '\u{feff}')
    {
        return None;
    }
    let mut face = super::resources::Face {
        family: super::desktop_text::monospaced(),
        size: 10.,
        weight: if bold { 600. } else { 500. },
        flags: 0,
        color: u32::MAX,
    };
    let probe = text::batch::metrics(face);
    let clusters = text::batch::shape("M", face, 0.);
    if probe.ascent <= 0. || clusters.len() != 1 {
        return None;
    }
    let advance = (clusters[0].advance / 10.).max(0.4);
    let line = ((probe.ascent + probe.descent) / 10.).max(0.8);
    face.size = (width as f32 / advance).min(height as f32 / line).max(1.);
    let metrics = text::batch::metrics(face);
    let baseline =
        height as f32 - ((height as f32 - metrics.ascent + metrics.descent) / 2.).round();
    let mut buf = [0; 4];
    let made = glass::label_mask(
        c.encode_utf8(&mut buf),
        face.family,
        face.size,
        face.weight,
        0,
        1.,
        [0., baseline],
        true,
    );
    let (w, h) = (made.width as usize, made.height as usize);
    if !(1..=512).contains(&w) || !(1..=512).contains(&h) || !(0.0..=512.).contains(&made.advance) {
        return None;
    }
    let x = made.x as i64 + ((width as f32 - made.advance) / 2.).round() as i64;
    let y = made.y as i64;
    let (left, right) = (x.max(0), (x + w as i64).min(width as i64));
    let (top, bottom) = (y.max(0), (y + h as i64).min(height as i64));
    if left >= right || top >= bottom {
        return None;
    }
    let mut pixels = vec![0; w * h];
    if !glass::loom_label_mask_read(pixels.as_mut_slice().into()) {
        return None;
    }
    let mut cell = vec![0; width * height];
    let n = (right - left) as usize;
    for row in top..bottom {
        let start = (row - y) as usize * w + (left - x) as usize;
        let to = row as usize * width + left as usize;
        cell[to..to + n].copy_from_slice(&pixels[start..start + n]);
    }
    Some(cell)
}

struct InkMask {
    x: i32,
    y: i32,
    width: usize,
    height: usize,
    bytes: Vec<u8>,
    bounds: [f64; 4],
}

fn glyph_ink(
    glyph: &str,
    face: super::resources::Face<'_>,
    scale: f64,
    centered: bool,
) -> Option<(InkMask, f64)> {
    use crate::desktop::{glass, text};
    let clusters = text::batch::shape(glyph, face, 0.);
    if clusters.is_empty() || clusters.iter().any(|c| c.color) {
        return None;
    }
    let advance: f64 = clusters.iter().map(|c| f64::from(c.advance)).sum();
    let start = if centered { (-advance / 2.) as f32 } else { 0. };
    let made = glass::label_mask(
        glyph,
        face.family,
        face.size,
        face.weight,
        face.flags,
        scale as f32,
        [start, 0.],
        true,
    );
    let (w, h) = (made.width as usize, made.height as usize);
    if w == 0 || h == 0 {
        return None;
    }
    let mut bytes = vec![0; w * h];
    if !glass::loom_label_mask_read(bytes.as_mut_slice().into()) {
        return None;
    }
    let edge = glass::label_mask(
        glyph,
        face.family,
        face.size,
        face.weight,
        face.flags,
        8.,
        [start, 0.],
        true,
    );
    if edge.width == 0 || edge.height == 0 {
        return None;
    }
    Some((
        InkMask {
            x: made.x,
            y: made.y,
            width: w,
            height: h,
            bytes,
            bounds: [
                f64::from(edge.x) / 8.,
                f64::from(edge.y) / 8.,
                f64::from(edge.width) / 8.,
                f64::from(edge.height) / 8.,
            ],
        },
        advance,
    ))
}

fn atlas_grid(count: usize, width: usize, height: usize) -> Option<(usize, usize)> {
    const LIMIT: usize = 2048;
    const PIXELS: usize = 1_048_576;
    if count == 0 || width == 0 || width > LIMIT || height == 0 || height > LIMIT {
        return None;
    }
    let columns = count.min(LIMIT / width).min(16);
    let rows = 1 + (count - 1) / columns;
    let total_w = columns.checked_mul(width)?;
    let total_h = rows.checked_mul(height)?;
    if total_w > LIMIT || total_h > LIMIT || total_w.checked_mul(total_h)? > PIXELS {
        return None;
    }
    Some((columns, rows))
}

fn blit_ink(
    alpha: &mut [u8],
    atlas_width: usize,
    cell: [usize; 4],
    origin: [f64; 2],
    ink: &InkMask,
) {
    let x = ink.x + origin[0].round() as i32;
    let y = ink.y + origin[1].round() as i32;
    let cw = cell[2] as i32;
    let ch = cell[3] as i32;
    for row in 0..ink.height {
        let dy = y + row as i32;
        if dy < 0 || dy >= ch {
            continue;
        }
        for col in 0..ink.width {
            let dx = x + col as i32;
            if dx < 0 || dx >= cw {
                continue;
            }
            let dst = (cell[1] + dy as usize) * atlas_width + cell[0] + dx as usize;
            alpha[dst] = ink.bytes[row * ink.width + col];
        }
    }
}

fn glyph_atlas(spec: &ShaderGlyphAtlas, raw_scale: f64) -> Option<GlyphAtlas> {
    use crate::desktop::text;
    use std::{collections::HashMap, sync::Arc};
    if spec.glyphs.is_empty() || !raw_scale.is_finite() {
        return None;
    }
    let scale = raw_scale.clamp(1., 4.);
    let (base_size, base_weight) = spec
        .style
        .as_deref()
        .and_then(super::desktop_text::style)
        .unwrap_or((13., 400.));
    let family = match spec.design.as_deref() {
        Some("rounded") if cfg!(target_os = "macos") => ".AppleSystemUIFontRounded",
        Some("serif") if cfg!(target_os = "macos") => ".AppleSystemUIFontSerif",
        Some("serif") if cfg!(target_os = "windows") => "Georgia",
        Some("serif") => "DejaVu Serif",
        Some("monospaced") => super::desktop_text::monospaced(),
        _ => ".SystemUIFont",
    };
    let mut flags = if spec.digits { 8 } else { 0 };
    if !spec.features.is_empty() {
        let tags: Vec<&str> = spec.features.iter().map(|s| &**s).collect();
        flags |= text::batch::feature_set(&tags) << 16;
    }
    let face = super::resources::Face {
        family,
        size: spec.size.unwrap_or(base_size).clamp(1., 200.),
        weight: spec
            .weight
            .as_deref()
            .map_or(base_weight, |w| super::desktop_text::weight(w).unwrap_or(400.)),
        flags,
        color: u32::MAX,
    };
    if spec.outline {
        struct Outline {
            glyph: Arc<str>,
            ink: InkMask,
            rect: [f64; 4],
            width: usize,
            height: usize,
        }
        let mut outlines = Vec::with_capacity(spec.glyphs.len());
        let (mut max_w, mut max_h) = (1usize, 1usize);
        for glyph in spec.glyphs.iter() {
            let Some((ink, _)) = glyph_ink(glyph, face, scale, true) else {
                continue;
            };
            let b = ink.bounds;
            let (ix, iy, iw, ih) = (
                b[0] - 2. / scale,
                b[1] - 2. / scale,
                b[2] + 4. / scale,
                b[3] + 4. / scale,
            );
            let rect = [
                (ix * scale).floor() / scale,
                (iy * scale).floor() / scale,
                (iw * scale + 1.).ceil() / scale,
                (ih * scale + 1.).ceil() / scale,
            ];
            let mid_x = (rect[0] + rect[2] / 2.) as f32;
            let mid_y = (rect[1] + rect[3] / 2.) as f32;
            if !mid_x.is_finite() || !mid_y.is_finite() {
                continue;
            }
            let w = ((rect[2] * scale).round() as usize).max(1);
            let h = ((rect[3] * scale).round() as usize).max(1);
            max_w = max_w.max(w);
            max_h = max_h.max(h);
            outlines.push(Outline {
                glyph: glyph.clone(),
                ink,
                rect,
                width: w,
                height: h,
            });
        }
        if outlines.is_empty() || max_w > 2046 || max_h > 2046 {
            return None;
        }
        let (cw, ch) = (max_w + 2, max_h + 2);
        let (columns, rows) = atlas_grid(outlines.len(), cw, ch)?;
        let (pixel_w, pixel_h) = (columns * cw, rows * ch);
        let mut alpha = vec![0_u8; pixel_w * pixel_h];
        let mut by_glyph = HashMap::with_capacity(outlines.len());
        let mut ordered = Vec::with_capacity(outlines.len());
        let (wf, hf) = (pixel_w as f32, pixel_h as f32);
        for (i, item) in outlines.iter().enumerate() {
            let cx = (i % columns) * cw;
            let cy = (i / columns) * ch;
            blit_ink(
                &mut alpha,
                pixel_w,
                [cx, cy, cw, ch],
                [1. - item.rect[0] * scale, 1. - item.rect[1] * scale],
                &item.ink,
            );
            let cell = AtlasCell {
                uv: [
                    (cx + 1) as f32 / wf,
                    (cy + 1) as f32 / hf,
                    item.width as f32 / wf,
                    item.height as f32 / hf,
                ],
                size: [item.rect[2] as f32, item.rect[3] as f32],
                offset: [
                    (item.rect[0] + item.rect[2] / 2.) as f32,
                    (item.rect[1] + item.rect[3] / 2.) as f32,
                ],
            };
            by_glyph.insert(item.glyph.clone(), cell.clone());
            ordered.push(cell);
        }
        return Some(GlyphAtlas {
            width: pixel_w,
            height: pixel_h,
            alpha: alpha.into(),
            by_glyph,
            ordered,
        });
    }
    let metrics = text::batch::metrics(face);
    let (ascent, descent) = (f64::from(metrics.ascent), f64::from(metrics.descent));
    if !ascent.is_finite() || !descent.is_finite() {
        return None;
    }
    let (mut min_x, mut max_x, mut min_y, mut max_y) = (0.0_f64, 0.0_f64, 0.0_f64, 0.0_f64);
    let mut lines = Vec::with_capacity(spec.glyphs.len());
    for glyph in spec.glyphs.iter() {
        let got = glyph_ink(glyph, face, scale, false);
        let advance = match &got {
            Some((_, adv)) => *adv,
            None => text::batch::shape(glyph, face, 0.)
                .iter()
                .map(|c| f64::from(c.advance))
                .sum(),
        };
        if !advance.is_finite() {
            return None;
        }
        let ink = got.map(|(m, _)| m);
        if let Some(ref m) = ink {
            let b = m.bounds;
            min_x = min_x.min(b[0]);
            max_x = max_x.max(advance).max(b[0] + b[2]);
            min_y = min_y.min(-descent).min(-(b[1] + b[3]));
            max_y = max_y.max(ascent).max(-b[1]);
        } else {
            min_x = min_x.min(0.);
            max_x = max_x.max(advance);
            min_y = min_y.min(-descent);
            max_y = max_y.max(ascent);
        }
        lines.push(ink);
    }
    let left = ((-min_x + 1.) * scale).ceil() as usize;
    let top = ((max_y + 1.) * scale).ceil() as usize;
    let right = ((max_x + 1.) * scale).ceil() as usize;
    let bottom = ((-min_y + 1.) * scale).ceil() as usize;
    if left.max(right).max(top).max(bottom) > 2048 {
        return None;
    }
    let (cw, ch) = (left + right, top + bottom);
    let (columns, rows) = atlas_grid(spec.glyphs.len(), cw, ch)?;
    let (pixel_w, pixel_h) = (columns * cw, rows * ch);
    let mut alpha = vec![0_u8; pixel_w * pixel_h];
    for (i, ink) in lines.iter().enumerate() {
        if let Some(ink) = ink {
            blit_ink(
                &mut alpha,
                pixel_w,
                [(i % columns) * cw, (i / columns) * ch, cw, ch],
                [left as f64, top as f64],
                ink,
            );
        }
    }
    let (wf, hf) = (pixel_w as f32, pixel_h as f32);
    let size = [cw as f32 / scale as f32, ch as f32 / scale as f32];
    let offset = [
        size[0] / 2. - left as f32 / scale as f32,
        size[1] / 2. - top as f32 / scale as f32,
    ];
    let mut by_glyph = HashMap::with_capacity(spec.glyphs.len());
    let mut ordered = Vec::with_capacity(spec.glyphs.len());
    for (i, glyph) in spec.glyphs.iter().enumerate() {
        let cx = (i % columns) * cw;
        let cy = (i / columns) * ch;
        let cell = AtlasCell {
            uv: [cx as f32 / wf, cy as f32 / hf, cw as f32 / wf, ch as f32 / hf],
            size,
            offset,
        };
        by_glyph.insert(glyph.clone(), cell.clone());
        ordered.push(cell);
    }
    Some(GlyphAtlas {
        width: pixel_w,
        height: pixel_h,
        alpha: alpha.into(),
        by_glyph,
        ordered,
    })
}
