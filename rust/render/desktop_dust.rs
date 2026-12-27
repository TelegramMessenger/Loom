use super::{Batch, BoxShape, Error, Frame, LoomSpeck, Quad, flush_specks, placement, rect, solids, stage};
use loom_render::{
    geometry::{Affine, Edges},
    runtime::{Display, Rgba, Speck, packed},
};
use std::{cell::RefCell, collections::VecDeque};

const SIDE: f64 = 10. / 9.;
const MAX_SPECKS: usize = 6001;
const MAX_STREAMS: usize = 32;
const MAX_TOTAL_SEEDS: usize = 16_384;

struct Random(u64);

impl Random {
    fn new(stream: u64, number: i64) -> Self {
        Self(
            stream.wrapping_mul(0x9e37_79b9_7f4a_7c15)
                ^ (number as u64).wrapping_mul(0xd1b5_4a32_d192_ed03),
        )
    }

    fn unit(&mut self) -> f64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        ((z ^ (z >> 31)) >> 11) as f64 / 9007199254740992.
    }
}

#[derive(Clone, Copy)]
struct Seed {
    u0: f64,
    u1: f64,
    vel: f64,
    base_alpha: f64,
    sin: f64,
    cos: f64,
}

impl Seed {
    #[inline]
    fn new(stream: u64, number: i64) -> Self {
        let mut random = Random::new(stream, number);
        let u0 = random.unit();
        let u1 = random.unit();
        let angle = random.unit() * std::f64::consts::TAU;
        let vel = (random.unit() * 2. - 1.) * 10.;
        let base_alpha = random.unit() + 0.5;
        Self {
            u0,
            u1,
            vel,
            base_alpha,
            sin: angle,
            cos: f64::NAN,
        }
    }

    #[inline]
    fn unit_vector(&mut self) -> (f64, f64) {
        if self.cos.is_nan() {
            let (sin, cos) = self.sin.sin_cos();
            self.sin = sin;
            self.cos = cos;
        }
        (self.sin, self.cos)
    }
}

#[derive(Default)]
struct StreamRing {
    start: i64,
    seeds: VecDeque<Seed>,
}

#[derive(Default)]
struct SeedCache {
    streams: Vec<StreamRing>,
    total: usize,
}

impl SeedCache {
    fn clear_others(&mut self, keep: usize) {
        for (index, ring) in self.streams.iter_mut().enumerate() {
            if index != keep && !ring.seeds.is_empty() {
                self.total -= ring.seeds.len();
                ring.seeds.clear();
            }
        }
    }

    fn prepare(&mut self, stream: u64, from: i64, last: i64) -> (&mut VecDeque<Seed>, usize, usize) {
        let index = (stream - 1) as usize;
        if self.streams.len() <= index {
            self.streams.resize_with(index + 1, StreamRing::default);
        }
        let needed = (last - from + 1) as usize;
        let ring = &self.streams[index];
        let extra = if ring.seeds.is_empty() {
            needed
        } else {
            let ring_end = ring.start.saturating_add(ring.seeds.len() as i64);
            if last < ring.start.saturating_sub(1) || from > ring_end {
                needed.saturating_sub(ring.seeds.len())
            } else {
                let front = ring.start.saturating_sub(from).max(0) as usize;
                let back = (last + 1).saturating_sub(ring_end).max(0) as usize;
                (ring.seeds.len() + front + back)
                    .min(MAX_SPECKS)
                    .saturating_sub(ring.seeds.len())
            }
        };
        if self.total + extra > MAX_TOTAL_SEEDS {
            self.clear_others(index);
        }
        let ring = &mut self.streams[index];
        if ring.seeds.is_empty() {
            ring.start = from;
            ring.seeds.reserve(needed);
            for number in from..=last {
                ring.seeds.push_back(Seed::new(stream, number));
            }
            self.total += needed;
            return (&mut ring.seeds, 0, needed);
        }
        let ring_end = ring.start.saturating_add(ring.seeds.len() as i64);
        if last < ring.start.saturating_sub(1) || from > ring_end {
            self.total -= ring.seeds.len();
            ring.seeds.clear();
            ring.start = from;
            ring.seeds.reserve(needed);
            for number in from..=last {
                ring.seeds.push_back(Seed::new(stream, number));
            }
            self.total += needed;
            return (&mut ring.seeds, 0, needed);
        }
        if from < ring.start {
            let prepend = (ring.start - from) as usize;
            if ring.seeds.len() + prepend > MAX_SPECKS {
                let drop = ring.seeds.len() + prepend - MAX_SPECKS;
                let keep = ring.seeds.len().saturating_sub(drop);
                self.total -= ring.seeds.len() - keep;
                ring.seeds.truncate(keep);
            }
            for number in (from..ring.start).rev() {
                ring.seeds.push_front(Seed::new(stream, number));
            }
            self.total += prepend;
            ring.start = from;
        }
        let ring_end = ring.start + ring.seeds.len() as i64;
        if last >= ring_end {
            let append = (last - ring_end + 1) as usize;
            if ring.seeds.len() + append > MAX_SPECKS {
                let drop = ring.seeds.len() + append - MAX_SPECKS;
                ring.seeds.drain(..drop);
                self.total -= drop;
                ring.start += drop as i64;
            }
            for number in ring_end..=last {
                ring.seeds.push_back(Seed::new(stream, number));
            }
            self.total += append;
        }
        let offset = (from - ring.start) as usize;
        (&mut ring.seeds, offset, needed)
    }
}

