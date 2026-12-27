use crate::display::Ink;
use crate::layout::box_model::{Insets, Size};
use crate::layout::page::PageLayout;
use crate::layout::style::LayoutStyle;
use crate::layout::tree::{Kind, bit};
use crate::model::Frame;
use super::{Display, Grid, Op, pads};

fn number(op: &Op) -> usize {
    match op {
        Op::Fill { .. } => 0,
        Op::Corners { .. } => 1,
        Op::Stroke { .. } => 2,
        Op::Text { .. } => 3,
        Op::Picture { .. } => 4,
        Op::Vector { .. } => 5,
    }
}

#[test]
fn every_kind_is_moved_to_where_it_would_be_drawn() {
    let mut seen = [false; 6];
    for kind in (0..=u8::MAX).filter_map(Kind::from_code) {
        for (mirrored, corners) in [(false, false), (true, true)] {
            let mut page = PageLayout::default();
            page.pictures = 1;
            page.display(Size::default(), Grid::default(), &mut Display::default());
            let padding = Insets { top: 3.0, leading: 5.0, bottom: 7.0, trailing: 11.0 };
            let e = page.layout.tree.create(kind, LayoutStyle { padding, ..LayoutStyle::default() });
            if mirrored {
                page.layout.tree.m(e).bits |= bit::RTL;
            }
            let ink = page.theme.ink("accent", false);
            let mut paint = crate::display::Paint { radius: 2.0, border: 1.0, vector: 0, corners, ..Default::default() };
            (paint.background, paint.foreground, paint.border_ink) = (ink, ink, ink);
            page.paints.push(paint);
            let drawn = |x: f64, y: f64| {
                let frame = Frame { x, y, width: 90.0, height: 60.0 };
                let mut ops = Vec::new();
                page.draw(e, kind, &paint, frame, Ink::NONE, Grid::default(), &mut ops);
                ops
            };
            let (mut moved, anew) = (drawn(20.0, 30.0), drawn(140.0, 410.0));
            moved.iter_mut().for_each(|op| op.put(140.0, 410.0));
            if pads(kind) {
                page.inset_ops(e, [140.0, 410.0], &mut moved);
            }
            assert_eq!(moved, anew, "{kind:?} leaves its place when its row is kept: see `pads` and `inset_ops`");
            anew.iter().for_each(|op| seen[number(op)] = true);
        }
    }
    assert_eq!(seen, [true; 6], "an operation that no kind draws here");
}
