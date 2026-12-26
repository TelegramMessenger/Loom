use crate::{
    BLOCK, Clip, Listener, Pace, RAMP,
    binaural::Binaural,
    resampler::{Block, Reader, Scratch},
    spatial::{Bearing, balance},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Stereo,
    Spatial,
    Music,
}

#[derive(Clone, Copy, Debug)]
pub struct Params {
    pub volume: f32,
    pub pan: f32,
    pub position: [f32; 3],
    pub hrtf: bool,
}

impl Default for Params {
    fn default() -> Self {
        Self {
            volume: 1.,
            pan: 0.,
            position: [0.; 3],
            hrtf: false,
        }
    }
}

#[derive(Clone, Copy)]
pub enum Command<'a> {
    Play {
        voice: usize,
        clip: Clip<'a>,
        pace: Pace<'a>,
        kind: Kind,
        looping: bool,
        offset: f64,
    },
    Set {
        voice: usize,
        params: Params,
    },
    Rate {
        voice: usize,
        pace: Pace<'a>,
    },
    Pause(usize),
    Resume(usize),
    Stop(usize),
    Volumes {
        master: f32,
        effects: f32,
        music: f32,
    },
    Distance {
        maximum: f32,
        rolloff: f32,
    },
    Listener(Listener),
    Interrupt,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    FrameLength,
    UnknownVoice,
    IncompatibleRate,
    InvalidParameter,
    TailCapacity,
}

#[derive(Clone, Copy, Default)]
pub(crate) struct Ramp {
    current: f32,
    target: f32,
    step: f32,
    remaining: usize,
}

impl Ramp {
    fn constant(value: f32) -> Self {
        Self {
            current: value,
            target: value,
            ..Self::default()
        }
    }

    fn change(&mut self, target: f32) {
        if self.target != target {
            self.target = target;
            self.remaining = RAMP;
            self.step = (target - self.current) / RAMP as f32;
        }
    }

    fn end(&mut self, frames: usize) {
        self.target = 0.;
        self.remaining = frames;
        self.step = -self.current / frames as f32;
    }

    pub(crate) fn next(&mut self) -> f32 {
        if self.remaining != 0 {
            self.remaining -= 1;
            self.current = if self.remaining == 0 {
                self.target
            } else {
                self.current + self.step
            };
        }
        self.current
    }

    fn silent(self) -> bool {
        self.remaining == 0 && self.current == 0.
    }

    fn add(&mut self, input: &[f32], output: &mut [f32]) {
        let moving = self.remaining.min(input.len());
        for (dst, sample) in output[..moving].iter_mut().zip(&input[..moving]) {
            *dst += sample * self.next();
        }
        for (dst, sample) in output[moving..].iter_mut().zip(&input[moving..]) {
            *dst += sample * self.current;
        }
    }
}

#[derive(Clone, Copy)]
struct Playback<'a> {
    reader: Reader<'a>,
    pace: Pace<'a>,
    kind: Kind,
}

struct Sound<'a> {
    playback: Playback<'a>,
    gains: [Ramp; 2],
    presence: Ramp,
    head: Binaural,
    turning: bool,
    fresh: bool,
    rises: bool,
}

impl<'a> Sound<'a> {
    fn new(playback: Playback<'a>, rises: bool) -> Self {
        Self {
            playback,
            gains: [Ramp::default(); 2],
            presence: Ramp::default(),
            head: Binaural::default(),
            turning: false,
            fresh: true,
            rises,
        }
    }

    fn end(&mut self) {
        let frames = self.playback.reader.fade_length(self.playback.pace);
        for g in &mut self.gains {
            g.end(frames);
        }
        self.presence.end(frames);
    }

    fn turn(&mut self, bearing: Option<Bearing>, level: f32) {
        if let Some(b) = bearing {
            if self.fresh || !self.turning {
                self.head.reset(b, !self.fresh || self.rises);
                self.presence = Ramp::default();
                self.turning = true;
            } else {
                self.head.glide(b);
            }
        }
        let target = bearing.map_or(0., |b| b.gain) * level;
        if self.fresh && !self.rises {
            self.presence = Ramp::constant(target);
        }
        self.presence.change(target);
    }

