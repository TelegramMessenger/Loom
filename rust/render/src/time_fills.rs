use super::{Error, Frame, Label, Snapshot, StepFills, Value, packed};
use loom_runtime::controls::{
    Point,
    pickers::{TimeLayout, TimeValue},
};

fn clock(page: &Snapshot<'_, '_>, markers: Value) -> Result<TimeValue, Error> {
    let mut clock = TimeValue::default();
    let Value::Record(id) = markers else {
        return Ok(clock);
    };
    let values = page.session.values();
    let (keys, items) = values.record(id).map_err(|_| Error::Index)?;
    for (&key, &item) in keys.iter().zip(items) {
        let n = values.integer(item);
        match values.string(key).map_err(|_| Error::Index)? {
            "hours" => clock.hours = n.unwrap_or_default(),
            "minutes" => clock.minutes = n.unwrap_or_default(),
            "seconds" => clock.seconds = n,
            _ => {}
        }
    }
    Ok(clock)
}

fn digits(n: i64) -> String {
    if n < 10 {
        format!("0{n}")
    } else {
        n.to_string()
    }
}

impl StepFills {
    pub(super) fn time(
        page: &Snapshot<'_, '_>,
        markers: Value,
        disabled: bool,
        frame: Frame,
        line: &mut impl FnMut(&str, f32, f32) -> Result<Label, Error>,
    ) -> Result<Self, Error> {
        let time = clock(page, markers)?;
        let mut labels = Vec::with_capacity(3);
        let mut fields = Vec::with_capacity(3);
        for n in [Some(time.hours), Some(time.minutes), time.seconds]
            .into_iter()
            .flatten()
        {
            let label = line(&digits(n), 13., 400.)?;
            fields.push(Point {
                x: label.width.ceil() + 6.,
                y: label.height + 4.,
            });
            labels.push(label);
        }
        let colon = line(":", 13., 400.)?;
        let mut layout = TimeLayout::default();
        layout.update(
            Point {
                x: frame.width,
                y: frame.height,
            },
            &fields,
            Point {
                x: colon.width.ceil(),
                y: colon.height,
            },
        );
        let mut drawing = Self::default();
        let mut place = |label: Label, rect: Frame, token: &str| {
            let x = frame.x + rect.x + (rect.width - label.width) / 2.;
            let y = frame.y + rect.y + (rect.height - label.height) / 2.;
            let ink = packed(
                page.layout.theme.token(token),
                if disabled { 0.5 } else { 1. },
            );
            drawing.label(label, x, y, ink);
        };
        for (label, rect) in labels.into_iter().zip(layout.fields) {
            place(label, rect, "text");
        }
        place(colon, layout.separators[0], "secondary");
        if time.seconds.is_some() {
            place(line(":", 13., 400.)?, layout.separators[1], "secondary");
        }
        Ok(drawing)
    }
}

#[test]
fn clock_fields_keep_the_time_value_digit_format() {
    assert_eq!(digits(0), "00");
    assert_eq!(digits(9), "09");
    assert_eq!(digits(10), "10");
    assert_eq!(digits(-1), "0-1");
}
