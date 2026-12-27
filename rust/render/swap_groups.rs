use super::super::{Frame as Recorded, Shape};
use super::{
    Batch, Error, Item,
    exit_groups::{adjust_opacity, copy_shape},
    layer, soft, stage,
};
use gpui::{Bounds, Pixels, Point, px};
use loom_render::drawing::{Swap, SwapMove, SwapPose};
use std::{collections::HashMap, ops::Range, rc::Rc};

#[derive(Clone)]
struct Picture {
    record: Rc<Recorded>,
    items: Range<usize>,
    origin: [f64; 2],
}

struct Kept {
    turn: u32,
    now: Picture,
    old: Option<Picture>,
}

#[derive(Default)]
pub(super) struct Groups {
    kept: HashMap<u64, Kept>,
}

pub(super) struct Drawn {
    id: u64,
    turn: u32,
    origin: [f64; 2],
    now: Side,
    old: Option<Picture>,
}

enum Side {
    Items(Range<usize>),
    Copied(Rc<Recorded>),
}

fn count() -> usize {
    stage(|s| s.frame.items.len())
}

fn rewind(start: usize) {
    stage(|s| {
        s.frame.items.truncate(start);
        s.layers.forget(start);
    });
}

fn copied(items: Range<usize>) -> Option<Rc<Recorded>> {
    stage(|s| {
        let mut record = Recorded::default();
        for item in s.frame.items.get(items)? {
            let shape = copy_shape(&item.shape, &s.frame, &mut record, 0, Point::default()).ok()?;
            record.items.push(Item {
                clip: item.clip,
                shape,
                curve: item.curve,
            });
        }
        Some(Rc::new(record))
    })
}

impl Groups {
    fn old(&self, swap: &Swap) -> Option<&Picture> {
        let kept = self.kept.get(&swap.id)?;
        if kept.turn == swap.turn {
            kept.old.as_ref()
        } else {
            Some(&kept.now)
        }
    }

    pub(super) fn commit(&mut self, frame: Option<Rc<Recorded>>, drawn: Vec<Drawn>) {
        self.kept.clear();
        for swap in drawn {
            let now = match swap.now {
                Side::Copied(record) => Picture {
                    items: 0..record.items.len(),
                    record,
                    origin: swap.origin,
                },
                Side::Items(items) => {
                    let Some(record) = frame.clone() else {
                        continue;
                    };
                    Picture {
                        record,
                        items,
                        origin: swap.origin,
                    }
                }
            };
            self.kept.insert(
                swap.id,
                Kept {
                    turn: swap.turn,
                    now,
                    old: swap.old,
                },
            );
        }
    }

    pub(super) fn texts(&self) -> impl Iterator<Item = u32> {
        self.kept
            .values()
            .flat_map(|kept| [Some(&kept.now), kept.old.as_ref()])
            .flatten()
            .filter_map(|picture| picture.record.items.get(picture.items.clone()))
            .flatten()
            .filter_map(|item| match item.shape {
                Shape::Text(handle, ..) => Some(handle),
                _ => None,
            })
    }
}

impl Picture {
    fn replay(
        &self,
        batch: &mut Batch<'_>,
        origin: [f64; 2],
        shift: [f64; 2],
        alpha: f64,
    ) -> Result<(), Error> {
        let items = self.record.items.get(self.items.clone()).ok_or(Error::Index)?;
        batch.spend(items.len())?;
        let by = [0, 1].map(|axis| (origin[axis] - self.origin[axis] + shift[axis]) as f32);
        let by = Point {
            x: px(by[0]),
            y: px(by[1]),
        };
        let start = count();
        let whole = stage(|s| {
            let Some(outer) = s.visible_clip(None) else {
                return true;
            };
            for item in items {
                let Ok(mut shape) = copy_shape(&item.shape, &self.record, &mut s.frame, 0, by)
                else {
                    return false;
                };
                if alpha < 1. && !adjust_opacity(&mut shape, alpha as f32) {
                    return false;
                }
                let clip = (item.clip + by).intersect(&outer);
                if !clip.is_empty() {
                    s.frame.items.push(Item {
                        clip,
                        shape,
                        curve: item.curve,
                    });
                }
            }
            true
        });
        if whole {
            return Ok(());
        }
        rewind(start);
        if by == Point::default() && alpha >= 1. || !soft::loom_turn_begin() {
            return Err(Error::Effect);
        }
        self.replay(batch, self.origin, [0.; 2], 1.)?;
        soft::loom_turn_end(1., 0., 0., 1., by.x.into(), by.y.into(), alpha as f32)
            .then_some(())
            .ok_or(Error::Effect)
    }
}

