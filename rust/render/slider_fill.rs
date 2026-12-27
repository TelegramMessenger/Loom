use super::{
    Batch, Canvas, DisplayList, Draw, Error, Kind, Painter, Quad, Step, list, packed, shape,
};

impl Painter<'_> {
    pub(super) fn slider_fill(
        &self,
        batch: &mut Batch<'_>,
        canvas: Canvas,
        at: usize,
        end: usize,
    ) -> Result<bool, Error> {
        let commands = &self.scene.commands;
        let Some([body, edge]) = commands
            .get(at..end)
            .and_then(|range| range.first_chunk::<2>())
        else {
            return Ok(false);
        };
        let Step::Fill { shell, color } = body.step else {
            return Ok(false);
        };
        let Step::Border {
            shell: outline,
            stroke,
        } = edge.step
        else {
            return Ok(false);
        };
        if body.element != edge.element
            || shell != outline
            || stroke.trim.is_some()
            || stroke.dash.count != 0
            || !self
                .layout
                .and_then(|page| page.layout.tree.nodes.get(body.element as usize))
                .is_some_and(|n| n.kind == Kind::Slider)
        {
            return Ok(false);
        }
        batch.spend(1)?;
        let quad = Quad {
            shape: shape(shell),
            color: packed(color, canvas.alpha),
            border: stroke.width as f32,
            border_color: packed(stroke.color, canvas.alpha),
            gradient: None,
        };
        list(
            batch,
            canvas,
            DisplayList {
                commands: &[Draw::Quad(0)],
                quads: &[quad],
                ..Default::default()
            },
            1.,
        )?;
        Ok(true)
    }
}
