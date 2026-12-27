use super::{Presenter, Sink, Tree, find, is_root, send};
use loom_runtime::page::Snapshot;
use std::{collections::HashMap, sync::Mutex};

const FIXED: usize = 24;

pub(super) struct Plan {
    scroll: u32,
    parent: u64,
    fixed: Vec<u64>,
    range: [f64; 2],
    is_used: bool,
}

impl Plan {
    pub(super) fn moved(&self, id: u64) -> bool {
        self.is_used && (self.parent == id || self.fixed.contains(&id))
    }
}

fn plan(tree: &Tree, s: &Snapshot<'_, '_>, scroll: u32, inside: &mut HashMap<u64, bool>) -> Option<Plan> {
    let element = s.layout.element(scroll as usize)?;
    let (pinned, range) = s.layout.slides_freely(s.session, element, s.display.surface()?.0)?;
    inside.extend(tree
        .nodes
        .iter()
        .map(|(id, node)| {
            let own = (!is_root(*id)).then(|| s.layout.element(node.instance as usize)).flatten();
            (*id, own.is_some_and(|e| {
                s.layout.is_inside(e, element) && !pinned.iter().any(|&view| e == view || s.layout.is_inside(e, view))
            }))
        }));
    let mut holders = tree
        .nodes
        .iter()
        .filter(|(id, node)| !inside[id] && node.children.iter().any(|child| inside.get(child) == Some(&true)));
    let (parent, node) = holders.next()?;
    if holders.next().is_some() || !node.style.slides_inside() {
        return None;
    }
    let fixed: Vec<u64> = node.children.iter().copied().filter(|child| inside.get(child) != Some(&true)).collect();
    if fixed.len() > FIXED || tree.nodes.iter().any(|(id, node)| fixed.contains(id) && matches!(node.style.kind, 24 | 25)) {
        return None;
    }
    Some(Plan { scroll, parent: *parent, fixed, range, is_used: false })
}

pub(crate) fn slide(handle: u64, page: u64, scroll: u32, distance: f64, scale: f64, ctx: usize, sink: Sink) -> Option<bool> {
    let state = find::<Mutex<Presenter>>(handle)?;
    let mut state = state.try_lock().ok()?;
    let state = &mut *state;
    let stamp = state.stamp?;
    if !distance.is_finite() || ((distance * scale).round() - distance * scale).abs() > 1e-3 {
        return Some(false);
    }
    if state.slide.as_ref().is_none_or(|plan| plan.scroll != scroll) {
        if state.slide.as_ref().is_some_and(|plan| plan.is_used) {
            return Some(false);
        }
        let previous = &state.previous;
        state.slide = crate::with_page_snapshot(page, |s| {
            ((s.session_id, s.revision) == (stamp.0, stamp.1)).then(|| plan(previous, &s, scroll, &mut state.inside)).flatten()
        })?;
        super::recycle(&mut state.inside);
    }
    let Some(plan) = &mut state.slide else { return Some(false) };
    if distance < plan.range[0] || distance > plan.range[1] {
        return Some(false);
    }
    plan.is_used = true;
    let empty = super::Node::default();
    send(sink, ctx, 1, 0, &empty);
    let mut inner = [0.; 2];
    for (id, node) in &state.previous.nodes {
        if *id == plan.parent {
            let mut moved = super::Node { style: node.style.clone(), ..super::Node::default() };
            moved.style.inner[1] += distance;
            inner = moved.style.inner;
            send(sink, ctx, if is_root(*id) { 9 } else { 8 }, *id, &moved);
        }
    }
    for (id, node) in state.previous.nodes.iter().filter(|(id, _)| plan.fixed.contains(id)) {
        let mut moved = super::Node { style: node.style.clone(), ..super::Node::default() };
        moved.style.shift = inner;
        send(sink, ctx, 8, *id, &moved);
    }
    send(sink, ctx, 5, 0, &empty);
    Some(true)
}