    fn update(&mut self, scene: &Scene, params: Params) {
        let position = params.position;
        let (gain, bearing) = match self.playback.kind {
            Kind::Stereo => (balance(params.pan), None),
            Kind::Music => ([1.; 2], None),
            Kind::Spatial if params.hrtf => (
                [0.; 2],
                Some(
                    scene
                        .listener
                        .bearing(position, scene.maximum, scene.rolloff),
                ),
            ),
            Kind::Spatial => (
                scene.listener.gains(position, scene.maximum, scene.rolloff),
                None,
            ),
        };
        if self.turning || bearing.is_some() {
            self.turn(bearing, params.volume);
        }
        for (ramp, value) in self.gains.iter_mut().zip(gain) {
            let target = value * params.volume;
            if self.fresh && !self.rises {
                *ramp = Ramp::constant(target);
            }
            ramp.change(target);
        }
        self.fresh = false;
    }

    fn mix(&mut self, n: usize, work: &mut Work) {
        let kind = self.playback.kind;
        let bus = if kind == Kind::Music {
            &mut work.music
        } else {
            &mut work.effects
        };
        if kind != Kind::Spatial
            && let Some(channels) = self.playback.reader.direct(n, self.playback.pace)
        {
            for ((dst, src), gain) in bus.iter_mut().zip(channels).zip(&mut self.gains) {
                gain.add(src, &mut dst[..n]);
            }
            return;
        }
        let count = self.playback.reader.read(
            n,
            self.playback.pace,
            kind == Kind::Spatial,
            &mut work.scratch,
            &mut work.voice,
        );
        if !self.turning || !self.gains.iter().all(|g| g.silent()) {
            for ((dst, src), gain) in bus.iter_mut().zip(&work.voice).zip(&mut self.gains) {
                gain.add(&src[..count], &mut dst[..count]);
            }
        }
        if self.turning && (count != 0 || self.head.is_ringing()) {
            self.head
                .mix(&work.voice[0], count, n, &mut self.presence, bus);
        }
    }
}

struct Tail<'a> {
    voice: usize,
    sound: Sound<'a>,
    remaining: usize,
    next: Option<usize>,
}

struct Paused<'a> {
    playback: Playback<'a>,
    rises: bool,
}

#[derive(Default)]
struct Voice<'a> {
    sound: Option<Sound<'a>>,
    paused: Option<Paused<'a>>,
    params: Params,
    first_tail: Option<usize>,
    has_tail: bool,
}

impl<'a> Voice<'a> {
    fn leave(&mut self, index: usize, pausing: bool, tails: &mut Vec<Tail<'a>>) {
        if !pausing {
            self.paused = None;
        }
        if let Some(mut sound) = self.sound.take() {
            if pausing {
                self.paused = Some(Paused {
                    playback: sound.playback,
                    rises: !sound.fresh || sound.rises,
                });
            }
            if !sound.fresh {
                sound.end();
                self.has_tail = true;
                tails.push(Tail {
                    voice: index,
                    sound,
                    remaining: RAMP,
                    next: None,
                });
            }
        }
    }
}

struct Scene {
    listener: Listener,
    maximum: f32,
    rolloff: f32,
}

struct Work {
    scratch: Scratch,
    voice: Block,
    effects: Block,
    music: Block,
}

#[derive(Default, Clone, Copy)]
struct Pending {
    rate: Option<u32>,
    audible: bool,
}

pub struct Mixer<'a> {
    voices: Vec<Voice<'a>>,
    pending: Vec<Pending>,
    tails: Vec<Tail<'a>>,
    tail_limit: usize,
    scene: Scene,
    master: Ramp,
    effects: Ramp,
    music: Ramp,
    work: Box<Work>,
}

impl<'a> Mixer<'a> {
    pub fn new(voices: usize, tails: usize) -> Self {
        Self {
            voices: (0..voices).map(|_| Voice::default()).collect(),
            pending: vec![Pending::default(); voices],
            tails: Vec::with_capacity(tails),
            tail_limit: tails,
            scene: Scene {
                listener: Listener::default(),
                maximum: 60.,
                rolloff: 1.,
            },
            master: Ramp::constant(1.),
            effects: Ramp::constant(1.),
            music: Ramp::constant(1.),
            work: Box::new(Work {
                scratch: [[0.; crate::resampler::CHUNK]; 2],
                voice: [[0.; BLOCK]; 2],
                effects: [[0.; BLOCK]; 2],
                music: [[0.; BLOCK]; 2],
            }),
        }
    }

