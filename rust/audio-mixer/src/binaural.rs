use crate::BLOCK_FRAMES;
use crate::SAMPLE_RATE;
use crate::bearing::{Bearing, LEAD_FRAMES, SHADOW_POLE, pole};
use crate::block::Block;
use crate::math::PI;
use crate::ramp::Ramp;
use std::array::from_fn;

pub(crate) const HEADS: usize = 8;
const EARS: usize = HEADS * 2;
const PIECE: usize = 128;
const HISTORY: usize = 64;
const RING_FRAMES: usize = 400;
const GLIDE_FRAMES: usize = 2048;
const INAUDIBLE: f32 = 1e-15;

#[derive(Clone, Copy, Debug, Default)]
struct Glide {
    now: f32,
    step: f32,
    goal: f32,
}

#[derive(Debug)]
pub(crate) struct Head {
    past: [f32; HISTORY],
    lows: [f32; 3],
    delays: [Glide; 2],
    shades: [Glide; 2],
    rear: Glide,
    gliding: usize,
    quiet: usize,
    needs_past: bool,
}

impl Glide {
    fn still(value: f32) -> Self {
        Self {
            now: value,
            step: 0.0,
            goal: value,
        }
    }

    fn aim(&mut self, goal: f32) {
        self.goal = goal;
        self.step = (goal - self.now) * (1.0 / GLIDE_FRAMES as f32);
    }
}

impl Default for Head {
    fn default() -> Self {
        Self {
            past: [0.0; HISTORY],
            lows: [0.0; 3],
            delays: Default::default(),
            shades: Default::default(),
            rear: Glide::default(),
            gliding: 0,
            quiet: 0,
            needs_past: false,
        }
    }
}

impl Head {
    pub(crate) fn is_ringing(&self) -> bool {
        self.quiet < RING_FRAMES
    }

    pub(crate) fn reset(&mut self, bearing: &Bearing, midway: bool) {
        *self = Self {
            delays: [bearing.left, bearing.right].map(|ear| Glide::still(ear.delay)),
            shades: [bearing.left, bearing.right].map(|ear| Glide::still(ear.shade)),
            rear: Glide::still(bearing.rear),
            needs_past: midway,
            ..Self::default()
        };
    }

    pub(crate) fn glide(&mut self, bearing: &Bearing) {
        let left = bearing.left;
        if left.delay == self.delays[0].goal
            && left.shade == self.shades[0].goal
            && bearing.rear == self.rear.goal
        {
            return;
        }
        self.gliding = GLIDE_FRAMES;
        for (index, ear) in [left, bearing.right].into_iter().enumerate() {
            self.delays[index].aim(ear.delay);
            self.shades[index].aim(ear.shade);
        }
        self.rear.aim(bearing.rear);
    }

    fn remember(&mut self, sample: f32) {
        self.past = [sample; HISTORY];
        self.lows = [sample; 3];
        self.needs_past = false;
    }
}

#[derive(Clone, Copy, Debug)]
struct Moving<const N: usize> {
    now: [f32; N],
    step: [f32; N],
    goal: [f32; N],
}

impl<const N: usize> Moving<N> {
    fn still(value: f32) -> Self {
        Self {
            now: [value; N],
            step: [0.0; N],
            goal: [value; N],
        }
    }

    fn set(&mut self, lane: usize, glide: Glide, moves: bool) {
        self.now[lane] = glide.now;
        self.step[lane] = if moves { glide.step } else { 0.0 };
        self.goal[lane] = glide.goal;
    }

    fn arrive(&mut self, lane: usize) {
        self.now[lane] = self.goal[lane];
        self.step[lane] = 0.0;
    }

    fn only<const M: usize>(&self, lanes: [usize; M]) -> Moving<M> {
        Moving {
            now: lanes.map(|lane| self.now[lane]),
            step: lanes.map(|lane| self.step[lane]),
            goal: lanes.map(|lane| self.goal[lane]),
        }
    }

    #[inline(never)]
    fn run(&mut self, seen: &mut [[f32; PIECE]; N], count: usize) {
        let (mut now, step) = (self.now, self.step);
        for index in 0..count.min(PIECE) {
            now = from_fn(|lane| now[lane] + step[lane]);
            for (seen, now) in seen.iter_mut().zip(now) {
                seen[index] = now;
            }
        }
        self.now = now;
    }
}

