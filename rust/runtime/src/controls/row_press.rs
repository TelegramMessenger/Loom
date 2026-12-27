use super::{
    Point,
    batch::{Change, Input, Scene, TimedInput},
    hit::HitWalk,
    swipe::{self, Effect, Motion, Press},
};
use crate::{layout::page::PageLayout, model::Frame, session::Session, values::Result};
use loom_motion::{SwipeLayout, SwipeMotion};

fn hit(layout: &SwipeLayout, motion: &SwipeMotion, point: Point) -> Option<usize> {
    let header = layout.header(motion);
    let strip = header.strip;
    let point = Point {
        x: point.x - strip.min_x(),
        y: point.y - strip.min_y(),
    };
    if !(0.0..strip.width()).contains(&point.x) || !(0.0..strip.height()).contains(&point.y) {
        return None;
    }
    swipe::button(layout.direction, layout.buttons.len(), point, |i| {
        let b = layout.button_frame(motion, i, header.distance);
        let f = b.slot;
        (
            Frame {
                x: f.min_x(),
                y: f.min_y(),
                width: f.width(),
                height: f.height(),
            },
            b.opacity,
            b.scale,
        )
    })
}

pub(super) fn route(
    page: &mut PageLayout,
    session: &Session<'_>,
    scene: &Scene<'_>,
    walk: &mut HitWalk,
    input: &TimedInput<'_>,
    reduces: bool,
    changes: &mut Vec<Change>,
) -> Result<(bool, bool)> {
    let (press, point) = match input.event {
        Input::Press { point } | Input::ClickPress { point, .. } => (Press::Down, Some(point)),
        Input::MovePress { point, .. } => (Press::Drag, Some(point)),
        Input::Release {
            point, cancelled, ..
        } => (Press::Up, (!cancelled).then_some(point)),
        Input::CancelPress => (Press::Up, None),
        _ => return Ok((false, false)),
    };
    for i in (0..page.row_flights.len()).rev() {
        let element = page.row_flights[i].element();
        let Some(instance) = page.instance(element) else {
            continue;
        };
        let Some(target) = scene.targets.get(instance as usize) else {
            continue;
        };
        let (row, layout) = page.row_flights[i].controls();
        if !row.attached_to(target.identity) {
            continue;
        }
        if press == Press::Down && !row.run.motion.open_or_opening() {
            continue;
        }
        if press != Press::Down && row.buttons.pressed.is_none() {
            continue;
        }
        let local = point.and_then(|p| walk.local_point(&scene.tree, scene.root, instance, p));
        let inside = local.is_some_and(|p| {
            (0.0..layout.size.width).contains(&p.x) && (0.0..layout.size.height).contains(&p.y)
        });
        let option = local.and_then(|p| hit(layout, &row.run.motion, p));
        let mut close = false;
        let mut deliver = None;
        let previous = row.highlighted;
        let handled = row
            .buttons
            .handle(press, option, inside, |effect| match effect {
                Effect::Highlight(index, on) => row.highlighted = on.then_some(index),
                Effect::Close => close = true,
                Effect::Deliver(index) => deliver = Some(index),
            });
        let now = input.time.max(row.run.time);
        if close {
            row.close(now, !reduces);
        }
        if let Some(index) = deliver
            && let Some(options) = scene.reveal_options(session, instance)?
            && let Some(choice) = options.choose(layout.direction, index)?
            && row.options.get(index).map(|item| item.id.as_str())
                == choice.action_id(session)?.as_deref()
            && let Some(delivery) = row.deliver(index, target.control.busy, true)
        {
            changes.push(Change::RevealOption(choice));
            row.activate(delivery, layout.size.width, now, !reduces);
            row.finish_delivery();
        }
        if handled {
            changes.push(Change::Consumed);
        }
        return Ok((
            handled,
            close || deliver.is_some() || previous != row.highlighted,
        ));
    }
    Ok((false, false))
}
