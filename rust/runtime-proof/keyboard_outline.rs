use super::{Input, Item, Reader, Result, Session, instance};
use loom_runtime::controls::{
    actions::{Actions, Tap},
    batch::{Change, Controls, Input as KeyInput, TimedInput},
};
use loom_runtime::{controls::page::ControlPage, identity::InstanceId, layout::page::PageLayout};

#[derive(Default)]
pub(super) struct KeyboardOutline {
    focused: Option<InstanceId>,
    controls: ControlPage,
}

impl KeyboardOutline {
    pub fn record(
        &mut self,
        session: &mut Session<'_>,
        page: &mut PageLayout,
        input: &mut Reader<'_>,
        op: usize,
        time: f64,
    ) -> Result<bool> {
        match input.text(op)? {
            "focus" => {
                let args = input.parse(0)?;
                if let Item::List(keys) = &input.nodes[args].item
                    && let Some(&first) = keys.first()
                {
                    let i = instance(session, input.text(first)?)?;
                    self.focused = session.instances().get(i as usize).map(|n| n.identity);
                    self.controls
                        .sync(session, page)
                        .map_err(|e| format!("focus scene: {e:?}"))?;
                    if let Some(scene) = self.controls.scene() {
                        session
                            .project(|s| {
                                Actions::default()
                                    .dispatch(
                                        s,
                                        &scene.targets,
                                        &[Change::Focus(Some(i))],
                                        |_, _, _| Tap {
                                            local: Default::default(),
                                            window: Default::default(),
                                            modifiers: 0,
                                        },
                                    )
                                    .map(|_| ())
                            })
                            .map_err(|e| format!("field focus: {e:?}"))?;
                    }
                }
            }
            op_name @ ("observe" | "handle") => {
                let args = input.parse(0)?;
                let Item::List(keys) = &input.nodes[args].item else {
                    return Ok(false);
                };
                let &[name, key, modifiers, ..] = keys.as_slice() else {
                    return Ok(false);
                };
                if input.text(name) != Ok("key")
                    || !matches!(input.nodes[modifiers].item, Item::List(_) | Item::Record(_))
                {
                    return Ok(false);
                }
                let key = input.text(key)?;
                let shift = match &input.nodes[modifiers].item {
                    Item::List(items) => items
                        .iter()
                        .any(|&value| input.text(value) == Ok("shift")),
                    Item::Record(fields) => fields.iter().any(|&(name, value)| {
                        name == "shift"
                            && matches!(input.nodes[value].item, Item::Scalar(Input::Bool(true)))
                    }),
                    _ => false,
                };
                let focus = self.index(session);
                self.controls
                    .sync(session, page)
                    .map_err(|e| format!("keyboard scene: {e:?}"))?;
                let event = if op_name == "observe" && key == "tab" {
                    KeyInput::Traverse { forward: !shift }
                } else if focus.is_some()
                    && !(op_name == "handle" && matches!(key, "tab" | "escape"))
                {
                    KeyInput::Key(key)
                } else {
                    return Ok(false);
                };
                let mut state = Controls::default();
                state.focus = focus;
                let taken = session
                    .project(|s| {
                        self.controls
                            .step(
                                &mut state,
                                &mut Actions::default(),
                                s,
                                page,
                                &[TimedInput { time, event }],
                                |_, _, _| Tap {
                                    local: Default::default(),
                                    window: Default::default(),
                                    modifiers: 0,
                                },
                                |_, _| None,
                            )
                            .map(|changes| !changes.is_empty())
                    })
                    .map_err(|e| match e {
                        loom_runtime::values::Error::UnboundFunction(_)
                        | loom_runtime::values::Error::MissingReply(_) => {
                            format!("unrecorded host call after keyboard step: {e:?}")
                        }
                        _ => format!("keyboard step: {e:?}"),
                    })?;
                self.focused = state
                    .focus
                    .and_then(|i| session.instances().get(i as usize))
                    .map(|n| n.identity);
                return Ok(op_name == "handle" && taken);
            }
            "tap" | "type" => self.focused = None,
            _ => {}
        }
        Ok(false)
    }

    fn index(&self, session: &Session<'_>) -> Option<u32> {
        self.focused
            .and_then(|id| session.instances().iter().position(|n| n.identity == id))
            .and_then(|i| u32::try_from(i).ok())
    }
    pub fn update(&mut self, page: &mut PageLayout, session: &Session<'_>) -> Result<()> {
        let focus = self.index(session);
        if focus.is_none() {
            self.focused = None;
        }
        page.focus_outline_in_window(session, focus, &mut self.controls, false)
            .map_err(|e| format!("focus outline: {e:?}"))
    }
}