fn faded(
    batch: &mut Batch<'_>,
    pose: SwapPose,
    mut draw: impl FnMut(&mut Batch<'_>, [f64; 2], f64) -> Result<(), Error>,
) -> Result<(), Error> {
    if pose.opacity <= 0. {
        return Ok(());
    }
    if pose.opacity < 1. && layer::loom_fade_begin() {
        let start = count();
        draw(batch, pose.offset, 1.)?;
        if layer::loom_fade_end(pose.opacity as f32) {
            return Ok(());
        }
        rewind(start);
    }
    draw(batch, pose.offset, pose.opacity)
}

pub(super) fn draw(
    batch: &mut Batch<'_>,
    swap: &Swap,
    origin: [f64; 2],
    turn: impl Fn([f64; 2]) -> [f64; 2],
    mut body: impl FnMut(&mut Batch<'_>, [f64; 2], f64) -> Result<(), Error>,
) -> Result<(), Error> {
    let old = swap
        .motion
        .and_then(|_| batch.former.and_then(|groups| groups.old(swap)).cloned());
    let start = count();
    let keep = |now: Side, old: Option<Picture>, batch: &mut Batch<'_>| {
        batch.swapped.push(Drawn {
            id: swap.id,
            turn: swap.turn,
            origin,
            now,
            old,
        })
    };
    let (Some(motion), Some(old)) = (swap.motion, old) else {
        body(batch, [0.; 2], 1.)?;
        let items = start.min(count())..count();
        if !stage(|s| s.is_layered()) {
            keep(Side::Items(items), None, batch);
        } else if let Some(now) = copied(items) {
            keep(Side::Copied(now), None, batch);
        }
        return Ok(());
    };
    let inner = batch.swapped.len();
    body(batch, [0.; 2], 1.)?;
    let Some(now) = copied(start.min(count())..count()) else {
        return Ok(());
    };
    let progress = motion.progress;
    let result = (|| {
        rewind(start);
        if progress <= 0. {
            return old.replay(batch, origin, [0.; 2], 1.);
        }
        let poses = motion.movement.poses(progress, swap.size);
        if motion.movement == SwapMove::Fade && layer::loom_fade_begin() {
            old.replay(batch, origin, [0.; 2], 1.)?;
            if layer::loom_fade_begin() {
                body(batch, [0.; 2], 1.)?;
                if layer::loom_cross_end(progress as f32) {
                    return Ok(());
                }
            } else {
                layer::loom_fade_end(0.);
            }
            rewind(start);
        }
        let new_first = matches!(motion.movement, SwapMove::Push(_));
        for side in if new_first { [1, 0] } else { [0, 1] } {
            faded(batch, poses[side], |batch, offset, alpha| {
                if side == 1 {
                    body(batch, offset, alpha)
                } else {
                    old.replay(batch, origin, turn(offset), alpha)
                }
            })?;
        }
        Ok(())
    })();
    if result.is_err() {
        rewind(start);
        body(batch, [0.; 2], 1.)?;
    }
    batch.swapped.truncate(inner);
    keep(Side::Copied(now), result.is_ok().then_some(old), batch);
    Ok(())
}