thread_local! {
    static SEEDS: RefCell<SeedCache> = RefCell::new(SeedCache::default());
}

#[inline]
fn twinkle(age: f64) -> f64 {
    if age < 0.25 {
        0.
    } else if age < 0.5 {
        (age - 0.25) * 4.
    } else {
        1. - (age - 0.5) * 4.
    }
}

#[inline]
fn area(word: Frame) -> f64 {
    (word.width - 4.) * (word.height - 4.)
}

#[inline]
fn eval_seed(
    seed: &mut Seed,
    word: Frame,
    span_w: f64,
    span_h: f64,
    word_right: f64,
    word_bottom: f64,
    age: f64,
) -> Option<(f64, f64, f64)> {
    let alpha = (seed.base_alpha + twinkle(age)).min(1.);
    if alpha <= 0. {
        return None;
    }
    let left = word.x + 2. + seed.u0 * span_w;
    let top = word.y + 2. + seed.u1 * span_h;
    let travel = seed.vel * age;
    let (sin, cos) = seed.unit_vector();
    let x = left + cos * travel - SIDE / 2.;
    let y = top + sin * travel - SIDE / 2.;
    if x >= word.x && y >= word.y && x + SIDE <= word_right && y + SIDE <= word_bottom {
        Some((x, y, alpha))
    } else {
        None
    }
}

fn specks(
    word: Frame,
    stream: u64,
    rate: f64,
    time: f64,
    mut draw: impl FnMut(f64, f64, f64) -> Result<(), Error>,
) -> Result<(), Error> {
    let births = area(word) * rate;
    let last = (time * births).floor() as i64;
    let first = ((time - 1.) * births).floor() as i64;
    if first >= last {
        return Ok(());
    }
    if last.saturating_sub(first) > MAX_SPECKS as i64 {
        return Err(Error::Limit);
    }
    let from = first + 1;
    let span_w = word.width - 4.;
    let span_h = word.height - 4.;
    let word_right = word.x + word.width;
    let word_bottom = word.y + word.height;
    if stream >= 1 && stream <= MAX_STREAMS as u64 {
        return SEEDS.with_borrow_mut(|cache| {
            let (seeds, offset, count) = cache.prepare(stream, from, last);
            for (i, seed) in seeds.range_mut(offset..offset + count).enumerate() {
                let number = from + i as i64;
                let age = time - number as f64 / births;
                if let Some((x, y, alpha)) =
                    eval_seed(seed, word, span_w, span_h, word_right, word_bottom, age)
                {
                    draw(x, y, alpha)?;
                }
            }
            Ok(())
        });
    }
    for number in from..=last {
        let mut seed = Seed::new(stream, number);
        let age = time - number as f64 / births;
        if let Some((x, y, alpha)) =
            eval_seed(&mut seed, word, span_w, span_h, word_right, word_bottom, age)
        {
            draw(x, y, alpha)?;
        }
    }
    Ok(())
}

fn avoids_corners(batch: &Batch<'_>, area: Frame, scale: f64) -> bool {
    if batch.depth == 0 {
        return true;
    }
    let edges = Edges::frame(area).device(scale, false);
    let padded = Edges {
        left: edges.left - 1.,
        top: edges.top - 1.,
        right: edges.right + 1.,
        bottom: edges.bottom + 1.,
    };
    batch.clips[..batch.depth].iter().all(|clip| {
        let shared = padded.intersect(clip.rect);
        !shared.positive() || !clip.reaches(shared)
    })
}

