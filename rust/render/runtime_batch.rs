use super::super as host;
use super::{
    Batch, BoxShape, Command, DisplayList, Error, MAX_COMMANDS, Quad, layer, placement, stage,
};
use loom_render::geometry::Affine;
use loom_render::runtime::{DisplayLayer, Op, Pose, RuntimeFrame, packed, rectangle, transform};

pub(super) fn submit(
    frame: RuntimeFrame<'_>,
    effects: bool,
    solid_clip: Option<super::Frame>,
) -> Result<(), Error> {
    if let Some(scene) = frame.display.drawing() {
        let (size, _) = frame.display.surface().ok_or(Error::Surface)?;
        let viewport = super::Frame { width: size.width, height: size.height, ..Default::default() };
        let drawing = loom_render::scene_drawing::SceneDrawing::new(scene, viewport, frame.resources, frame.display)?;
        let mut batch = Batch::new(drawing.list(), effects);
        batch.runtime = Some(drawing.frame(frame));
        batch.scene_content = true;
        return batch.submit();
    }
    let display = frame.display;
    if let Some(clip) = solid_clip {
        super::solids(
            Some(clip),
            display.ops.iter().map(|op| {
                let Op::Fill { frame, color, .. } = *op else {
                    unreachable!()
                };
                (frame, packed(color, 1.))
            }),
        );
        return Ok(());
    }
    let mut batch = Batch::new(DisplayList::default(), effects);
    layers(
        &mut batch,
        frame,
        super::TableRange {
            start: 0,
            count: display.layers.len() as u32,
        },
        1.,
        None,
    )
}

#[path = "flight_groups.rs"]
mod flight_groups;

pub(super) fn layers(
    batch: &mut Batch<'_>,
    frame: RuntimeFrame<'_>,
    range: super::TableRange,
    parent_alpha: f64,
    parent: Option<Affine>,
) -> Result<(), Error> {
    flight_groups::paint(batch, frame, range, parent_alpha, parent)
}

