use std::{
    ffi::c_void,
    os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle},
    ptr::{null_mut, with_exposed_provenance_mut},
    sync::{Arc, OnceLock},
    thread::{Builder, JoinHandle},
};
use windows::{
    Win32::{
        Foundation::{HANDLE, WAIT_EVENT, WAIT_OBJECT_0, WAIT_TIMEOUT},
        System::{
            Memory::{
                CreateMemoryResourceNotification, HighMemoryResourceNotification,
                LowMemoryResourceNotification,
            },
            Power::{
                DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS, HPOWERNOTIFY, PowerSettingRegisterNotification,
                PowerSettingUnregisterNotification,
            },
            SystemServices::{GUID_ACDC_POWER_SOURCE, GUID_BATTERY_PERCENTAGE_REMAINING},
            Threading::{
                CreateEventW, INFINITE, SetEvent, WaitForMultipleObjects, WaitForSingleObject,
            },
        },
        UI::WindowsAndMessaging::DEVICE_NOTIFY_CALLBACK,
    },
    core::{GUID, Result},
};

const PAUSE: u32 = 10_000;
const SETTINGS: [GUID; 2] = [GUID_ACDC_POWER_SOURCE, GUID_BATTERY_PERCENTAGE_REMAINING];

type Changed = extern "C" fn();

static RECIPIENT: OnceLock<usize> = OnceLock::new();
static POWER_CHANGED: OnceLock<Changed> = OnceLock::new();

extern "system" fn power_changed(_: *const c_void, _: u32, _: *const c_void) -> u32 {
    if let Some(changed) = POWER_CHANGED.get() {
        changed();
    }
    0
}

pub struct PowerWatch(Vec<HPOWERNOTIFY>);

impl PowerWatch {
    pub fn new(changed: Changed) -> Self {
        POWER_CHANGED.get_or_init(|| changed);
        let recipient = *RECIPIENT.get_or_init(|| {
            let parameters = DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS {
                Callback: Some(power_changed),
                Context: null_mut(),
            };
            Box::into_raw(Box::new(parameters)).expose_provenance()
        });
        let recipient = HANDLE(with_exposed_provenance_mut(recipient));
        let register = |setting: &GUID| {
            let mut handle = null_mut();
            let error = unsafe {
                PowerSettingRegisterNotification(
                    setting,
                    DEVICE_NOTIFY_CALLBACK,
                    recipient,
                    &mut handle,
                )
            };
            error.is_ok().then_some(HPOWERNOTIFY(handle as isize))
        };
        Self(SETTINGS.iter().filter_map(register).collect())
    }
}

impl Drop for PowerWatch {
    fn drop(&mut self) {
        for handle in &self.0 {
            let _ = unsafe { PowerSettingUnregisterNotification(*handle) };
        }
    }
}

fn raw(handle: &OwnedHandle) -> HANDLE {
    HANDLE(handle.as_raw_handle())
}

fn memory(low: bool) -> Result<OwnedHandle> {
    let level = if low {
        LowMemoryResourceNotification
    } else {
        HighMemoryResourceNotification
    };
    unsafe {
        Ok(OwnedHandle::from_raw_handle(
            CreateMemoryResourceNotification(level)?.0,
        ))
    }
}

pub fn memory_is(low: bool) -> bool {
    memory(low).is_ok_and(|level| unsafe { WaitForSingleObject(raw(&level), 0) } == WAIT_OBJECT_0)
}

pub struct MemoryWatch {
    stop: Arc<OwnedHandle>,
    thread: Option<JoinHandle<()>>,
}

impl MemoryWatch {
    pub fn new(low: bool, changed: Changed) -> Result<Self> {
        let level = memory(low)?;
        let stop = Arc::new(unsafe {
            OwnedHandle::from_raw_handle(CreateEventW(None, true, false, None)?.0)
        });
        let stopped = stop.clone();
        let watch = move || {
            while unsafe { WaitForMultipleObjects(&[raw(&stopped), raw(&level)], false, INFINITE) }
                == WAIT_EVENT(WAIT_OBJECT_0.0 + 1)
            {
                changed();
                if unsafe { WaitForSingleObject(raw(&stopped), PAUSE) } != WAIT_TIMEOUT {
                    break;
                }
            }
        };
        Ok(Self {
            stop,
            thread: Some(Builder::new().name("loom-memory".into()).spawn(watch)?),
        })
    }
}

impl Drop for MemoryWatch {
    fn drop(&mut self) {
        if unsafe { SetEvent(raw(&self.stop)) }.is_ok() {
            let _ = self.thread.take().map(JoinHandle::join);
        }
    }
}
