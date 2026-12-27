use super::{Command, Error, Frame, ImageDrawing, Picture, Placement, Size};
use crate::{page_images::ImageAsset, page_paint::ImageRequest};

pub fn checkbox_size(image: Size, mark: Option<Size>) -> Size {
    mark.map_or(image, |mark| Size {
        width: image.width.max(mark.width),
        height: image.height.max(mark.height),
    })
}

fn centered(frame: Frame, size: Size) -> Frame {
    Frame {
        x: frame.x + frame.width / 2. - size.width / 2.,
        y: frame.y + frame.height / 2. - size.height / 2.,
        width: size.width,
        height: size.height,
    }
}

impl ImageDrawing {
    pub(crate) fn center_checkmark(
        &self,
        request: &mut ImageRequest<'_>,
        asset: &ImageAsset,
        clipped: bool,
    ) {
        if asset.size.width > 0.
            && asset.size.height > 0.
            && matches!(request.symbol, loom_runtime::model::Value::Null)
            && (asset.tint.is_none() || request.tint_rgba.is_some())
        {
            if !clipped {
                request.shape.frame = centered(request.shape.frame, asset.size);
            }
            request.placement = Placement::Center;
        }
    }

    pub(crate) fn push_checkmark(
        &mut self,
        mut request: ImageRequest<'_>,
        asset: ImageAsset,
        opacity: f64,
        scale: f64,
    ) -> Result<(), Error> {
        self.center_checkmark(&mut request, &asset, false);
        let frame = request.shape.frame;
        request.shape.frame = centered(
            frame,
            Size {
                width: frame.width * scale,
                height: frame.height * scale,
            },
        );
        let index = u32::try_from(self.pictures.len()).map_err(|_| Error::Limit)?;
        self.commands.push(Command::Picture(index));
        self.pictures.push(Picture {
            handle: asset.handle,
            time: asset.time,
            shape: request.shape,
            image: request.shape.frame,
            tint: asset.tint,
            opacity: opacity as f32,
            grows: asset.grows,
        });
        self.list().validate()
    }
}

#[test]
fn checkbox_uses_native_size_even_when_larger_than_the_control() {
    let slot = Frame {
        x: 34.,
        y: 174.,
        width: 18.,
        height: 18.,
    };
    let image = centered(
        slot,
        Size {
            width: 20.,
            height: 21.,
        },
    );
    assert_eq!(
        [image.x, image.y, image.width, image.height],
        [33., 172.5, 20., 21.]
    );
}

#[test]
fn checkbox_keeps_the_larger_dimension_of_each_image() {
    let off = Size {
        width: 18.,
        height: 22.,
    };
    let on = Size {
        width: 22.,
        height: 20.,
    };
    let size = checkbox_size(off, Some(on));
    assert_eq!([size.width, size.height], [22., 22.]);
    assert_eq!(checkbox_size(off, None).width, 18.);
}
