use super::super::{Frame as Recorded, replay};
use super::{
    Batch, Error, Frame, Input, Item, RuntimeFrame, Scene, Shape, runtime_batch, soft, stage,
};
use loom_render::drawing;
use std::{ops::Range, rc::Rc};

pub(super) struct Source {
    id: u64,
    items: Range<usize>,
    fades: Vec<(Range<usize>, drawing::ExitOpacity)>,
}

#[derive(Default)]
pub(super) struct Groups {
    previous: Vec<(Source, Rc<Recorded>)>,
}

pub(super) fn walk(
    batch: &mut Batch<'_>,
    scene: &drawing::Scene,
    mut draw: impl FnMut(&mut Batch<'_>, Range<usize>) -> Result<(), Error>,
) -> Result<(), Error> {
    let mut cursor = 0;
    if batch.hosted_depth == 0 {
        for source in &scene.exits.sources {
            if source.start < cursor
                || source.start >= source.end
                || source.end > scene.commands.len()
            {
                return Err(Error::Group);
            }
            draw(batch, cursor..source.start)?;
            let start = stage(|s| s.frame.items.len());
            let mut fades = Vec::new();
            let mut at = source.start;
            for (range, track) in &source.fades {
                if range.start < at || range.end > source.end || range.is_empty() {
                    return Err(Error::Group);
                }
                draw(batch, at..range.start)?;
                let first = stage(|s| s.frame.items.len());
                draw(batch, range.clone())?;
                let last = stage(|s| s.frame.items.len());
                fades.push((first..last, track.clone()));
                at = range.end;
            }
            draw(batch, at..source.end)?;
            let end = stage(|s| s.frame.items.len());
            if end > start {
                batch.sources.push(Source {
                    id: source.id,
                    items: start..end,
                    fades,
                });
            }
            cursor = source.end;
        }
    }
    draw(batch, cursor..scene.commands.len())
}

impl Groups {
    pub(super) fn commit(&mut self, input: Input<'_>, next: &Scene, sources: Vec<Source>) {
        if let Input::Runtime(frame) = input
            && let Some(scene) = frame.display.drawing()
        {
            self.previous
                .retain(|(src, _)| scene.exits.samples.iter().any(|s| s.id == src.id));
            if let Some(recorded) = &next.frame {
                self.previous
                    .extend(sources.into_iter().map(|src| (src, recorded.clone())));
            }
        } else {
            self.previous.clear();
        }
    }

    pub(super) fn submit(
        &self,
        frame: RuntimeFrame<'_>,
        batch: &mut Batch<'_>,
        clip: Option<Frame>,
    ) -> Result<(), Error> {
        self.draw(frame, batch, true)?;
        runtime_batch::submit(frame, batch, clip)?;
        self.draw(frame, batch, false)
    }

    fn draw(
        &self,
        frame: RuntimeFrame<'_>,
        batch: &mut Batch<'_>,
        sinks: bool,
    ) -> Result<(), Error> {
        let Some(scene) = frame.display.drawing() else {
            return Ok(());
        };
        for sample in scene.exits.samples.iter().filter(|s| s.sinks == sinks) {
            let pose = sample.pose;
            let rect = sample.frame;
            let x = pose.offset.x + (1. - pose.scale) * (rect.x + rect.width * 0.5);
            let y = pose.offset.y + (1. - pose.scale) * (rect.y + rect.height * 0.5);
            for (source, record) in self
                .previous
                .iter()
                .filter(|(source, _)| source.id == sample.id)
            {
                let Some(items) = record.items.get(source.items.clone()) else {
                    continue;
                };
                batch.spend(items.len())?;
                let blur = pose.blur_radius > 0.;
                let transformed = x != 0. || y != 0. || pose.scale != 1.;
                if blur {
                    soft::loom_blur_begin();
                }
                let replay = || {
                    stage(|s| {
                        let mut fades = source.fades.iter().peekable();
                        for (index, item) in source.items.clone().zip(items) {
                            let mut shape = copy_shape(&item.shape, record, &mut s.frame, 0)?;
                            while fades.peek().is_some_and(|(span, _)| span.end <= index) {
                                fades.next();
                            }
                            if let Some((span, track)) = fades.peek()
                                && span.contains(&index)
                            {
                                adjust_opacity(&mut shape, track.factor(sample.time));
                            }
                            s.frame.items.push(Item {
                                clip: item.clip,
                                shape,
                                curve: item.curve,
                            });
                        }
                        Ok::<_, Error>(())
                    })
                };
                if !transformed && pose.opacity != 1. && super::layer::loom_fade_begin() {
                    replay()?;
                    if super::layer::loom_fade_end(pose.opacity as f32) {
                        if blur && !soft::loom_blur_end(pose.blur_radius as f32) {
                            return Err(Error::Effect);
                        }
                        continue;
                    }
                }
                let turn = transformed || pose.opacity != 1.;
                if turn && !soft::loom_turn_begin() {
                    return Err(Error::Effect);
                }
                replay()?;
                let scale = pose.scale as f32;
                if turn
                    && !soft::loom_turn_end(
                        scale,
                        0.,
                        0.,
                        scale,
                        x as f32,
                        y as f32,
                        pose.opacity as f32,
                    )
                {
                    return Err(Error::Effect);
                }
                if blur && !soft::loom_blur_end(pose.blur_radius as f32) {
                    return Err(Error::Effect);
                }
            }
        }
        Ok(())
    }
}

fn adjust_opacity(shape: &mut Shape, factor: f32) {
    use super::super::Fill;
    let adjust = |a: &mut f32| *a = (*a * factor).clamp(0., 1.);
    match shape {
        Shape::Quad(_, _, Fill::Solid(color), _, _) | Shape::Path(_, Fill::Solid(color)) => {
            adjust(&mut color.a)
        }
        Shape::Text(_, _, _, _, _, _, opacity, _) => adjust(opacity),
        Shape::Image(draw) => adjust(&mut draw.opacity),
        _ => {}
    }
}

fn copy_shape(
    shape: &Shape,
    old: &Recorded,
    next: &mut Recorded,
    depth: usize,
) -> Result<Shape, Error> {
    if depth > super::MAX_GROUP_DEPTH {
        return Err(Error::Limit);
    }
    let mut valid = true;
    let mut copy_stops = |start: u32, len: u16| {
        let at = next.stops.len();
        let range = start as usize..(start as usize).saturating_add(len as usize);
        if let Some(stops) = old.stops.get(range)
            && at <= (u32::MAX - u32::from(len)) as usize
        {
            next.stops.extend_from_slice(stops);
        } else {
            valid = false;
        }
        at as u32
    };
    let copied = match shape {
        Shape::Glass(glass) => Shape::Glass(glass.clone()),
        Shape::Turned(v) => Shape::Turned(v.clone()),
        Shape::Backdrop(v) => Shape::Backdrop(v.clone()),
        Shape::Specks(v) => Shape::Specks(v.clone()),
        Shape::Masked(value, clips) => Shape::Masked(
            Box::new(copy_shape(value, old, next, depth + 1)?),
            clips.clone(),
        ),
        Shape::Blend(blend, bounds, radii, fill) => {
            use super::Fill;
            let fill = match *fill {
                Fill::Gradient { angle, start, len } => Fill::Gradient {
                    angle,
                    start: copy_stops(start, len),
                    len,
                },
                solid => solid,
            };
            Shape::Blend(*blend, *bounds, *radii, fill)
        }
        Shape::Pattern(p) => Shape::Pattern(Box::new(super::super::Pattern {
            blend: p.blend,
            bounds: p.bounds,
            radii: p.radii,
            tile: p.tile,
            columns: p.columns,
            opacity: p.opacity,
            id: p.id,
            picture: p.picture.clone(),
        })),
        other => replay::moved(other, Default::default(), copy_stops).ok_or(Error::Effect)?,
    };
    valid.then_some(copied).ok_or(Error::Index)
}