pub(super) fn paint(
    batch: &mut Batch<'_>,
    display: &Display,
    words: &[Frame],
    transform: Affine,
    color: Rgba,
    opacity: f64,
) -> Result<(), Error> {
    if words.is_empty() {
        return Ok(());
    }
    let (size, _) = display.surface().ok_or(Error::Surface)?;
    let time = if crate::desktop::window::loom_host_active() {
        display
            .drawing()
            .and_then(|scene| scene.frame_time())
            .unwrap_or(0.)
    } else {
        0.
    };
    let is_identity = transform == Affine::IDENTITY;
    let visible = words.iter().copied().filter(|word| {
        let rect = if is_identity { *word } else { transform.bounds(*word) };
        word.width > 4.
            && word.height > 4.
            && rect.x < size.width
            && rect.y < size.height
            && rect.x + rect.width > 0.
            && rect.y + rect.height > 0.
    });
    let total: f64 = visible.clone().map(area).sum();
    let rate = (6000. / total.max(1.)).min(0.35);
    let straight = is_identity
        || (transform.b == 0.
            && transform.c == 0.
            && transform.a > 0.
            && transform.d > 0.);
    let (scale, visible_clip) = stage(|s| (f64::from(s.scale), s.visible_clip(None)));
    let mut dots = if straight && visible_clip.is_some() {
        let mut pooled = stage(|s| s.take_specks());
        if pooled.capacity() == 0 {
            pooled.reserve(((total * rate * 0.75) as usize).min(MAX_SPECKS));
        }
        pooled
    } else {
        Vec::new()
    };
    let rgb = u32::from_be_bytes([color[0], color[1], color[2], 0.].map(|v| (v * 255.).round() as u8));
    let color_a = color[3];
    let result = (|| {
        for (index, word) in visible.enumerate() {
            let word_bounds = if is_identity { word } else { transform.bounds(word) };
            let fast = straight && avoids_corners(batch, word_bounds, scale);
            if !fast {
                flush_specks(&mut dots);
            }
            if fast {
                let Some(area) = visible_clip else {
                    let mut count = 0usize;
                    specks(word, index as u64 + 1, rate, time, |_, _, _| {
                        count += 1;
                        Ok(())
                    })?;
                    batch.spend(count)?;
                    continue;
                };
                let [wx, wy, ww, wh] = placement(word_bounds);
                let inside_clip = wx > f32::from(area.left()) + 1.
                    && wx + ww < f32::from(area.right()) - 1.
                    && wy > f32::from(area.top()) + 1.
                    && wy + wh < f32::from(area.bottom()) - 1.;
                let births = (word.width - 4.) * (word.height - 4.) * rate;
                let max_count = ((time * births).floor() as i64)
                    .saturating_sub(((time - 1.) * births).floor() as i64)
                    .max(0) as usize;
                let checked = batch.remaining >= max_count;
                let mut emitted = 0usize;
                specks(word, index as u64 + 1, rate, time, |x, y, alpha| {
                    if checked {
                        emitted += 1;
                    } else {
                        batch.spend(1)?;
                    }
                    let ink = rgb | u32::from((color_a * (alpha * opacity) * 255.).round() as u8);
                    let (px, py, pw, ph) = if is_identity {
                        (
                            x as f32,
                            y as f32,
                            ((x + SIDE) - x) as f32,
                            ((y + SIDE) - y) as f32,
                        )
                    } else {
                        let lx = transform.a * x + transform.tx;
                        let ty = transform.d * y + transform.ty;
                        let rx = transform.a * (x + SIDE) + transform.tx;
                        let by = transform.d * (y + SIDE) + transform.ty;
                        (lx as f32, ty as f32, (rx - lx) as f32, (by - ty) as f32)
                    };
                    if inside_clip || rect(px, py, pw, ph).intersects(&area) {
                        dots.push(LoomSpeck {
                            x: px,
                            y: py,
                            w: pw,
                            h: ph,
                            color: ink,
                        });
                    }
                    Ok(())
                })?;
                if checked {
                    batch.remaining -= emitted;
                }
            } else {
                specks(word, index as u64 + 1, rate, time, |x, y, alpha| {
                    batch.spend(1)?;
                    let ink = rgb | u32::from((color_a * (alpha * opacity) * 255.).round() as u8);
                    batch.exact_quad(
                        Quad {
                            shape: BoxShape {
                                frame: Frame {
                                    x,
                                    y,
                                    width: SIDE,
                                    height: SIDE,
                                },
                                ..Default::default()
                            },
                            color: ink,
                            ..Default::default()
                        },
                        transform,
                        1.,
                    )
                })?;
            }
        }
        flush_specks(&mut dots);
        Ok(())
    })();
    stage(|s| s.return_specks(dots));
    result
}

