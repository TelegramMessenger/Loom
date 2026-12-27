use crate::desktop::runtime_render::resources::{Face, Span};

fn style(face: Face<'_>, gap: f32, kern: f32) -> super::Style {
    let family = face.family.split('\0').next().unwrap_or("");
    super::text_style(
        family,
        face.size,
        face.weight,
        face.flags,
        face.color,
        gap,
        kern,
    )
}

pub(in crate::desktop) fn push(text: &str, span: &Span<'_>) {
    let replaced;
    let plain = if text.contains('\0') {
        replaced = text.replace('\0', " ");
        replaced.as_str()
    } else {
        text
    };
    if let Some(width) = span.attachment {
        super::push_attachment(plain, span.face.size, width, span.gap);
    } else {
        super::push(plain, style(span.face, span.gap, span.kern));
    }
}

pub(in crate::desktop) fn base(face: Face<'_>) {
    let base = style(face, 0., 0.);
    super::STATE.with_borrow_mut(|state| state.base = Some(base));
}

pub(in crate::desktop) fn shape(
    source: &str,
    face: Face<'_>,
    kern: f32,
) -> std::rc::Rc<[super::LoomTextCluster]> {
    let plain;
    let source = if source.contains('\0') {
        plain = source.replace('\0', " ");
        plain.as_str()
    } else {
        source
    };
    let family = face.family.split('\0').next().unwrap_or("");
    let borrowed = super::loom_ink_begin();
    let count = super::shape_paragraph(source, family, face.size, face.weight, face.flags, kern);
    let shaped = super::STATE.with_borrow(|s| std::rc::Rc::from(&s.clusters[..count as usize]));
    if borrowed {
        super::loom_ink_end();
    }
    shaped
}

pub(in crate::desktop) fn line_clip(
    handle: u32,
    line: u32,
) -> Result<Option<std::ops::Range<f32>>, crate::desktop::runtime_render::Error> {
    use crate::desktop::runtime_render::Error;
    super::STATE.with_borrow(|state| {
        let block = state.blocks.get(&handle).ok_or(Error::Resource)?;
        match &block.source {
            super::Storage::Piece(_, passes) => passes
                .get(line as usize)
                .map(|pass| pass.clip.clone())
                .ok_or(Error::Resource),
            _ if (line as usize) < block.lines.len() => Ok(None),
            _ => Err(Error::Resource),
        }
    })
}

pub(in crate::desktop) fn has_line(handle: u32, line: u32) -> bool {
    line_clip(handle, line).is_ok()
}

#[derive(Default)]
pub(super) struct Lease {
    readers: usize,
    released: bool,
}

pub(in crate::desktop) fn release(handle: u32) {
    let _ = super::STATE.try_with(|state| {
        let mut state = state.borrow_mut();
        if let Some(held) = state.retained.get_mut(&handle) {
            held.released = true;
        } else if let Some(removed) = state.blocks.remove(&handle) {
            super::remove_source(&mut state, handle, &removed);
        }
    });
}

#[derive(Default)]
pub(in crate::desktop) struct Retained(Vec<u32>);

impl Retained {
    pub(in crate::desktop) fn replace(&mut self, handles: impl Iterator<Item = u32>) {
        let _ = super::STATE.try_with(|state| {
            let mut state = state.borrow_mut();
            let old = self.0.len();
            let mut last = None;
            for handle in handles {
                if last == Some(handle) {
                    continue;
                }
                last = Some(handle);
                state.retained.entry(handle).or_default().readers += 1;
                self.0.push(handle);
            }
            for handle in self.0.drain(..old) {
                let Some(held) = state.retained.get_mut(&handle) else {
                    continue;
                };
                held.readers -= 1;
                if held.readers == 0 {
                    let released = held.released;
                    state.retained.remove(&handle);
                    if released && let Some(block) = state.blocks.remove(&handle) {
                        super::remove_source(&mut state, handle, &block);
                    }
                }
            }
        });
    }
}

impl Drop for Retained {
    fn drop(&mut self) {
        if !self.0.is_empty() {
            self.replace(std::iter::empty());
        }
    }
}

use crate::desktop::runtime_render::{
    BoxShape, Error, Picture, TableRange,
    resources::{MeasuredLine, ShapedText},
};
use loom_render::inline::{Band, Mark, image_fragments};

