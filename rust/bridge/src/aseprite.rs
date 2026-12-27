#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes, find, keep};
use loom_aseprite_import::{Document, Layout, Sheet, parse};
use std::sync::{Mutex, PoisonError};

const DONE: u8 = 0;
const REFUSED: u8 = 1;

fn word(out: &mut Vec<u8>, value: usize) {
    out.extend_from_slice(&(value as u32).to_le_bytes());
}

fn words(out: &mut Vec<u8>, values: &[usize]) {
    for &value in values {
        word(out, value);
    }
}

fn block(out: &mut Vec<u8>, value: &[u8]) {
    word(out, value.len());
    out.extend_from_slice(value);
}

fn document(out: &mut Vec<u8>, document: &Document<'_>) {
    words(
        out,
        &[
            document.width(),
            document.height(),
            document.depth(),
            document.transparent_index().map_or(usize::MAX, usize::from),
            usize::from(document.composites_groups()),
            document.layers().len(),
        ],
    );
    for layer in document.layers() {
        block(out, layer.name.as_bytes());
        words(
            out,
            &[
                usize::from(layer.kind),
                usize::from(layer.visible),
                usize::from(layer.opacity),
                usize::from(layer.blend),
                usize::from(layer.level),
                usize::from(layer.background),
            ],
        );
    }
    word(out, document.frames().len());
    for frame in document.frames() {
        words(out, &[usize::from(frame.duration), frame.cels.len()]);
        for cel in &frame.cels {
            words(
                out,
                &[
                    cel.layer,
                    cel.x as usize,
                    cel.y as usize,
                    usize::from(cel.opacity),
                    cel.z as usize,
                    cel.width,
                    cel.height,
                ],
            );
            match cel.linked {
                Some(frame) => words(out, &[1, frame]),
                None => word(
                    out,
                    if matches!(cel.pixels, std::borrow::Cow::Owned(_)) {
                        2
                    } else {
                        0
                    },
                ),
            }
            block(out, &cel.pixels);
        }
    }
    word(out, document.tags().len());
    for tag in document.tags() {
        block(out, tag.name.as_bytes());
        words(
            out,
            &[
                tag.from,
                tag.to,
                usize::from(tag.direction),
                usize::from(tag.repeats),
            ],
        );
    }
    word(out, document.slices().len());
    let mut previous: Option<&str> = None;
    for slice in document.slices() {
        let is_new = previous.is_none_or(|name| !std::ptr::eq(name, slice.name));
        word(out, usize::from(is_new));
        if is_new {
            block(out, slice.name.as_bytes());
            previous = Some(slice.name);
        }
        word(out, slice.frame as usize);
        for value in slice.rect {
            word(out, value as usize);
        }
        match slice.patch {
            Some(patch) => {
                word(out, 1);
                for value in patch {
                    word(out, value as usize);
                }
            }
            None => word(out, 0),
        }
        match slice.pivot {
            Some(pivot) => {
                word(out, 1);
                for value in pivot {
                    word(out, value as usize);
                }
            }
            None => word(out, 0),
        }
    }
    word(out, document.palette().len());
    for &color in document.palette() {
        word(out, color as usize);
    }
}

struct Frames(Vec<Mutex<Vec<u8>>>);

fn frames(source: &[u8]) -> Result<Frames, String> {
    let document = parse(source)?;
    let mut frames = Vec::new();
    document.compose_frames(|_, canvas| {
        let mut pixels = vec![0; canvas.len() * 4];
        for (pixel, color) in pixels.as_chunks_mut::<4>().0.iter_mut().zip(canvas) {
            *pixel = color.to_be_bytes();
        }
        frames.push(Mutex::new(pixels));
    })?;
    Ok(Frames(frames))
}

fn refusal(message: &str) -> Vec<u8> {
    [&[REFUSED][..], message.as_bytes()].concat()
}

fn take_frame(frames: &Frames, index: usize, pixels: &mut [u8]) -> Option<()> {
    let mut held = frames
        .0
        .get(index)?
        .lock()
        .unwrap_or_else(PoisonError::into_inner);
    if held.len() != pixels.len() {
        return None;
    }
    pixels.copy_from_slice(&std::mem::take(&mut *held));
    Some(())
}

fn sheet(out: &mut Vec<u8>, sheet: &Sheet) {
    words(
        out,
        &[
            sheet.width,
            sheet.height,
            sheet.frame_width,
            sheet.frame_height,
            sheet.columns,
            sheet.margin as usize,
            sheet.spacing as usize,
            sheet.palette.len(),
        ],
    );
    for &color in &sheet.palette {
        word(out, color as usize);
    }
    block(out, &sheet.indices);
    word(out, sheet.clips.len());
    for clip in &sheet.clips {
        block(out, clip.name.as_bytes());
        words(
            out,
            &[
                clip.fps.to_bits() as usize,
                usize::from(clip.looping),
                clip.frames.len(),
            ],
        );
        for &frame in &clip.frames {
            word(out, frame as usize);
        }
        word(out, clip.holds.len());
        for hold in &clip.holds {
            out.extend_from_slice(&hold.to_bits().to_le_bytes());
        }
    }
}

