use super::APARTMENT;
use std::{
    ffi::c_void,
    mem::transmute,
    ptr::null_mut,
    slice,
    sync::LazyLock,
};
use windows::{
    Security::Credentials::UI::UserConsentVerifier,
    Win32::{
        Devices::BiometricFramework::{WINBIO_IDENTITY, WINBIO_IDENTITY_0, WINBIO_IDENTITY_0_0, WINBIO_POOL_SYSTEM, WINBIO_UNIT_SCHEMA},
        Foundation::{CloseHandle, FreeLibrary, HANDLE, HMODULE, HWND},
        Security::{CopySid, GetLengthSid, GetTokenInformation, PSID, TOKEN_QUERY, TOKEN_USER, TokenUser},
        System::{
            LibraryLoader::{GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW},
            Threading::{GetCurrentProcess, GetCurrentProcessId, OpenProcessToken},
            WinRT::IUserConsentVerifierInterop,
        },
        UI::WindowsAndMessaging::{GA_ROOT, GetAncestor, GetForegroundWindow, GetWindowThreadProcessId, IsWindow},
    },
    core::{GUID, HRESULT, HSTRING, Interface, PCSTR, Result, factory, s, w},
};

pub const FACE: u32 = 0x02;
pub const FINGERPRINT: u32 = 0x08;
pub const IRIS: u32 = 0x10;
pub const ALL_FACTORS: u32 = FACE | FINGERPRINT | IRIS;

const WINBIO_ID_TYPE_SID: u32 = 3;
const WINBIO_FLAG_DEFAULT: u32 = 0;
const WINBIO_DB_DEFAULT: *const GUID = 1usize as *const GUID;
const MAX_SID_BYTES: usize = 68;

type EnumUnitsFn = unsafe extern "system" fn(u32, *mut *mut WINBIO_UNIT_SCHEMA, *mut usize) -> HRESULT;
type OpenSessionFn = unsafe extern "system" fn(u32, u32, u32, *mut u32, usize, *const GUID, *mut u32) -> HRESULT;
type CloseSessionFn = unsafe extern "system" fn(u32) -> HRESULT;
type EnumEnrollmentsFn = unsafe extern "system" fn(u32, u32, *mut WINBIO_IDENTITY, *mut *mut u8, *mut usize) -> HRESULT;
type FreeFn = unsafe extern "system" fn(*mut c_void) -> HRESULT;

struct Library(HMODULE);

impl Drop for Library {
    fn drop(&mut self) {
        let _ = unsafe { FreeLibrary(self.0) };
    }
}

struct OwnedHandle(HANDLE);

impl Drop for OwnedHandle {
    fn drop(&mut self) {
        let _ = unsafe { CloseHandle(self.0) };
    }
}

struct BioBuffer {
    free: FreeFn,
    ptr: *mut c_void,
}

impl Drop for BioBuffer {
    fn drop(&mut self) {
        if !self.ptr.is_null() {
            let _ = unsafe { (self.free)(self.ptr) };
        }
    }
}

struct BioSession {
    close: CloseSessionFn,
    handle: u32,
}

impl Drop for BioSession {
    fn drop(&mut self) {
        if self.handle != 0 {
            let _ = unsafe { (self.close)(self.handle) };
        }
    }
}

struct WinBio {
    _library: Library,
    enum_units: EnumUnitsFn,
    open_session: OpenSessionFn,
    close_session: CloseSessionFn,
    enum_enrollments: EnumEnrollmentsFn,
    free: FreeFn,
}

impl WinBio {
    fn load() -> Option<Self> {
        let module = unsafe { LoadLibraryExW(w!("winbio.dll"), None, LOAD_LIBRARY_SEARCH_SYSTEM32) }.ok()?;
        let library = Library(module);
        unsafe {
            let symbol = |name: PCSTR| GetProcAddress(library.0, name);
            Some(Self {
                enum_units: transmute(symbol(s!("WinBioEnumBiometricUnits"))?),
                open_session: transmute(symbol(s!("WinBioOpenSession"))?),
                close_session: transmute(symbol(s!("WinBioCloseSession"))?),
                enum_enrollments: transmute(symbol(s!("WinBioEnumEnrollments"))?),
                free: transmute(symbol(s!("WinBioFree"))?),
                _library: library,
            })
        }
    }
}

pub fn ensure_apartment() {
    LazyLock::force(&APARTMENT);
}

fn current_user_identity() -> Option<WINBIO_IDENTITY> {
    unsafe {
        let mut raw_token = HANDLE::default();
        OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut raw_token).ok()?;
        let token = OwnedHandle(raw_token);
        let mut needed = 0u32;
        let _ = GetTokenInformation(token.0, TokenUser, None, 0, &mut needed);
        if needed == 0 {
            return None;
        }
        let mut buffer = vec![0u8; needed as usize];
        GetTokenInformation(token.0, TokenUser, Some(buffer.as_mut_ptr().cast()), needed, &mut needed).ok()?;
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
    let Some(bio) = WinBio::load() else { return (0, 0) };
    let mut raw_units: *mut WINBIO_UNIT_SCHEMA = null_mut();
    let mut count = 0usize;
    let status = unsafe { (bio.enum_units)(ALL_FACTORS, &mut raw_units, &mut count) };
    let _units_guard = BioBuffer { free: bio.free, ptr: raw_units.cast() };
    if status.is_err() || raw_units.is_null() || count == 0 {
        return (0, 0);
    }
    let units = unsafe { slice::from_raw_parts(raw_units, count) };
    let mut present = 0u32;
    for unit in units {
        present |= unit.BiometricFactor & ALL_FACTORS;
    }
    let Some(mut identity) = current_user_identity() else {
        return (present, 0);
    };
    let mut enrolled = 0u32;
    for factor in [FACE, FINGERPRINT, IRIS] {
        if present & factor == 0 {
            continue;
        }
        let mut session_handle = 0u32;
        let opened = unsafe {
            (bio.open_session)(
                factor,
                WINBIO_POOL_SYSTEM.0,
                WINBIO_FLAG_DEFAULT,
                null_mut(),
                0,
                WINBIO_DB_DEFAULT,
                &mut session_handle,
            )
        };
        if opened.is_err() || session_handle == 0 {
            continue;
        }
        let _session_guard = BioSession { close: bio.close_session, handle: session_handle };
        for unit in units {
            if unit.BiometricFactor != factor {
                continue;
            }
            let mut sub_factors: *mut u8 = null_mut();
            let mut sub_count = 0usize;
            let queried = unsafe { (bio.enum_enrollments)(session_handle, unit.UnitId, &mut identity, &mut sub_factors, &mut sub_count) };
            let _sub_guard = BioBuffer { free: bio.free, ptr: sub_factors.cast() };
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