impl ShapedText {
    pub fn measure_lines(&self, target: &mut Vec<MeasuredLine>) -> Result<[f64; 2], Error> {
        let block = super::block(self.handle()).ok_or(Error::Resource)?;
        target.clear();
        target.extend(block.lines.iter().map(|line| MeasuredLine {
            width: f64::from(line.width),
            right_to_left: line.segments.iter().any(|segment| segment.rtl),
        }));
        Ok([f64::from(block.ascent), f64::from(block.descent)])
    }

    pub fn inline_pictures(
        &self,
        marks: &[Mark],
        bands: &[Band],
        pictures: &mut Vec<Picture>,
    ) -> Result<TableRange, Error> {
        let block = super::block(self.handle()).ok_or(Error::Resource)?;
        if bands.len() != block.lines.len() {
            return Err(Error::Index);
        }
        let start = pictures.len();
        if start > loom_render::list::MAX_COMMANDS {
            return Err(Error::Limit);
        }
        let result = image_fragments(
            marks,
            false,
            bands.len(),
            |line| {
                let range = &block.lines[line].row.range;
                range.start as u32..range.end as u32
            },
            |fragment, mark| {
                let line = &block.lines[fragment.line];
                let bytes = fragment.bytes.start as usize..fragment.bytes.end as usize;
                if line
                    .row
                    .cut
                    .as_ref()
                    .is_some_and(|cut| cut.start <= bytes.start && bytes.end <= cut.end)
                {
                    return Ok(());
                }
                let extent = line.extent(bytes);
                let frame = bands[fragment.line].picture(
                    mark,
                    extent.left.into(),
                    extent.right.into(),
                    f64::from(block.ascent) + f64::from(block.descent),
                )?;
                if pictures.len() >= loom_render::list::MAX_COMMANDS {
                    return Err(Error::Limit);
                }
                let picture = Picture {
                    handle: fragment.image,
                    time: 0.,
                    image: frame,
                    shape: BoxShape {
                        frame,
                        ..Default::default()
                    },
                    tint: mark.tint,
                    opacity: mark.shown as f32,
                    grows: 1.,
                };
                if !picture.valid() {
                    return Err(Error::Geometry);
                }
                pictures.push(picture);
                Ok(())
            },
        );
        if let Err(error) = result {
            pictures.truncate(start);
            return Err(error);
        }
        Ok(TableRange {
            start: start as u32,
            count: (pictures.len() - start) as u32,
        })
    }
}

pub(in crate::desktop) fn breaks(source: &str, out: &mut Vec<u32>) {
    super::measure_breaks(source);
    super::STATE.with_borrow(|s| {
        out.clear();
        out.extend(s.breaks.iter().map(|v| v.1));
    });
}

pub(in crate::desktop) fn levels(source: &str, out: &mut Vec<super::LoomTextLevel>) {
    super::measure_levels(source);
    super::STATE.with_borrow(|s| out.clone_from(&s.parts));
}

pub(in crate::desktop) fn metrics(face: Face<'_>) -> super::LoomTextFace {
    let family = face.family.split('\0').next().unwrap_or("");
    let mut made = super::measure_face(family, face.size, face.weight, face.flags);
    if !cfg!(target_os = "macos") && family == ".SystemUIFont" {
        made.ascent = (f64::from(face.size) * 1950. / 2048.) as f32;
        made.descent = (f64::from(face.size) * 494. / 2048.) as f32;
    }
    made
}

pub(in crate::desktop) fn feature_set(tags: &[&str]) -> u32 {
    super::STATE.with_borrow_mut(|state| {
        for index in 0x8000..0x83ff {
            match state.features.get(&index) {
                Some(known) if known == tags => return index,
                Some(_) => continue,
                None => {
                    let features = tags.iter().map(|tag| (*tag).to_owned()).collect();
                    state.features.insert(index, features);
                    return index;
                }
            }
        }
        0
    })
}

pub(in crate::desktop) fn features(set: u16, tags: &[&str]) {
    super::STATE.with_borrow_mut(|s| {
        s.features.insert(
            u32::from(set),
            tags.iter().map(|t| (*t).to_owned()).collect(),
        )
    });
}
