use crate::RAMP_FRAMES;
use crate::bearing::Bearing;
use crate::binaural::{HEADS, Head, Lanes};
use crate::block::{Block, Steady};
use crate::clip::Clip;
use crate::ramp::Ramp;
use crate::reader::{Place, Reader, Scratch};
use crate::resampler::Pace;
use std::sync::Arc;

#[derive(Debug)]
pub(crate) struct Sound {
    clip: Arc<Clip>,
    reader: Reader,
    pace: Pace,
    mono: bool,
    rises: bool,
    is_fresh: bool,
    head_turns: bool,
    frames_left: usize,
    left: Ramp,
    right: Ramp,
    presence: Ramp,
    head: Head,
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Aim {
    pub(crate) gains: [f32; 2],
    pub(crate) bearing: Option<Bearing>,
}

#[derive(Debug, Default)]
pub(crate) struct Slot {
    pub(crate) sound: Option<Sound>,
    pub(crate) next: Option<u32>,
}

#[derive(Clone, Copy, Debug, Default)]
struct Waiting {
    slot: usize,
    turned: Option<bool>,
}

#[derive(Clone, Copy, Debug, Default)]
struct Passing {
    slot: usize,
    start: usize,
}

#[derive(Debug, Default)]
pub(crate) struct Voices {
    scratch: Scratch,
    lanes: Lanes,
    waiting: [Waiting; HEADS],
    used: usize,
    passing: [Passing; 4],
    passed: usize,
    count: usize,
}

impl Sound {
    pub(crate) fn new(clip: Arc<Clip>, place: Place, pace: Pace, mono: bool, rises: bool) -> Self {
        Self {
            clip,
            reader: Reader::new(place),
            pace,
            mono,
            rises,
            is_fresh: true,
            head_turns: false,
            frames_left: RAMP_FRAMES,
            left: Ramp::new(0.0),
            right: Ramp::new(0.0),
            presence: Ramp::new(0.0),
            head: Head::default(),
        }
    }

    pub(crate) fn is_fresh(&self) -> bool {
        self.is_fresh
    }

    pub(crate) fn is_over(&self) -> bool {
        self.frames_left == 0
    }

    pub(crate) fn place(&self) -> Place {
        self.reader.place()
    }

    pub(crate) fn into_clip(self) -> Arc<Clip> {
        self.clip
    }

    pub(crate) fn set_pace(&mut self, pace: Pace) {
        self.pace = pace;
    }

    pub(crate) fn end(&mut self) {
        let left = self.reader.frames_left(&self.clip, self.pace.step());
        let frames = self.frames_left.min(left);
        self.left.end(frames);
        self.right.end(frames);
        self.presence.end(frames);
    }

    pub(crate) fn hush(&mut self) {
        if !self.is_fresh {
            self.left.jump(0.0);
            self.right.jump(0.0);
            self.presence.jump(0.0);
        }
    }

    fn aim(&mut self, aim: &Aim, level: f32) {
        if aim.bearing.is_some() || self.head_turns {
            self.turn_head(aim.bearing.as_ref(), level);
        }
        let targets = aim.gains.map(|gain| gain * level);
        let [left, right] = aim.bearing.map_or(targets, |_| [0.0; 2]);
        if self.is_fresh {
            self.left.jump(if self.rises { 0.0 } else { left });
            self.right.jump(if self.rises { 0.0 } else { right });
            self.is_fresh = false;
        }
        self.left.move_to(left);
        self.right.move_to(right);
    }

    fn turn_head(&mut self, bearing: Option<&Bearing>, level: f32) {
        if let Some(bearing) = bearing {
            if self.is_fresh || !self.head_turns {
                self.head.reset(bearing, !self.is_fresh || self.rises);
                self.presence.jump(0.0);
                self.head_turns = true;
            } else {
                self.head.glide(bearing);
            }
        }
        let target = bearing.map_or(0.0, |bearing| bearing.gain) * level;
        if self.is_fresh {
            self.presence.jump(if self.rises { 0.0 } else { target });
        }
        self.presence.move_to(target);
    }

    fn turned(&mut self, has_bearing: Option<bool>) {
        if let Some(has_bearing) = has_bearing {
            self.head_turns = has_bearing || !self.presence.is_silent();
        }
    }

    fn pass(&mut self, count: usize) -> Option<usize> {
        let is_steady = self.left.frames_left() == 0 && self.right.frames_left() == 0;
        if is_steady && !(self.mono && self.clip.channels() > 1) {
            self.reader.pass(&self.clip, count, &self.pace)
        } else {
            None
        }
    }

    fn steady(&self, start: usize, count: usize) -> Steady<'_> {
        let range = start..start + count;
        Steady {
            left: &self.clip.channel(0)[range.clone()],
            right: &self.clip.channel(self.clip.channels() - 1)[range],
            gains: [self.left.current(), self.right.current()],
        }
    }

