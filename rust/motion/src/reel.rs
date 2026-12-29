use super::{
    batch_capacity, frame_key, Batch, Clock, ClockId, Element, FrameAsk, FrameKey, FrameStore, Source, SourceState,
    MAX_BATCH_STEP, MAX_FRAME_BYTES, MAX_FRAME_SIDE, MAX_KEY_BYTES, SHOWN_RATE, STORE_BYTES,
};
use crate::media_clock::{MediaEvent, MediaShown, MediaSource};

const REEL_BYTES: usize = STORE_BYTES / 4;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Reel {
    pub frames: Vec<usize>,
    pub piece: usize,
    pub number: u64,
    pub length: usize,
    pub key: Option<FrameKey>,
    pub seconds: f64,
    pub elapsed: f64,
    pub passes: u32,
    pub tintable: bool,
    pub events: Vec<MediaEvent>,
}

impl<P> FrameStore<P> {
    pub fn reel(&mut self, owner: u64, element: u64, name: &str, width: u32, height: u32, is_shown: bool, room: usize) -> Reel {
        let mut reel = Reel::default();
        let at = (owner, element);
        let Some(source) = MediaSource::read(name) else { return reel };
        let Some(key) = frame_key(name).filter(|key| key.len() <= MAX_KEY_BYTES) else {
            if self.refused.insert(at, (name.to_owned(), 0)).is_none_or(|(before, _)| before != name) {
                reel.events.push(MediaEvent::Failed);
            }
            return reel;
        };
        self.refused.remove(&at);
        if !(1..=MAX_FRAME_SIDE).contains(&width)
            || !(1..=MAX_FRAME_SIDE).contains(&height)
            || width as usize * 4 * height as usize > MAX_FRAME_BYTES
        {
            return reel;
        }
        let frame = FrameKey { key: key.to_owned(), width, height };
        let now = self.now;
        let asks = &mut self.asks;
        let opened = self.sources.entry(frame.key.clone()).or_insert_with(|| {
            asks.push_back(FrameAsk::Open { key: frame.key.clone() });
            Source { state: SourceState::Opening, used: now }
        });
        opened.used = now;
        let pictures = self.pictures.entry(frame.clone()).or_default();
        pictures.used = now;
        let id = if source.repeats() { ClockId::Shared(name.to_owned()) } else { ClockId::Own(owner, element) };
        if matches!(id, ClockId::Own(..)) && self.elements.get(&at).is_some_and(|known| known.frame.key != frame.key) {
            self.clocks.remove(&id);
        }
        let mut told = self.elements.get(&at).and_then(|known| known.told.clone());
        let mut wanted = Vec::new();
        let mut events = Vec::new();
        let is_gone = matches!(opened.state, SourceState::Failed) || pictures.failed;
        if let SourceState::Ready(info, timeline) = &opened.state
            && let Some(range @ (first, last)) = source.range(info.frames)
        {
            (pictures.tintable, pictures.total) = (info.tintable, info.frames);
            reel.tintable = info.tintable;
            pictures.loops |= source.repeats();
            let every = info.rate.div_ceil(source.rate().map_or(SHOWN_RATE, |rate| rate.clamp(1, SHOWN_RATE))).max(1) as usize;
            let holds = self.is_reduced && source.repeats();
            let plays = !holds && source.resting(range).is_none() && !source.has("paused") && last > first;
            let length = (last - first) / every + 1;
            let step_seconds = every as f64 / f64::from(info.rate);
            let bytes = width as usize * 4 * height as usize;
            let held = (STORE_BYTES / bytes).min(room);
            let window = ((REEL_BYTES / 2) / bytes).max(4);
            let per_second = (f64::from(info.rate) / every as f64).ceil() as usize;
            let is_whole = length <= room && length.saturating_mul(bytes) <= REEL_BYTES;
            let piece = if is_whole { 0 } else { per_second.min(window).min(held / 2).max(1) };
            let clock = self.clocks.entry(id.clone()).or_insert_with(Clock::default);
            let at_position = |seconds: f64| (seconds / step_seconds + 1e-6) as usize;
            let mut number = 0;
            let (moves, stands) = if is_shown {
                let media = clock.clock.show(&source, timeline, now, self.is_active && !holds);
                events = media.events;
                (plays && media.moves, if holds { first } else { media.frame })
            } else {
                if matches!(id, ClockId::Own(..)) {
                    clock.clock.leave_sight(now);
                }
                let position = if clock.shown.is_some() { at_position(clock.clock.elapsed(now)) % length } else { 0 };
                (false, source.resting(range).unwrap_or(first + position * every))
            };
            wanted = if !moves {
                vec![first + (stands - first) / every * every]
            } else if piece == 0 {
                (first..=last).step_by(every).collect()
            } else {
                let started = if clock.shown.is_some() { clock.clock.elapsed(now) } else { 0. };
                let end = if source.repeats() { usize::MAX } else { length.saturating_mul(source.passes() as usize) };
                number = (at_position(started).min(end.saturating_sub(1)) / piece) as u64;
                let from = number as usize * piece;
                let pieces = if held >= 2 { 2 } else { 1 };
                (from..(from + pieces * piece).min(end)).map(|position| first + position % length * every).collect()
            };
            reel.piece = if moves { piece } else { 0 };
            reel.number = number;
            reel.length = if moves { length } else { 1 };
            events.retain(|event| matches!(event, MediaEvent::Ended { .. }));
            reel.events = events;
            let is_complete = wanted.iter().all(|index| pictures.frames.contains_key(index));
            if is_complete && moves {
                clock.shown.get_or_insert_with(|| MediaShown { frame: first, moves: true, events: Vec::new() });
            } else if moves && clock.shown.is_none() {
                clock.clock = Default::default();
            }
            if is_complete {
                reel.frames = wanted.clone();
                reel.key = Some(frame.clone());
                reel.seconds = if moves { length as f64 * step_seconds } else { 0. };
                reel.elapsed = clock.clock.elapsed(now);
                reel.passes = if source.repeats() { 0 } else { source.passes() };
                if told.as_deref() != Some(&frame.key) {
                    reel.events.insert(0, MediaEvent::Loaded { frames: info.frames });
                    told = Some(frame.key.clone());
                }
            } else if !pictures.failed
                && pictures.asked.is_none()
                && let Some(from) = wanted.iter().position(|index| !pictures.frames.contains_key(index))
            {
                let start = wanted[from];
                let step = every.min(MAX_BATCH_STEP);
                let count = if every > MAX_BATCH_STEP {
                    1
                } else {
                    let follows = |(at, index): &(usize, &usize)| **index == start + at * step && !pictures.frames.contains_key(*index);
                    wanted[from..].iter().enumerate().take(batch_capacity(&frame)).take_while(follows).count()
                };
                self.request += 1;
                pictures.asked = Some(Batch { request: self.request, first: start, count, step });
                asks.push_back(FrameAsk::Frames { request: self.request, frame: frame.clone(), first: start, count, step });
            }
        }
        if is_gone && told.as_deref() != Some(&frame.key) {
            reel.events.push(MediaEvent::Failed);
            told = Some(frame.key.clone());
        }
        let turn = self.turns.get(&owner).copied().unwrap_or(0);
        self.elements.insert(at, Element { clock: id, frame, picture: None, index: None, ahead: wanted, turn, told });
        reel
    }

