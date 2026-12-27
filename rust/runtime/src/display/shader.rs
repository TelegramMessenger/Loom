use super::effects::Fields;
use super::motion::FRAME;
use super::scene::{Effect, Pen, Shell, Step};
use super::theme::Theme;
use crate::identity::InstanceId;
use crate::layout::tree::Kind;
use crate::model::Value;
use crate::values::Result;
use std::sync::Arc;

const SLOTS: usize = 8;
const LOOP: f64 = 3600.0;
const BUILTIN_FILLS: [&str; 4] = ["gradient", "aurora", "meshGradient", "blob"];
const BUILTIN_ARGUMENT: f64 = 1e6;

pub type ShaderArguments = [[f32; 4]; SLOTS];

#[derive(Clone, Debug, PartialEq)]
pub struct Shader {
    name: Arc<str>,
    arguments: ShaderArguments,
    animated: bool,
    fills: bool,
    still: bool,
    pub is_partial: bool,
    blurs: Vec<super::FillBlur>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct SceneShader {
    pub name: Arc<str>,
    pub arguments: ShaderArguments,
    pub seconds: f32,
    pub moving: bool,
    pub blurs: Vec<super::FillBlur>,
}

#[derive(Default)]
pub(super) struct ShaderClock {
    last: Option<f64>,
    seconds: f64,
    pub drawn: bool,
}

impl ShaderClock {
    fn sample(&mut self, now: Option<f64>) -> f64 {
        if let Some(now) = now {
            self.seconds += (now - self.last.unwrap_or(now)).max(0.0);
        }
        self.last = now;
        self.seconds
    }
}

fn arguments(fields: &Fields<'_>, theme: &mut Theme, limit: f64) -> Result<ShaderArguments> {
    let mut packed = ShaderArguments::default();
    let number = |value: Value| {
        let value = fields.values.double(value).filter(|value| value.is_finite());
        value.map_or(0.0, |value| value.clamp(-limit, limit) as f32)
    };
    for (slot, &value) in packed.iter_mut().zip(fields.list("args")?.unwrap_or(&[])) {
        match value {
            Value::Bool(_) | Value::Int(_) | Value::Double(_) => slot[0] = number(value),
            Value::List(items) => {
                for (part, &item) in slot.iter_mut().zip(fields.values.list(items)?) {
                    *part = number(item);
                }
            }
            Value::String(_) => {
                let ink = fields.ink(value, theme)?;
                *slot = theme.color(ink, "clear").map(|part| part as f32);
            }
            _ => {}
        }
    }
    Ok(packed)
}

impl Shader {
    pub(super) fn read(fields: &Fields<'_>, value: Value, kind: Kind, theme: &mut Theme, limit: f64) -> Result<Option<Self>> {
        let name = match value {
            Value::String(name) => Some(name),
            _ => fields.find("value")?.and_then(|value| if let Value::String(name) = value { Some(name) } else { None }),
        };
        let name = name.map_or(Ok(""), |name| fields.values.string(name))?;
        let bare = matches!(
            kind,
            Kind::Scroll | Kind::HScroll | Kind::TextField | Kind::SearchField | Kind::TokenField | Kind::Media
        );
        let truthy = |name| -> Result<bool> { Ok(fields.input(name)?.truthy()) };
        let fills = truthy("fill")?;
        if matches!(name, "" | "none") || (fills && kind != Kind::Rect) || (!fills && bare) {
            return Ok(None);
        }
        let given = |name| -> Result<bool> { Ok(fields.find(name)?.is_some_and(|value| value != Value::Null)) };
        let mut is_partial = truthy("animatesArgs")?;
        for name in ["passes", "instances", "place", "clock", "textures"] {
            is_partial |= given(name)?;
        }
        let limit = if fills && BUILTIN_FILLS.contains(&name) { limit.min(BUILTIN_ARGUMENT) } else { limit };
        Ok(Some(Self {
            name: name.into(),
            arguments: arguments(fields, theme, limit)?,
            animated: truthy("animated")? && !(fills && name == "gradient"),
            fills,
            still: truthy("still")?,
            blurs: super::fill_blur::trailing(fields)?,
            is_partial,
        }))
    }

    pub(super) fn replaces_fill(&self) -> bool {
        self.fills && BUILTIN_FILLS.contains(&&*self.name)
    }

    fn put(&self, id: InstanceId, time: Option<f64>, pen: &mut Pen<'_>) -> u32 {
        let now = time.filter(|_| self.animated);
        let elapsed = pen.shader_clock(id).sample(now);
        if now.is_some() {
            pen.again(FRAME);
        }
        let seconds = if self.still && !self.animated { 0.0 } else { (elapsed % LOOP) as f32 };
        pen.shader(SceneShader { name: self.name.clone(), arguments: self.arguments, seconds, moving: now.is_some(), blurs: self.blurs.clone() })
    }

    pub(super) fn fill(&self, id: InstanceId, shell: Shell, time: Option<f64>, pen: &mut Pen<'_>) {
        if self.fills {
            let shader = self.put(id, time, pen);
            pen.put(Step::Shader { shell, shader });
        }
    }

    pub(super) fn open(&self, id: InstanceId, shell: Shell, time: Option<f64>, pen: &mut Pen<'_>) {
        if !self.fills {
            let shader = self.put(id, time, pen);
            pen.open(Effect::Shader { shell, shader });
        }
    }
}
