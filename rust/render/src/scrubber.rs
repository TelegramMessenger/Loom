use crate::{
    list::BoxShape,
    page_paint::ImageRequest,
    placement::Placement,
    runtime::{DisplayLayer, packed},
};
use loom_runtime::{model::Value, page::Snapshot};

pub(super) fn request(
    snapshot: &Snapshot<'_, '_>,
    layer: &DisplayLayer,
) -> Option<ImageRequest<'static>> {
    let name = snapshot.display.drawing()?.scrubber_name(layer.element)?;
    let ink = snapshot.layout.paint(layer.element).foreground;
    let color = |token| packed(snapshot.layout.theme.color(ink, token), 1.);
    Some(ImageRequest {
        identity: snapshot
            .session
            .instances()
            .get(layer.instance as usize)?
            .identity,
        name: name.to_owned().into(),
        shape: BoxShape {
            frame: layer.frame,
            ..Default::default()
        },
        placement: Placement::Stretch,
        sampling: Default::default(),
        mode: "stretch".into(),
        tint_rgba: None,
        accent_rgba: color("accent"),
        current_rgba: color("text"),
        tint: Value::Null,
        symbol: Value::Null,
        grayscale: false,
        original_colors: false,
    })
}