    fn mix(&mut self, count: usize, scratch: &mut Scratch, block: &mut Block) -> bool {
        let Self {
            clip,
            reader,
            pace,
            left,
            right,
            ..
        } = self;
        let mut done = 0;
        reader.read(clip, self.mono, count, pace, scratch, |first, second| {
            block.add(done, (first, second), (&mut *left, &mut *right));
            done += first.len();
        });
        done > 0
    }
}

impl Voices {
    pub(crate) fn finish(
        &mut self,
        slots: &mut [Slot],
        slot: u32,
        count: usize,
        block: &mut Block,
    ) -> bool {
        let slot = slot as usize;
        let Some(sound) = slots[slot].sound.as_mut().filter(|sound| !sound.is_over()) else {
            return false;
        };
        let count = count.min(sound.frames_left);
        sound.frames_left -= count;
        self.play(slots, slot, count, None, block);
        true
    }

    pub(crate) fn mix(
        &mut self,
        slots: &mut [Slot],
        slot: u32,
        count: usize,
        (aim, level): (&Aim, f32),
        block: &mut Block,
    ) -> bool {
        let slot = slot as usize;
        let Some(sound) = slots[slot].sound.as_mut() else {
            return false;
        };
        sound.aim(aim, level);
        self.play(slots, slot, count, Some(aim.bearing.is_some()), block)
    }

    fn play(
        &mut self,
        slots: &mut [Slot],
        slot: usize,
        count: usize,
        turned: Option<bool>,
        block: &mut Block,
    ) -> bool {
        let is_heard = slots[slot].sound.as_ref().is_some_and(|sound| {
            !(sound.head_turns && sound.left.is_silent() && sound.right.is_silent())
        });
        if (is_heard && self.used > 0) || count != self.count || self.used == HEADS {
            self.flush(slots, block);
            self.count = count;
        }
        let Some(sound) = slots[slot].sound.as_mut() else {
            return false;
        };
        if !sound.head_turns
            && let Some(start) = sound.pass(count)
        {
            self.passing[self.passed] = Passing { slot, start };
            self.passed += 1;
            if self.passed == self.passing.len() {
                self.flush(slots, block);
            }
            return true;
        }
        if self.passed > 0 {
            self.flush(slots, block);
        }
        let Some(sound) = slots[slot].sound.as_mut() else {
            return false;
        };
        if !sound.head_turns {
            return sound.mix(count, &mut self.scratch, block);
        }
        let voice = self.lanes.voice(self.used);
        let mut read = 0;
        sound.reader.read(
            &sound.clip,
            sound.mono,
            count,
            &sound.pace,
            &mut self.scratch,
            |heard, _| {
                voice[read..read + heard.len()].copy_from_slice(heard);
                read += heard.len();
            },
        );
        if is_heard {
            let voice = &voice[..read];
            block.add(0, (voice, voice), (&mut sound.left, &mut sound.right));
        }
        if read == 0 && !sound.head.is_ringing() {
            sound.turned(turned);
            return false;
        }
        self.lanes
            .load(self.used, read, count, &mut sound.head, &sound.presence);
        self.waiting[self.used] = Waiting { slot, turned };
        self.used += 1;
        true
    }

    pub(crate) fn flush(&mut self, slots: &mut [Slot], block: &mut Block) {
        match std::mem::take(&mut self.passed) {
            0 => {}
            4 => self.add::<4>(slots, 0, block),
            3 => {
                self.add::<2>(slots, 0, block);
                self.add::<1>(slots, 2, block);
            }
            2 => self.add::<2>(slots, 0, block),
            _ => self.add::<1>(slots, 0, block),
        }
        if self.used == 0 {
            return;
        }
        self.lanes.mix(self.used, self.count, block);
        for (lane, waiting) in self.waiting[..self.used].iter().enumerate() {
            if let Some(sound) = slots[waiting.slot].sound.as_mut() {
                let (head, presence) = (&mut sound.head, &mut sound.presence);
                self.lanes.store(lane, self.count, head, presence);
                sound.turned(waiting.turned);
            }
        }
        self.used = 0;
    }

    fn add<const N: usize>(&self, slots: &[Slot], first: usize, block: &mut Block) {
        let empty = Steady {
            left: &[],
            right: &[],
            gains: [0.0; 2],
        };
        let mut voices = [empty; N];
        for (voice, passing) in voices.iter_mut().zip(&self.passing[first..]) {
            if let Some(sound) = &slots[passing.slot].sound {
                *voice = sound.steady(passing.start, self.count);
            }
        }
        block.add_steady(voices);
    }
}