    pub fn picture(&self, frame: &FrameKey, index: usize) -> Option<&P> {
        self.pictures.get(frame)?.frames.get(&index).map(|(pixels, _)| pixels)
    }

    pub fn forget(&mut self, owner: u64, element: u64) {
        self.refused.remove(&(owner, element));
        self.elements.remove(&(owner, element));
        self.sweep();
    }

    pub fn clock_at(&mut self, now: f64, is_active: bool, is_reduced: bool) {
        (self.now, self.is_active, self.is_reduced) = (now, is_active, is_reduced);
    }
}

#[cfg(test)]
mod tests {
    use super::super::FrameInfo;
    use super::*;

    fn run(store: &mut FrameStore, now: f64, name: &str, side: u32, frames: usize) -> (Reel, Vec<String>) {
        let mut log = Vec::new();
        store.clock_at(now, true, false);
        for _ in 0..200 {
            let reel = store.reel(0, 1, name, side, side, true, 1024);
            let mut asked = false;
            while let Some(ask) = store.take_ask() {
                asked = true;
                match ask {
                    FrameAsk::Open { key } if key == "gone" => store.open_failed(&key),
                    FrameAsk::Open { key } => store.opened(&key, FrameInfo { width: side, height: side, frames, rate: 30, tintable: false }),
                    FrameAsk::Frames { request, frame, first, count, step } => {
                        log.push(format!("{first}+{count}/{step}"));
                        store.deliver(request, frame.width as usize * 4, &vec![0; (frame.width * frame.height * 4) as usize * count]);
                    }
                    FrameAsk::Close { key } => log.push(format!("close {key}")),
                }
            }
            if !asked {
                return (reel, log);
            }
        }
        panic!("the reel never settled");
    }

