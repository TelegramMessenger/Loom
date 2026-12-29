use super::{
    batch_capacity, frame_key, Batch, Clock, ClockId, Element, FrameAsk, FrameKey, FrameStore, Source, SourceState,
    MAX_BATCH_STEP, MAX_FRAME_BYTES, MAX_FRAME_SIDE, MAX_KEY_BYTES, SHOWN_RATE, STORE_BYTES,
};
use std::collections::{HashMap, HashSet};
use crate::media_clock::{MediaEvent, MediaShown, MediaSource};

const REEL_BYTES: usize = STORE_BYTES / 4;

#[derive(PartialEq, Eq, Hash)]
struct Held {
    frame: FrameKey,
    first: usize,
    last: usize,
    every: usize,
}

pub(super) struct Playing {
    held: Held,
    clock: ClockId,
    piece: usize,
    bytes: usize,
    window: usize,
    is_settled: bool,
}

const WHOLE_BYTES: usize = STORE_BYTES / 4 * 3;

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

fn frames_in(ranges: &[&Held]) -> usize {
    if let [one] = ranges {
        return (one.last - one.first) / one.every + 1;
    }
    let mut marked = vec![0u64; ranges.iter().map(|held| held.last / 64 + 1).max().unwrap_or(0)];
    for held in ranges {
        for index in (held.first..=held.last).step_by(held.every) {
            marked[index / 64] |= 1 << (index % 64);
        }
    }
    marked.iter().map(|word| word.count_ones() as usize).sum()
}