type Line = [f32; HISTORY + BLOCK_FRAMES + PIECE];

#[derive(Debug)]
pub(crate) struct Lanes {
    lines: [Line; HEADS],
    near: [[f32; PIECE]; EARS],
    delayed: [[f32; PIECE]; HEADS],
    rear_pole: f32,
    rear_lows: [f32; HEADS],
    rears: Moving<HEADS>,
    lows: [f32; EARS],
    delays: Moving<EARS>,
    shades: Moving<EARS>,
    levels: Moving<HEADS>,
    glides_end: [usize; HEADS],
    levels_end: [usize; HEADS],
}

struct Taps {
    place: usize,
    whole: f32,
}

impl Taps {
    fn new(delay: f32) -> Self {
        let whole = delay.ceil();
        Self {
            place: whole as usize,
            whole,
        }
    }

    fn holds(&self, delay: f32) -> bool {
        delay > self.whole - 1.0 && delay <= self.whole
    }

    #[inline(always)]
    fn sample(&self, delay: f32, [a, b, c, d]: [f32; 4]) -> f32 {
        let t = self.whole - delay;
        let first = ((2.0 - t) * t - 1.0) * t * 0.5;
        let second = ((3.0 * t - 5.0) * t * t + 2.0) * 0.5;
        let third = ((4.0 - 3.0 * t) * t + 1.0) * t * 0.5;
        let fourth = (t - 1.0) * t * t * 0.5;
        (a * first + b * second) + (c * third + d * fourth)
    }

    fn read(&self, line: &[f32], delays: impl Iterator<Item = f32>, near: &mut [f32]) {
        let taps = line.iter().zip(&line[1..]).zip(&line[2..]).zip(&line[3..]);
        for ((near, delay), (((a, b), c), d)) in near.iter_mut().zip(delays).zip(taps) {
            *near = self.sample(delay, [*a, *b, *c, *d]);
        }
    }
}

impl Default for Lanes {
    fn default() -> Self {
        Self {
            lines: [[0.0; HISTORY + BLOCK_FRAMES + PIECE]; HEADS],
            near: [[0.0; PIECE]; EARS],
            delayed: [[0.0; PIECE]; HEADS],
            rear_pole: pole((PI * 4000.0 / SAMPLE_RATE as f32).tan()),
            rear_lows: [0.0; HEADS],
            rears: Moving::still(0.0),
            lows: [0.0; EARS],
            delays: Moving::still(LEAD_FRAMES),
            shades: Moving::still(0.0),
            levels: Moving::still(0.0),
            glides_end: [usize::MAX; HEADS],
            levels_end: [usize::MAX; HEADS],
        }
    }
}

fn finite(value: f32) -> f32 {
    if value.is_finite() { value } else { 0.0 }
}

impl Lanes {
    pub(crate) fn voice(&mut self, lane: usize) -> &mut [f32] {
        &mut self.lines[lane][HISTORY..]
    }

    pub(crate) fn load(
        &mut self,
        lane: usize,
        read: usize,
        count: usize,
        head: &mut Head,
        presence: &Ramp,
    ) {
        let line = &mut self.lines[lane];
        line[HISTORY + read..HISTORY + count].fill(0.0);
        head.quiet = if read > 0 {
            0
        } else {
            RING_FRAMES.min(head.quiet + count)
        };
        if head.needs_past && read > 0 {
            head.remember(line[HISTORY]);
        }
        line[..HISTORY].copy_from_slice(&head.past);
        let glides = head.gliding > 0;
        self.rears.set(lane, head.rear, glides);
        self.rear_lows[lane] = head.lows[2];
        for side in 0..2 {
            let ear = side * HEADS + lane;
            self.lows[ear] = head.lows[side];
            self.delays.set(ear, head.delays[side], glides);
            self.shades.set(ear, head.shades[side], glides);
        }
        let level = Glide {
            now: presence.current(),
            step: presence.step(),
            goal: presence.target(),
        };
        let left = presence.frames_left();
        self.levels.set(lane, level, left > 0);
        self.glides_end[lane] = head.gliding.wrapping_sub(1);
        self.levels_end[lane] = left.wrapping_sub(1);
    }

