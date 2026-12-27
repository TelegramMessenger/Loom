use super::super::{
    Command, TextLine,
    resources::{Face, LineGrid, Row, ShapedText, Span},
};
use super::{
    Batch, BoxShape, Canvas, DisplayList, Error, Frame, Painter, TableRange, fill, list, packed,
    stage,
};
use loom_render::runtime::Size;

struct Label {
    block: ShapedText,
    size: Size,
    baseline: f64,
}

impl Label {
    fn new(text: &str, size: f32) -> Result<Self, Error> {
        let text = if text.is_empty() { "\u{200b}" } else { text };
        let face = Face {
            family: ".SystemUIFont",
            size,
            weight: 500.,
            flags: 0,
            color: 255,
        };
        let bytes = TableRange {
            start: 0,
            count: u32::try_from(text.len()).map_err(|_| Error::Limit)?,
        };
        let span = Span {
            bytes,
            face,
            gap: 0.,
            kern: 0.,
            attachment: None,
        };
        let block = ShapedText::prepare(text, face, &[span], &[Row { bytes, cut: None }])?;
        let width = block.measured_line(0, false)?.width.ceil();
        let m = face.metrics()?;
        let height = (f64::from(m.ascent) + f64::from(m.descent)).floor();
        let grid = LineGrid::new(height, (height * 0.12).floor(), 0.);
        Ok(Self {
            block,
            size: Size {
                width,
                height: grid.advance(),
            },
            baseline: grid.baseline(0),
        })
    }

    fn draw(
        &self,
        batch: &mut Batch<'_>,
        canvas: Canvas,
        frame: Frame,
        ink: u32,
    ) -> Result<(), Error> {
        let line = TextLine {
            block: self.block.handle(),
            line: 0,
            x: frame.x as f32,
            baseline: (frame.y + self.baseline) as f32,
            scale: 1.,
            opacity: 1.,
            tint: Some(ink),
        };
        list(
            batch,
            canvas,
            DisplayList {
                commands: &[Command::Text(0)],
                text: &[line],
                ..Default::default()
            },
            1.,
        )
    }
}

impl Painter<'_> {
    pub(super) fn titles(
        &self,
        batch: &mut Batch<'_>,
        canvas: Canvas,
        element: u32,
        frame: Frame,
    ) -> Result<(), Error> {
        let page = self.layout.ok_or(Error::Resource)?;
        let (titles, rtl) = page.segment_titles(element).ok_or(Error::Resource)?;
        if titles.labels.is_empty() {
            return Ok(());
        }
        batch.spend(titles.labels.len())?;
        let labels = titles
            .labels
            .iter()
            .map(|title| Label::new(title, titles.font_size()))
            .collect::<Result<Vec<_>, _>>()?;
        let widths = labels.iter().map(|l| l.size.width).collect::<Vec<_>>();
        let layout = titles.layout(frame, rtl, &widths);
        let place = |f: Frame| Frame {
            x: frame.x + f.x,
            y: frame.y + f.y,
            ..f
        };
        let ink = page
            .theme
            .token(if titles.white { "white" } else { "text" });
        let offset = self.scene.segment_offset(page, element);
        let draw = |batch: &mut Batch<'_>| {
            if let Some(pill) = self.scene.selection_pill(page, element, &layout) {
                let mut wash = ink;
                wash[3] = titles.pill_alpha(page.theme.dark);
                fill(
                    batch,
                    canvas,
                    BoxShape {
                        frame: place(pill),
                        radii: [(pill.height / 2.) as f32; 4],
                        smooth: false,
                    },
                    wash,
                )?;
            }
            let scale = stage(|s| f64::from(s.scale));
            for (label, slot) in labels.into_iter().zip(layout.slots(offset)) {
                let placed = titles.label(&layout, label.size, slot, scale);
                label.draw(batch, canvas, place(placed), packed(ink, canvas.alpha))?;
                batch.labels.push(label.block);
            }
            Ok(())
        };
        if layout.maximum > 0. {
            super::clipped(
                batch,
                canvas,
                BoxShape {
                    frame,
                    radii: [(frame.height / 2.) as f32; 4],
                    smooth: false,
                },
                draw,
            )
        } else {
            draw(batch)
        }
    }
}
