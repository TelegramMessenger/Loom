use super::{LivePage, PageHandle, Surface, find, frame::Writer, input::number};
use loom_motion::TimingCurve;
use loom_runtime::{identity::InstanceId, page::row_pins::{Follow, RowPins, Transition}, session::Input};
use std::collections::HashMap;

#[derive(Default)]
pub(super) struct Pins {
    pins: RowPins,
    sent: HashMap<InstanceId, (u32, f64, bool, f64)>,
}

impl Pins {
    pub(super) fn schedule(&self) -> (bool, f64) { self.pins.schedule() }

    fn write(&mut self, page: &loom_runtime::page::Page<'_>, scroll_changed: bool, w: &mut Writer) -> Option<()> {
        let plan = page.pin_scroll()?;
        let items = page.session().instances();
        let reset = self.sent.len() != plan.local.len() || self.pins.layers.iter().any(|&(at, id)| {
            self.sent.get(&id).is_none_or(|old| old.0 != at)
        });
        if reset { self.sent.clear(); }
        w.floats(&[plan.offset])?;
        let due = self.schedule().1;
        w.byte(u8::from(reset) | u8::from(self.pins.departing) << 1 | u8::from(due.is_finite()) << 2
            | u8::from(scroll_changed) << 3 | u8::from(self.pins.pending_release()) << 4)?;
        if scroll_changed { w.u32(self.pins.scroll.unwrap_or(u32::MAX))?; }
        if due.is_finite() { w.floats(&[due])?; }
        let size = w.0.len();
        w.u32(0)?;
        let mut count = 0_u32;
        for &(at, id) in &self.pins.layers {
            let Some(&shift) = plan.local.get(&id) else { continue };
            let fixed = plan.fixed.contains(&id);
            let motion = self.pins.motions.get(&id);
            let residual = motion.map_or(0., |m| m.residual);
            let layer = (at, shift, fixed, residual);
            if motion.is_none() && self.sent.get(&id) == Some(&layer) { continue }
            self.sent.insert(id, layer);
            w.u64(id.0)?;
            if reset {
                w.u32(items.get(at as usize)?.node.0)?;
                w.u32(crate::mac_display::name(items, at as usize))?;
            }
            w.floats(&[shift - residual])?;
            w.byte(u8::from(fixed))?;
            if let Some((distance, duration)) = motion.and_then(|m| m.hop) {
                w.floats(&[residual, distance, duration])?;
            } else {
                w.floats(&[residual, 0.])?;
            }
            for path in [motion.map(|m| &m.release), motion.map(|m| &m.glide)] {
                w.count(path.map_or(0, Vec::len))?;
                for &(time, y) in path.into_iter().flatten() { w.floats(&[time, y])?; }
            }
            count += 1;
        }
        w.0[size..size + 4].copy_from_slice(&count.to_le_bytes());
        Some(())
    }
}

fn finite(value: Input<'_>) -> Option<f64> {
    number(value).filter(|n| n.is_finite())
}

pub(super) fn render(live: &mut LivePage, surface: Surface, settings: &[Input<'_>], w: &mut Writer) -> Option<()> {
    let &[Input::Int(source), Input::Bool(holding), transition, presentation] = settings else { return None };
    let release = match transition {
        Input::Null => None,
        Input::List(&[duration, a, b, c, d]) => Some(Transition {
            start: surface.now, duration: finite(duration).filter(|&d| d > 0.)?,
            timing: TimingCurve::new([finite(a)?, finite(b)?, finite(c)?, finite(d)?]),
        }),
        _ => return None,
    };
    let mut follow = Follow {
        source: source as u64, holding, release, native_offset: None,
        suppress_hop: false, keep_departing: false, path: Vec::new(),
    };
    let mut times = Vec::new();
    if let Input::List(&[Input::Int(instance), offset, Input::Bool(suppress_hop), Input::Bool(keep), Input::List(glide_times), Input::List(glide_offsets)]) = presentation {
        if glide_times.len() != glide_offsets.len() || glide_offsets.len() > 4096 { return None }
        follow.native_offset = Some((u32::try_from(instance).ok()?, finite(offset)?));
        follow.suppress_hop = suppress_hop;
        follow.keep_departing = keep;
        times = glide_times.iter().copied().map(finite).collect::<Option<Vec<_>>>()?;
        follow.path = glide_offsets.iter().copied().map(finite).collect::<Option<Vec<_>>>()?;
    } else if !matches!(presentation, Input::Null) { return None }
    let pins = live.pins.get_or_insert_default();
    let previous = pins.pins.scroll;
    let notices = {
        let handle = find::<PageHandle>(follow.source);
        let mut locked = match &handle { Some(h) => Some(h.try_lock().ok()?), None => None };
        let source = locked.as_deref_mut().and_then(Option::as_mut).map(|live| &mut live.page);
        pins.pins.read(&live.page, source, &mut follow, surface).ok()?
    };
    pins.pins.render(&mut live.page, &follow, surface, &mut live.metrics, notices, |turns| {
        let Some(path) = crate::scroll::crossed(&times, &follow.path, follow.native_offset.map_or(0., |(_, y)| y), turns) else { return Vec::new() };
        path.times.into_iter().zip(path.offsets).collect()
    }).ok()?;
    super::effects::sync(&mut live.page);
    pins.write(&live.page, previous != pins.pins.scroll, w)
}
