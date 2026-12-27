use crate::math::F4;
use crate::world_types::BodyState;
use std::cell::Cell;
use std::hint::spin_loop;
use std::ops::Range;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock, PoisonError, RwLock, TryLockError};
use std::thread::{self, Thread};

#[derive(Debug)]
#[repr(C, align(16))]
pub struct AtomicF4([AtomicU64; 2]);

impl Default for AtomicF4 {
    #[inline(always)]
    fn default() -> Self {
        Self::from_f4(F4::ZERO)
    }
}

impl AtomicF4 {
    #[inline(always)]
    fn pack(a: f32, b: f32) -> u64 {
        (a.to_bits() as u64) | ((b.to_bits() as u64) << 32)
    }

    #[inline(always)]
    pub fn from_f4(v: F4) -> Self {
        Self([
            AtomicU64::new(Self::pack(v.0[0], v.0[1])),
            AtomicU64::new(Self::pack(v.0[2], v.0[3])),
        ])
    }

    #[inline(always)]
    pub fn load(&self) -> F4 {
        let lo = self.0[0].load(Ordering::Relaxed);
        let hi = self.0[1].load(Ordering::Relaxed);
        F4([
            f32::from_bits(lo as u32),
            f32::from_bits((lo >> 32) as u32),
            f32::from_bits(hi as u32),
            f32::from_bits((hi >> 32) as u32),
        ])
    }

    #[inline(always)]
    pub fn store(&self, v: F4) {
        self.0[0].store(Self::pack(v.0[0], v.0[1]), Ordering::Relaxed);
        self.0[1].store(Self::pack(v.0[2], v.0[3]), Ordering::Relaxed);
    }
}

#[derive(Debug)]
#[repr(C, align(64))]
pub struct AtomicBodyState {
    pub v4: AtomicF4,
    pub w4: AtomicF4,
    pub dp4: AtomicF4,
    pub dq: AtomicF4,
}

impl Default for AtomicBodyState {
    fn default() -> Self {
        Self::from_state(BodyState::default())
    }
}

impl AtomicBodyState {
    #[inline(always)]
    pub fn from_state(s: BodyState) -> Self {
        Self {
            v4: AtomicF4::from_f4(s.v4),
            w4: AtomicF4::from_f4(s.w4),
            dp4: AtomicF4::from_f4(s.dp4),
            dq: AtomicF4::from_f4(s.dq),
        }
    }

    #[inline(always)]
    pub fn store_state(&self, s: BodyState) {
        self.v4.store(s.v4);
        self.w4.store(s.w4);
        self.dp4.store(s.dp4);
        self.dq.store(s.dq);
    }

    #[inline(always)]
    pub fn load_state(&self) -> BodyState {
        BodyState {
            v4: self.v4.load(),
            w4: self.w4.load(),
            dp4: self.dp4.load(),
            dq: self.dq.load(),
        }
    }
}

pub fn default_max_workers() -> usize {
    let cores = thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(2);
    (cores / 2).clamp(1, 6)
}

const SPINS: u32 = 1024;
const LEAD_SPINS: u32 = 4096;
const TASK_BITS: u32 = 16;
const CLOSED: u64 = (1 << TASK_BITS) - 1;

pub trait Work: Send + Sync + 'static {
    fn most_parts(&self) -> usize;
    fn parts(&self, task: u32) -> Range<usize>;
    fn run(&self, task: u32, part: usize, worker: usize);
}

#[repr(align(64))]
struct Padded<T>(T);

struct Helper {
    asleep: Padded<AtomicBool>,
    thread: OnceLock<Thread>,
}

struct Desk<J> {
    job: Option<J>,
    workers: usize,
    claims: Vec<AtomicU64>,
}

struct Shared<J> {
    stage: Padded<AtomicU64>,
    done: Padded<AtomicUsize>,
    broken: AtomicBool,
    shutdown: AtomicBool,
    helpers: Vec<Helper>,
    desk: RwLock<Desk<J>>,
}

pub struct Shift<'a, J> {
    job: &'a J,
    crew: Option<(&'a Shared<J>, &'a Desk<J>)>,
    called: Cell<bool>,
}

pub struct ThreadPool<J: Work> {
    max_workers: usize,
    run_lock: Mutex<()>,
    hired: OnceLock<()>,
    shared: Arc<Shared<J>>,
}

struct Closing<'a>(&'a AtomicU64);

impl Drop for Closing<'_> {
    fn drop(&mut self) {
        let turn = (self.0.load(Ordering::Relaxed) >> TASK_BITS) + 1;
        self.0.store((turn << TASK_BITS) | CLOSED, Ordering::SeqCst);
    }
}

fn is_open(stage: u64) -> bool {
    stage & CLOSED != CLOSED
}

