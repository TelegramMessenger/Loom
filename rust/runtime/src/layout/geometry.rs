use super::page::{Bound, PageLayout};
use super::tree::{Kind, NIL};
use super::window::leading_offset;
use crate::identity::InstanceId;
use crate::model::{SlotId, Value};
use crate::session::{EvaluatedProperty, Event, Input, Kept, Session};
use crate::values::{Error, Result};
use std::ops::Range;

const SCROLL_BINDING: u16 = 228;
const GEOMETRY_BINDING: u16 = 229;
const ON_CHANGE: u16 = 36;
const FIELDS: usize = 10;
const SCROLL_NAMES: [&str; FIELDS] = [
    "contentHeight",
    "contentWidth",
    "fromBottom",
    "fromTrailing",
    "height",
    "rootX",
    "rootY",
    "width",
    "x",
    "y",
];
const PLAIN: [usize; 4] = [4, 5, 6, 7];

pub(super) struct Target {
    identity: InstanceId,
    element: u32,
    scroll: Option<SlotId>,
    geometry: Option<SlotId>,
    published: Option<[f64; FIELDS]>,
    previous: Option<[f64; FIELDS]>,
}

pub(super) struct Report {
    element: u32,
    offset: Option<(SlotId, f64)>,
    geometry: Option<(SlotId, [f64; FIELDS])>,
    bound_position: Option<f64>,
}

fn holds(session: &Session<'_>, slot: SlotId, v: f64) -> bool {
    match (session.state().get(slot.0 as usize), number(v)) {
        (Some(Value::Int(old)), Input::Int(new)) => *old == new,
        (Some(Value::Double(old)), Input::Double(new)) => *old == new,
        _ => false,
    }
}

fn number(v: f64) -> Input<'static> {
    if !v.is_finite() {
        Input::Int(0)
    } else if v == v.round() && v.abs() < 1e15 {
        Input::Int(v as i64)
    } else {
        Input::Double(v)
    }
}

fn fields(values: &[f64; FIELDS], scrolls: bool) -> ([(&'static str, Input<'static>); FIELDS], usize) {
    let mut out = [("", Input::Null); FIELDS];
    if scrolls {
        for at in 0..FIELDS {
            out[at] = (SCROLL_NAMES[at], number(values[at]));
        }
        (out, FIELDS)
    } else {
        for (dst, &at) in PLAIN.iter().enumerate() {
            out[dst] = (SCROLL_NAMES[at], number(values[at]));
        }
        (out, PLAIN.len())
    }
}

fn slots(props: &[EvaluatedProperty]) -> [Option<SlotId>; 2] {
    [SCROLL_BINDING, GEOMETRY_BINDING].map(|key| {
        let prop = props.iter().rev().find(|p| p.key == key)?;
        prop.binding.or(match prop.value {
            Value::Int(slot) => u32::try_from(slot).ok().map(SlotId),
            _ => None,
        })
    })
}

pub(super) fn has_target_bindings(properties: &[crate::model::Property]) -> bool {
    properties
        .iter()
        .any(|p| matches!(p.key, SCROLL_BINDING | GEOMETRY_BINDING))
}

impl PageLayout {
    pub(super) fn follow_targets(
        &mut self,
        session: &Session<'_>,
        fresh: &[Range<usize>],
    ) -> Result<()> {
        if !self.doc_has_targets {
            return Ok(());
        }
        for instance in fresh.iter().flat_map(|range| &session.instances()[range.clone()]) {
            let props = instance.properties.slice(session.properties());
            if slots(props.ok_or(Error::InvalidReference)?) != [None; 2] {
                return self.find_targets(session, &[]);
            }
        }
        if !self.targets.is_empty() {
            let bound = &self.bound;
            self.targets.retain(|target| {
                bound
                    .get(target.element as usize)
                    .is_some_and(|b| b.instance != u32::MAX && b.identity == target.identity)
            });
        }
        Ok(())
    }

