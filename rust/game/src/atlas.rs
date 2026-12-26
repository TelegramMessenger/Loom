#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Frame {
    pub x: i64,
    pub y: i64,
    pub width: i64,
    pub height: i64,
}

pub(crate) fn frame(index: i64, columns: i64, size: [i64; 2], margin: i64, spacing: i64) -> Option<Frame> {
    let [width, height] = size;
    if index < 0 || columns <= 0 || width <= 0 || height <= 0 || margin < 0 || spacing < 0 {
        return None;
    }
    let offset = |index: i64, size: i64| {
        let start = index.checked_mul(size.checked_add(spacing)?)?.checked_add(margin)?;
        start.checked_add(size).map(|_| start)
    };
    Some(Frame { x: offset(index % columns, width)?, y: offset(index / columns, height)?, width, height })
}
