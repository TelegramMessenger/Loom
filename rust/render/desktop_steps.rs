use super::{
    Error, Snapshot, TableRange,
    resources::{Face, Row, ShapedText, Span},
};
use loom_render::step_fills::{Label, StepFills};

pub(super) fn prepare(
    steps: &mut Vec<(u32, StepFills)>,
    blocks: &mut Vec<ShapedText>,
    snapshot: &Snapshot<'_, '_>,
) -> Result<(), Error> {
    StepFills::prepare(steps, snapshot, |text, size, weight| {
        let face = Face {
            family: ".SystemUIFont",
            size,
            weight,
            flags: 0,
            color: 255,
        };
        let metrics = face.metrics()?;
        let row = Row {
            bytes: TableRange {
                start: 0,
                count: u32::try_from(text.len()).map_err(|_| Error::Limit)?,
            },
            cut: None,
        };
        let span = Span {
            bytes: row.bytes,
            face,
            gap: 0.,
            kern: 0.,
            attachment: None,
        };
        let block = ShapedText::prepare(text, face, &[span], &[row])?;
        let line = block.measured_line(0, false)?;
        let label = Label {
            block: block.handle(),
            width: line.width.ceil(),
            height: (f64::from(metrics.ascent) + f64::from(metrics.descent)).floor(),
            ascent: f64::from(metrics.ascent).floor(),
        };
        blocks.push(block);
        Ok(label)
    })
}