    fn rest(&mut self, lane: usize, count: usize) {
        self.lines[lane][..HISTORY + count].fill(0.0);
        self.rears.set(lane, Glide::default(), false);
        self.rear_lows[lane] = 0.0;
        for ear in [lane, HEADS + lane] {
            self.lows[ear] = 0.0;
            self.shades.set(ear, Glide::default(), false);
            self.near[ear].fill(0.0);
        }
        self.levels.set(lane, Glide::default(), false);
    }

    pub(crate) fn store(&self, lane: usize, count: usize, head: &mut Head, presence: &mut Ramp) {
        head.gliding -= count.min(head.gliding);
        head.past
            .copy_from_slice(&self.lines[lane][count..count + HISTORY]);
        head.rear.now = self.rears.now[lane];
        head.lows[2] = finite(self.rear_lows[lane]);
        for side in 0..2 {
            let ear = side * HEADS + lane;
            head.lows[side] = finite(self.lows[ear]);
            head.delays[side].now = self.delays.now[ear];
            head.shades[side].now = self.shades.now[ear];
        }
        presence.pass(self.levels.now[lane], count);
    }

    pub(crate) fn mix(&mut self, used: usize, count: usize, block: &mut Block) {
        let lanes = used.next_power_of_two().max(2);
        for lane in used..lanes {
            self.rest(lane, count);
        }
        let mut start = 0;
        while start < count {
            let mut end = count.min(start + PIECE);
            for lane in 0..used {
                if self.glides_end[lane] == start {
                    self.rears.arrive(lane);
                    for ear in [lane, HEADS + lane] {
                        self.delays.arrive(ear);
                        self.shades.arrive(ear);
                    }
                }
                if self.levels_end[lane] == start {
                    self.levels.arrive(lane);
                }
                for stop in [self.glides_end[lane], self.levels_end[lane]] {
                    if stop > start {
                        end = end.min(stop);
                    }
                }
            }
            if lanes <= 4 {
                self.feed::<4>(start, end);
            } else {
                self.feed::<8>(start, end);
            }
            let blocks = (&mut block.left[start..end], &mut block.right[start..end]);
            match lanes {
                2 => self.hear([0, 1, 8, 9], used, start, blocks),
                4 => self.hear([0, 1, 2, 3, 8, 9, 10, 11], used, start, blocks),
                _ => {
                    let (left, right) = blocks;
                    let levels = self.levels.now;
                    self.hear([0, 1, 2, 3, 4, 5, 6, 7], used, start, (left, &mut []));
                    self.levels.now = levels;
                    self.hear(
                        [8, 9, 10, 11, 12, 13, 14, 15],
                        used,
                        start,
                        (&mut [], right),
                    );
                }
            }
            start = end;
        }
    }

    fn feed<const N: usize>(&mut self, start: usize, end: usize) {
        let pole = self.rear_pole;
        let step: [f32; N] = from_fn(|lane| self.rears.step[lane]);
        let mut loss: [f32; N] = from_fn(|lane| self.rears.now[lane]);
        let mut lows: [f32; N] = from_fn(|lane| self.rear_lows[lane]);
        let Some(lines) = self.lines.first_chunk_mut::<N>() else {
            return;
        };
        let mut empty = [[0.0; PIECE]; N];
        let mut spare = empty.each_mut();
        for (piece, line) in spare.iter_mut().zip(lines) {
            if let Some(line) = line[HISTORY + start..].first_chunk_mut() {
                *piece = line;
            }
        }
        for index in 0..(end - start).min(PIECE) {
            let sample: [f32; N] = from_fn(|lane| spare[lane][index] + INAUDIBLE);
            loss = from_fn(|lane| loss[lane] + step[lane]);
            let change: [f32; N] = from_fn(|lane| (sample[lane] - lows[lane]) * pole);
            let bass: [f32; N] = from_fn(|lane| lows[lane] + change[lane]);
            lows = from_fn(|lane| bass[lane] + change[lane]);
            let heard: [f32; N] =
                from_fn(|lane| bass[lane] + (sample[lane] - bass[lane]) * loss[lane]);
            for (piece, heard) in spare.iter_mut().zip(heard) {
                piece[index] = heard;
            }
        }
        self.rears.now[..N].copy_from_slice(&loss);
        self.rear_lows[..N].copy_from_slice(&lows);
    }

