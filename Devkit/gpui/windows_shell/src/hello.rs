use super::APARTMENT;
use std::{
    ffi::c_void,
    ptr::null_mut,
    slice,
    sync::LazyLock,
};
use windows::{
    Security::Credentials::UI::UserConsentVerifier,
    Win32::{
        Devices::BiometricFramework::{
            WINBIO_IDENTITY, WINBIO_IDENTITY_0, WINBIO_IDENTITY_0_0, WINBIO_POOL_SYSTEM, WINBIO_UNIT_SCHEMA, WinBioCloseSession,
            WinBioEnumBiometricUnits, WinBioEnumEnrollments, WinBioFree, WinBioOpenSession,
        },
        Foundation::{CloseHandle, HANDLE, HWND},
        Security::{CopySid, GetLengthSid, GetTokenInformation, PSID, TOKEN_QUERY, TOKEN_USER, TokenUser},
        System::{
            Threading::{GetCurrentProcess, GetCurrentProcessId, OpenProcessToken},
            WinRT::IUserConsentVerifierInterop,
        },
        UI::WindowsAndMessaging::{GA_ROOT, GetAncestor, GetForegroundWindow, GetWindowThreadProcessId, IsWindow},
    },
    core::{GUID, HSTRING, Interface, Result, factory},
};

pub const FACE: u32 = 0x02;
pub const FINGERPRINT: u32 = 0x08;
pub const IRIS: u32 = 0x10;
pub const ALL_FACTORS: u32 = FACE | FINGERPRINT | IRIS;

const WINBIO_ID_TYPE_SID: u32 = 3;
const WINBIO_FLAG_DEFAULT: u32 = 0;
const WINBIO_DB_DEFAULT: *const GUID = 1usize as *const GUID;
const MAX_SID_BYTES: usize = 68;

struct OwnedHandle(HANDLE);

impl Drop for OwnedHandle {
    fn drop(&mut self) {
        let _ = unsafe { CloseHandle(self.0) };
    }
}

struct BioBuffer(*const c_void);

impl Drop for BioBuffer {
    fn drop(&mut self) {
        if !self.0.is_null() {
            let _ = unsafe { WinBioFree(self.0) };
        }
    }
}

struct BioSession(u32);

impl Drop for BioSession {
    fn drop(&mut self) {
        if self.0 != 0 {
            let _ = unsafe { WinBioCloseSession(self.0) };
        }
    }
}

pub fn ensure_apartment() {
    LazyLock::force(&APARTMENT);
}

fn current_user_identity() -> Option<WINBIO_IDENTITY> {
    const { assert!(align_of::<u64>() >= align_of::<TOKEN_USER>()) };
    unsafe {
        let mut raw_token = HANDLE::default();
        OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut raw_token).ok()?;
        let token = OwnedHandle(raw_token);
        let mut needed = 0u32;
        let _ = GetTokenInformation(token.0, TokenUser, None, 0, &mut needed);
        let needed = needed as usize;
        if needed < size_of::<TOKEN_USER>() {
            return None;
        }
        let words = needed.div_ceil(size_of::<u64>());
        let mut buffer = vec![0u64; words];
        let mut actual = 0u32;
        GetTokenInformation(token.0, TokenUser, Some(buffer.as_mut_ptr().cast()), (words * size_of::<u64>()) as u32, &mut actual).ok()?;
        if (actual as usize) < size_of::<TOKEN_USER>() {
            return None;
        }
        let user = &*(buffer.as_ptr() as *const TOKEN_USER);
        let sid = user.User.Sid;
        let sid_len = GetLengthSid(sid) as usize;
        if sid_len == 0 || sid_len > MAX_SID_BYTES {
            return None;
        }
        let mut sid_data = [0u8; MAX_SID_BYTES];
        CopySid(sid_len as u32, PSID(sid_data.as_mut_ptr().cast()), sid).ok()?;
        Some(WINBIO_IDENTITY {
            Type: WINBIO_ID_TYPE_SID,
            Value: WINBIO_IDENTITY_0 {
                AccountSid: WINBIO_IDENTITY_0_0 { Size: sid_len as u32, Data: sid_data },
            },
        })
    }
}

