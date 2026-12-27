use libc::{EAGAIN, EINVAL, c_int, c_void, pthread_key_t};
use std::{
    ptr::null_mut,
    sync::atomic::{AtomicPtr, AtomicU32, AtomicUsize, Ordering},
};

type Destructor = unsafe extern "C" fn(*mut c_void);

const CAPACITY: usize = 1024;
const PASSES: usize = 4;

static COUNT: AtomicUsize = AtomicUsize::new(1);
static DESTRUCTORS: [AtomicPtr<c_void>; CAPACITY] = [const { AtomicPtr::new(null_mut()) }; CAPACITY];
static SHARED: AtomicU32 = AtomicU32::new(0);
static HAS_SHARED: AtomicU32 = AtomicU32::new(0);

unsafe extern "C" {
    fn __real_pthread_key_create(key: *mut pthread_key_t, destructor: Option<Destructor>) -> c_int;
    fn __real_pthread_key_delete(key: pthread_key_t) -> c_int;
    fn __real_pthread_getspecific(key: pthread_key_t) -> *mut c_void;
    fn __real_pthread_setspecific(key: pthread_key_t, value: *const c_void) -> c_int;
}

fn shared() -> Option<pthread_key_t> {
    (HAS_SHARED.load(Ordering::Acquire) == 1).then(|| SHARED.load(Ordering::Relaxed) as pthread_key_t)
}

fn make_shared() -> c_int {
    if shared().is_some() {
        return 0;
    }
    let mut key: pthread_key_t = 0;
    let result = unsafe { __real_pthread_key_create(&mut key, Some(end_thread)) };
    if result != 0 {
        return result;
    }
    if HAS_SHARED.compare_exchange(0, 2, Ordering::AcqRel, Ordering::Acquire).is_ok() {
        SHARED.store(key as u32, Ordering::Relaxed);
        HAS_SHARED.store(1, Ordering::Release);
    } else {
        unsafe { __real_pthread_key_delete(key) };
        while shared().is_none() {
            std::hint::spin_loop();
        }
    }
    0
}

unsafe extern "C" fn end_thread(values: *mut c_void) {
    let Some(shared) = shared() else { return };
    let slots = values.cast::<*mut c_void>();
    unsafe { __real_pthread_setspecific(shared, values) };
    for _ in 0..PASSES {
        let mut found = false;
        for index in 1..COUNT.load(Ordering::Acquire).min(CAPACITY) {
            let value = unsafe { slots.add(index).replace(null_mut()) };
            let destructor = DESTRUCTORS[index].load(Ordering::Acquire);
            if !value.is_null() && !destructor.is_null() {
                found = true;
                unsafe { std::mem::transmute::<*mut c_void, Destructor>(destructor)(value) };
            }
        }
        if !found {
            break;
        }
    }
    unsafe {
        __real_pthread_setspecific(shared, null_mut());
        libc::free(values);
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn __wrap_pthread_key_create(key: *mut pthread_key_t, destructor: Option<Destructor>) -> c_int {
    let result = make_shared();
    if result != 0 {
        return result;
    }
    let index = COUNT.fetch_add(1, Ordering::AcqRel);
    if index >= CAPACITY {
        return EAGAIN;
    }
    DESTRUCTORS[index].store(destructor.map_or(null_mut(), |destructor| destructor as *mut c_void), Ordering::Release);
    unsafe { *key = index as pthread_key_t };
    0
}

#[unsafe(no_mangle)]
unsafe extern "C" fn __wrap_pthread_key_delete(key: pthread_key_t) -> c_int {
    let Some(destructor) = DESTRUCTORS.get(key as usize) else { return EINVAL };
    destructor.store(null_mut(), Ordering::Release);
    0
}

#[unsafe(no_mangle)]
unsafe extern "C" fn __wrap_pthread_getspecific(key: pthread_key_t) -> *mut c_void {
    let Some(shared) = shared().filter(|_| (key as usize) < CAPACITY) else { return null_mut() };
    let slots = unsafe { __real_pthread_getspecific(shared) }.cast::<*mut c_void>();
    if slots.is_null() { null_mut() } else { unsafe { slots.add(key as usize).read() } }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn __wrap_pthread_setspecific(key: pthread_key_t, value: *const c_void) -> c_int {
    let Some(shared) = shared().filter(|_| (key as usize) < CAPACITY) else { return EINVAL };
    let mut slots = unsafe { __real_pthread_getspecific(shared) }.cast::<*mut c_void>();
    if slots.is_null() {
        if value.is_null() {
            return 0;
        }
        slots = unsafe { libc::calloc(CAPACITY, size_of::<*mut c_void>()) }.cast();
        if slots.is_null() {
            return libc::ENOMEM;
        }
        let result = unsafe { __real_pthread_setspecific(shared, slots.cast()) };
        if result != 0 {
            unsafe { libc::free(slots.cast()) };
            return result;
        }
    }
    unsafe { slots.add(key as usize).write(value.cast_mut()) };
    0
}