    #[test]
    fn a_loop_is_asked_once_whole_and_told_when_it_is_complete() {
        let mut store: FrameStore = FrameStore::default();
        let (reel, log) = run(&mut store, 1., "frames:a:loop", 8, 10);
        assert_eq!(reel.frames, (0..10).collect::<Vec<_>>());
        assert_eq!((reel.passes, reel.seconds, reel.elapsed), (0, 10. / 30., 0.));
        assert_eq!(log, ["0+4/1", "4+4/1", "8+2/1"]);
        assert!((0..10).all(|index| store.picture(reel.key.as_ref().unwrap(), index).is_some()));
        let (later, log) = run(&mut store, 3.5, "frames:a:loop", 8, 10);
        assert_eq!((later.frames.len(), later.elapsed, later.events, log), (10, 2.5, vec![], vec![]));
    }

    #[test]
    fn once_counts_its_passes_and_stands_on_its_end_frame() {
        for (name, passes, end) in [("frames:a:once", 1, 9), ("frames:a:once:count=3:end=first", 3, 0)] {
            let mut store: FrameStore = FrameStore::default();
            let (reel, _) = run(&mut store, 1., name, 8, 10);
            assert_eq!((reel.passes, reel.frames.len(), &reel.events[..]), (passes, 10, &[MediaEvent::Loaded { frames: 10 }][..]), "{name}");
            let (done, _) = run(&mut store, 1. + f64::from(passes) * 10. / 30. + 0.01, name, 8, 10);
            assert_eq!((done.frames, done.events), (vec![end], vec![MediaEvent::Ended { frame: 9 }]), "{name}");
        }
    }

    #[test]
    fn a_reel_that_stands_asks_for_one_frame() {
        for (name, frame) in [("frames:a:still", 0), ("frames:a:still:end=last", 9), ("frames:a:loop:paused", 0), ("frames:a:loop:play=0", 0), ("frames:a:once:from=4:to=4", 4)] {
            let mut store: FrameStore = FrameStore::default();
            let (reel, log) = run(&mut store, 1., name, 8, 10);
            assert_eq!(reel.frames, [frame], "{name}");
            assert_eq!(log.len(), 1, "{name}: {log:?}");
        }
    }

    #[test]
    fn a_range_and_a_rate_choose_the_frames() {
        let mut store: FrameStore = FrameStore::default();
        let (reel, _) = run(&mut store, 1., "frames:a:loop:from=2:to=7:rate=15", 8, 10);
        assert_eq!((reel.frames, reel.seconds), (vec![2, 4, 6], 6. / 30.));
    }

    #[test]
    fn a_key_that_cannot_be_opened_is_told_once() {
        let mut store: FrameStore = FrameStore::default();
        let (reel, _) = run(&mut store, 1., "frames:gone:loop", 8, 10);
        let told: Vec<_> = reel.events.into_iter().chain(run(&mut store, 2., "frames:gone:loop", 8, 10).0.events).collect();
        assert!(told.len() <= 1, "{told:?}");
        store.forget(0, 1);
        assert!(store.elements.is_empty());
    }

    #[test]
    fn a_range_that_does_not_fit_comes_in_pieces_that_meet_exactly() {
        let mut store: FrameStore = FrameStore::default();
        let (first, _) = run(&mut store, 1., "frames:a:loop", 512, 180);
        assert_eq!((first.piece, first.number, first.seconds), (8, 0, 6.));
        assert_eq!(first.frames, (0..16).collect::<Vec<_>>());
        let (second, _) = run(&mut store, 1. + 8. / 30. + 0.1, "frames:a:loop", 512, 180);
        assert_eq!((second.number, second.frames), (1, (8..24).collect()));
        let (wrapped, _) = run(&mut store, 1. + 176. / 30. + 0.1, "frames:a:loop", 512, 180);
        assert_eq!(wrapped.number, 22);
        assert_eq!(wrapped.frames[..6], [176, 177, 178, 179, 0, 1]);
        assert!(store.bytes() <= STORE_BYTES);
    }

