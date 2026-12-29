use crate::scroll::ControlRect;
use loom_runtime::controls::{
    Point,
    pickers::{TimeKey, TimeLayout, TimePicker, TimeValue},
};

#[derive(Default)]
#[repr(C)]
pub struct Metrics {
    font_size: f64,
    weight: f64,
    padding_x: f64,
    padding_y: f64,
    radius: f64,
}

pub fn metrics() -> Metrics {
    Metrics {
        font_size: TimeLayout::FONT_SIZE.into(),
        weight: TimeLayout::FONT_WEIGHT.into(),
        padding_x: TimeLayout::FIELD_PADDING.x,
        padding_y: TimeLayout::FIELD_PADDING.y,
        radius: TimeLayout::FOCUS_RADIUS,
    }
}

#[derive(Default)]
#[repr(C)]
pub struct Separators {
    first: ControlRect,
    second: ControlRect,
}

pub fn layout(width: f64, height: f64, colon_width: f64, colon_height: f64, fields: &mut [ControlRect]) -> Separators {
    let Some(minutes) = fields.get(1) else { return Separators::default() };
    let (place, [first, second]) = TimeLayout::arrange(
        Point { x: width, y: height },
        minutes.width,
        fields.len() > 2,
        Point { x: colon_width, y: colon_height },
    );
    for (index, field) in fields.iter_mut().enumerate() {
        *field = place(index, Point { x: field.width, y: field.height }).into();
    }
    Separators { first: first.into(), second: second.into() }
}

pub fn contains(field: ControlRect, x: f64, y: f64) -> bool {
    TimeLayout::contains(field.into(), Point { x, y })
}

#[derive(Clone, Copy, Default)]
#[repr(C)]
pub struct ClockFields {
    hours: i64,
    minutes: i64,
    seconds: i64,
    has_seconds: bool,
}

impl From<TimeValue> for ClockFields {
    fn from(t: TimeValue) -> Self {
        Self {
            hours: t.hours,
            minutes: t.minutes,
            seconds: t.seconds.unwrap_or_default(),
            has_seconds: t.seconds.is_some(),
        }
    }
}

impl From<ClockFields> for TimeValue {
    fn from(t: ClockFields) -> Self {
        Self {
            hours: t.hours,
            minutes: t.minutes,
            seconds: t.has_seconds.then_some(t.seconds),
        }
    }
}

#[derive(Clone, Copy)]
#[repr(C)]
pub struct PickerEdit {
    time: ClockFields,
    focused: isize,
    replaces: bool,
    accepted: bool,
    advances: bool,
}

#[derive(Clone, Copy)]
#[repr(C)]
pub struct Press {
    state: PickerEdit,
    action: i8,
}

impl PickerEdit {
    pub fn ignored(self) -> Press {
        Press { state: self.rejected(), action: key(TimeKey::Ignore) }
    }

    pub fn press(self, action: TimeKey) -> Press {
        let mut picker = self.picker();
        let previous = picker.focused;
        let action = picker.press(action);
        let state = Self::result(picker, action != TimeKey::Ignore, previous != picker.focused);
        Press { state, action: key(action) }
    }

    pub fn begin(self, field: isize, enabled: bool) -> Self {
        if !enabled {
            return self.rejected();
        }
        self.update(|p| {
            p.begin(field.try_into().ok());
            true
        })
    }

    pub fn picker(self) -> TimePicker {
        TimePicker {
            time: self.time.into(),
            focused: self.focused.try_into().ok(),
            replaces: self.replaces,
        }
    }

    pub fn rejected(self) -> Self {
        Self {
            accepted: false,
            advances: false,
            ..self
        }
    }

    pub fn update(self, run: impl FnOnce(&mut TimePicker) -> bool) -> Self {
        let mut picker = self.picker();
        let accepted = run(&mut picker);
        Self::result(picker, accepted, false)
    }

    pub fn edit(self, run: impl FnOnce(&mut TimePicker) -> Option<(TimeValue, bool)>) -> Self {
        let mut picker = self.picker();
        let Some((time, advances)) = run(&mut picker) else {
            return self.rejected();
        };
        picker.time = time;
        Self::result(picker, true, advances)
    }

    fn result(picker: TimePicker, accepted: bool, advances: bool) -> Self {
        Self {
            time: picker.time.into(),
            focused: picker.focused.map_or(-1, |i| i as isize),
            replaces: picker.replaces,
            accepted,
            advances,
        }
    }
}

#[test]
fn disabled_time_picker_does_not_focus_an_explicit_field() {
    let state = PickerEdit {
        time: ClockFields::default(),
        focused: -1,
        replaces: false,
        accepted: false,
        advances: false,
    };
    let result = state.begin(1, false);
    assert!(!result.accepted);
    assert_eq!(result.focused, -1);
    assert!(!result.replaces);
    let enabled = state.begin(1, true);
    assert!(enabled.accepted);
    assert_eq!(enabled.focused, 1);
    assert!(enabled.replaces);
}

pub fn key(key: TimeKey) -> i8 {
    match key {
        TimeKey::Digit(digit) => digit as i8,
        TimeKey::Move(false) => -1,
        TimeKey::Move(true) => -2,
        TimeKey::Leave => -3,
        TimeKey::Ignore => -4,
    }
}
