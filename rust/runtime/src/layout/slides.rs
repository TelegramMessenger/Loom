use super::{
    box_model::Size,
    page::PageLayout,
    tree::{Kind, Tree, bit},
};
use crate::{
    controls::paging::SETTLE_DURATION,
    display::{Display, Grid, Stage},
    identity::InstanceId,
};
use loom_motion::{Curve, REVEAL_DURATION, clamped, slide_curve};

struct Slide {
    target: f64,
    distance: f64,
    start: f64,
    curve: Curve,
}

impl Slide {
    fn position(&self, time: f64, target: f64) -> Option<f64> {
        let elapsed = time - self.start;
        (elapsed >= 0. && elapsed < self.curve.duration)
            .then(|| target + self.distance * (1. - self.curve.progress(elapsed)))
    }
}

#[derive(Default)]
pub struct Slides {
    strips: Vec<(InstanceId, Option<Slide>)>,
}

impl Slides {
    pub fn moving(&self) -> bool {
        self.strips.iter().any(|(_, slide)| slide.is_some())
    }

    pub fn display(
        &mut self,
        page: &mut PageLayout,
        stage: Stage,
        viewport: Size,
        grid: Grid,
        display: &mut Display,
    ) -> bool {
        for (id, slide) in &mut self.strips {
            let Some(e) = page.live(*id) else { continue };
            let tree = &mut page.layout.tree;
            let node = tree.n(e);
            if node.kind != Kind::HScroll || tree.scroll(e).is_none() {
                continue;
            }
            let pager = tree.is_pager(e);
            let rtl = node.has(bit::RTL);
            let width = node.frame.width;
            let state = tree.own_scroll(e);
            let end = (state.content.width - width).max(0.);
            let rest = state.offset.x
                + if rtl {
                    -state.pager_offset
                } else {
                    state.pager_offset
                };
            let from = std::mem::replace(&mut state.reveal_from, f64::NAN);
            if from.is_finite() {
                let distance = clamped(from, end) - state.offset.x;
                *slide = (distance != 0.).then(|| Slide {
                    target: state.offset.x,
                    distance,
                    start: stage.time,
                    curve: slide_curve(if pager {
                        SETTLE_DURATION
                    } else {
                        REVEAL_DURATION
                    }),
                });
            }
            if let Some(active) = slide {
                let target = if pager { rest } else { active.target };
                let position = active
                    .position(stage.time, target)
                    .filter(|_| !stage.reduces_motion);
                state.offset.x = clamped(position.unwrap_or(target), end);
                if pager {
                    state.pager_offset = if rtl {
                        state.offset.x - rest
                    } else {
                        rest - state.offset.x
                    };
                }
                if position.is_none() {
                    *slide = None;
                }
            }
            if pager && state.pager_offset == 0. {
                state.pager_keep = -1;
            }
        }
        let changed = page.display_at(stage, viewport, grid, display);
        if changed {
            let prior = std::mem::take(&mut self.strips);
            let mut active: crate::hashing::Map<_, _> = prior
                .into_iter()
                .filter_map(|(id, slide)| slide.map(|s| (id, s)))
                .collect();
            for layer in &display.layers {
                let e = layer.element;
                if page.layout.tree.n(e).kind == Kind::HScroll {
                    let id = page.identity(e);
                    if let Some(state) = page.layout.tree.scroll(e)
                        && !state.reveal_from.is_nan()
                    {
                        page.layout.tree.own_scroll(e).reveal_from = f64::NAN;
                    }
                    self.strips.push((id, active.remove(&id)));
                }
            }
        }
        changed
    }
}

impl Tree {
    pub(crate) fn attached_slides(&self, e: u32) -> Option<([u32; 2], usize)> {
        if !self.is_pager(e) || !self.n(e).has(bit::LAID) {
            return None;
        }
        let pages = self.n(e).laid;
        let state = self.scroll(e)?;
        let selected = usize::try_from(state.pager_shown).ok()?;
        if selected >= pages.len() {
            return None;
        }
        let keep = state.pager_keep as usize;
        let page = self.id(pages, selected);
        if keep >= pages.len() || keep == selected {
            return Some(([page, page], 1));
        }
        Some((
            [
                self.id(pages, keep.min(selected)),
                self.id(pages, keep.max(selected)),
            ],
            2,
        ))
    }

    pub(crate) fn media_in_range(
        &self,
        e: u32,
        frame: crate::model::Frame,
        clip: crate::model::Frame,
    ) -> bool {
        self.n(e).kind == Kind::Media && {
            let bounds = media_bounds(frame);
            bounds.x <= clip.x + clip.width
                && bounds.x + bounds.width >= clip.x
                && bounds.y <= clip.y + clip.height
                && bounds.y + bounds.height >= clip.y
        }
    }
}

pub(crate) fn media_bounds(frame: crate::model::Frame) -> crate::model::Frame {
    crate::model::Frame {
        x: frame.x - 60.,
        y: frame.y - 60.,
        width: frame.width + 120.,
        height: frame.height + 120.,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_page_jump_does_not_mount_the_intervening_host() {
        let mut tree = Tree::default();
        let mut style = super::super::style::LayoutStyle::default();
        style.set_flag(super::super::style::flag::PAGER, true);
        let pager = tree.create(Kind::HScroll, style);
        let group = tree.create(Kind::ForEach, Default::default());
        let slides = [0; 3].map(|_| tree.create(Kind::Media, Default::default()));
        tree.set_children(group, &slides);
        tree.set_children(pager, &[group]);
        tree.laid(pager);
        let state = tree.own_scroll(pager);
        state.pager_shown = 2;
        state.pager_keep = 0;
        assert_eq!(
            tree.attached_slides(pager),
            Some(([slides[0], slides[2]], 2))
        );
        let edge = crate::model::Frame {
            x: 300.,
            y: 0.,
            width: 300.,
            height: 180.,
        };
        let clip = crate::model::Frame { x: 0., ..edge };
        assert!(tree.media_in_range(slides[2], edge, clip));
        assert!(!tree.media_in_range(slides[2], crate::model::Frame { x: 361., ..edge }, clip));
        tree.own_scroll(pager).pager_keep = -1;
        let (ids, count) = tree.attached_slides(pager).unwrap();
        assert_eq!(&ids[..count], &slides[2..]);
    }

    #[test]
    fn a_hosted_row_is_prepared_within_the_painter_margin() {
        let mut tree = Tree::default();
        let row = tree.create(Kind::Media, Default::default());
        let clip = crate::model::Frame {
            x: 0.,
            y: 44.,
            width: 320.,
            height: 200.,
        };
        assert!(tree.media_in_range(row, crate::model::Frame { y: 304., ..clip }, clip));
        assert!(!tree.media_in_range(row, crate::model::Frame { y: 305., ..clip }, clip));
    }

    #[test]
    fn page_travel_tracks_its_rest_until_landing() {
        let slide = Slide {
            start: 0.,
            target: 600.,
            distance: -300.,
            curve: slide_curve(SETTLE_DURATION),
        };
        assert_eq!(slide.position(0., 600.), Some(300.));
        let halfway = slide.position(0.2, 600.).unwrap();
        assert!(halfway > 300. && halfway < 600.);
        assert_eq!(slide.position(0.2, 620.), Some(halfway + 20.));
        assert_eq!(slide.position(SETTLE_DURATION, 600.), None);
    }
}
