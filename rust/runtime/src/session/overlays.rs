use super::*;
use crate::page::effects::{Call, Options, Place, Sides, draws};

fn number(value: Option<Value>) -> Option<f64> {
    match value? {
        Value::Int(whole) => Some(whole as f64),
        Value::Double(real) => Some(real),
        _ => None,
    }
}

fn finite(value: Option<Value>) -> Option<f64> {
    number(value).filter(|n| n.is_finite())
}

fn text(values: Values<'_>, value: Option<Value>) -> Option<&str> {
    match value? {
        Value::String(id) => values.string(id).ok(),
        _ => None,
    }
}

fn place(values: Values<'_>, value: Value) -> Place {
    if let Some(id) = text(values, Some(value)) {
        return Place::Named(id.to_owned());
    }
    let Value::List(range) = value else { return Place::Nowhere };
    match values.list(range).ok().map(|sides| sides.iter().map(|&side| finite(Some(side))).collect::<Option<Vec<_>>>()) {
        Some(Some(sides)) if sides.len() == 4 => Place::Rect(Frame { x: sides[0], y: sides[1], width: sides[2], height: sides[3] }),
        _ => Place::Nowhere,
    }
}

fn options(values: Values<'_>, value: Option<Value>) -> Options {
    let mut options = Options::default();
    let Some(Value::Record(id)) = value else { return options };
    let Ok((keys, fields)) = values.record(id) else { return options };
    for (&key, &field) in keys.iter().zip(fields) {
        let field = Some(field);
        match values.string(key).unwrap_or_default() {
            "then" => options.then = text(values, field).filter(|name| !name.is_empty()).map(str::to_owned),
            "elevation" => options.elevation = finite(field).unwrap_or(50.),
            "scale" => options.scale = finite(field).unwrap_or(2.),
            "anchor" => options.anchor = text(values, field).unwrap_or("center").to_owned(),
            "inset" => options.inset = finite(field).unwrap_or(0.),
            "duration" => options.duration = number(field),
            "size" => {
                options.size = match field {
                    Some(Value::List(range)) => values.list(range).ok().map(|sides| Sides::Two(finite(sides.first().copied()), finite(sides.get(1).copied()))),
                    _ => finite(field).map(Sides::One),
                }
            }
            _ => {}
        }
    }
    options
}

fn call(values: Values<'_>, function: &str, args: &[Value]) -> Option<Option<Call>> {
    let flies = match function {
        "effects.play" => false,
        "effects.fly" => true,
        _ => return None,
    };
    let name = text(values, args.first().copied()).filter(|name| draws(name))?;
    let to = if flies { 2 } else { 1 };
    let Some(at) = text(values, args.get(to).copied()) else { return Some(None) };
    Some(Some(Call {
        flies,
        name: name.to_owned(),
        from: if flies { place(values, args[1]) } else { Place::Nowhere },
        at: at.to_owned(),
        options: options(values, args.get(to + 1).copied()),
    }))
}

impl Session<'_> {
    pub(super) fn keep_overlays(&mut self) {
        if self.frame.effects.is_empty() {
            return;
        }
        let mut kept = Vec::new();
        let mut taken = Vec::new();
        for (index, effect) in self.frame.effects.iter().enumerate() {
            let Effect::Action { function, args, .. } = effect else { continue };
            let name = self.document.functions.get(*function as usize).and_then(|id| self.document.constants.string(*id));
            if let Some(found) = name.and_then(|name| call(self.values(), name, args)) {
                taken.push(index);
                kept.extend(found);
            }
        }
        for index in taken.into_iter().rev() {
            self.frame.effects.remove(index);
        }
        self.overlays.extend(kept);
    }

    pub(crate) fn take_overlays(&mut self) -> Vec<Call> {
        std::mem::take(&mut self.overlays)
    }
}