fn wait(spins: u32, mut ready: impl FnMut() -> bool) {
    let mut turns = 0u32;
    while !ready() {
        turns += 1;
        if turns < spins {
            spin_loop();
        } else {
            thread::yield_now();
        }
    }
}

impl<J: Work> Desk<J> {
    fn take_parts(&self, shared: &Shared<J>, stage: u64, worker: usize) {
        let Some(job) = &self.job else {
            return;
        };
        let (turn, task) = (stage >> TASK_BITS, (stage & CLOSED) as u32);
        let parts = job.parts(task);
        let own = parts.start + parts.len() * worker / self.workers;
        let mut finished = 0;
        for part in (own..parts.end).chain(parts.start..own) {
            let claim = &self.claims[part];
            if claim.load(Ordering::Relaxed) < turn
                && claim.fetch_max(turn, Ordering::AcqRel) < turn
            {
                job.run(task, part, worker);
                finished += 1;
            }
        }
        if finished > 0 {
            shared.done.0.fetch_add(finished, Ordering::Release);
        }
    }
}

impl<J: Work> Shared<J> {
    fn sleep(&self, worker: usize, seen: Option<u64>) {
        let asleep = &self.helpers[worker].asleep.0;
        asleep.store(true, Ordering::SeqCst);
        let missed = seen.is_some_and(|seen| self.stage.0.load(Ordering::SeqCst) != seen);
        if missed || self.shutdown.load(Ordering::SeqCst) {
            asleep.store(false, Ordering::Relaxed);
        }
        while asleep.load(Ordering::Acquire) {
            thread::park();
        }
    }

    fn wake(&self, workers: Range<usize>) {
        for helper in &self.helpers[workers] {
            if helper.asleep.0.swap(false, Ordering::SeqCst)
                && let Some(thread) = helper.thread.get()
            {
                thread.unpark();
            }
        }
    }

    fn attend(&self, worker: usize) {
        self.helpers[worker].thread.get_or_init(thread::current);
        let mut seen = CLOSED;
        let mut spins = 0u32;
        while !self.shutdown.load(Ordering::Acquire) {
            let stage = self.stage.0.load(Ordering::Acquire);
            if stage == seen {
                spins += 1;
                if spins < SPINS {
                    spin_loop();
                } else if is_open(seen) {
                    thread::yield_now();
                } else {
                    self.sleep(worker, Some(seen));
                    spins = 0;
                }
                continue;
            }
            seen = stage;
            spins = 0;
            if !is_open(stage) {
                continue;
            }
            let desk = self.desk.read().unwrap_or_else(PoisonError::into_inner);
            if worker >= desk.workers {
                drop(desk);
                self.sleep(worker, None);
                continue;
            }
            seen = self.stage.0.load(Ordering::Acquire);
            if is_open(seen)
                && catch_unwind(AssertUnwindSafe(|| desk.take_parts(self, seen, worker))).is_err()
            {
                self.broken.store(true, Ordering::Release);
            }
        }
    }
}

impl<J: Work> Shift<'_, J> {
    pub fn job(&self) -> &J {
        self.job
    }

    pub fn stage(&self, task: u32) {
        let parts = self.job.parts(task);
        let count = parts.len();
        let Some((shared, desk)) = self.crew.filter(|_| count > 1) else {
            for part in parts {
                self.job.run(task, part, 0);
            }
            return;
        };
        let turn = (shared.stage.0.load(Ordering::Relaxed) >> TASK_BITS) + 1;
        let stage = (turn << TASK_BITS) | u64::from(task);
        shared.done.0.store(0, Ordering::Relaxed);
        shared.stage.0.store(stage, Ordering::SeqCst);
        if !self.called.replace(true) {
            shared.wake(1..desk.workers);
        }
        desk.take_parts(shared, stage, 0);
        wait(LEAD_SPINS, || {
            assert!(
                !shared.broken.load(Ordering::Acquire),
                "a physics worker failed"
            );
            shared.done.0.load(Ordering::Acquire) == count
        });
    }
}

impl<J: Work> ThreadPool<J> {
    pub fn new() -> Self {
        let max_workers = default_max_workers();
        let helpers = (0..max_workers)
            .map(|_| Helper {
                asleep: Padded(AtomicBool::new(false)),
                thread: OnceLock::new(),
            })
            .collect();
        Self {
            max_workers,
            run_lock: Mutex::new(()),
            hired: OnceLock::new(),
            shared: Arc::new(Shared {
                stage: Padded(AtomicU64::new(CLOSED)),
                done: Padded(AtomicUsize::new(0)),
                broken: AtomicBool::new(false),
                shutdown: AtomicBool::new(false),
                helpers,
                desk: RwLock::new(Desk {
                    job: None,
                    workers: 0,
                    claims: Vec::new(),
                }),
            }),
        }
    }

