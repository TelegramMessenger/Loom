use gpui::App;
use safer_ffi::prelude::*;
use std::cell::Cell;

thread_local! {
    static CHANGED: Cell<Option<extern "C" fn()>> = const { Cell::new(None) };
}

pub fn watch(cx: &mut App) {
    cx.on_keyboard_layout_change(|_| {
        if let Some(changed) = CHANGED.get() {
            changed();
        }
    })
    .detach();
}

#[ffi_export]
pub fn loom_keyboard_observe(changed: extern "C" fn()) {
    CHANGED.set(Some(changed));
}

#[ffi_export]
pub fn loom_keyboard_layouts(found: extern "C" fn(u64, char_p::Raw, bool)) {
    let installed = loom_win32_shell::layouts().into_iter().map(|layout| (layout, false));
    for ((handle, language), active) in installed.chain([(loom_win32_shell::active_layout(), true)]) {
        if let Ok(language) = char_p::Box::try_from(language) {
            found(handle, language.as_ref().into(), active);
        }
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_installed_layouts_and_the_active_one_name_a_language() {
        let mut layouts = loom_win32_shell::layouts();
        assert!(!layouts.is_empty());
        layouts.push(loom_win32_shell::active_layout());
        println!("{layouts:x?}");
        assert!(layouts.iter().all(|(handle, language)| *handle != 0 && language.len() > 1));
    }
}