    pub(super) fn find_targets(&mut self, session: &Session<'_>, kept: &[Kept]) -> Result<()> {
        if !self.doc_has_targets {
            self.targets.clear();
            return Ok(());
        }
        let mut old = std::mem::take(&mut self.targets);
        let instances = session.instances();
        let (mut next, mut kept) = (0, kept.iter().peekable());
        while let Some(instance) = instances.get(next) {
            let index = next;
            if let Some(rows) = kept.next_if(|rows| rows.start == index) {
                next += rows.count;
                let first = self.targets.len();
                let place = |bound: &[Bound], target: &Target| bound[target.element as usize].instance as usize;
                let bound = &self.bound;
                self.targets.extend(old.extract_if(.., |target| (index..next).contains(&place(bound, target))));
                self.targets[first..].sort_unstable_by_key(|target| place(bound, target));
                continue;
            }
            next += 1;
            let props = instance
                .properties
                .slice(session.properties())
                .ok_or(Error::InvalidReference)?;
            let [scroll, geometry] = slots(props);
            if scroll.is_none() && geometry.is_none() {
                continue;
            }
            let known = old.iter().position(|t| t.identity == instance.identity);
            let (published, previous) = known.map_or((None, None), |at| {
                let target = old.swap_remove(at);
                (target.published, target.previous)
            });
            self.targets.push(Target {
                identity: instance.identity,
                element: self.element(index).ok_or(Error::InvalidReference)?,
                scroll,
                geometry,
                published,
                previous,
            });
        }
        Ok(())
    }

    fn geometry(&self, e: u32) -> [f64; FIELDS] {
        let tree = &self.layout.tree;
        let frame = tree.n(e).frame;
        let (mut x, mut y) = (frame.x, frame.y);
        let mut host = tree.host(e);
        while let Some(h) = host {
            x += tree.n(h).frame.x;
            y += tree.n(h).frame.y;
            host = tree.host(h);
        }
        let (offset, content) = (tree.offset(e), tree.content(e));
        let along = leading_offset(tree, e);
        [
            content.height,
            content.width,
            (tree.max_offset(e) - offset.y).max(0.0),
            (content.width - frame.width - along).max(0.0),
            frame.height,
            x,
            y,
            frame.width,
            along,
            offset.y,
        ]
    }

    fn unseen(&self, e: u32) -> bool {
        (self.layout.tree.n(e).parent == NIL && e != self.root()) || self.is_left_out(e, true)
    }

    pub(super) fn publish(&mut self, session: &mut Session<'_>) -> Result<bool> {
        let mut reports = std::mem::take(&mut self.scratch.reports);
        reports.clear();
        for at in 0..self.targets.len() {
            let e = self.targets[at].element;
            if self.unseen(e) {
                continue;
            }
            let now = self.geometry(e);
            let kind = self.layout.tree.n(e).kind;
            let position = if kind == Kind::HScroll { now[8] } else { now[9] };
            let target = &mut self.targets[at];
            let geometry = target.geometry.filter(|_| {
                if target.published == Some(now) {
                    target.previous = None;
                    return false;
                }
                if target.previous == Some(now) {
                    return false;
                }
                target.previous = target.published.replace(now);
                true
            });
            let offset = target.scroll.filter(|&slot| !holds(session, slot, position)).map(|slot| (slot, position));
            if offset.is_none() && geometry.is_none() {
                continue;
            }
            reports.push(Report {
                element: e,
                offset,
                geometry: geometry.map(|slot| (slot, now)),
                bound_position: target.scroll.map(|_| position),
            });
        }
        let mut changed = false;
        let result = (|| -> Result<()> {
            for report in &reports {
                let before = session.revision();
                if let Some((slot, position)) = report.offset
                    && !holds(session, slot, position)
                {
                    session.step(&[Event::Set(slot, number(position))])?;
                    self.note(session);
                }
                if let Some((slot, values)) = &report.geometry {
                    let kind = self.layout.tree.n(report.element).kind;
                    let scrolls = matches!(kind, Kind::Scroll | Kind::HScroll);
                    let (record, len) = fields(values, scrolls);
                    session.step(&[Event::Set(*slot, Input::Record(&record[..len]))])?;
                    self.note(session);
                }
                if session.revision() == before {
                    continue;
                }
                changed = true;
                let identity = self.identity(report.element);
                let found = session.instances().iter().position(|i| i.identity == identity);
                let Some(instance) = found else { continue };
                let handles = session.instances()[instance]
                    .properties
                    .slice(session.properties())
                    .is_some_and(|p| p.iter().any(|p| p.key == ON_CHANGE && p.action.is_some()));
                if !handles {
                    continue;
                }
                let record;
                let argument = if let Some(position) = report.bound_position {
                    number(position)
                } else {
                    let (_, values) = report.geometry.as_ref().ok_or(Error::InvalidReference)?;
                    let kind = self.layout.tree.n(report.element).kind;
                    let (items, len) = fields(values, matches!(kind, Kind::Scroll | Kind::HScroll));
                    record = items;
                    Input::Record(&record[..len])
                };
                session.step(&[Event::ActivateWith {
                    instance: instance as u32,
                    property: ON_CHANGE,
                    arguments: &[argument],
                }])?;
            }
            Ok(())
        })();
        reports.clear();
        self.scratch.reports = reports;
        result?;
        Ok(changed)
    }
}
