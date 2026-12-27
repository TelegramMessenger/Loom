use super::super::{Frame as Recorded, replay};
use super::{
    Batch, Error, Frame, Input, Item, RuntimeFrame, Scene, Shape, runtime_batch, soft, stage,
};
use loom_render::drawing;
use std::{ops::Range, rc::Rc};

pub(super) struct Lens {
    pub style: drawing::GlassStyle,
    pub tint: Option<drawing::Rgba>,
    pub frame: Frame,
    pub radius: f64,
    pub viewport: Frame,
    pub scale: f64,
    pub active: bool,
    pub alpha: f64,
    pub path: Option<std::sync::Arc<str>>,
}

impl Lens {
    pub(super) fn program(&self, factor: f64) -> Option<Vec<u8>> {
        loom_render::scene_lens::program_with_path(
            self.style,
            self.tint,
            self.frame,
            self.radius,
            self.viewport,
            self.scale,
            self.active,
            self.alpha * factor,
            self.path.as_deref(),
        )
    }
}

pub(super) struct Source {
    lenses: Vec<(usize, Rc<Lens>)>,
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
    scope: Range<usize>,
    mut draw: impl FnMut(&mut Batch<'_>, Range<usize>) -> Result<(), Error>,
) -> Result<(), Error> {
    let mut cursor = scope.start;
    if batch.hosted_depth == 0 {
        for source in scene
            .exits
            .sources
            .iter()
            .filter(|s| s.scope == scope.start)
        {
            if source.start < cursor || source.start >= source.end || source.end > scope.end {
                return Err(Error::Group);
            }
            draw(batch, cursor..source.start)?;
            let start = stage(|s| s.frame.items.len());
            let base = batch.lenses.len();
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
                    lenses: batch.lenses[base..]
                        .iter()
                        .filter(|(idx, _)| *idx < end)
                        .cloned()
                        .collect(),
                    id: source.id,
                    items: start..end,
                    fades,
                });
            }
            cursor = source.end;
        }
    }
    draw(batch, cursor..scope.end)
}

