use super::audio::lock;
use loom_win32_shell::resources::{MemoryWatch, PowerWatch, memory_is};
use safer_ffi::prelude::*;
use std::sync::Mutex;

static POWER: Mutex<Option<PowerWatch>> = Mutex::new(None);
static MEMORY: Mutex<Option<MemoryWatch>> = Mutex::new(None);

#[ffi_export]
pub fn loom_power_observe(changed: extern "C" fn()) {
    *lock(&POWER) = Some(PowerWatch::new(changed));
}

#[ffi_export]
pub fn loom_power_stop() {
    *lock(&POWER) = None;
}

#[ffi_export]
pub fn loom_memory_low() -> bool {
    memory_is(true)
}

#[ffi_export]
pub fn loom_memory_observe(low: extern "C" fn()) {
    *lock(&MEMORY) = MemoryWatch::new(true, low).ok();
}

#[ffi_export]
pub fn loom_memory_stop() {
    *lock(&MEMORY) = None;
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        sync::atomic::{AtomicU32, Ordering::SeqCst},
        thread::sleep,
        time::{Duration, Instant},
    };

    #[track_caller]
    fn wait(calls: &AtomicU32) {
        let start = Instant::now();
        while calls.load(SeqCst) == 0 {
            assert!(
                start.elapsed() < Duration::from_secs(5),
                "Windows reported nothing"
            );
            sleep(Duration::from_millis(10));
        }
    }

    #[test]
    fn power_settings_are_reported_until_the_watch_stops() {
        static CALLS: AtomicU32 = AtomicU32::new(0);
        extern "C" fn changed() {
            CALLS.fetch_add(1, SeqCst);
        }
        loom_power_observe(changed);
        wait(&CALLS);
        for _ in 0..50 {
            loom_power_observe(changed);
            loom_power_stop();
        }
        let calls = CALLS.load(SeqCst);
        sleep(Duration::from_millis(300));
        assert_eq!(CALLS.load(SeqCst), calls);
        CALLS.store(0, SeqCst);
        loom_power_observe(changed);
        wait(&CALLS);
        loom_power_stop();
    }

    #[test]
    fn a_memory_level_is_reported_once_while_it_lasts_and_the_watch_stops_at_once() {
        static CALLS: AtomicU32 = AtomicU32::new(0);
        extern "C" fn reached() {
            CALLS.fetch_add(1, SeqCst);
        }
        assert!(memory_is(false) && !loom_memory_low());
        loom_memory_observe(reached);
        assert!(lock(&MEMORY).is_some());
        sleep(Duration::from_millis(100));
        assert_eq!(CALLS.load(SeqCst), 0);
        let start = Instant::now();
        loom_memory_stop();
        assert!(lock(&MEMORY).is_none());
        let watch = MemoryWatch::new(false, reached).unwrap();
        wait(&CALLS);
        sleep(Duration::from_millis(300));
        drop(watch);
        assert_eq!(CALLS.load(SeqCst), 1);
        assert!(start.elapsed() < Duration::from_secs(8));
    }
}