fn plain_layers(
    batch: &mut Batch<'_>,
    frame: RuntimeFrame<'_>,
    range: super::TableRange,
    parent_alpha: f64,
    parent: Option<Affine>,
) -> Result<(), Error> {
    let display = frame.display;
    if batch.scene_content && batch.runtime.is_some_and(|root| std::ptr::eq(root.display, display)) {
        for (offset, layer) in range.slice(&display.layers).ok_or(Error::Index)?.iter().enumerate() {
            draw(batch, frame, layer, display.ops(range.start as usize + offset), parent_alpha, parent)?;
        }
        return Ok(());
    }
    let layout = frame.resources.layout();
    let pose = |layer: &DisplayLayer| {
        layout.map_or_else(Pose::default, |l| {
            loom_render::runtime::layer_pose(l, layer)
        })
    };
    let layers = range.slice(&display.layers).ok_or(Error::Index)?;
    batch.spend(layers.len())?;
    let mut cursor = 0;
    while cursor < layers.len() {
        stage(|s| {
            while let Some(layer) = layers.get(cursor) {
                let i = range.start as usize + cursor;
                let ops = display.ops(i);
                let alpha = layer.opacity.clamp(0., 1.) * parent_alpha;
                if alpha > 0. && frame.has_hosted_content(layer.instance) {
                    break;
                }
                if !ops.is_empty() && alpha > 0. {
                    if parent.is_some()
                        || pose(layer) != Pose::default()
                        || (ops.len() > 1 && alpha < 1.)
                        || ops.iter().any(|op| matches!(op, Op::Stroke { .. }))
                            && frame.resources.border(layer)?.is_some()
                        || !ops
                            .iter()
                            .all(|op| matches!(op, Op::Fill { .. } | Op::Stroke { .. }))
                    {
                        break;
                    }
                    let [x, y, w, h] = placement(layer.clip);
                    let clip = host::rect(x, y, w, h);
                    let clip = s.clips.last().map_or(clip, |c| c.intersect(&clip));
                    s.clips.push(clip);
                    for &op in ops {
                        if let Some(q) = rectangle(op, alpha) {
                            batch.quad(s, q, 1.)?;
                        }
                    }
                    s.clips.pop();
                }
                cursor += 1;
            }
            Ok::<_, Error>(())
        })?;
        let i = range.start as usize + cursor;
        let Some(layer) = layers.get(cursor) else {
            break;
        };
        let ops = display.ops(i);
        let [x, y, w, h] = placement(parent.map_or(layer.clip, |t| t.bounds(layer.clip)));
        host::loom_clip_push(x, y, w, h);
        let alpha = layer.opacity.clamp(0., 1.) * parent_alpha;
        let pose = pose(layer);
        let mut render = |opacity| {
            if let Some(parent) = parent {
                let t = transform(layer.frame, pose)?.then(parent);
                return draw(batch, frame, layer, ops, opacity, Some(t));
            }
            if pose == Pose::default() {
                return draw(batch, frame, layer, ops, opacity, None);
            }
            let t = transform(layer.frame, pose)?;
            if t.straight() && t.a == 1. && t.d == 1. {
                return draw(batch, frame, layer, ops, opacity, Some(t));
            }
            if !host::soft::loom_turn_begin() {
                return Err(Error::Effect);
            }
            draw(batch, frame, layer, ops, 1., None)?;
            if !host::soft::loom_turn_end(
                t.a as f32,
                t.b as f32,
                t.c as f32,
                t.d as f32,
                t.tx as f32,
                t.ty as f32,
                opacity as f32,
            ) {
                draw(batch, frame, layer, ops, opacity, Some(t))?;
            }
            Ok(())
        };
        let group = alpha < 1.
            && (ops.len() > 1 || frame.has_hosted_content(layer.instance))
            && layer::loom_fade_begin();
        if group {
            render(1.)?;
        }
        if !group || !layer::loom_fade_end(alpha as f32) {
            render(alpha)?;
        }
        host::loom_clip_pop();
        cursor += 1;
    }
    Ok(())
}