    #[test]
    fn a_reel_nobody_sees_holds_one_frame() {
        let mut store: FrameStore = FrameStore::default();
        run(&mut store, 1., "frames:a:loop", 8, 10);
        let hidden = store.reel(0, 1, "frames:a:loop", 8, 8, false, 1024);
        assert_eq!((hidden.frames.len(), hidden.seconds), (1, 0.));
        assert_eq!(run(&mut store, 1.5, "frames:a:loop", 8, 10).0.frames.len(), 10);
    }

    #[test]
    fn an_end_is_told_once_for_each_playing_and_not_while_nobody_sees() {
        let ends = |reel: &Reel| reel.events.iter().filter(|event| matches!(event, MediaEvent::Ended { .. })).count();
        let mut store: FrameStore = FrameStore::default();
        run(&mut store, 1., "frames:a:once:play=1", 8, 10);
        assert_eq!(ends(&run(&mut store, 2., "frames:a:once:play=1", 8, 10).0), 1);
        assert_eq!(ends(&run(&mut store, 2.1, "frames:a:once:play=1", 8, 10).0), 0);
        assert_eq!(ends(&run(&mut store, 3., "frames:a:once:play=2", 8, 10).0), 0);
        assert_eq!(ends(&run(&mut store, 4., "frames:a:once:play=2", 8, 10).0), 1);
        let name = "frames:b:once";
        run(&mut store, 5., name, 8, 10);
        store.clock_at(5.1, true, false);
        assert_eq!(ends(&store.reel(0, 1, name, 8, 8, false, 1024)), 0);
        store.clock_at(9., true, false);
        assert_eq!(ends(&store.reel(0, 1, name, 8, 8, false, 1024)), 0);
        assert_eq!(ends(&run(&mut store, 9.1, name, 8, 10).0), 1);
        run(&mut store, 10., "frames:c:once", 8, 10);
        assert_eq!(ends(&run(&mut store, 10.1, "frames:c:once:paused", 8, 10).0), 0);
        assert_eq!(ends(&run(&mut store, 14., "frames:c:once:paused", 8, 10).0), 0);
    }

    fn walk(name: &str, side: u32, frames: usize, wanted: usize) -> Vec<usize> {
        let mut store: FrameStore = FrameStore::default();
        let mut seen = Vec::new();
        let mut number = 0;
        while seen.len() < wanted {
            let now = 1. + seen.len() as f64 / 30. + if number > 0 { 1. / 60. } else { 0. };
            let (reel, _) = run(&mut store, now, name, side, frames);
            assert!(store.bytes() <= STORE_BYTES, "{} bytes", store.bytes());
            assert!(!reel.frames.is_empty() && reel.seconds > 0., "{name} {side}: stands at {:?}", reel.frames);
            if reel.piece == 0 {
                return reel.frames.iter().cycle().take(wanted).copied().collect();
            }
            assert_eq!(reel.number, number, "{name} {side}");
            seen.extend(reel.frames.iter().take(reel.piece).copied());
            number += 1;
        }
        seen.truncate(wanted);
        seen
    }

    fn in_order(frames: usize, wanted: usize) -> Vec<usize> {
        (0..wanted).map(|position| position % frames).collect()
    }

    #[test]
    fn a_loop_longer_than_the_room_of_the_host_plays_every_frame() {
        assert_eq!(walk("frames:a:loop", 8, 1025, 1100), in_order(1025, 1100));
    }

    #[test]
    fn a_loop_of_large_frames_plays_every_frame() {
        assert_eq!(walk("frames:a:loop", 1280, 6, 14), in_order(6, 14));
    }

    #[test]
    fn a_loop_of_frames_as_large_as_the_store_plays_every_frame() {
        assert_eq!(walk("frames:a:loop", 4096, 3, 7), in_order(3, 7));
    }

    #[test]
    fn once_in_pieces_ends_on_its_last_short_piece() {
        let mut store: FrameStore = FrameStore::default();
        let (mut seen, name) = (Vec::new(), "frames:a:once");
        for number in 0..3 {
            let (reel, _) = run(&mut store, 1. + seen.len() as f64 / 30. + if number > 0 { 1. / 60. } else { 0. }, name, 1280, 9);
            assert!(reel.seconds > 0., "stands at {:?}", reel.frames);
            seen.extend(reel.frames.iter().take(reel.piece).copied());
        }
        assert_eq!(seen, (0..9).collect::<Vec<_>>());
        let (done, _) = run(&mut store, 1. + 9. / 30. + 0.02, name, 1280, 9);
        assert_eq!((done.frames, done.events), (vec![8], vec![MediaEvent::Ended { frame: 8 }]));
    }
}
