use super::{Presenter, Sink, Style, Tree, find, is_root, send_style};
use loom_runtime::{hashing::Map, page::Snapshot};
use std::sync::Mutex;

const FIXED: usize = 24;

pub(super) struct Plan {
    scroll: u32,
    parent: u64,
    parent_at: usize,
    fixed: Vec<(u64, usize)>,
    range: [f64; 2],
    is_used: bool,
}

impl Plan {
    pub(super) fn moved(&self, id: u64) -> bool {
        self.is_used && (self.parent == id || self.fixed.iter().any(|&(fixed, _)| fixed == id))
    }
}

fn plan(tree: &Tree, s: &Snapshot<'_, '_>, scroll: u32, inside: &mut Map<u64, bool>) -> Option<Plan> {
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
        .enumerate()
        .filter(|(_, (id, node))| !inside[id] && node.children.iter().any(|child| inside.get(child) == Some(&true)));
    let (parent_at, (parent, node)) = holders.next()?;
    if holders.next().is_some() || !node.style.slides_inside() {
        return None;
    }
    let fixed_ids: Vec<u64> = node.children.iter().copied().filter(|child| inside.get(child) != Some(&true)).collect();
    if fixed_ids.len() > FIXED {
        return None;
    }
    let mut fixed = Vec::with_capacity(fixed_ids.len());
    if !fixed_ids.is_empty() {
        for (at, (id, node)) in tree.nodes.iter().enumerate() {
            if fixed_ids.contains(id) {
                if matches!(node.style.kind, 24 | 25) {
                    return None;
                }
                fixed.push((*id, at));
            }
        }
    }
    Some(Plan { scroll, parent: *parent, parent_at, fixed, range, is_used: false })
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
    let empty = Style::default();
    send_style(sink, ctx, 1, 0, &empty);
    let inner = if let Some((id, node)) = state.previous.nodes.get_mut(plan.parent_at) {
        let old = node.style.inner;
        node.style.inner[1] += distance;
        let inner = node.style.inner;
        send_style(sink, ctx, if is_root(*id) { 9 } else { 8 }, *id, &node.style);
        node.style.inner = old;
        inner
    } else {
        [0.; 2]
    };
    for &(_, at) in &plan.fixed {
        if let Some((id, node)) = state.previous.nodes.get_mut(at) {
            let old = node.style.shift;
            node.style.shift = inner;
            send_style(sink, ctx, 8, *id, &node.style);
            node.style.shift = old;
        }
    }
    send_style(sink, ctx, 5, 0, &empty);
    Some(true)
}
