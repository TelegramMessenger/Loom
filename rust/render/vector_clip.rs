use super::{Affine, TextClip, host, placement};

pub(super) fn push(frame: loom_render::Frame, exact: Option<Affine>) -> Option<TextClip> {
    let t = exact.unwrap_or(Affine::IDENTITY);
    if !t.straight() {
        return None;
    }
    let [x, y, width, height] = placement(t.bounds(frame));
    host::loom_clip_push(x, y, width, height);
    Some(TextClip)
}
