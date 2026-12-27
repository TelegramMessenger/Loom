#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, find, keep};
use loom_render::picture::PictureBitmap;

pub(crate) fn upload(
    width: usize,
    height: usize,
    stride: usize,
    data: Option<&[u8]>,
) -> LoomBridgeAnswer {
    keep(
        |bitmap: &PictureBitmap| bitmap.bgra().len(),
        || {
            let data = data?;
            let count = PictureBitmap::byte_count([width, height]).ok()?;
            let row = width * 4;
            if stride < row || height.checked_mul(stride)? != data.len() {
                return None;
            }
            let mut pixels = Vec::with_capacity(count);
            if stride == row {
                pixels.extend_from_slice(data);
            } else {
                for line in data.chunks_exact(stride) {
                    pixels.extend_from_slice(&line[..row]);
                }
            }
            PictureBitmap::from_bgra(width, height, row, pixels).ok()
        },
    )
}

#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct ClipBounds {
    pub first_column: usize,
    pub end_column: usize,
    pub first_row: usize,
    pub end_row: usize,
    pub crisp: bool,
}

pub(crate) enum Destination<'a> {
    Empty(usize, usize),
    Clipped(u64, ClipBounds, Option<&'a [f32]>),
}

pub(crate) fn draw(
    destination: Destination,
    opaque: bool,
    program: Option<&[f64]>,
    handles: Option<&[u64]>,
) -> LoomBridgeAnswer {
    keep(
        |bitmap: &PictureBitmap| bitmap.bgra().len(),
        || {
            let program = program?;
            let handles = handles?;
            with_images(handles, |images| match destination {
                Destination::Empty(w, h) => {
                    PictureBitmap::draw([w, h], opaque, program, images, None).ok()
                }
                Destination::Clipped(id, bounds, mask) => {
                    let bitmap = find::<PictureBitmap>(id)?;
                    let [w, h] = bitmap.size();
                    if bounds.end_column > w
                        || bounds.first_column > bounds.end_column
                        || bounds.end_row > h
                        || bounds.first_row > bounds.end_row
                        || mask.is_some_and(|m| m.len() != w * h)
                    {
                        return None;
                    }
                    let clip = loom_render::picture::PictureClip {
                        columns: bounds.first_column..bounds.end_column,
                        rows: bounds.first_row..bounds.end_row,
                        is_crisp: bounds.crisp,
                        mask,
                    };
                    bitmap.painted(opaque, program, images, &clip).ok()
                }
            })?
        },
    )
}

#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct Rows {
    pub width: usize,
    pub height: usize,
    pub stride: usize,
}

impl Rows {
    pub(crate) fn holds(self, length: usize) -> bool {
        PictureBitmap::byte_count([self.width, self.height]).is_ok()
            && self.stride >= self.width * 4
            && self.height.checked_mul(self.stride) == Some(length)
    }

    pub(crate) fn draw(
        self,
        opaque: bool,
        program: &[f64],
        images: &[loom_render::picture::PictureImage<'_>],
        output: &mut [u8],
    ) -> bool {
        PictureBitmap::draw_into(
            [self.width, self.height],
            self.stride,
            opaque,
            program,
            images,
            output,
        )
        .is_ok()
    }
}

pub(crate) fn with_images<T>(
    ids: &[u64],
    work: impl FnOnce(&[loom_render::picture::PictureImage<'_>]) -> T,
) -> Option<T> {
    let owners = ids
        .iter()
        .map(|&id| find::<PictureBitmap>(id))
        .collect::<Option<Vec<_>>>()?;
    let images: Vec<_> = owners.iter().map(|image| image.image()).collect();
    Some(work(&images))
}

pub fn with_decoded_picture<T>(id: u64, read: impl FnOnce(&PictureBitmap) -> T) -> Option<T> {
    let bitmap = find::<PictureBitmap>(id)?;
    Some(read(&bitmap))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shared_upload_pins_the_bitmap_for_the_duration_of_the_read() {
        let pixels = [3, 4, 5, 255];
        let handle = upload(1, 1, 4, Some(&pixels)).id;
        let read = with_decoded_picture(handle, |bitmap| {
            assert!(crate::free(handle));
            assert_eq!(bitmap.bgra(), pixels);
            bitmap.size()
        });
        assert_eq!(read, Some([1, 1]));
        assert!(with_decoded_picture(handle, |_| ()).is_none());
    }
}