fn answer(
    source: &[u8],
    work: impl FnOnce(&mut Vec<u8>, &Document<'_>) -> Result<(), String>,
) -> Vec<u8> {
    let mut out = vec![DONE];
    if let Err(message) = parse(source).and_then(|parsed| work(&mut out, &parsed)) {
        out = refusal(&message);
    }
    out
}

fn layout_of(numbers: &[u64]) -> Option<Layout> {
    let &[columns, margin, spacing, frame_width, frame_height] = numbers else {
        return None;
    };
    let size = |value: u64| usize::try_from(value).unwrap_or(usize::MAX);
    Some(Layout {
        columns: (columns != u64::MAX).then(|| size(columns)),
        margin: margin as i64 as isize,
        spacing: spacing as i64 as isize,
        frame_width: Some(size(frame_width)),
        frame_height: Some(size(frame_height)),
    })
}

pub(crate) fn read(source: Option<&[u8]>) -> LoomBridgeAnswer {
    bytes(|| {
        Some(answer(source.unwrap_or_default(), |out, parsed| {
            document(out, parsed);
            Ok(())
        }))
    })
}

pub(crate) fn compose(source: Option<&[u8]>) -> LoomBridgeAnswer {
    match frames(source.unwrap_or_default()) {
        Ok(composed) => keep(|_| 0, || Some(composed)),
        Err(message) => bytes(|| Some(refusal(&message))),
    }
}

pub(crate) fn frame(id: u64, index: usize, pixels: Option<&mut [u8]>) -> bool {
    pixels
        .and_then(|pixels| take_frame(&*find::<Frames>(id)?, index, pixels))
        .is_some()
}

pub(crate) fn pack(source: Option<&[u8]>, numbers: Option<&[u64]>) -> LoomBridgeAnswer {
    bytes(|| {
        let layout = layout_of(numbers?)?;
        Some(answer(source.unwrap_or_default(), |out, parsed| {
            sheet(out, &parsed.make_sprite_sheet("", layout)?);
            Ok(())
        }))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn file() -> Vec<u8> {
        let mut frame = vec![0; 16];
        frame[0..4].copy_from_slice(&16u32.to_le_bytes());
        frame[4..6].copy_from_slice(&0xf1fau16.to_le_bytes());
        let mut file = vec![0; 128];
        file[0..4].copy_from_slice(&144u32.to_le_bytes());
        for (at, value) in [(4, 0xa5e0u16), (6, 1), (8, 2), (10, 3), (12, 32)] {
            file[at..at + 2].copy_from_slice(&value.to_le_bytes());
        }
        file.extend(frame);
        file
    }

    #[test]
    fn a_file_comes_back_as_document_frames_and_sheet() {
        let file = file();
        let read = answer(&file, |out, parsed| {
            document(out, parsed);
            Ok(())
        });
        assert_eq!((read[0], &read[1..5]), (DONE, &2u32.to_le_bytes()[..]));
        let composed = frames(&file).unwrap();
        assert_eq!(composed.0.len(), 1);
        let mut pixels = [1; 24];
        assert!(take_frame(&composed, 0, &mut pixels[..20]).is_none());
        assert!(take_frame(&composed, 1, &mut pixels).is_none());
        assert!(take_frame(&composed, 0, &mut pixels).is_some());
        assert_eq!(pixels, [0; 24]);
        assert!(take_frame(&composed, 0, &mut pixels).is_none());
    }

    #[test]
    fn slices_of_one_chunk_share_its_name() {
        let (count, length) = (4096u32, u16::MAX);
        let mut data = count.to_le_bytes().to_vec();
        data.extend([0; 8]);
        data.extend(length.to_le_bytes());
        data.extend(vec![b'n'; usize::from(length)]);
        data.extend(vec![0; 20 * count as usize]);
        let mut file = file();
        file.extend((data.len() as u32 + 6).to_le_bytes());
        file.extend(0x2022u16.to_le_bytes());
        file.extend(data);
        let whole = file.len() as u32;
        file[0..4].copy_from_slice(&whole.to_le_bytes());
        file[128..132].copy_from_slice(&(whole - 128).to_le_bytes());
        file[140..144].copy_from_slice(&1u32.to_le_bytes());
        let read = answer(&file, |out, parsed| {
            assert_eq!(parsed.slices().len(), 4096);
            document(out, parsed);
            Ok(())
        });
        assert_eq!(read[0], DONE);
        assert!(read.len() < 400_000, "{}", read.len());
    }

    #[test]
    fn a_refusal_carries_its_message() {
        let out = answer(b"no", |_, _| Ok(()));
        assert_eq!(out[0], REFUSED);
        assert_eq!(&out[1..], b"aseprite file is truncated");
    }

    #[test]
    fn a_layout_has_five_numbers() {
        assert!(layout_of(&[1, 2, 3, 4]).is_none());
        let layout = layout_of(&[u64::MAX, 1, 2, 3, 4]).unwrap();
        assert_eq!(
            (layout.columns, layout.margin, layout.frame_height),
            (None, 1, Some(4))
        );
    }
}
