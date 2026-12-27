use super::{
    Batch, Canvas, DisplayList, Draw, Error, Painter, Picture, Shell, host::soft, list, placement,
    shape,
};

impl Painter<'_> {
    pub(super) fn document_fill(
        &self,
        batch: &mut Batch<'_>,
        canvas: Canvas,
        instance: u32,
        shell: Shell,
        shader: u32,
    ) -> Result<(), Error> {
        let Some(handle) = self.frame.resources.scene_picture(instance) else {
            return Ok(());
        };
        let program = self
            .scene
            .shaders
            .get(shader as usize)
            .ok_or(Error::Index)?;
        let paint = |batch: &mut Batch<'_>, shell: Shell, alpha: f32| {
            let picture = Picture {
                handle,
                time: 0.,
                shape: shape(shell),
                image: shell.frame,
                tint: None,
                opacity: alpha,
                grows: 0.,
            };
            list(
                batch,
                canvas,
                DisplayList {
                    commands: &[Draw::Picture(0)],
                    pictures: &[picture],
                    ..Default::default()
                },
                1.,
            )
        };
        if !program.blurs.is_empty() && canvas.t.straight() {
            let [x, y, w, h] = placement(canvas.t.bounds(shell.frame));
            let [a, b, c, d] = shell.radii.map(|r| (r * canvas.t.magnitude()) as f32);
            soft::loom_fill_begin(x, y, w, h);
            let result = paint(
                batch,
                Shell {
                    radii: [0.; 4],
                    ..shell
                },
                1.,
            );
            for pass in &program.blurs {
                let [left, top, width, height] = pass.within;
                soft::loom_fill_pass(
                    pass.radius[0],
                    pass.radius[1],
                    pass.flags,
                    left,
                    top,
                    width,
                    height,
                    pass.scale[0],
                    pass.scale[1],
                );
            }
            let ready = soft::loom_fill_end(
                x,
                y,
                w,
                h,
                a,
                b,
                c,
                d,
                canvas.alpha as f32,
                shell.frame.width as f32,
                shell.frame.height as f32,
            );
            result?;
            if ready {
                return Ok(());
            }
        }
        paint(batch, shell, canvas.alpha as f32)
    }
}
