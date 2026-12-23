use super::{MAX_FRAMES, MAX_OUTPUT, Size, premultiply};

type Word = [u8; 4];

const KEEP: u32 = 0;
const FILL: u32 = 1;
const COPY: u32 = 2;

fn head(kind: u32, count: usize) -> Word {
    ((count as u32) << 2 | kind).to_le_bytes()
}

fn pack(frame: &[Word], before: Option<&[Word]>, limit: usize) -> Option<(Box<[Word]>, bool)> {
    let mut packed = Vec::new();
    let mut has_keep = false;
    let (mut at, mut copied) = (0, 0);
    while at < frame.len() && packed.len() + at - copied < limit {
        let rest = &frame[at..];
        let kept = match before {
            Some(before) => rest
                .iter()
                .zip(&before[at..])
                .take_while(|(a, b)| a == b)
                .count(),
            None => rest.iter().take_while(|&&word| word == [0; 4]).count(),
        };
        let equal = || rest.iter().take_while(|&&word| word == rest[0]).count();
        let (kind, count) = if kept > 1 {
            has_keep = true;
            (KEEP, kept)
        } else {
            (FILL, equal())
        };
        if count < 3 && kind == FILL {
            at += 1;
            continue;
        }
        if copied < at {
            packed.push(head(COPY, at - copied));
            packed.extend_from_slice(&frame[copied..at]);
        }
        packed.push(head(kind, count));
        if kind == FILL {
            packed.push(rest[0]);
        }
        at += count;
        copied = at;
    }
    let tail = frame.len() - copied;
    if packed.len() + tail + tail.min(1) > limit {
        if before.is_some() {
            return None;
        }
        packed.clear();
        has_keep = false;
        copied = 0;
    }
    let tail = &frame[copied..];
    if !tail.is_empty() {
        packed.push(head(COPY, tail.len()));
        packed.extend_from_slice(tail);
    }
    Some((packed.into_boxed_slice(), has_keep))
}

fn unpack(mut packed: &[Word], mut out: &mut [Word]) {
    while let [head, rest @ ..] = packed {
        let head = u32::from_le_bytes(*head);
        let (run, tail) = out.split_at_mut((head >> 2) as usize);
        let used = match head & 3 {
            KEEP => 0,
            FILL => {
                run.fill(rest[0]);
                1
            }
            _ => {
                run.copy_from_slice(&rest[..run.len()]);
                run.len()
            }
        };
        (packed, out) = (&rest[used..], tail);
    }
}

struct Packed {
    key: u16,
    needs_clear: bool,
    words: Box<[Word]>,
}

pub(super) struct Frames {
    pub(super) size: Size,
    packed: Vec<Packed>,
    last: Vec<u8>,
    spare: usize,
}

impl Frames {
    pub(super) fn new(size: Size) -> Self {
        Self {
            size,
            packed: Vec::new(),
            last: Vec::new(),
            spare: 0,
        }
    }

    pub(super) fn len(&self) -> usize {
        self.packed.len()
    }

    pub(super) fn full(&self) -> bool {
        !self.fits(self.len() + 1)
    }

    pub(super) fn fits(&self, count: usize) -> bool {
        count <= MAX_FRAMES && count * self.size.bytes <= MAX_OUTPUT
    }

    pub(super) fn push(&mut self, frame: Vec<u8>) -> Option<Vec<u8>> {
        self.push_frame(frame, premultiply)
    }

    pub(super) fn push_premultiplied(&mut self, frame: Vec<u8>) -> Option<Vec<u8>> {
        self.push_frame(frame, |_| {})
    }

    fn push_frame(
        &mut self,
        mut frame: Vec<u8>,
        prepare: impl FnOnce(&mut [u8]),
    ) -> Option<Vec<u8>> {
        if self.full() || frame.len() != self.size.bytes {
            return None;
        }
        let index = u16::try_from(self.len()).ok()?;
        prepare(&mut frame);
        let words = frame.as_chunks().0;
        let change = self.packed.last().and_then(|last| {
            let whole = last.words.len() > words.len();
            let before = if whole {
                &last.words[1..]
            } else {
                self.last.as_chunks().0
            };
            let (words, has_keep) = pack(words, Some(before), self.spare)?;
            Some(Packed {
                key: if has_keep { last.key } else { index },
                needs_clear: false,
                words,
            })
        });
        let packed = if let Some(change) = change {
            self.spare -= change.words.len();
            change
        } else {
            let (words, needs_clear) = pack(words, None, words.len())?;
            self.spare = words.len();
            Packed {
                key: index,
                needs_clear,
                words,
            }
        };
        let whole = packed.words.len() > words.len();
        self.packed.push(packed);
        if whole {
            return Some(frame);
        }
        Some(std::mem::replace(&mut self.last, frame))
    }

    pub(super) fn finish(mut self) -> Self {
        self.last = Vec::new();
        self
    }

