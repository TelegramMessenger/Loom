#[cfg(any(target_os = "windows", test))]
use super::field;
use gpui::Modifiers;
use std::sync::atomic::{AtomicU64, Ordering};

const KEEPS_THE_PLACE: [&str; 5] = ["enter", "backspace", "delete", "left", "right"];

static ACTS: AtomicU64 = AtomicU64::new(0);

#[cfg(any(target_os = "windows", test))]
#[derive(Clone, Copy, PartialEq)]
pub struct Place {
    session: u32,
    acts: u64,
}

#[cfg(any(target_os = "windows", test))]
impl Place {
    pub fn asked() -> Self {
        acted();
        Self::current()
    }

    fn current() -> Self {
        Self { session: field::session(), acts: ACTS.load(Ordering::SeqCst) }
    }

    pub fn is_current(self) -> bool {
        self == Self::current()
    }
}

pub fn acted() {
    ACTS.fetch_add(1, Ordering::SeqCst);
}

pub fn pressed(key: &str, modifiers: Modifiers) {
    if !KEEPS_THE_PLACE.contains(&key) || modifiers.control || modifiers.alt || modifiers.platform {
        acted();
    }
}