pub(super) fn clipped(
    batch: &mut Batch<'_>,
    scene: &drawing::Scene,
    element: u32,
    body: Range<usize>,
    draw: impl FnMut(&mut Batch<'_>, Range<usize>) -> Result<(), Error>,
) -> Result<(), Error> {
    if let Some(groups) = batch.previous.filter(|_| batch.hosted_depth == 0) {
        groups.draw(scene, batch, true, Some(element))?;
        walk(batch, scene, body, draw)?;
        groups.draw(scene, batch, false, Some(element))
    } else {
        walk(batch, scene, body, draw)
    }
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
        let Some(scene) = frame.display.drawing() else {
            return runtime_batch::submit(frame, batch, clip);
        };
        self.draw(scene, batch, true, None)?;
        runtime_batch::submit(frame, batch, clip)?;
        self.draw(scene, batch, false, None)
    }

    fn draw(
        &self,
        scene: &drawing::Scene,
        batch: &mut Batch<'_>,
        sinks: bool,
        host: Option<u32>,
    ) -> Result<(), Error> {
        for sample in scene
            .exits
            .samples
            .iter()
            .filter(|s| s.sinks == sinks && s.host == host)
        {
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
                let zoom = sample.zoom.filter(|(factor, _)| {
                    *factor != 1.
                        && items.iter().all(|i| {
                            matches!(i.shape, Shape::Quad(..) | Shape::Text(..) | Shape::Image(_))
                        })
                });
                let replay = |opacity: f64| {
                    stage(|s| {
                        let mut fades = source.fades.iter().peekable();
                        for (index, item) in source.items.clone().zip(items) {
                            let mut shape = copy_shape(&item.shape, record, &mut s.frame, 0, Default::default())?;
                            if let Some((factor, center)) = zoom {
                                rescale(&mut shape, factor, center);
                            }
                            while fades.peek().is_some_and(|(span, _)| span.end <= index) {
                                fades.next();
                            }
                            if let Some((span, track)) = fades.peek()
                                && span.contains(&index)
                            {
                                adjust_opacity(&mut shape, track.factor(sample.time));
                            }
                            if opacity != 1. {
                                if let Shape::Glass(ref mut glass) = shape {
                                    let (_, lens) = source
                                        .lenses
                                        .iter()
                                        .find(|(at, _)| *at == index)
                                        .ok_or(Error::Effect)?;
                                    let bytes = lens.program(opacity).ok_or(Error::Effect)?;
                                    *glass = crate::desktop::glass::Glass::with_content(&bytes)
                                        .ok_or(Error::Effect)?;
                                } else {
                                    adjust_opacity(&mut shape, opacity as f32);
                                }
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
                    replay(1.)?;
                    if !super::layer::loom_fade_end(pose.opacity as f32) {
                        replay(pose.opacity)?;
                    }
                } else {
                    if transformed && !soft::loom_turn_begin() {
                        return Err(Error::Effect);
                    }
                    replay(if transformed { 1. } else { pose.opacity })?;
                }
                let scale = pose.scale as f32;
                if transformed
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

fn rescale(shape: &mut Shape, factor: f64, [cx, cy]: [f64; 2]) {
    use gpui::{Bounds, Pixels, px};
    let place = |value: f32, anchor: f64| (anchor + (f64::from(value) - anchor) * factor) as f32;
    let scaled = |bounds: &mut Bounds<Pixels>| {
        bounds.origin.x = px(place(bounds.origin.x.into(), cx));
        bounds.origin.y = px(place(bounds.origin.y.into(), cy));
        bounds.size.width *= factor as f32;
        bounds.size.height *= factor as f32;
    };
    match shape {
        Shape::Quad(bounds, radii, _, edges, _) => {
            scaled(bounds);
            *radii *= factor as f32;
            *edges *= factor as f32;
        }
        Shape::Image(image) => {
            scaled(&mut image.bounds);
            scaled(&mut image.image);
            image.radii *= factor as f32;
        }
        Shape::Text(_, _, x, baseline, scale, _, _, _) => {
            *x = place(*x, cx);
            *baseline = place(*baseline, cy);
            *scale *= factor as f32;
        }
        _ => {}
    }
}

pub(super) fn adjust_opacity(shape: &mut Shape, factor: f32) -> bool {
    use super::super::Fill;
    let adjust = |a: &mut f32| *a = (*a * factor).clamp(0., 1.);
    match shape {
        Shape::Quad(_, _, Fill::Solid(color), _, border) => {
            adjust(&mut color.a);
            adjust(&mut border.a);
        }
        Shape::Path(_, Fill::Solid(color)) => adjust(&mut color.a),
        Shape::Shadow(_, _, shadow) => adjust(&mut shadow.color.a),
        Shape::Text(_, _, _, _, _, _, opacity, _) => adjust(opacity),
        Shape::Image(draw) => adjust(&mut draw.opacity),
        _ => return false,
    }
    true
}

pub(super) fn copy_shape(
    shape: &Shape,
    old: &Recorded,
    next: &mut Recorded,
    depth: usize,
    by: gpui::Point<gpui::Pixels>,
) -> Result<Shape, Error> {
    if depth > super::MAX_GROUP_DEPTH {
        return Err(Error::Limit);
    }
    let still = by == Default::default();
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
        Shape::Glass(glass) if still => Shape::Glass(glass.clone()),
        Shape::Turned(v) if still => Shape::Turned(v.clone()),
        Shape::Backdrop(v) if still => Shape::Backdrop(v.clone()),
        Shape::Specks(v) if still => Shape::Specks(v.clone()),
        Shape::Masked(value, clips) if still => Shape::Masked(
            Box::new(copy_shape(value, old, next, depth + 1, by)?),
            clips.clone(),
        ),
        Shape::Blend(blend, bounds, radii, fill) if still => {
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
        Shape::Pattern(p) if still => Shape::Pattern(Box::new(super::super::Pattern {
            blend: p.blend,
            bounds: p.bounds,
            radii: p.radii,
            tile: p.tile,
            columns: p.columns,
            opacity: p.opacity,
            id: p.id,
            picture: p.picture.clone(),
        })),
        other => replay::moved(other, by, copy_stops).ok_or(Error::Effect)?,
    };
    valid.then_some(copied).ok_or(Error::Index)
}
