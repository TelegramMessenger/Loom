use std::sync::atomic::{AtomicU32, AtomicU64, Ordering::Relaxed};

use crate::lanes::F4;
use crate::math::{V2, length_squared};
use crate::physics_world::IslandState;
use crate::physics_world::body_flags::AWAKE;
use crate::types::BodyState;

#[derive(Clone, Copy, Debug, Default)]
#[repr(C, align(32))]
pub struct LocalState {
    pub motion: F4,
    pub place: F4,
}

#[derive(Debug)]
#[repr(align(32))]
pub struct SharedState {
    xy: AtomicU64,
    w: AtomicU32,
    flags: AtomicU32,
    dp: AtomicU64,
    dq: AtomicU64,
}

impl Default for SharedState {
    fn default() -> Self {
        Self::from(BodyState::default())
    }
}

impl From<BodyState> for SharedState {
    fn from(state: BodyState) -> Self {
        let shared = Self::new();
        shared.store(&state);
        shared
    }
}

impl IslandState for SharedState {
    fn flags(&self) -> u32 {
        self.flags()
    }

    fn set_flags(&mut self, flags: u32) {
        *self.flags.get_mut() = flags;
    }

    fn is_moving(&self) -> bool {
        length_squared(self.v()) > 0.0 || self.w() != 0.0
    }

    fn stop(&mut self) {
        self.set_flags(self.flags() & !AWAKE);
        self.set_velocity(V2::ZERO, 0.0);
    }
}

#[inline(always)]
pub fn pack(a: f32, b: f32) -> u64 {
    u64::from(a.to_bits()) | u64::from(b.to_bits()) << 32
}

#[inline(always)]
pub fn unpack(both: u64) -> [f32; 2] {
    [f32::from_bits(both as u32), f32::from_bits((both >> 32) as u32)]
}

impl SharedState {
    pub const fn new() -> Self {
        Self {
            xy: AtomicU64::new(0),
            w: AtomicU32::new(0),
            flags: AtomicU32::new(0),
            dp: AtomicU64::new(0),
            dq: AtomicU64::new(0),
        }
    }

    #[inline(always)]
    pub fn word<const AT: usize>(&self) -> u64 {
        match AT {
            0 => self.xy.load(Relaxed),
            1 => u64::from(self.w.load(Relaxed)) | u64::from(self.flags.load(Relaxed)) << 32,
            4 => u64::from(self.w.load(Relaxed)),
            2 => self.dp.load(Relaxed),
            _ => self.dq.load(Relaxed),
        }
    }

    #[inline(always)]
    pub fn motion_words(&self) -> [u64; 2] {
        [self.word::<0>(), self.word::<1>()]
    }

    #[inline(always)]
    pub fn place_words(&self) -> [u64; 2] {
        [self.word::<2>(), self.word::<3>()]
    }

    #[inline(always)]
    pub fn set_words(&self, [first, second]: [u64; 2]) {
        self.xy.store(first, Relaxed);
        self.w.store(second as u32, Relaxed);
        self.flags.store((second >> 32) as u32, Relaxed);
    }

    #[inline(always)]
    pub fn set_velocity_words(&self, [first, second]: [u64; 2]) {
        self.xy.store(first, Relaxed);
        self.w.store(second as u32, Relaxed);
    }

    #[inline(always)]
    pub fn set_place_words(&self, [first, second]: [u64; 2]) {
        self.dp.store(first, Relaxed);
        self.dq.store(second, Relaxed);
    }

    #[inline(always)]
    pub fn motion(&self) -> F4 {
        let [x, y] = unpack(self.xy.load(Relaxed));
        F4([x, y, f32::from_bits(self.w.load(Relaxed)), f32::from_bits(self.flags.load(Relaxed))])
    }

    #[inline(always)]
    pub fn set_motion(&self, F4([x, y, w, flags]): F4) {
        self.xy.store(pack(x, y), Relaxed);
        self.w.store(w.to_bits(), Relaxed);
        self.flags.store(flags.to_bits(), Relaxed);
    }

    #[inline(always)]
    pub fn velocity_row(&self) -> [f32; 3] {
        let [x, y] = unpack(self.xy.load(Relaxed));
        [x, y, f32::from_bits(self.w.load(Relaxed))]
    }

    #[inline(always)]
    pub fn set_velocity_row(&self, vx: f32, vy: f32, w: f32) {
        self.xy.store(pack(vx, vy), Relaxed);
        self.w.store(w.to_bits(), Relaxed);
    }

    #[inline(always)]
    pub fn turn_row(&self) -> [f32; 3] {
        let [px, py] = unpack(self.dp.load(Relaxed));
        let [_, qy] = unpack(self.dq.load(Relaxed));
        [px, py, qy]
    }

    #[inline(always)]
    pub fn place(&self) -> F4 {
        let [px, py] = unpack(self.dp.load(Relaxed));
        let [qx, qy] = unpack(self.dq.load(Relaxed));
        F4([px, py, qx, qy])
    }

    #[inline(always)]
    pub fn set_place_row(&self, F4([px, py, qx, qy]): F4) {
        self.dp.store(pack(px, py), Relaxed);
        self.dq.store(pack(qx, qy), Relaxed);
    }

    #[inline(always)]
    pub fn v(&self) -> V2 {
        let [x, y] = unpack(self.xy.load(Relaxed));
        V2::new(x, y)
    }

    #[inline(always)]
    pub fn w(&self) -> f32 {
        f32::from_bits(self.w.load(Relaxed))
    }

    #[inline(always)]
    pub fn flags(&self) -> u32 {
        self.flags.load(Relaxed)
    }

    #[inline(always)]
    pub fn load(&self) -> BodyState {
        let (F4([x, y, w, flags]), F4([px, py, qx, qy])) = (self.motion(), self.place());
        BodyState { v: V2::new(x, y), w, flags: flags.to_bits(), dp: V2::new(px, py), dq: V2::new(qx, qy) }
    }

    #[inline(always)]
    pub fn store(&self, s: &BodyState) {
        self.set_motion(F4([s.v.x, s.v.y, s.w, f32::from_bits(s.flags)]));
        self.set_place(s.dp, s.dq);
    }

    #[inline(always)]
    pub fn set_velocity(&self, v: V2, w: f32) {
        self.xy.store(pack(v.x, v.y), Relaxed);
        self.w.store(w.to_bits(), Relaxed);
    }

    #[inline(always)]
    pub fn set_place(&self, dp: V2, dq: V2) {
        self.set_place_row(F4([dp.x, dp.y, dq.x, dq.y]));
    }
}