    pub(super) fn render(&self, index: usize, out: &mut [u8]) {
        let frames = &self.packed[usize::from(self.packed[index].key)..=index];
        if frames[0].needs_clear {
            out.fill(0);
        }
        for packed in frames {
            unpack(&packed.words, out.as_chunks_mut().0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Media, Source};

    const EDGE: usize = 64;

    fn clip(count: usize, pixel: impl Fn(usize, usize) -> Word) -> (Frames, Vec<Vec<u8>>) {
        let mut frames = Frames::new(Size::new(EDGE as u32, EDGE as u32).unwrap());
        let raw: Vec<Vec<u8>> = (0..count)
            .map(|frame| (0..EDGE * EDGE).flat_map(|at| pixel(frame, at)).collect())
            .collect();
        for frame in &raw {
            frames.push(frame.clone()).unwrap();
        }
        (frames.finish(), raw)
    }

    fn noise(seed: usize) -> Word {
        let mixed = (seed as u32 ^ 0x9e37).wrapping_mul(0x9e37_79b1);
        let [a, b, c, _] = (mixed ^ mixed >> 15)
            .wrapping_mul(0x85eb_ca77)
            .to_be_bytes();
        [a, b, c, 255]
    }

    fn held(frames: &Frames) -> usize {
        frames.last.capacity()
            + frames
                .packed
                .iter()
                .map(|packed| packed.words.len() * 4)
                .sum::<usize>()
    }

    fn sticker(frame: usize, at: usize) -> Word {
        let (x, y) = (at % EDGE, at / EDGE);
        match x.abs_diff(20 + frame) + y.abs_diff(32) {
            0..16 => [200, 40, 40, 255],
            16 => [100, 20, 20, 128],
            _ => [0; 4],
        }
    }

    fn moving_part(frame: usize, at: usize) -> Word {
        let inside = (frame..frame + 6).contains(&(at % EDGE)) && at / EDGE < 6;
        noise(if inside { at + frame * EDGE * EDGE } else { at })
    }

    #[test]
    fn replay_starts_at_the_last_frame_that_replaces_every_pixel() {
        let (a, b, c, clear) = (noise(1), noise(2), noise(3), [0; 4]);
        let raw = [
            [a, b, a, b, clear, clear, a, a, a, a, a, a],
            [a, b, a, b, clear, clear, a, a, a, a, a, b],
            [c; 12],
            [b, c, c, c, c, c, c, c, c, c, c, c],
        ];
        let mut frames = Frames::new(Size::new(12, 1).unwrap());
        for pixels in &raw {
            frames
                .push_premultiplied(pixels.as_flattened().to_vec())
                .unwrap();
        }
        let frames = frames.finish();
        assert!(frames.packed[0].needs_clear);
        assert_eq!(frames.packed[1].key, 0);
        assert!(!frames.packed[2].needs_clear);
        assert_eq!(frames.packed[3].key, 2);
        for index in [3, 1, 0, 2] {
            let mut out = [0xa5; 48];
            frames.render(index, &mut out);
            assert_eq!(out, raw[index].as_flattened());
        }
    }

    #[test]
    fn falling_back_to_a_whole_frame_discards_the_clear_requirement() {
        let pixels = [noise(1), [0; 4], [0; 4], noise(2)];
        let mut frames = Frames::new(Size::new(4, 1).unwrap());
        frames
            .push_premultiplied(pixels.as_flattened().to_vec())
            .unwrap();
        assert!(!frames.packed[0].needs_clear);
        let mut out = [0xa5; 16];
        frames.render(0, &mut out);
        assert_eq!(out, pixels.as_flattened());
    }

    #[test]
    fn every_frame_is_the_same_in_any_order_and_on_any_thread() {
        for pixel in [sticker, moving_part, |frame, at| {
            noise(at + frame * EDGE * EDGE)
        }] {
            let (frames, mut raw) = clip(24, pixel);
            raw.iter_mut().for_each(|frame| premultiply(frame));
            let (frames, raw) = (&frames, &raw);
            std::thread::scope(|scope| {
                for step in [1, 5, 7, 23] {
                    scope.spawn(move || {
                        let mut out = vec![77; EDGE * EDGE * 4];
                        for index in (0..48).map(|turn| turn * step % 24) {
                            frames.render(index, &mut out);
                            assert!(out == raw[index], "frame {index}");
                        }
                    });
                }
            });
        }
    }

    #[test]
    fn flat_shapes_and_small_changes_take_a_fraction_and_noise_no_more_than_before() {
        let raw = 24 * EDGE * EDGE * 4;
        assert!(held(&clip(24, sticker).0) < raw / 8);
        assert!(held(&clip(24, moving_part).0) < raw / 8);
        assert!(held(&clip(24, |frame, at| noise(at + frame * EDGE * EDGE)).0) <= raw + 24 * 4);
    }

    #[test]
    fn opened_clips_are_packed() {
        for file in ["sample.gif", "sample.webm", "sample.mp4"] {
            let data = std::fs::read(format!("fixtures/{file}")).unwrap();
            let media = Media::open(&data).unwrap();
            let Source::Frames(frames) = &media.source else {
                panic!("{file}")
            };
            assert!(
                held(frames) < media.starts.len() * media.size.bytes * 3 / 4,
                "{file}"
            );
        }
    }

    #[test]
    fn a_frame_replays_no_more_than_two_whole_frames() {
        let (frames, _) = clip(200, |frame, at| {
            noise(if at % 64 < 3 { at + frame * 4096 } else { at })
        });
        for (index, packed) in frames.packed.iter().enumerate() {
            let words: usize = frames.packed[usize::from(packed.key)..=index]
                .iter()
                .map(|packed| packed.words.len())
                .sum();
            assert!(words <= 2 * (EDGE * EDGE + 1), "frame {index}");
        }
    }

    #[test]
    fn the_size_and_count_limits_hold_for_packed_frames() {
        let size = Size::new(4096, 4096).unwrap();
        let mut frames = Frames::new(size);
        for _ in 0..MAX_OUTPUT / size.bytes {
            frames.push(vec![0; size.bytes]).unwrap();
        }
        assert!(frames.push(vec![0; size.bytes]).is_none());
        let mut frames = Frames::new(Size::new(1, 1).unwrap());
        assert!(frames.push(vec![0; 3]).is_none());
        for _ in 0..MAX_FRAMES {
            frames.push(vec![0; 4]).unwrap();
        }
        assert!(frames.push(vec![0; 4]).is_none());
    }
}
