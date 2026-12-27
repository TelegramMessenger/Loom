use std::sync::atomic::{AtomicU64, Ordering::Relaxed};

use crate::lanes::F4;
use crate::math::{V2, length_squared};
use crate::physics_world::IslandState;
use crate::physics_world::body_flags::AWAKE;
use crate::types::BodyState;

#[derive(Debug)]
#[repr(align(32))]
pub struct SharedState([AtomicU64; 4]);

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
        let [w, _] = unpack(self.word::<1>());
        *self.0[1].get_mut() = pack(w, f32::from_bits(flags));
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
        Self([const { AtomicU64::new(0) }; 4])
    }

    #[inline(always)]
    fn half(&self, from: usize) -> F4 {
        let ([a, b], [c, d]) = (unpack(self.0[from].load(Relaxed)), unpack(self.0[from + 1].load(Relaxed)));
        F4([a, b, c, d])
    }

    #[inline(always)]
    fn set_half(&self, from: usize, F4([a, b, c, d]): F4) {
        self.0[from].store(pack(a, b), Relaxed);
        self.0[from + 1].store(pack(c, d), Relaxed);
    }

    #[inline(always)]
    pub fn word<const AT: usize>(&self) -> u64 {
        self.0[AT].load(Relaxed)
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
        self.0[0].store(first, Relaxed);
        self.0[1].store(second, Relaxed);
    }

    #[inline(always)]
    pub fn set_place_words(&self, [first, second]: [u64; 2]) {
        self.0[2].store(first, Relaxed);
        self.0[3].store(second, Relaxed);
    }

    #[inline(always)]
    pub fn motion(&self) -> F4 {
        self.half(0)
    }

    #[inline(always)]
    pub fn set_motion(&self, motion: F4) {
        self.set_half(0, motion);
    }

    #[inline(always)]
    pub fn place(&self) -> F4 {
        self.half(2)
    }

    #[inline(always)]
    pub fn set_place_row(&self, place: F4) {
        self.set_half(2, place);
    }

    #[inline(always)]
    pub fn v(&self) -> V2 {
        let [x, y] = unpack(self.word::<0>());
        V2::new(x, y)
    }

    #[inline(always)]
    pub fn w(&self) -> f32 {
        unpack(self.word::<1>())[0]
    }

    #[inline(always)]
    pub fn flags(&self) -> u32 {
        (self.word::<1>() >> 32) as u32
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
        let [_, flags] = unpack(self.0[1].load(Relaxed));
        self.set_motion(F4([v.x, v.y, w, flags]));
    }

    #[inline(always)]
    pub fn set_place(&self, dp: V2, dq: V2) {
        self.set_half(2, F4([dp.x, dp.y, dq.x, dq.y]));
    }
}