    pub fn active_tails(&self) -> usize {
        self.tails.len()
    }

    pub fn is_playing(&self, voice: usize) -> bool {
        self.voices.get(voice).is_some_and(|v| v.sound.is_some())
    }

    fn validate(&mut self, commands: &[Command<'a>]) -> Result<(), Error> {
        if commands.is_empty() {
            return Ok(());
        }
        for (state, voice) in self.pending.iter_mut().zip(&self.voices) {
            state.rate = voice
                .sound
                .as_ref()
                .map(|s| s.playback)
                .or_else(|| voice.paused.as_ref().map(|p| p.playback))
                .map(|p| p.pace.source_rate);
            state.audible = voice.sound.as_ref().is_some_and(|s| !s.fresh);
        }
        let mut tails = self.tails.len();
        for &cmd in commands {
            match cmd {
                Command::Play { voice, .. } | Command::Pause(voice) | Command::Stop(voice) => {
                    let state = self.pending.get_mut(voice).ok_or(Error::UnknownVoice)?;
                    tails += usize::from(state.audible);
                    if tails > self.tail_limit {
                        return Err(Error::TailCapacity);
                    }
                    state.audible = false;
                    if let Command::Play {
                        clip, pace, offset, ..
                    } = cmd
                    {
                        if clip.rate != pace.source_rate {
                            return Err(Error::IncompatibleRate);
                        }
                        if !offset.is_finite() {
                            return Err(Error::InvalidParameter);
                        }
                        state.rate = Some(clip.rate);
                    } else if matches!(cmd, Command::Stop(_)) {
                        state.rate = None;
                    }
                }
                Command::Resume(voice) => {
                    self.pending.get(voice).ok_or(Error::UnknownVoice)?;
                }
                Command::Set { voice, params } => {
                    if voice >= self.voices.len() {
                        return Err(Error::UnknownVoice);
                    }
                    if !params.volume.is_finite() || !params.pan.is_finite() {
                        return Err(Error::InvalidParameter);
                    }
                }
                Command::Rate { voice, pace } => {
                    let state = self.pending.get(voice).ok_or(Error::UnknownVoice)?;
                    if state.rate != Some(pace.source_rate) {
                        return Err(Error::IncompatibleRate);
                    }
                }
                Command::Volumes {
                    master,
                    effects,
                    music,
                } => {
                    if ![master, effects, music].into_iter().all(f32::is_finite) {
                        return Err(Error::InvalidParameter);
                    }
                }
                Command::Distance { maximum, rolloff } => {
                    if !maximum.is_finite() || !rolloff.is_finite() || rolloff < 0. {
                        return Err(Error::InvalidParameter);
                    }
                }
                Command::Interrupt => tails = 0,
                Command::Listener(_) => {}
            }
        }
        Ok(())
    }

    fn apply(&mut self, cmd: Command<'a>) {
        match cmd {
            Command::Play {
                voice,
                clip,
                pace,
                kind,
                looping,
                offset,
            } => {
                let slot = &mut self.voices[voice];
                slot.leave(voice, false, &mut self.tails);
                let playback = Playback {
                    reader: Reader::new(clip, looping, offset),
                    pace,
                    kind,
                };
                slot.sound = Some(Sound::new(playback, offset > 0. && slot.has_tail));
            }
            Command::Stop(voice) => self.voices[voice].leave(voice, false, &mut self.tails),
            Command::Pause(voice) => self.voices[voice].leave(voice, true, &mut self.tails),
            Command::Resume(voice) => {
                let slot = &mut self.voices[voice];
                if let Some(mut paused) = slot.paused.take() {
                    paused.playback.reader.resume();
                    slot.sound = Some(Sound::new(paused.playback, paused.rises));
                }
            }
            Command::Set { voice, params } => self.voices[voice].params = params,
            Command::Rate { voice, pace } => {
                let slot = &mut self.voices[voice];
                if let Some(playback) = slot
                    .sound
                    .as_mut()
                    .map(|s| &mut s.playback)
                    .or_else(|| slot.paused.as_mut().map(|p| &mut p.playback))
                    && playback.kind == Kind::Spatial
                {
                    playback.pace = pace;
                }
            }
            Command::Listener(listener) => self.scene.listener = listener,
            Command::Distance { maximum, rolloff } => {
                self.scene.maximum = maximum;
                self.scene.rolloff = rolloff;
            }
            Command::Volumes {
                master,
                effects,
                music,
            } => {
                self.master.change(master);
                self.effects.change(effects);
                self.music.change(music);
            }
            Command::Interrupt => {
                self.tails.clear();
                for voice in &mut self.voices {
                    voice.has_tail = false;
                    if let Some(sound) = &mut voice.sound
                        && !sound.fresh
                    {
                        sound.gains = [Ramp::default(); 2];
                        sound.presence = Ramp::default();
                    }
                }
            }
        }
    }

    fn mix_block(&mut self, n: usize) {
        for channel in self.work.effects.iter_mut().chain(&mut self.work.music) {
            channel[..n].fill(0.);
        }
        for (index, tail) in self.tails.iter_mut().enumerate().rev() {
            tail.next = self.voices[tail.voice].first_tail.replace(index);
        }
        for voice in &mut self.voices {
            let mut next = voice.first_tail.take();
            voice.has_tail = false;
            while let Some(index) = next {
                let tail = &mut self.tails[index];
                let frames = tail.remaining.min(n);
                tail.sound.mix(frames, &mut self.work);
                tail.remaining -= frames;
                voice.has_tail |= tail.remaining != 0;
                next = tail.next;
            }
            if let Some(sound) = &mut voice.sound {
                sound.update(&self.scene, voice.params);
                sound.mix(n, &mut self.work);
                if !voice.params.hrtf && sound.presence.silent() {
                    sound.turning = false;
                }
            }
        }
        self.tails.retain(|t| t.remaining != 0);
    }

    fn blend(&mut self, output: &mut [f32]) {
        let n = output.len() / 2;
        let moving = n.min(
            self.effects
                .remaining
                .max(self.master.remaining)
                .max(self.music.remaining),
        );
        let Work { effects, music, .. } = &*self.work;
        for (i, pair) in output[..2 * moving]
            .as_chunks_mut::<2>()
            .0
            .iter_mut()
            .enumerate()
        {
            let (fx, song, master) = (self.effects.next(), self.music.next(), self.master.next());
            for c in 0..2 {
                pair[c] += (effects[c][i] * fx + music[c][i] * song) * master;
            }
        }
        let (fx, song, master) = (
            self.effects.current,
            self.music.current,
            self.master.current,
        );
        for (i, pair) in output
            .as_chunks_mut::<2>()
            .0
            .iter_mut()
            .enumerate()
            .skip(moving)
        {
            pair[0] += (effects[0][i] * fx + music[0][i] * song) * master;
            pair[1] += (effects[1][i] * fx + music[1][i] * song) * master;
        }
    }

    pub fn render(&mut self, commands: &[Command<'a>], output: &mut [f32]) -> Result<(), Error> {
        Self::render_graphs(&mut [(self, commands)], output)
    }

    pub fn render_graphs(
        graphs: &mut [(&mut Self, &[Command<'a>])],
        output: &mut [f32],
    ) -> Result<(), Error> {
        if !output.len().is_multiple_of(2) {
            return Err(Error::FrameLength);
        }
        for (graph, commands) in graphs.iter_mut() {
            graph.validate(commands)?;
        }
        for (graph, commands) in graphs.iter_mut() {
            for &cmd in *commands {
                graph.apply(cmd);
            }
        }
        for block in output.chunks_mut(BLOCK * 2) {
            block.fill(0.);
            for (graph, _) in graphs.iter_mut() {
                graph.mix_block(block.len() / 2);
                graph.blend(block);
            }
            for sample in block {
                *sample = if sample.is_nan() {
                    -1.
                } else {
                    sample.clamp(-1., 1.)
                };
            }
        }
        Ok(())
    }
}
