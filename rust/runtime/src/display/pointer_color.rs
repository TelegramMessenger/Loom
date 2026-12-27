use super::{Ink, Theme, effects::Fields};
use crate::{model::Value, session::Session, values::Result};

pub(crate) fn resting(
    session: &Session<'_>,
    mut index: usize,
    spec: Value,
    theme: &mut Theme,
) -> Result<Option<Ink>> {
    let values = session.values();
    let fields = Fields {
        values,
        record: spec,
    };
    let Some(colors) = fields.list("colors")? else {
        return Ok(None);
    };
    if let Some(Value::String(reference)) = fields.find("reference")? {
        let reference = values.string(reference)?;
        loop {
            let Some(instance) = session.instances().get(index) else {
                return Ok(None);
            };
            let props = instance
                .properties
                .slice(session.properties())
                .unwrap_or_default();
            if let Some(id) = props
                .iter()
                .rev()
                .find(|p| p.key == 48 && p.action.is_none())
                && let Value::String(name) = id.value
                && values.string(name)? == reference
            {
                break;
            }
            let Some(parent) = instance.parent.filter(|&i| (i as usize) < index) else {
                return Ok(None);
            };
            index = parent as usize;
        }
    }
    palette(fields, colors, theme)
}

fn palette(fields: Fields<'_>, colors: &[Value], theme: &mut Theme) -> Result<Option<Ink>> {
    if !(1..=4096).contains(&colors.len()) {
        return Ok(None);
    }
    let mut selected = None;
    for (index, &v) in colors.iter().enumerate() {
        let Value::String(name) = v else {
            return Ok(None);
        };
        let name = fields.values.string(name)?;
        if theme.resolve_color(name).is_none() {
            return Ok(None);
        }
        if index == colors.len() / 2 {
            selected = Some(name)
        }
    }
    Ok(selected.map(|name| theme.ink(name, true)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        binary::Constants,
        session::Input,
        values::{Arena, Values},
    };
    #[test]
    fn a_centered_pointer_rounds_half_steps_up_and_rejects_incomplete_palettes() {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let colors = ["#ff0000", "#00ff00", "#0000ff", "#ffffff"]
            .map(|s| Input::Text(s).value(&constants, &mut arena).unwrap());
        let fields = || Fields {
            values: Values {
                constants: &constants,
                arena: &arena,
            },
            record: Value::Null,
        };
        let mut theme = Theme::standard(false);
        assert_eq!(palette(fields(), &[], &mut theme).unwrap(), None);
        assert!(
            palette(fields(), &vec![colors[0]; 4096], &mut theme)
                .unwrap()
                .is_some()
        );
        assert!(
            palette(fields(), &vec![colors[0]; 4097], &mut theme)
                .unwrap()
                .is_none()
        );
        for (n, expected) in [
            (1, [1., 0., 0., 1.]),
            (2, [0., 1., 0., 1.]),
            (3, [0., 1., 0., 1.]),
            (4, [0., 0., 1., 1.]),
        ] {
            let ink = palette(fields(), &colors[..n], &mut theme)
                .unwrap()
                .unwrap();
            assert_eq!(theme.rgba(ink), expected);
        }
        assert_eq!(
            palette(fields(), &[Value::Null, colors[0]], &mut theme).unwrap(),
            None
        );
    }
}