pub(super) fn media(
    batch: &mut Batch<'_>,
    specks: &[Speck],
    transform: Affine,
    opacity: f64,
) -> Result<(), Error> {
    let straight = transform.b == 0.
        && transform.c == 0.
        && transform.a > 0.
        && transform.d > 0.;
    batch.spend(specks.len())?;
    let parts = specks.iter().map(|speck| {
        let frame = Frame { x: speck.x, y: speck.y, width: speck.side, height: speck.side };
        (frame, packed([1.; 4], speck.alpha * opacity))
    });
    if straight && batch.depth == 0 {
        let mut dots = parts.map(|(frame, ink)| (transform.bounds(frame), ink)).peekable();
        if dots.peek().is_some() {
            solids(None, dots);
        }
        return Ok(());
    }
    if straight {
        let (scale, visible_clip) = stage(|s| (f64::from(s.scale), s.visible_clip(None)));
        let mut dots = if visible_clip.is_some() {
            stage(|s| s.take_specks())
        } else {
            Vec::new()
        };
        let result = (|| {
            for (frame, color) in parts {
                let area = transform.bounds(frame);
                if avoids_corners(batch, area, scale) {
                    if let Some(clip) = visible_clip {
                        let [x, y, w, h] = placement(area);
                        if rect(x, y, w, h).intersects(&clip) {
                            dots.push(LoomSpeck { x, y, w, h, color });
                        }
                    }
                } else {
                    flush_specks(&mut dots);
                    let quad = Quad { shape: BoxShape { frame, ..Default::default() }, color, ..Default::default() };
                    batch.exact_quad(quad, transform, 1.)?;
                }
            }
            flush_specks(&mut dots);
            Ok(())
        })();
        stage(|s| s.return_specks(dots));
        return result;
    }
    parts.into_iter().try_for_each(|(frame, color)| {
        let quad = Quad { shape: BoxShape { frame, ..Default::default() }, color, ..Default::default() };
        batch.exact_quad(quad, transform, 1.)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference(word: Frame, stream: u64, rate: f64, time: f64) -> Vec<(u64, u64, u64)> {
        let births = area(word) * rate;
        let last = (time * births).floor() as i64;
        let first = ((time - 1.) * births).floor() as i64;
        let mut out = Vec::new();
        for number in first + 1..=last {
            let mut random = Random::new(stream, number);
            let age = time - number as f64 / births;
            let left = word.x + 2. + random.unit() * (word.width - 4.);
            let top = word.y + 2. + random.unit() * (word.height - 4.);
            let angle = random.unit() * std::f64::consts::TAU;
            let travel = (random.unit() * 2. - 1.) * 10. * age;
            let alpha = (random.unit() + 0.5 + twinkle(age)).min(1.);
            if alpha <= 0. {
                continue;
            }
            let (sin, cos) = angle.sin_cos();
            let x = left + cos * travel - SIDE / 2.;
            let y = top + sin * travel - SIDE / 2.;
            if x >= word.x
                && y >= word.y
                && x + SIDE <= word.x + word.width
                && y + SIDE <= word.y + word.height
            {
                out.push((x.to_bits(), y.to_bits(), alpha.to_bits()));
            }
        }
        out
    }

    #[test]
    fn rolling_seed_cache_matches_reference_across_sliding_and_jumps() {
        let narrow = Frame { x: 12., y: 20., width: 44., height: 18. };
        let wide = Frame { x: 12., y: 20., width: 220., height: 22. };
        for (stream, word, time) in [
            (1, narrow, 0.0),
            (1, wide, 0.0),
            (1, wide, 1.0 / 60.0),
            (1, wide, 2.0 / 60.0),
            (1, narrow, 2.0 / 60.0),
            (1, wide, 15.7),
            (1, wide, 15.7 + 1.0 / 60.0),
            (2, wide, 0.0),
            (MAX_STREAMS as u64 + 5, wide, 0.5),
        ] {
            let mut got = Vec::new();
            specks(word, stream, 0.35, time, |x, y, a| {
                got.push((x.to_bits(), y.to_bits(), a.to_bits()));
                Ok(())
            })
            .unwrap();
            assert_eq!(got, reference(word, stream, 0.35, time));
        }
    }
}
