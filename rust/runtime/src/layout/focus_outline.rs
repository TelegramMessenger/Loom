use super::page::PageLayout;
use crate::{
    controls::{focus::Ring, page::ControlPage, widgets::Kind},
    display::{Command, Scene, Shell, Step, Stroke},
    session::Session,
    values::Result,
};

#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct FocusOutline {
    instance: u32,
    element: u32,
    ring: Ring,
}

impl PageLayout {
    pub fn focus_outline(
        &mut self,
        session: &Session<'_>,
        focus: Option<u32>,
        controls: &mut ControlPage,
    ) -> Result<()> {
        let mut next = None;
        if let Some(instance) = focus
            && let Some(element) = self.element(instance as usize)
        {
            controls.sync(session, self)?;
            if let Some(scene) = controls.scene()
                && let Some(target) = scene.targets.get(instance as usize)
                && !target.control.disabled
                && target.control.kind != Kind::Field
                && let Some(ring) = scene.ring(instance, self.paint(element).radius, |id| {
                    scene.focus_frame(id)
                })
            {
                next = Some(FocusOutline {
                    instance,
                    element,
                    ring,
                });
            }
        }
        self.set_outline(next);
        Ok(())
    }

    pub(crate) fn draw_outline(&self, scene: &mut Scene) {
        let Some(FocusOutline {
            instance,
            element,
            ring,
        }) = self.outline
        else {
            return;
        };
        let frame = ring.frame;
        let radius = ring.radius.min(frame.width.min(frame.height) * 0.5);
        let mut color = self.theme.token("accent");
        color[3] *= 0.6;
        let shell = Shell {
            frame,
            radii: [radius; 4],
            smooth: false,
        };
        let stroke = Stroke {
            width: 2.,
            color,
            dash: Default::default(),
            phase: 0.,
            trim: None,
            cap: Default::default(),
            join: Default::default(),
        };
        scene.commands.push(Command {
            element,
            instance,
            step: Step::Border { shell, stroke },
        });
    }
}
