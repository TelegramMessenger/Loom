use super::{Error, TableRange, resources::Row};
use loom_render::{
    Frame,
    inline::Band,
    page_text::{TextBackground, TextOutput},
};

pub(super) struct Highlight {
    pub bytes: TableRange,
    pub color: u32,
    pub padding: f64,
    pub ascent: f64,
    pub descent: f64,
}

pub(super) fn paint(
    highlights: &[Highlight],
    block: u32,
    rows: &[Row],
    bands: &[Band],
    origin_x: f64,
    output: &mut TextOutput<'_>,
) -> Result<(), Error> {
    if bands.len() != rows.len() {
        return Err(Error::Index);
    }
    for highlight in highlights {
        let start = highlight.bytes.start;
        let end = start + highlight.bytes.count;
        let first = rows.partition_point(|row| row.bytes.start + row.bytes.count <= start);
        for (index, row) in rows
            .iter()
            .enumerate()
            .skip(first)
            .take_while(|(_, row)| row.bytes.start < end)
        {
            let from = start.max(row.bytes.start);
            let to = end.min(row.bytes.start + row.bytes.count);
            if from >= to {
                continue;
            }
            let extent = crate::desktop::text::loom_text_extent(block, index as u32, from, to);
            if extent.right <= extent.left {
                continue;
            }
            let [x, y] = bands[index].origin;
            let leading = if from == start { highlight.padding } else { 0. };
            let left = origin_x.max(x + f64::from(extent.left) - leading);
            let right = x + f64::from(extent.right) + f64::from(extent.gap).min(highlight.padding);
            if right <= left {
                continue;
            }
            let height = highlight.ascent + highlight.descent + 2.;
            output.background(TextBackground {
                frame: Frame {
                    x: left,
                    y: y - highlight.ascent - 1.,
                    width: right - left,
                    height,
                },
                radius: (height * 0.5).min(4.) as f32,
                color: highlight.color,
            })?;
        }
    }
    Ok(())
}
