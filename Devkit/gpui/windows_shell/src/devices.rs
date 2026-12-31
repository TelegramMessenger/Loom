use std::cmp::Ordering;
use windows::Win32::{
    Globalization::{CompareStringEx, FindNLSStringEx, FIND_FROMSTART, LINGUISTIC_IGNORECASE, NORM_IGNORECASE, NORM_LINGUISTIC_CASING, SORT_STRINGSORT},
    Media::Audio::{IMMDeviceEnumerator, MMDeviceEnumerator, WAVEINCAPSW, WAVEOUTCAPSW, eCapture, eCommunications, eRender, waveInGetDevCapsW, waveOutGetDevCapsW},
    System::Com::{CLSCTX_ALL, CoCreateInstance, CoTaskMemFree},
};
use windows::core::PCWSTR;

fn units(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

pub fn name_order(left: &str, right: &str) -> Ordering {
    let flags = NORM_IGNORECASE | NORM_LINGUISTIC_CASING | SORT_STRINGSORT;
    let answer = unsafe { CompareStringEx(PCWSTR::null(), flags, &units(left), &units(right), None, None, None) };
    answer.0.cmp(&2)
}

pub fn contains_ignoring_case(text: &str, part: &str) -> bool {
    let flags = FIND_FROMSTART | LINGUISTIC_IGNORECASE.0;
    unsafe { FindNLSStringEx(PCWSTR::null(), flags, &units(text), &units(part), None, None, None, Default::default()) >= 0 }
}

pub fn communications_endpoint(capture: bool) -> Option<String> {
    std::sync::LazyLock::force(&super::APARTMENT);
    unsafe {
        let devices: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL).ok()?;
        let device = match devices.GetDefaultAudioEndpoint(if capture { eCapture } else { eRender }, eCommunications) {
            Ok(device) => device,
            Err(error) => return (error.code().0 as u32 == 0x8007_0490).then(String::new),
        };
        let id = device.GetId().ok()?;
        let text = id.to_string().unwrap_or_default();
        CoTaskMemFree(Some(id.0.cast()));
        Some(text)
    }
}

fn wave_text(name: [u16; 32]) -> Option<String> {
    let units: Vec<u16> = name.into_iter().take_while(|unit| *unit != 0).collect();
    (!units.is_empty()).then(|| String::from_utf16_lossy(&units))
}

pub fn wave_name(capture: bool) -> Option<String> {
    if capture {
        let mut caps = WAVEINCAPSW::default();
        let failed = unsafe { waveInGetDevCapsW(0, &mut caps, size_of::<WAVEINCAPSW>() as u32) };
        let name = caps.szPname;
        return (failed == 0).then_some(name).and_then(wave_text);
    }
    let mut caps = WAVEOUTCAPSW::default();
    let failed = unsafe { waveOutGetDevCapsW(0, &mut caps, size_of::<WAVEOUTCAPSW>() as u32) };
    let name = caps.szPname;
    (failed == 0).then_some(name).and_then(wave_text)
}
