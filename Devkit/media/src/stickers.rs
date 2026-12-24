use super::Size;
use std::{
    cell::RefCell,
    sync::Arc,
    time::{Duration, Instant},
};
use tlottie::{CPURenderer, Composition};

const PLAYERS: usize = 8;
pub const STICKER_REST: Duration = Duration::from_secs(1);

struct Player {
    composition: usize,
    used: Instant,
    renderer: Option<CPURenderer>,
}

#[derive(Default)]
struct Players(Vec<Player>);

impl Players {
    fn render(
        &mut self,
        composition: &Arc<Composition>,
        index: usize,
        size: Size,
        out: &mut [u8],
        now: Instant,
    ) -> Option<()> {
        self.rest(now);
        let key = Arc::as_ptr(composition).addr();
        let place = self.0.iter().position(|player| player.composition == key);
        if place.is_none() && self.0.len() < PLAYERS {
            self.0.push(Player {
                composition: key,
                used: now,
                renderer: None,
            });
        }
        let kept = place.and_then(|place| {
            self.0[place].used = now;
            self.0[place].renderer.take()
        });
        let mut renderer =
            kept.unwrap_or_else(|| CPURenderer::from_shared(Arc::clone(composition)));
        let mut draw = |pixels: &mut [u32]| {
            renderer
                .render(
                    index as f32,
                    pixels,
                    size.width,
                    size.height,
                    Default::default(),
                )
                .ok()
        };
        if cfg!(target_endian = "little")
            && let Ok(pixels) = bytemuck::try_cast_slice_mut(out)
        {
            draw(pixels)?;
        } else {
            let mut words = vec![0; size.bytes / 4];
            draw(&mut words)?;
            let (pixels, _) = out.as_chunks_mut::<4>();
            for (pixel, word) in pixels.iter_mut().zip(words) {
                *pixel = word.to_le_bytes();
            }
        }
        if let Some(place) = place {
            self.0[place].renderer = Some(renderer);
        }
        Some(())
    }

    fn rest(&mut self, now: Instant) -> bool {
        self.0
            .retain(|player| now.saturating_duration_since(player.used) < STICKER_REST);
        !self.0.is_empty()
    }
}

thread_local! {
    static THREAD: RefCell<Players> = RefCell::default();
}

pub(super) fn render(
    composition: &Arc<Composition>,
    index: usize,
    size: Size,
    out: &mut [u8],
) -> Option<()> {
    THREAD.with_borrow_mut(|players| players.render(composition, index, size, out, Instant::now()))
}

pub fn loom_media_rest() -> bool {
    THREAD.with_borrow_mut(|players| players.rest(Instant::now()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Media, Source};

    fn sticker() -> (Arc<Composition>, Size) {
        let media = Media::open(include_bytes!("../fixtures/plane.tgs")).unwrap();
        let Source::Sticker(composition) = media.source else {
            unreachable!()
        };
        (composition, media.size)
    }

    #[test]
    fn a_kept_renderer_draws_the_same_pixels_in_any_order() {
        let (composition, size) = sticker();
        let count = composition.frame_count() as usize;
        let (mut expected, mut out) = (vec![0; size.bytes], vec![255; size.bytes]);
        let (mut players, now) = (Players::default(), Instant::now());
        let mut seed = 7_usize;
        for step in 0..3 * count {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            let index = if step < count {
                step
            } else {
                (seed >> 16) % count
            };
            Players::default()
                .render(&composition, index, size, &mut expected, now)
                .unwrap();
            players
                .render(&composition, index, size, &mut out, now)
                .unwrap();
            assert!(expected == out, "frame {index}");
        }
        assert!(players.0[0].renderer.is_some());
    }

    #[test]
    fn a_kept_renderer_draws_the_same_pixels_when_the_size_changes() {
        let (composition, full) = sticker();
        let count = composition.frame_count() as usize;
        let (mut expected, mut out) = (vec![0; full.bytes], vec![255; full.bytes]);
        let (mut players, now) = (Players::default(), Instant::now());
        let mut seed = 11_usize;
        for _ in 0..200 {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            let (index, edge) = ((seed >> 16) % count, (seed >> 24) as u32 % full.width + 1);
            let size = Size::new(edge, edge).unwrap();
            let (expected, out) = (&mut expected[..size.bytes], &mut out[..size.bytes]);
            Players::default()
                .render(&composition, index, size, expected, now)
                .unwrap();
            players.render(&composition, index, size, out, now).unwrap();
            assert!(expected == out, "frame {index} at {edge}");
        }
    }

    #[test]
    fn a_frame_matches_at_every_byte_alignment() {
        let (composition, size) = sticker();
        let mut players = Players::default();
        let now = Instant::now();
        let mut storage = vec![0u32; size.bytes / 4 + 2];
        let bytes: &mut [u8] = bytemuck::cast_slice_mut(&mut storage);
        let mut expected = vec![0; size.bytes];
        let index = composition.frame_count() as usize / 2;
        players
            .render(&composition, index, size, &mut expected, now)
            .unwrap();
        for offset in 4..8 {
            bytes.fill(0xa5);
            let (before, frame) = bytes.split_at_mut(offset);
            let (frame, after) = frame.split_at_mut(size.bytes);
            players
                .render(&composition, index, size, frame, now)
                .unwrap();
            assert!(frame == expected, "offset {offset}");
            assert!(before.iter().chain(after.iter()).all(|&b| b == 0xa5));
        }
    }

    #[test]
    fn a_renderer_is_kept_from_the_second_picture_until_the_sticker_rests() {
        let (composition, size) = sticker();
        let mut out = vec![0; size.bytes];
        let (mut players, start) = (Players::default(), Instant::now());
        for held in [1, 2, 2] {
            players
                .render(&composition, 0, size, &mut out, start)
                .unwrap();
            assert_eq!(Arc::strong_count(&composition), held);
        }
        assert!(players.rest(start + STICKER_REST / 2));
        assert_eq!(Arc::strong_count(&composition), 2);
        assert!(!players.rest(start + STICKER_REST));
        assert_eq!(Arc::strong_count(&composition), 1);
    }

    #[test]
    fn a_crowd_of_stickers_keeps_a_bounded_number_of_renderers() {
        let crowd: Vec<_> = (0..2 * PLAYERS).map(|_| sticker()).collect();
        let (mut players, start) = (Players::default(), Instant::now());
        let mut kept = |shown: std::ops::Range<usize>, now| {
            for index in 0..3 {
                for (composition, size) in &crowd[shown.clone()] {
                    let mut out = vec![0; size.bytes];
                    players
                        .render(composition, index, *size, &mut out, now)
                        .unwrap();
                }
            }
            let held =
                |(composition, _): &(Arc<Composition>, _)| Arc::strong_count(composition) == 2;
            (0..crowd.len())
                .filter(|&at| held(&crowd[at]))
                .collect::<Vec<_>>()
        };
        assert_eq!(
            kept(0..2 * PLAYERS, start),
            (0..PLAYERS).collect::<Vec<_>>()
        );
        let later = PLAYERS..2 * PLAYERS;
        assert_eq!(
            kept(later.clone(), start + STICKER_REST),
            later.collect::<Vec<_>>()
        );
    }
}