pub fn biometric_factors() -> (u32, u32) {
    ensure_apartment();
    let mut raw_units: *mut WINBIO_UNIT_SCHEMA = null_mut();
    let mut count = 0usize;
    let status = unsafe { WinBioEnumBiometricUnits(ALL_FACTORS, &mut raw_units, &mut count) };
    let _units_guard = BioBuffer(raw_units.cast());
    if status.is_err() || raw_units.is_null() || count == 0 {
        return (0, 0);
    }
    let units = unsafe { slice::from_raw_parts(raw_units, count) };
    let mut present = 0u32;
    for unit in units {
        present |= unit.BiometricFactor & ALL_FACTORS;
    }
    let Some(identity) = current_user_identity() else {
        return (present, 0);
    };
    let mut enrolled = 0u32;
    for factor in [FACE, FINGERPRINT, IRIS] {
        if present & factor == 0 {
            continue;
        }
        let Ok(session_handle) = (unsafe { WinBioOpenSession(factor, WINBIO_POOL_SYSTEM, WINBIO_FLAG_DEFAULT, None, Some(WINBIO_DB_DEFAULT)) }) else {
            continue;
        };
        if session_handle == 0 {
            continue;
        }
        let _session_guard = BioSession(session_handle);
        for unit in units {
            if unit.BiometricFactor != factor {
                continue;
            }
            let mut sub_factors: *mut u8 = null_mut();
            let mut sub_count = 0usize;
            let queried = unsafe { WinBioEnumEnrollments(session_handle, unit.UnitId, &identity, &mut sub_factors, Some(&mut sub_count)) };
            let _sub_guard = BioBuffer(sub_factors.cast());
            if queried.is_ok() && sub_count > 0 {
                enrolled |= factor;
                break;
            }
        }
    }
    (present, enrolled & present)
}

fn window_pid(window: HWND) -> u32 {
    let mut pid = 0u32;
    unsafe { GetWindowThreadProcessId(window, Some(&mut pid)) };
    pid
}

fn root_window(window: HWND) -> HWND {
    let root = unsafe { GetAncestor(window, GA_ROOT) };
    if root.0.is_null() { window } else { root }
}

pub fn owned_foreground_window(requested: u64) -> Option<u64> {
    let foreground = unsafe { GetForegroundWindow() };
    if foreground.0.is_null() {
        return None;
    }
    let current = unsafe { GetCurrentProcessId() };
    if window_pid(foreground) != current {
        return None;
    }
    if requested != 0 {
        let target = HWND(requested as _);
        if !unsafe { IsWindow(Some(target)) }.as_bool() || window_pid(target) != current {
            return None;
        }
        if root_window(foreground) != root_window(target) {
            return None;
        }
        Some(requested)
    } else {
        Some(root_window(foreground).0 as u64)
    }
}

pub fn request_for_window<T: Interface>(window: u64, message: &str) -> Result<T> {
    ensure_apartment();
    unsafe { factory::<UserConsentVerifier, IUserConsentVerifierInterop>()?.RequestVerificationForWindowAsync(HWND(window as _), &HSTRING::from(message)) }
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows::Win32::UI::WindowsAndMessaging::GetDesktopWindow;

    #[test]
    fn current_user_sid_builds_valid_winbio_identity() {
        let identity = current_user_identity().expect("current user SID");
        assert_eq!(identity.Type, WINBIO_ID_TYPE_SID);
        let size = unsafe { identity.Value.AccountSid.Size } as usize;
        assert!(size > 0 && size <= MAX_SID_BYTES);
    }

    #[test]
    fn biometric_factors_are_valid_subsets() {
        let (present, enrolled) = biometric_factors();
        assert_eq!(present & !ALL_FACTORS, 0);
        assert_eq!(enrolled & !present, 0);
    }

    #[test]
    fn foreign_and_desktop_windows_are_refused() {
        let desktop = unsafe { GetDesktopWindow() }.0 as u64;
        assert_eq!(owned_foreground_window(desktop), None);
        assert_eq!(owned_foreground_window(0xDEAD_BEEF), None);
    }
}
