use loom_win32_shell::hello::{biometric_factors, ensure_apartment, owned_foreground_window, request_for_window};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    sync::{LazyLock, Mutex, MutexGuard, PoisonError},
    thread,
};
use windows::Security::Credentials::UI::{UserConsentVerificationResult, UserConsentVerifier, UserConsentVerifierAvailability};
use windows_future::IAsyncOperation;

const AVAILABLE: i32 = UserConsentVerifierAvailability::Available.0;
const DEVICE_NOT_PRESENT: i32 = UserConsentVerifierAvailability::DeviceNotPresent.0;
const CANCELED: i32 = UserConsentVerificationResult::Canceled.0;

#[derive(Default)]
struct Active {
    cancelled: bool,
    operation: Option<IAsyncOperation<UserConsentVerificationResult>>,
}

static REQUESTS: LazyLock<Mutex<HashMap<u32, Active>>> = LazyLock::new(Mutex::default);

fn requests() -> MutexGuard<'static, HashMap<u32, Active>> {
    REQUESTS.lock().unwrap_or_else(PoisonError::into_inner)
}

fn availability() -> i32 {
    ensure_apartment();
    UserConsentVerifier::CheckAvailabilityAsync()
        .and_then(|operation| operation.join())
        .map_or(DEVICE_NOT_PRESENT, |value| value.0)
}

fn finish(id: u32, result: i32, reply: extern "C" fn(u32, i32)) {
    let should_reply = requests().remove(&id).is_some_and(|entry| !entry.cancelled);
    if should_reply {
        reply(id, result);
    }
}

fn run_verification(id: u32, window: u64, message: String, reply: extern "C" fn(u32, i32)) {
    if requests().get(&id).is_none_or(|entry| entry.cancelled) {
        requests().remove(&id);
        return;
    }
    let Some(hwnd) = owned_foreground_window(window) else {
        let code = if window != 0 {
            CANCELED
        } else {
            let current = availability();
            if current == AVAILABLE { CANCELED } else { current }
        };
        finish(id, code, reply);
        return;
    };
    let operation = match request_for_window::<IAsyncOperation<UserConsentVerificationResult>>(hwnd, &message) {
        Ok(operation) => operation,
        Err(_) => {
            finish(id, DEVICE_NOT_PRESENT, reply);
            return;
        }
    };
    let already_cancelled = {
        let mut guard = requests();
        match guard.get_mut(&id) {
            Some(entry) if !entry.cancelled => {
                entry.operation = Some(operation.clone());
                false
            }
            _ => {
                guard.remove(&id);
                true
            }
        }
    };
    if already_cancelled {
        let _ = operation.Cancel();
        return;
    }
    let result = operation.join().map_or(CANCELED, |value| value.0);
    finish(id, result, reply);
}

#[ffi_export]
pub fn loom_hello_state(id: u32, reply: extern "C" fn(u32, i32, u32, u32)) -> bool {
    thread::Builder::new()
        .name("loom-hello-state".into())
        .spawn(move || {
            let state = availability();
            let (present, enrolled) = biometric_factors();
            reply(id, state, present, enrolled);
        })
        .is_ok()
}

#[ffi_export]
pub fn loom_hello_verify(id: u32, window: u64, message: char_p::Ref<'_>, reply: extern "C" fn(u32, i32)) -> bool {
    let message = message.to_string();
    requests().insert(id, Active::default());
    let started = thread::Builder::new()
        .name("loom-hello-verify".into())
        .spawn(move || run_verification(id, window, message, reply))
        .is_ok();
    if !started {
        requests().remove(&id);
    }
    started
}

#[ffi_export]
pub fn loom_hello_cancel(id: u32) {
    let operation = {
        let mut guard = requests();
        if let Some(entry) = guard.get_mut(&id) {
            entry.cancelled = true;
            entry.operation.take()
        } else {
            None
        }
    };
    if let Some(operation) = operation {
        let _ = operation.Cancel();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_win32_shell::hello::ALL_FACTORS;
    use std::{
        sync::mpsc::{Sender, channel},
        time::Duration,
    };
    use winsafe::HWND;

    static STATE_TX: LazyLock<Mutex<Option<Sender<(u32, i32, u32, u32)>>>> = LazyLock::new(Mutex::default);
    static VERIFY_TX: LazyLock<Mutex<Option<Sender<(u32, i32)>>>> = LazyLock::new(Mutex::default);

    extern "C" fn on_state(id: u32, availability: i32, present: u32, enrolled: u32) {
        if let Some(tx) = STATE_TX.lock().unwrap().as_ref() {
            let _ = tx.send((id, availability, present, enrolled));
        }
    }

    extern "C" fn on_verify(id: u32, result: i32) {
        if let Some(tx) = VERIFY_TX.lock().unwrap().as_ref() {
            let _ = tx.send((id, result));
        }
    }

    #[test]
    fn state_reports_valid_availability_and_factors() {
        let (tx, rx) = channel();
        *STATE_TX.lock().unwrap() = Some(tx);
        assert!(loom_hello_state(42, on_state));
        let (id, avail, present, enrolled) = rx.recv_timeout(Duration::from_secs(10)).expect("state reply");
        *STATE_TX.lock().unwrap() = None;
        assert_eq!(id, 42);
        assert!((0..=4).contains(&avail), "unexpected availability {avail}");
        assert_eq!(present & !ALL_FACTORS, 0);
        assert_eq!(enrolled & !present, 0);
    }

    #[test]
    fn foreign_window_refuses_verification_without_prompt() {
        let (tx, rx) = channel();
        *VERIFY_TX.lock().unwrap() = Some(tx);
        let desktop = HWND::GetDesktopWindow().ptr() as u64;
        let text = char_p::Box::try_from("Verify".to_owned()).unwrap();
        assert!(loom_hello_verify(77, desktop, text.as_ref(), on_verify));
        let (id, result) = rx.recv_timeout(Duration::from_secs(10)).expect("verify reply");
        *VERIFY_TX.lock().unwrap() = None;
        assert_eq!((id, result), (77, CANCELED));
    }

    #[test]
    fn cancelling_unknown_id_is_safe() {
        loom_hello_cancel(999_999);
    }
}
