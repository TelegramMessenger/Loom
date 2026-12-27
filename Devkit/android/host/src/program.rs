use android_activity::AndroidApp;
use android_logger::Config;
use anyhow::Context as _;
use log::LevelFilter;
use std::{
    env,
    ffi::{CStr, c_void},
    path::Path,
    ptr::null_mut,
    sync::atomic::{AtomicPtr, Ordering},
};

const TAG: &str = "Telegram";
const PROGRAM: &CStr = c"libTelegram.so";
const ENTRY: &CStr = c"telegram_android_main";

static LOADED: AtomicPtr<c_void> = AtomicPtr::new(null_mut());

pub fn symbol(name: &CStr) -> *mut c_void {
    let program = LOADED.load(Ordering::Acquire);
    let found = if program.is_null() { null_mut() } else { unsafe { libc::dlsym(program, name.as_ptr()) } };
    if found.is_null() { unsafe { libc::dlsym(libc::RTLD_DEFAULT, name.as_ptr()) } } else { found }
}

fn loader_error() -> String {
    let error = unsafe { libc::dlerror() };
    if error.is_null() { "unknown error".to_owned() } else { unsafe { CStr::from_ptr(error) }.to_string_lossy().into_owned() }
}

fn set(name: &str, value: &Path) {
    unsafe { env::set_var(name, value) };
}

fn prepare() -> anyhow::Result<()> {
    let files = gpui_platform::app().internal_data_path().context("the app has no folder")?;
    let folder = crate::resources::unpack(&files)?;
    set("LOOM_ANDROID_FILES", &files);
    set("LOOM_ANDROID_APP", &folder);
    set("HOME", &files);
    set("TMPDIR", &gpui_platform::cache_path().context("the app has no cache folder")?);
    env::set_current_dir(&folder)?;
    Ok(())
}

fn start() -> anyhow::Result<()> {
    let program = unsafe { libc::dlopen(PROGRAM.as_ptr(), libc::RTLD_NOW | libc::RTLD_GLOBAL) };
    anyhow::ensure!(!program.is_null(), "dlopen: {}", loader_error());
    LOADED.store(program, Ordering::Release);
    let entry = unsafe { libc::dlsym(program, ENTRY.as_ptr()) };
    anyhow::ensure!(!entry.is_null(), "dlsym: {}", loader_error());
    let entry = unsafe { std::mem::transmute::<*mut c_void, extern "C" fn()>(entry) };
    entry();
    Ok(())
}

#[unsafe(no_mangle)]
fn android_main(app: AndroidApp) {
    android_logger::init_once(Config::default().with_tag(TAG).with_max_level(LevelFilter::Info));
    std::panic::set_hook(Box::new(|panic| log::error!("{panic}")));
    let ended = gpui_platform::init(&app)
        .and_then(|()| Ok(crate::output::redirect()?))
        .and_then(|()| prepare())
        .and_then(|()| start());
    gpui_platform::end();
    if let Err(error) = &ended {
        log::error!("{error:#}");
    }
    unsafe { libc::_exit(ended.is_err().into()) }
}