    #[inline(always)]
    pub fn max_workers(&self) -> usize {
        self.max_workers
    }

    fn hire(&self) {
        self.hired.get_or_init(|| {
            for worker in 1..self.max_workers {
                let shared = Arc::clone(&self.shared);
                let _ = thread::Builder::new()
                    .name(format!("loom-physics-{worker}"))
                    .stack_size(1 << 20)
                    .spawn(move || shared.attend(worker));
            }
        });
    }

    pub fn run(&self, requested: usize, job: J, lead: impl FnOnce(&Shift<'_, J>)) -> J {
        let workers = requested.min(self.max_workers).max(1);
        if workers == 1 {
            lead(&Shift {
                job: &job,
                crew: None,
                called: Cell::new(true),
            });
            return job;
        }
        let _turn = self.run_lock.lock().unwrap_or_else(PoisonError::into_inner);
        self.hire();
        let shared = &*self.shared;
        let mut desk = shared.desk.write().unwrap_or_else(PoisonError::into_inner);
        let parts = job.most_parts();
        if desk.claims.len() < parts {
            desk.claims.resize_with(parts, AtomicU64::default);
        }
        desk.job = Some(job);
        desk.workers = workers;
        shared.broken.store(false, Ordering::Relaxed);
        drop(desk);
        {
            let desk = shared.desk.read().unwrap_or_else(PoisonError::into_inner);
            let _closing = Closing(&shared.stage.0);
            lead(&Shift {
                job: desk.job.as_ref().unwrap(),
                crew: Some((shared, &desk)),
                called: Cell::new(false),
            });
        }
        let mut job = None;
        wait(LEAD_SPINS, || {
            let desk = match shared.desk.try_write() {
                Ok(desk) => Some(desk),
                Err(TryLockError::Poisoned(broken)) => Some(broken.into_inner()),
                Err(TryLockError::WouldBlock) => None,
            };
            job = desk.and_then(|mut desk| desk.job.take());
            job.is_some()
        });
        job.unwrap()
    }
}

impl<J: Work> Default for ThreadPool<J> {
    fn default() -> Self {
        Self::new()
    }
}

impl<J: Work> Drop for ThreadPool<J> {
    fn drop(&mut self) {
        self.shared.shutdown.store(true, Ordering::SeqCst);
        self.shared.wake(1..self.max_workers);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PARTS: usize = 40;

    struct Sums {
        cells: Vec<Mutex<u64>>,
        breaks_at: u32,
    }

    impl Work for Sums {
        fn most_parts(&self) -> usize {
            PARTS
        }

        fn parts(&self, task: u32) -> Range<usize> {
            task as usize % 3..PARTS
        }

        fn run(&self, task: u32, part: usize, _: usize) {
            assert!(task < self.breaks_at);
            let mut cell = self.cells[part]
                .lock()
                .unwrap_or_else(PoisonError::into_inner);
            *cell = cell
                .wrapping_mul(31)
                .wrapping_add(u64::from(task) + part as u64);
        }
    }

    fn sums(pool: &ThreadPool<Sums>, workers: usize, breaks_at: u32) -> Vec<u64> {
        let mut job = Sums {
            cells: (0..PARTS).map(|_| Mutex::new(1)).collect(),
            breaks_at,
        };
        for _ in 0..3 {
            job = pool.run(workers, job, |shift| {
                (0..400).for_each(|task| shift.stage(task))
            });
        }
        job.cells
            .into_iter()
            .map(|cell| cell.into_inner().unwrap())
            .collect()
    }

    #[test]
    fn every_part_runs_once_in_every_stage() {
        let pool = ThreadPool::new();
        let alone = sums(&pool, 1, 400);
        for workers in [2, 6, 3, 1, 4] {
            assert_eq!(sums(&pool, workers, 400), alone);
        }
        thread::scope(|scope| {
            for _ in 0..4 {
                scope.spawn(|| assert_eq!(sums(&pool, 4, 400), alone));
            }
        });
    }

    #[test]
    fn the_lead_finishes_when_no_helper_comes() {
        let pool = ThreadPool::new();
        pool.hired.set(()).unwrap();
        assert_eq!(sums(&pool, 4, 400), sums(&pool, 1, 400));
    }

    #[test]
    fn a_failure_ends_the_run_and_the_next_one_works() {
        let pool = ThreadPool::new();
        let alone = sums(&pool, 1, 400);
        for workers in [1, 4] {
            assert!(catch_unwind(AssertUnwindSafe(|| sums(&pool, workers, 30))).is_err());
            assert_eq!(sums(&pool, workers, 400), alone);
        }
    }
}
