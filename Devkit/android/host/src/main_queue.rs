use safer_ffi::prelude::*;
use std::{
    ffi::{CStr, c_int, c_void},
    io,
    os::fd::{AsRawFd, FromRawFd, OwnedFd},
    sync::OnceLock,
    thread,
};

const NAMES: [&CStr; 2] = [c"_dispatch_get_main_queue_handle_4CF", c"_dispatch_get_main_queue_port_4CF"];

unsafe extern "C" {
    safe fn loom_host_signal();
}

static QUEUE: OnceLock<Option<c_int>> = OnceLock::new();
static WATCHED: OnceLock<bool> = OnceLock::new();

fn queue() -> Option<c_int> {
    *QUEUE.get_or_init(|| {
        let symbol = NAMES.into_iter().map(|name| crate::program::symbol(name)).find(|symbol| !symbol.is_null());
        let Some(symbol) = symbol else {
            log::warn!("the program has no main queue");
            return None;
        };
        let handle = unsafe { std::mem::transmute::<*mut c_void, extern "C" fn() -> c_int>(symbol) };
        Some(handle()).filter(|queue| *queue >= 0)
    })
}

fn watch(queue: c_int) -> io::Result<()> {
    let watcher = unsafe { libc::epoll_create1(libc::EPOLL_CLOEXEC) };
    if watcher < 0 {
        return Err(io::Error::last_os_error());
    }
    let watcher = unsafe { OwnedFd::from_raw_fd(watcher) };
    let mut filled = libc::epoll_event { events: (libc::EPOLLIN | libc::EPOLLET) as u32, u64: 0 };
    if unsafe { libc::epoll_ctl(watcher.as_raw_fd(), libc::EPOLL_CTL_ADD, queue, &mut filled) } != 0 {
        return Err(io::Error::last_os_error());
    }
    thread::Builder::new().name("Main queue".into()).spawn(move || {
        let mut event = libc::epoll_event { events: 0, u64: 0 };
        loop {
            if unsafe { libc::epoll_wait(watcher.as_raw_fd(), &mut event, 1, -1) } > 0 {
                loom_host_signal();
            }
        }
    })?;
    Ok(())
}

#[ffi_export]
pub fn loom_host_watch_main_queue() -> bool {
    *WATCHED.get_or_init(|| queue().is_some_and(|queue| watch(queue).inspect_err(|error| log::error!("main queue: {error}")).is_ok()))
}

#[ffi_export]
pub fn loom_host_main_queue_waits() -> bool {
    let Some(queue) = queue() else { return false };
    let mut entry = libc::pollfd { fd: queue, events: libc::POLLIN, revents: 0 };
    unsafe { libc::poll(&mut entry, 1, 0) > 0 }
}
