use clipboard_win::raw;
use safer_ffi::prelude::*;

#[ffi_export]
pub fn loom_clipboard_size(format: u32) -> usize {
    Some(format)
        .filter(|id| raw::is_format_avail(*id))
        .and_then(raw::size)
        .map_or(0, |n| n.get())
}

#[ffi_export]
pub fn loom_clipboard_read(format: u32, bytes: c_slice::Mut<'_, u8>) -> bool {
    let size = bytes.len();
    loom_clipboard_read_prefix(format, size, bytes)
}

#[ffi_export]
pub fn loom_clipboard_read_prefix(format: u32, size: usize, mut bytes: c_slice::Mut<'_, u8>) -> bool {
    !bytes.is_empty()
        && bytes.len() <= size
        && loom_clipboard_size(format) == size
        && raw::get(format, &mut bytes).ok() == Some(bytes.len())
}

#[ffi_export]
pub fn loom_clipboard_write(format: u32, bytes: c_slice::Ref<'_, u8>) -> bool {
    !bytes.is_empty() && raw::set_without_clear(format, &bytes).is_ok()
}