fn sharers(playing: &HashMap<(u64, u64), Playing>, held: &Held, clock: &ClockId) -> (usize, usize, usize, bool) {
    let whole: HashMap<&Held, usize> =
        playing.values().filter(|one| one.is_settled && one.piece == 0).map(|one| (&one.held, one.bytes)).collect();
    let mut ranges: HashMap<&FrameKey, Vec<&Held>> = HashMap::new();
    for held in whole.keys() {
        ranges.entry(&held.frame).or_default().push(held);
    }
    let bytes = ranges.iter().map(|(frame, ranges)| frames_in(ranges) * frame.width as usize * 4 * frame.height as usize).sum();
    let mut others: HashSet<(&Held, &ClockId)> = playing.values().map(|one| (&one.held, &one.clock)).collect();
    others.insert((held, clock));
    let count = others.iter().filter(|(other, _)| !whole.contains_key(*other)).count();
    let windows: HashMap<(&Held, &ClockId), usize> = playing
        .values()
        .filter(|one| !whole.contains_key(&one.held) && (&one.held, &one.clock) != (held, clock))
        .map(|one| ((&one.held, &one.clock), one.window))
        .collect();
    (count.max(1), bytes, windows.values().sum(), whole.contains_key(held))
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
        let before = self.playing.remove(&at);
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
            let per_second = (f64::from(info.rate) / every as f64).ceil() as usize;
            let total = length.saturating_mul(bytes);
            let mine = Held { frame: frame.clone(), first, last, every };
            let settled = before.as_ref().filter(|playing| playing.is_settled && playing.held == mine).map(|playing| playing.piece);
            let (sharers, whole_bytes, taken, is_held_whole) = sharers(&self.playing, &mine, &id);
            let standing: usize = self
                .elements
                .iter()
                .filter(|(element, _)| **element != at && !self.playing.contains_key(element))
                .map(|(_, one)| one.frame.width as usize * 4 * one.frame.height as usize)
                .sum();
            let free = (STORE_BYTES / 8 * 7).saturating_sub(whole_bytes);
            let share = (free / sharers).min(REEL_BYTES);
            let window = ((share / 2) / bytes).max((free / sharers / 2 / bytes).min(4));
            let spare = free.saturating_sub(taken + standing);
            let part = per_second.min(window).min(held / 2).min(spare / 2 / bytes).max(1);
            let piece = match settled {
                _ if is_held_whole => 0,
                Some(0) => 0,
                Some(before) => before.min(part),
                None if length <= room && total <= share.min(spare) && whole_bytes + total <= WHOLE_BYTES => 0,
                None => part,
            };
            let piece = if piece == 0 && (length > room || total > WHOLE_BYTES) { part } else { piece };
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
                let pieces = if held >= 2 && spare / 2 >= bytes { 2 } else { 1 };
                (from..(from + pieces * piece).min(end)).map(|position| first + position % length * every).collect()
            };
            reel.piece = if moves { piece } else { 0 };
            reel.number = number;
            reel.length = if moves { length } else { 1 };
            events.retain(|event| matches!(event, MediaEvent::Ended { .. }));
            reel.events = events;
            let is_complete = wanted.iter().all(|index| pictures.frames.contains_key(index));
            if moves {
                let is_settled = is_complete || settled.is_some();
                self.playing.insert(at, Playing { held: mine, clock: id.clone(), piece, bytes: total, window: wanted.len().min(length) * bytes, is_settled });
            }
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
        self.playing.remove(&(owner, element));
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
        run_as(store, 1, now, name, side, frames)
    }

    fn run_as(store: &mut FrameStore, element: u64, now: f64, name: &str, side: u32, frames: usize) -> (Reel, Vec<String>) {
        let mut log = Vec::new();
        store.clock_at(now, true, false);
        for _ in 0..2000 {
            let reel = store.reel(0, element, name, side, side, true, 1024);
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

    fn plays_on(store: &mut FrameStore, element: u64, start: f64, name: &str, frames: usize, wanted: usize) {
        let mut position = 0;
        while position < wanted {
            let now = start + position as f64 / 30. + 1. / 60.;
            let (reel, _) = run_as(store, element, now, name, 8, frames);
            assert!(reel.frames.len() <= 1024, "{name}: {} frames", reel.frames.len());
            assert!(store.bytes() <= STORE_BYTES, "{name}: {} bytes", store.bytes());
            let at = if reel.piece == 0 { position % reel.frames.len() } else { position - reel.number as usize * reel.piece };
            assert_eq!(reel.frames.get(at), Some(&(position % frames)), "{name} at position {position}, piece {} number {}", reel.piece, reel.number);
            position += if reel.piece == 0 { 1 } else { (reel.number as usize + 1) * reel.piece - position };
        }
    }

    #[test]
    fn a_loop_whose_range_grows_plays_in_pieces() {
        let mut store: FrameStore = FrameStore::default();
        assert_eq!(run(&mut store, 1., "frames:a:loop:to=9", 8, 1025).0.frames.len(), 10);
        plays_on(&mut store, 1, 2., "frames:a:loop", 1025, 1100);
    }

    #[test]
    fn two_ranges_of_one_source_keep_the_limits() {
        let mut store: FrameStore = FrameStore::default();
        assert_eq!(run(&mut store, 1., "frames:a:loop:to=9", 8, 1025).0.frames.len(), 10);
        plays_on(&mut store, 2, 2., "frames:a:loop", 1025, 1100);
        assert_eq!(run(&mut store, 60., "frames:a:loop:to=9", 8, 1025).0.frames.len(), 10);
    }

    struct Random(u64);

    impl Random {
        fn below(&mut self, limit: usize) -> usize {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            (self.0 % limit as u64) as usize
        }
    }

    struct Watched {
        name: String,
        side: u32,
        room: usize,
        is_shown: bool,
        is_news: bool,
        wake: f64,
        waits_since: Option<f64>,
        given: Option<(Reel, f64)>,
    }

    fn random_name(random: &mut Random) -> String {
        let mut name = format!("frames:{}:", ["a", "b", "c"][random.below(3)]);
        let once = random.below(3) == 0;
        name += if once { "once" } else { "loop" };
        let total = 1100;
        if random.below(2) == 0 {
            let from = random.below(total);
            let to = from + [0, 1, 3, 9, 40, 200, 1100][random.below(7)];
            name += &format!(":from={from}:to={}", to.min(total - 1));
        } else if random.below(2) == 0 {
            name += &format!(":to={}", [9, 100, 1023, 1024][random.below(4)]);
        }
        if random.below(3) == 0 {
            name += &format!(":rate={}", [1, 7, 15, 30, 60][random.below(5)]);
        }
        if once && random.below(2) == 0 {
            name += &format!(":play={}", 1 + random.below(3));
        }
        name
    }

    fn frames_of(name: &str) -> (usize, usize, usize) {
        let option = |key: &str| name.split(':').find_map(|part| part.strip_prefix(key)?.parse::<usize>().ok());
        let (first, last) = (option("from=").unwrap_or(0), option("to=").unwrap_or(1099));
        (first, last, 30usize.div_ceil(option("rate=").unwrap_or(60).min(60)).max(1))
    }

    fn random_run(seed: u64, steps: usize) {
        let mut random = Random(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1);
        let (most, sides): (usize, &[u32]) = [(40, &[8, 64, 132, 200][..]), (6, &[132, 360, 512][..]), (1, &[8, 512, 1280][..])][random.below(3)];
        let mut store: FrameStore<()> = FrameStore::default();
        let mut watched: HashMap<u64, Watched> = HashMap::new();
        let mut now = 1.;
        for step in 0..steps {
            now += [1. / 30., 1. / 30., 1. / 30., 0.5, 7.][random.below(5)];
            if random.below(4) == 0 || watched.is_empty() {
                let element = random.below(most) as u64;
                let choice = random.below(6);
                if choice == 0 && watched.remove(&element).is_some() {
                    store.forget(0, element);
                } else {
                    let one = watched.entry(element).or_insert_with(|| Watched {
                        name: random_name(&mut random),
                        side: sides[random.below(sides.len())],
                        room: 1024,
                        is_shown: true,
                        is_news: true,
                        wake: 0.,
                        waits_since: None,
                        given: None,
                    });
                    match choice {
                        1 => one.name = random_name(&mut random),
                        2 => one.side = sides[random.below(sides.len())],
                        3 => one.room = [1, 2, 3, 16, 200, 1024][random.below(6)],
                        4 => one.is_shown = !one.is_shown,
                        _ => {}
                    }
                    (one.is_news, one.given) = (true, None);
                }
            }
            store.clock_at(now, true, false);
            let mut delivered = false;
            for _ in 0..10_000 {
                let mut elements: Vec<u64> = watched.keys().copied().collect();
                elements.sort_unstable();
                for element in elements {
                    let one = watched.get_mut(&element).unwrap();
                    if !(one.is_news || one.wake <= now + 1e-6 || delivered && one.waits_since.is_some()) {
                        continue;
                    }
                    let reel = store.reel(0, element, &one.name, one.side, one.side, one.is_shown, one.room);
                    one.is_news = false;
                    one.wake = f64::INFINITY;
                    assert!(reel.frames.len() <= one.room, "seed {seed} step {step}: {} frames for room {}: {}", reel.frames.len(), one.room, one.name);
                    if reel.frames.is_empty() {
                        one.waits_since.get_or_insert(now);
                        continue;
                    }
                    one.waits_since = None;
                    if reel.seconds > 0. {
                        let step_seconds = reel.seconds / reel.length as f64;
                        let passes = if reel.passes == 0 { f64::INFINITY } else { f64::from(reel.passes) };
                        if reel.piece > 0 {
                            one.wake = now + ((reel.number + 1) as f64 * reel.piece as f64 * step_seconds - reel.elapsed).max(0.);
                        }
                        if passes.is_finite() {
                            one.wake = one.wake.min(now + (passes * reel.seconds - reel.elapsed).max(0.));
                        }
                    }
                    one.given = Some((reel, now));
                }
                delivered = false;
                let asks: Vec<_> = std::iter::from_fn(|| store.take_ask()).collect();
                if asks.is_empty() {
                    break;
                }
                for ask in asks {
                    match ask {
                        FrameAsk::Open { key } => store.opened(&key, FrameInfo { width: 8, height: 8, frames: 1100, rate: 30, tintable: false }),
                        FrameAsk::Frames { request, frame, count, .. } => {
                            let row = frame.width as usize * 4;
                            store.deliver_with(request, row, &vec![0; row * frame.height as usize * count], |_, _| Some(()));
                            assert!(store.bytes() <= STORE_BYTES, "seed {seed} step {step}: {} bytes", store.bytes());
                        }
                        FrameAsk::Close { .. } => {}
                    }
                    delivered = true;
                }
            }
            for one in watched.values() {
                assert!(one.waits_since.is_none_or(|since| now - since < 30.), "seed {seed} step {step}: {} waits for ever", one.name);
                let Some((reel, at)) = &one.given else { continue };
                if reel.seconds == 0. || one.waits_since.is_some() || one.wake <= now + 1e-6 {
                    continue;
                }
                let (first, last, every) = frames_of(&one.name);
                let length = (last - first) / every + 1;
                assert_eq!(reel.length, length, "seed {seed} step {step}: {}", one.name);
                let position = ((reel.elapsed + now - at) / (every as f64 / 30.) + 1e-6) as usize;
                if reel.passes > 0 && position >= length * reel.passes as usize {
                    continue;
                }
                let index = if reel.piece == 0 { Some(position % reel.frames.len()) } else { position.checked_sub(reel.number as usize * reel.piece) };
                let shown = index.and_then(|index| reel.frames.get(index));
                assert_eq!(shown, Some(&(first + position % length * every)), "seed {seed} step {step}: {} position {position} piece {} number {}", one.name, reel.piece, reel.number);
            }
        }
    }

    #[test]
    fn random_elements_keep_the_limits_and_show_their_frames() {
        let number = |key: &str, short: u64| std::env::var(key).ok().and_then(|text| text.parse().ok()).unwrap_or(short);
        let from = number("REEL_SEED", 0);
        for seed in from..from + number("REEL_SEEDS", 6) {
            random_run(seed, number("REEL_STEPS", 300) as usize);
        }
    }

    struct Sight {
        name: String,
        from: usize,
        wake: f64,
        is_waiting: bool,
        given: Option<Reel>,
        start: f64,
    }

    fn crowd(groups: &[(usize, usize)], side: u32) {
        crowd_of(&groups.iter().map(|&(from, count)| (from, count, 180)).collect::<Vec<_>>(), side);
    }

    fn crowd_of(groups: &[(usize, usize, usize)], side: u32) {
        let mut store: FrameStore<()> = FrameStore::default();
        let mut sights: Vec<Sight> = Vec::new();
        for &(from, count, frames) in groups {
            for _ in 0..count {
                let name = format!("frames:k{}:loop:to={}", sights.len(), frames - 1);
                sights.push(Sight { name, from, wake: 0., is_waiting: true, given: None, start: 0. });
            }
        }
        for tick in 0..150 {
            let now = 1. + tick as f64 / 30.;
            store.clock_at(now, true, false);
            let mut is_news = true;
            for _ in 0..1000 {
                for (element, sight) in sights.iter_mut().enumerate() {
                    if tick < sight.from || !(sight.wake <= now + 1e-6 || sight.is_waiting && is_news) {
                        continue;
                    }
                    let reel = store.reel(0, element as u64, &sight.name, side, side, true, 1024);
                    sight.is_waiting = reel.frames.is_empty();
                    sight.wake = f64::INFINITY;
                    if !sight.is_waiting {
                        assert!(reel.seconds > 0., "tick {tick}: {} stands", sight.name);
                        if reel.piece > 0 {
                            sight.wake = now + ((reel.number + 1) as f64 * reel.piece as f64 / 30. - reel.elapsed).max(0.);
                        }
                        if sight.given.is_none() {
                            sight.start = now - reel.elapsed;
                        }
                        sight.given = Some(reel);
                    }
                }
                is_news = false;
                let asks: Vec<_> = std::iter::from_fn(|| store.take_ask()).collect();
                if asks.is_empty() {
                    break;
                }
                for ask in asks {
                    is_news = true;
                    match ask {
                        FrameAsk::Open { key } => store.opened(&key, FrameInfo { width: side, height: side, frames: 180, rate: 30, tintable: false }),
                        FrameAsk::Frames { request, frame, count, .. } => {
                            let row = frame.width as usize * 4;
                            store.deliver_with(request, row, &vec![0; row * frame.height as usize * count], |_, _| Some(()));
                            assert!(store.bytes() <= STORE_BYTES, "tick {tick}: {} bytes", store.bytes());
                        }
                        FrameAsk::Close { .. } => {}
                    }
                }
            }
            for sight in &sights {
                let Some(reel) = &sight.given else { continue };
                let position = ((now - sight.start) * 30. + 1e-6) as usize;
                let at = if reel.piece == 0 { Some(position % reel.frames.len()) } else { position.checked_sub(reel.number as usize * reel.piece) };
                let shown = at.and_then(|at| reel.frames.get(at));
                let frames = sight.name.rsplit('=').next().and_then(|to| to.parse::<usize>().ok()).unwrap() + 1;
                assert_eq!(shown, Some(&(position % frames)), "tick {tick}: {} at position {position}, piece {} number {}", sight.name, reel.piece, reel.number);
            }
        }
        assert!(sights.iter().all(|sight| sight.given.is_some() && !sight.is_waiting), "a loop never played");
    }

    #[test]
    fn thirty_loops_keep_advancing_when_another_joins() {
        crowd(&[(0, 29), (45, 1)], 132);
    }

    #[test]
    fn a_panel_that_opens_over_playing_loops_leaves_them_advancing() {
        crowd(&[(0, 4), (45, 26)], 132);
    }

    #[test]
    fn a_panel_of_thirty_loops_plays_them_all() {
        crowd(&[(0, 30)], 132);
    }

    #[test]
    fn forty_large_loops_all_play_within_the_store() {
        crowd(&[(0, 40)], 512);
    }

    #[test]
    fn loops_that_join_whole_ones_fit_with_one_frame_each() {
        crowd_of(&[(0, 3, 30), (45, 25, 180)], 360);
    }

    #[test]
    fn six_stickers_of_a_chat_all_play() {
        crowd(&[(0, 6)], 360);
    }
}