fn draw(
    batch: &mut Batch<'_>,
    input: RuntimeFrame<'_>,
    layer: &DisplayLayer,
    ops: &[Op],
    opacity: f64,
    exact: Option<Affine>,
) -> Result<(), Error> {
    let resources = input.resources;
    let quad = |batch: &mut Batch<'_>, q: Quad| {
        if let Some(t) = exact {
            batch.exact_quad(q, t, 1.)
        } else {
            stage(|s| batch.quad(s, q, 1.))
        }
    };
    for &op in ops {
        if matches!(op, Op::Stroke { .. })
            && let Some(list) = resources.border(layer)?
        {
            drawing(batch, list, opacity, exact)?;
            continue;
        }
        if let Some(q) = rectangle(op, opacity) {
            quad(batch, q)?;
            continue;
        }
        match op {
            Op::Corners { frame, color } => {
                let (radii, smooth) = resources.corners(layer)?;
                if !radii.iter().all(|r| r.is_finite() && *r >= 0.) {
                    return Err(Error::Geometry);
                }
                let q = Quad {
                    shape: BoxShape {
                        frame,
                        radii,
                        smooth,
                    },
                    color: packed(color, opacity),
                    ..Default::default()
                };
                quad(batch, q)?;
            }
            Op::Picture { frame, radius } => {
                if let Some(list) = resources.placed_picture(layer)? {
                    drawing(batch, list, opacity, exact)?;
                    continue;
                }
                let mut image = resources.picture(layer, frame)?;
                image.shape.frame = frame;
                image.shape.radii = [radius.max(0.) as f32; 4];
                if let Some(t) = exact {
                    if !t.straight() {
                        return Err(Error::Effect);
                    }
                    image = image.transformed(t);
                }
                let list = DisplayList {
                    commands: &[Command::Picture(0)],
                    pictures: &[image],
                    ..Default::default()
                };
                list.validate()?;
                batch.picture(image, opacity)?;
            }
            Op::Text {
                frame,
                color,
                align,
            } => {
                let backgrounds = resources.text_backgrounds(layer)?;
                batch.spend(backgrounds.len())?;
                for &background in backgrounds {
                    if !background.valid() { return Err(Error::Geometry); }
                    quad(batch, Quad {
                        shape: BoxShape {frame: background.frame, radii: [background.radius; 4], smooth: false},
                        color: super::faded(background.color, opacity), ..Default::default()
                    })?;
                }
                let lines = resources.text(layer, frame, color, align)?;
                batch.spend(lines.len())?;
                for mut line in lines.iter().copied() {
                    if let Some(t) = exact {
                        line = line.transformed(t)?;
                    } else if !line.valid() {
                        return Err(Error::Geometry);
                    }
                    batch.text(line, opacity)?;
                }
                let images = resources.attachments(layer)?;
                batch.spend(images.len())?;
                for mut image in images.iter().copied() {
                    if let Some(t) = exact {
                        if !t.straight() {
                            return Err(Error::Effect);
                        }
                        image = image.transformed(t);
                    }
                    if !image.valid() {
                        return Err(Error::Geometry);
                    }
                    batch.picture(image, opacity)?;
                }
            }
            Op::Vector {
                frame,
                picture,
                color,
                tint,
            } => {
                if let Some((sources, trust)) = resources.vector_source(layer) {
                    let plan = loom_render::vector::VectorDrawing::from_op(sources, op, trust)?;
                    drawing(batch, plan.list(), opacity, exact)?;
                } else {
                    let list = resources.vector(layer, frame, picture, color, tint)?;
                    drawing(batch, list, opacity, exact)?;
                }
            }
            Op::Fill { .. } | Op::Stroke { .. } => unreachable!(),
        }
    }
    if input.hosted(layer.instance).is_none()
        && let Some(mut picture) = input.hosted_picture(layer.instance)
    {
        if let Some(transform) = exact {
            if !transform.straight() {
                return Err(Error::Effect);
            }
            picture = picture.transformed(transform);
        }
        batch.picture(picture, opacity)?;
    }
    if let Some(page) = input.hosted(layer.instance) {
        if batch.hosted_depth >= super::MAX_GROUP_DEPTH {
            return Err(Error::Limit);
        }
        batch.spend(page.display.ops.len())?;
        loom_render::runtime::Input::Runtime(page).validate()?;
        let t = exact.unwrap_or(Affine::IDENTITY);
        let origin = Affine {
            tx: layer.frame.x,
            ty: layer.frame.y,
            ..Affine::IDENTITY
        }
        .then(t);
        let [x, y, w, h] = placement(t.bounds(layer.frame));
        host::loom_clip_push(x, y, w, h);
        batch.hosted_depth += 1;
        let answer = layers(
            batch,
            page,
            super::TableRange {
                start: 0,
                count: page.display.layers.len() as u32,
            },
            opacity,
            Some(origin),
        );
        batch.hosted_depth -= 1;
        host::loom_clip_pop();
        answer?;
    }
    Ok(())
}

fn drawing(
    batch: &mut Batch<'_>,
    list: DisplayList<'_>,
    opacity: f64,
    exact: Option<Affine>,
) -> Result<(), Error> {
    if list.commands.len() > batch.remaining.min(MAX_COMMANDS) {
        return Err(Error::Limit);
    }
    list.validate()?;
    let mut nested = Batch::new(list, batch.effects);
    nested.remaining = batch.remaining;
    nested.depth = batch.depth;
    nested.clips = batch.clips;
    if let Some(t) = exact {
        nested.exact(t, list.commands, opacity)?;
    } else {
        nested.draw(list.commands, opacity)?;
    }
    batch.remaining = nested.remaining;
    Ok(())
}