    fn hear<const N: usize>(
        &mut self,
        ears: [usize; N],
        used: usize,
        start: usize,
        (left, right): (&mut [f32], &mut [f32]),
    ) {
        self.listen(ears, used, start, left.len().max(right.len()));
        let mut shading = Shading::new(self, ears);
        let near = ears.map(|ear| &self.near[ear]);
        let add = |sum: &mut f32, heard: [f32; N]| {
            *sum = heard.iter().fold(*sum, |sum, heard| sum + heard);
        };
        if right.is_empty() {
            shading.run(near, left, add);
        } else if left.is_empty() {
            shading.run(near, right, add);
        } else {
            shading.run(near, left.iter_mut().zip(right), |(left, right), heard| {
                for lane in 0..N / 2 {
                    *left += heard[lane];
                    *right += heard[N / 2 + lane];
                }
            });
        }
        for (lane, ear) in ears.into_iter().enumerate() {
            self.lows[ear] = shading.lows[lane];
            self.shades.now[ear] = shading.shades.now[lane];
            self.levels.now[ear % HEADS] = shading.levels.now[lane];
        }
    }

    fn listen<const N: usize>(
        &mut self,
        ears: [usize; N],
        used: usize,
        start: usize,
        count: usize,
    ) {
        let mut moving = self.delays.only(ears);
        let moves = moving.step.iter().any(|step| *step != 0.0);
        if moves && let Some(delays) = self.delayed.first_chunk_mut() {
            moving.run(delays, count);
        }
        for (lane, ear) in ears.into_iter().enumerate() {
            if ear % HEADS >= used {
                continue;
            }
            let line = &self.lines[ear % HEADS];
            let line = |taps: &Taps, index| &line[HISTORY - 1 + start + index - taps.place..];
            let near = &mut self.near[ear][..count];
            if moving.step[lane] == 0.0 {
                let taps = Taps::new(moving.now[lane]);
                let delays = std::iter::repeat(moving.now[lane]);
                taps.read(line(&taps, 0), delays, near);
                continue;
            }
            self.delays.now[ear] = moving.now[lane];
            let delays = &self.delayed[lane][..count];
            let mut index = 0;
            while index < count {
                let taps = Taps::new(delays[index]);
                let run = delays[index..].partition_point(|delay| taps.holds(*delay));
                let end = index + run.max(1);
                let part = delays[index..end].iter().copied();
                taps.read(line(&taps, index), part, &mut near[index..end]);
                index = end;
            }
        }
    }
}

struct Shading<const N: usize> {
    lows: [f32; N],
    shades: Moving<N>,
    levels: Moving<N>,
}

impl<const N: usize> Shading<N> {
    fn new(lanes: &Lanes, ears: [usize; N]) -> Self {
        Self {
            lows: ears.map(|ear| lanes.lows[ear]),
            shades: lanes.shades.only(ears),
            levels: lanes.levels.only(ears.map(|ear| ear % HEADS)),
        }
    }

    #[inline(never)]
    fn run<Sum>(
        &mut self,
        near: [&[f32; PIECE]; N],
        sums: impl IntoIterator<Item = Sum>,
        add: impl Fn(Sum, [f32; N]),
    ) {
        let (mut lows, mut shade, mut level) = (self.lows, self.shades.now, self.levels.now);
        for (index, sum) in (0..PIECE).zip(sums) {
            let sample: [f32; N] = from_fn(|lane| near[lane][index]);
            shade = from_fn(|lane| shade[lane] + self.shades.step[lane]);
            level = from_fn(|lane| level[lane] + self.levels.step[lane]);
            let change: [f32; N] = from_fn(|lane| (sample[lane] - lows[lane]) * SHADOW_POLE);
            let bass: [f32; N] = from_fn(|lane| lows[lane] + change[lane]);
            lows = from_fn(|lane| bass[lane] + change[lane]);
            let heard = from_fn(|lane| {
                (bass[lane] + (sample[lane] - bass[lane]) * shade[lane]) * level[lane]
            });
            add(sum, heard);
        }
        (self.lows, self.shades.now, self.levels.now) = (lows, shade, level);
    }
}
