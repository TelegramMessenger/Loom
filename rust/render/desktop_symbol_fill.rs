use super::{Error, HostPicture, ImageRequest, NamedPictures, Snapshot, symbol};
use loom_render::{
    Frame,
    geometry::Affine,
    list::BoxShape,
    page_font::{PageFont, weight},
    placement::Placement,
    runtime::Size,
};
use safer_ffi::prelude::*;

impl NamedPictures {
    pub(super) fn symbol_fill(
        &mut self,
        request: &mut ImageRequest<'_>,
        name: char_p::Ref<'_>,
        scale: f64,
        element: Option<(&Snapshot<'_, '_>, u32)>,
    ) -> Result<HostPicture, Error> {
        if request.name.len() > 128
            || !request
                .name
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'.')
        {
            return Ok(HostPicture::default());
        }
        if !scale.is_finite() || scale <= 0. {
            return Err(Error::Geometry);
        }
        let frame = request.shape.frame;
        let mut size = 0.;
        let mut font_weight = None;
        if let Some((page, index)) = element {
            if let Some(style) =
                loom_render::page_font::symbol(page.session.values(), request.symbol)
            {
                (size, font_weight) = style;
            }
            if font_weight.is_none() {
                font_weight = PageFont::read(page.session, index)?.weight.and_then(weight);
            }
        }
        let fills = size > 0.
            && !request.mode.is_empty()
            && !matches!(request.placement, Placement::Slice(_));
        let points = if size > 0. {
            size
        } else {
            frame.width.min(frame.height) * 0.8
        };
        let made = symbol::loom_image_symbol(
            name,
            ((points * 2.).round() / 2.).max(1.) as f32,
            font_weight.unwrap_or(400.),
            scale as f32,
            fills,
        );
        if made.id == 0 {
            return Ok(HostPicture::default());
        }
        self.symbols.push(made.id);
        let (w, h) = (f64::from(made.w), f64::from(made.h));
        let width = (w * scale).ceil() / scale;
        let height = (h * scale).ceil() / scale;
        if fills && !request.placement.clips() {
            let mut picture = frame;
            request.placement.parts(
                Size { width, height },
                frame,
                Affine::IDENTITY,
                scale,
                None,
                |_, pixels| picture = pixels,
            )?;
            request.placement = Placement::Stretch;
            request.shape = BoxShape {
                frame: picture,
                ..Default::default()
            };
        } else if !fills && w > 0. && h > 0. {
            let fit = (frame.width / w.max(1.)).min(frame.height / h.max(1.));
            let factor = if size > 0. { fit.min(1.) } else { fit };
            let k = (w * factor) / w;
            let place = Frame {
                x: frame.x + (frame.width - w * factor) / 2.,
                y: frame.y + (frame.height - h * factor) / 2. + h * factor - height * k,
                width: width * k,
                height: height * k,
            };
            request.placement = Placement::Stretch;
            request.shape = BoxShape {
                frame: place,
                ..Default::default()
            };
        }
        Ok(HostPicture {
            id: made.id,
            width,
            height,
            template: true,
            ..Default::default()
        })
    }
}
