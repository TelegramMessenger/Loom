use crate::{
    list::Error,
    runtime::{Display, DisplayLayer, Op},
};
use loom_runtime::{
    display::{Command, Scene, Step},
    layout::tree::Kind,
};
use std::collections::HashMap;

#[derive(Default)]
pub struct FieldLabels(HashMap<u32, Op>);

impl FieldLabels {
    pub fn read(scene: &Scene, display: &Display) -> Result<Self, Error> {
        let mut labels = Self::default();
        if scene.commands.iter().any(|cmd| {
            matches!(
                cmd.step,
                Step::Control {
                    kind: Kind::TextField | Kind::SearchField | Kind::TokenField,
                    ..
                }
            )
        }) {
            for (i, layer) in display.layers.iter().enumerate() {
                let end = display
                    .layers
                    .get(i + 1)
                    .map_or(display.ops.len(), |next| next.ops as usize);
                let ops = display
                    .ops
                    .get(layer.ops as usize..end)
                    .ok_or(Error::Index)?;
                if let Some(op) = ops.iter().find(|op| matches!(op, Op::Text { .. })) {
                    labels.0.insert(layer.instance, *op);
                }
            }
        }
        Ok(labels)
    }

    pub fn get(&self, instance: u32) -> Option<Op> {
        self.0.get(&instance).copied()
    }
}

pub(crate) fn visit_text(
    display: &Display,
    mut visit: impl FnMut(&DisplayLayer, Op) -> Result<(), Error>,
) -> Result<(), Error> {
    if !display.is_complete()
        || display.layers.len() > crate::list::MAX_COMMANDS
        || display.ops.len() > crate::list::MAX_COMMANDS
    {
        return Err(Error::Limit);
    }
    let Some(scene) = display.drawing() else {
        return super::page_paint::visible_ops(display, visit);
    };
    if scene.commands.len() > crate::list::MAX_COMMANDS {
        return Err(Error::Limit);
    }
    let fields = FieldLabels::read(scene, display)?;
    for &Command {
        element,
        instance,
        step,
    } in &scene.commands
    {
        let op = match step {
            Step::Content(op @ Op::Text { .. }) => op,
            Step::Control {
                kind: Kind::TextField | Kind::SearchField | Kind::TokenField,
                ..
            } => match fields.get(instance) {
                Some(op) => op,
                None => continue,
            },
            _ => continue,
        };
        let frame = match (step, op) {
            (Step::Control {frame, ..}, _) | (_, Op::Text {frame, ..}) => frame,
            _ => continue,
        };
        let layer = DisplayLayer {
            element,
            instance,
            frame,
            clip: frame,
            opacity: 1.,
            ops: 0,
        };
        visit(&layer, op)?;
    }
    Ok(())
}
