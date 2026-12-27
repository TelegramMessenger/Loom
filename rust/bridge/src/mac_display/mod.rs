mod border;
use crate::{LoomBridgeAnswer, find, keep, with_page_snapshot};
use loom_render::page_paint::PagePaint;
use loom_runtime::display::{AlphaFilter, Effect, Mixing, Op, Scene, Shell, Step};
use loom_runtime::layout::tree::Kind;
use loom_runtime::model::{Frame, Value};
use loom_runtime::page::Snapshot;
use std::{collections::HashMap, sync::Mutex};

#[repr(C)]
#[derive(Default, Clone, PartialEq)]
pub(super) struct Style {
    kind: u32,
    flags: u32,
    frame: [f64; 4],
    color: [f64; 4],
    radii: [f64; 4],
    args: [f64; 6],
}

impl Style {
    fn rect(&mut self, r: Frame) {
        self.frame = [r.x, r.y, r.width, r.height];
    }
    fn shell(&mut self, s: Shell) {
        self.rect(s.frame);
        self.radii = s.radii;
        self.flags = u32::from(s.smooth);
    }
}

#[derive(Clone, Default, PartialEq)]
struct Node {
    style: Style,
    name: String,
    resource: u64,
    identity: u64,
    instance: u32,
    children: Vec<u64>,
    rgba: Option<std::sync::Arc<[u8]>>,
    stops: Vec<[f64; 5]>,
    operands: Vec<f64>,
    path: Vec<[f64; 7]>,
    pixels: Option<std::sync::Arc<loom_runtime::display::Pixels>>,
}

type Key = (u64, u32, u32);
#[derive(Default)]
struct Tree {
    keys: HashMap<Key, u64>,
    nodes: Vec<(u64, Node)>,
}
#[derive(Default)]
struct Presenter {
    stamp: Option<(u64, u64, u64, u64)>,
    next: u64,
    previous: Tree,
    pictures: loom_render::scene_pictures::ScenePictures,
    scene: Scene,
    reason: String,
}

fn open() -> LoomBridgeAnswer {
    keep(|_| 0, || Some(Mutex::new(Presenter::default())))
}

type Sink =
    extern "C" fn(usize, u32, u64, u64, u32, &Style, *const u8, usize, *const u64, usize) -> bool;

fn send(sink: Sink, context: usize, event: u32, id: u64, node: &Node) -> bool {
    let (bytes, length) = if let Some(rgb) = node.rgba.as_deref().filter(|_| event == 2) {
        (rgb.as_ptr(), rgb.len())
    } else if let Some(image) = node.pixels.as_ref().filter(|_| event == 2) {
        (image.bgra.as_ptr(), image.bgra.len())
    } else if event == 2 && !node.operands.is_empty() {
        (node.operands.as_ptr().cast(), node.operands.len() * size_of::<f64>())
    } else if event == 2 && !node.stops.is_empty() {
        (node.stops.as_ptr().cast(), node.stops.len() * size_of::<[f64; 5]>())
    } else if event == 2 && matches!(node.style.kind, 20 | 21) {
        (
            node.path.as_ptr().cast(),
            node.path.len() * size_of::<[f64; 7]>(),
        )
    } else {
        (node.name.as_ptr(), node.name.len())
    };
    sink(
        context,
        event,
        id,
        node.identity,
        node.instance,
        &node.style,
        bytes,
        length,
        node.children.as_ptr(),
        node.children.len(),
    )
}

fn font_weight(name: &str, fallback: f64) -> f64 {
    match name {
        "regular" => 0.,
        "medium" => 0.23,
        "semibold" => 0.3,
        "bold" => 0.4,
        "heavy" => 0.56,
        "light" => -0.4,
        _ => fallback,
    }
}

fn apply_uniform_span(
    style: &mut Style,
    spans: Value,
    values: loom_runtime::values::Values<'_>,
    theme: &loom_runtime::display::Theme,
) {
    let Value::List(range) = spans else { return };
    let Ok([Value::Record(record)]) = values.list(range) else {
        return;
    };
    let Ok((keys, fields)) = values.record(*record) else {
        return;
    };
    for (&key, &field) in keys.iter().zip(fields) {
        match (values.string(key), field) {
            (Ok("color"), Value::String(id)) => {
                if let Some(color) = values
                    .string(id)
                    .ok()
                    .and_then(|name| theme.resolve_color(name))
                {
                    style.color = color;
                }
            }
            (Ok("size"), value) => {
                if let Some(size) = values.double(value).filter(|n| n.is_finite()) {
                    style.args[0] = size.clamp(1., 200.);
                }
            }
            (Ok("weight"), Value::String(id)) => {
                style.args[1] = font_weight(values.string(id).unwrap_or(""), style.args[1]);
            }
            _ => {}
        }
    }
}

fn mac_path(data: &str) -> Option<Vec<[f64; 7]>> {
    use loom_vectors::path::{CLOSE, CUBIC, LINE, MOVE, Path, QUAD};
    if data.len() > loom_vectors::path::MAX_BYTES {
        return None;
    }
    let Some(path) = Path::parse(data.as_bytes()) else {
        return Some(Vec::new());
    };
    let mut rows = Vec::with_capacity(path.verbs.len());
    let mut points = path.points.iter();
    for verb in path.verbs {
        let count = match verb {
            MOVE | LINE => 1,
            QUAD => 2,
            CUBIC => 3,
            CLOSE => 0,
            _ => return None,
        };
        let mut row = [0.; 7];
        row[0] = f64::from(verb);
        for point in row[1..1 + count * 2].chunks_exact_mut(2) {
            let xy = points.next()?;
            if !xy.iter().all(|x| x.is_finite()) {
                return None;
            }
            point.copy_from_slice(xy);
        }
        rows.push(row);
    }
    Some(rows)
}

impl Presenter {
    fn collect(
        &mut self,
        s: Snapshot<'_, '_>,
        scale: f64,
        command: &mut Option<(usize, u32, u32)>,
    ) -> Option<Tree> {
        let scene = if let Some(scene) = s.display.drawing() {
            scene
        } else if s.layout.display_scene(s.display, &mut self.scene) {
            &self.scene
        } else {
            self.reason = "Incomplete display scene".into();
            return None;
        };
        if !scene.is_complete() {
            self.reason = "Incomplete display scene".into();
            return None;
        }
        if scene.guarded {
            self.reason = "Scene requires capture protection".into();
            return None;
        }
        if !scene.missing.is_empty() {
            const PARTICLES: u16 = 82;
            const SHADER: u16 = 135;
            let native: std::collections::HashSet<_> = scene
                .commands
                .iter()
                .filter_map(|cmd| match cmd.step {
                    Step::Control { kind: Kind::Particles, .. } => Some((cmd.element, PARTICLES)),
                    Step::Shader { .. } => Some((cmd.element, SHADER)),
                    _ => None,
                })
                .collect();
            for &(element, key) in &scene.missing {
                if !native.contains(&(element, key)) {
                    self.reason = format!("Missing display operands {key:#x} at element {element}");
                    return None;
                }
            }
        }
        if self.pictures.prepare(&s, scale).is_err() {
            self.reason = "3D scene picture unavailable".into();
            return None;
        }
        let (size, grid) = s.display.surface()?;
        let metrics = loom_motion::scale::InterfaceScale { factor: grid.factor, backing: grid.backing };
        let canvas = Frame {
            x: 0.,
            y: 0.,
            width: size.width,
            height: size.height,
        };
        let mut tree = Tree::default();
        tree.nodes.push((0, Node::default()));
        let mut groups = vec![(scene.commands.len(), 0usize)];
        let mut occurrences = HashMap::new();
        let mut stencil_starts = HashMap::new();
        let mut clip_fill = None;
        let mut toggle_shadow = None;
        let page = PagePaint::new(s.session);
        for (i, cmd) in scene.commands.iter().enumerate() {
            *command = Some((i, cmd.element, cmd.instance));
            while groups.last().is_some_and(|p| p.0 == i) {
                groups.pop();
            }
            let parent = groups.last()?.1;
            let item = s.session.instances().get(cmd.instance as usize)?;
            let mut node = Node {
                identity: item.identity.0,
                instance: cmd.instance,
                ..Node::default()
            };
            let hard_edges = || -> Option<bool> {
                let props = item.properties.slice(s.session.properties())?;
                let last = |key| {
                    props.iter().rev().find(|p| p.action.is_none() && p.key == key)
                        .map_or(Value::Null, |p| p.value)
                };
                let press = s.session.values().double(last(81));
                Some(s.session.values().truth(last(150)).ok()?
                    || press.is_some_and(|v| v.is_finite() && v != 1.))
            };
            let style = &mut node.style;
            style.rect(canvas);
            let mut end = None;
            match cmd.step {
                Step::Backdrop { shell, filter } => {
                    style.kind = 23;
                    style.shell(shell);
                    style.args[..3].copy_from_slice(&[
                        filter.blur,
                        filter.saturation,
                        filter.brightness,
                    ]);
                    if let Some(fade) = filter.fade {
                        let edge = fade.edge.min(shell.frame.height).max(0.);
                        style.args[3] = if fade.rises { -edge } else { edge };
                    }
                    if filter.plate.is_some() {
                        node.operands.extend(filter.tone);
                        node.operands.extend(filter.darken);
                        node.operands.extend(filter.tint);
                    }
                }
                Step::Shade { shell, gradient } => {
                    use loom_runtime::display::{GradientShape, Shape};
                    let source = scene.gradients.get(gradient as usize)?;
                    let shape = if let Some((paint, theme)) = s.layout.gradient_paint(cmd.element) {
                        node.stops = paint
                            .stops
                            .iter()
                            .map(|&(position, ink)| {
                                let [r, g, b, a] = theme.color(ink, "clear");
                                [position, r, g, b, a]
                            })
                            .collect();
                        paint.shape
                    } else {
                        node.stops = source
                            .stops
                            .slice(&scene.stops)?
                            .iter()
                            .map(|&(at, [r, g, b, a])| [at, r, g, b, a])
                            .collect();
                        let (w, h) = (shell.frame.width, shell.frame.height);
                        match source.shape {
                            GradientShape::Linear { angle } => {
                                let (dy, dx) = (angle - 90.).to_radians().sin_cos();
                                let half = (dx.abs() * w + dy.abs() * h) / 2.;
                                let (x, y) = (half * dx / w, half * dy / h);
                                Shape::Axial {
                                    start: [0.5 - x, 0.5 - y],
                                    end: [0.5 + x, 0.5 + y],
                                }
                            }
                            GradientShape::Radial {
                                center: [x, y],
                                radius: [rx, ry],
                            } => Shape::Radial {
                                start: [x / w, y / h],
                                end: [(x + rx) / w, (y + ry) / h],
                            },
                            GradientShape::Conic { center, angle } => {
                                Shape::Conic { center, angle }
                            }
                        }
                    };
                    let (kind, start, end) = match shape {
                        Shape::Axial { start, end } => (15, start, end),
                        Shape::Radial { start, end } => (16, start, end),
                        Shape::Conic { center, angle } => (
                            17,
                            center,
                            [center[0] + angle.cos() / 2., center[1] + angle.sin() / 2.],
                        ),
                    };
                    style.kind = kind;
                    if kind == 15 && s.layout.has_wallpaper(cmd.element) {
                        style.args[4] = 9.;
                    }
                    style.shell(shell);
                    style.args[..4].copy_from_slice(&[start[0], start[1], end[0], end[1]]);
                }
                Step::Pixels {
                    shell,
                    picture,
                    frame,
                } => {
                    let image = scene.pixels.get(picture as usize)?;
                    let expected = (image.width as usize)
                        .checked_mul(image.height as usize)?
                        .checked_mul(4)?;
                    if expected == 0 || expected != image.bgra.len() {
                        return None;
                    }
                    style.kind = 22;
                    style.shell(shell);
                    style.args = [
                        f64::from(image.width),
                        f64::from(image.height),
                        frame.x - shell.frame.x,
                        frame.y - shell.frame.y,
                        frame.width,
                        frame.height,
                    ];
                    node.pixels = Some(image.clone());
                }
                Step::Fill { shell, color } if item.kind == Kind::Toggle as u8
                    && shell.radii.iter().all(|&radius| radius == shell.radii[0]) =>
                {
                    style.kind = 30;
                    style.shell(shell);
                    style.color = color;
                    if let Some((_, shadow)) = toggle_shadow.take().filter(|(index, _)| *index == i) {
                        style.args = shadow;
                    }
                }
                Step::Fill { shell, color } => {
                    if item.kind == Kind::TextField as u8
                        && color == s.layout.theme.token("surface")
                        && shell.radii == [6.; 4]
                        && scene.commands.get(i + 1).is_some_and(|next| {
                            next.instance == cmd.instance
                                && matches!(next.step, Step::Control { kind: Kind::TextField, frame } if frame == shell.frame)
                        })
                    {
                        continue;
                    }
                    style.kind = 1;
                    if shell.radii[0] > 0. && shell.radii.iter().all(|&r| r == shell.radii[0]) && hard_edges()? {
                        style.kind = 28;
                    }
                    if scene.commands.get(i + 1).is_some_and(|next| {
                        next.instance == cmd.instance
                            && matches!(next.step, Step::Group { effect: Effect::Clip(clip), .. } if clip == shell)
                    }) {
                        clip_fill = Some((i + 1, color, style.kind == 28));
                        continue;
                    }
                    style.shell(shell);
                    style.color = color;
                }
                Step::Border { shell, stroke } => {
                    if stroke.dash.count != 0 || stroke.trim.is_some() {
                        self.reason = format!(
                            "Unsupported dashed or trimmed border at element {}",
                            cmd.element
                        );
                        return None;
                    }
                    style.kind = if shell.radii.iter().all(|&r| r == shell.radii[0]) { 31 } else { 2 };
                    style.shell(shell);
                    style.color = stroke.color;
                    style.args[0] = metrics.stroke(stroke.width);
                    if style.kind == 31 && hard_edges()? {
                        style.flags |= 2;
                    }
                }
                Step::Shadow {
                    shell,
                    color,
                    offset,
                    radius,
                } => {
                    if item.kind == Kind::Toggle as u8
                        && color[..3] == [0.; 3]
                        && shell.radii.iter().all(|&radius| radius == shell.radii[0])
                        && scene.commands.get(i + 1).is_some_and(|next| {
                            next.instance == cmd.instance
                                && matches!(next.step, Step::Fill { shell: fill, .. } if fill == shell)
                        })
                    {
                        toggle_shadow = Some((i + 1, [offset[0], -offset[1], radius, color[3], 0., 0.]));
                        continue;
                    }
                    style.kind = 3;
                    style.shell(shell);
                    style.color = color;
                    style.args[..3].copy_from_slice(&[offset[0], offset[1], radius]);
                }
                Step::Group { effect, end: stop } => {
                    end = Some(stop as usize);
                    match effect {
                        Effect::Clip(shell) => {
                            style.kind = 4;
                            style.shell(shell);
                            if let Some((_, color, hard)) = clip_fill.take().filter(|(index, ..)| *index == i) {
                                style.flags |= 2 | u32::from(hard) << 2;
                                style.color = color;
                            }
                        }
                        Effect::Composite(_) => {
                            style.kind = 5;
                            style.args[0] = 1.;
                        }
                        Effect::Opacity(a) => {
                            style.kind = 5;
                            style.args[0] = a;
                        }
                        Effect::Transform(t) => {
                            style.kind = 6;
                            style.args = [t.a, t.b, t.c, t.d, t.tx, t.ty];
                        }
                        Effect::Shadow {
                            offset,
                            radius,
                            color,
                        } => {
                            style.kind = 7;
                            style.color = color;
                            style.args[..3].copy_from_slice(&[offset[0], offset[1], radius]);
                        }
                        Effect::Blur(r) => {
                            style.kind = 8;
                            style.args[0] = r;
                        }
                        Effect::Mask {
                            kind,
                            bounds,
                            operand,
                            stencil,
                        } => {
                            if kind == loom_runtime::display::MaskKind::Content {
                                style.kind = 19;
                                style.rect(bounds);
                                stencil_starts.insert(tree.nodes.len(), stencil as usize);
                            } else if let Some(loom_runtime::display::MaskOperand::Path {
                                data,
                                even_odd,
                                outline,
                                stroke,
                                cap,
                                join,
                            }) = scene.masks.get(operand as usize)
                            {
                                if !outline.is_empty() {
                                    self.reason = format!(
                                        "Unsupported outlined path mask at element {}",
                                        cmd.element
                                    );
                                    return None;
                                }
                                style.kind = 21;
                                style.rect(bounds);
                                style.flags = u32::from(*even_odd) << 1;
                                if *stroke > 0. {
                                    style.flags |= 8 | (*cap as u32) << 4 | (*join as u32) << 6;
                                    style.radii = [1.; 4];
                                    style.args = [*stroke, 0., 1., 0., 0., 0.];
                                } else {
                                    style.flags |= 4;
                                    style.color = [1.; 4];
                                }
                                node.path = mac_path(data)?;
                            } else if let Some(shell) = kind.shell(bounds) {
                                style.kind = 14;
                                style.shell(shell);
                            } else if let Some(loom_runtime::display::MaskOperand::Image {
                                name,
                                ..
                            }) = scene.masks.get(operand as usize)
                            {
                                style.kind = 18;
                                style.rect(bounds);
                                style.args[0] = f64::from(cmd.element);
                                node.resource = s.resources;
                                node.name = name.to_string();
                            } else {
                                self.reason =
                                    format!("Unsupported {kind:?} mask at element {}", cmd.element);
                                return None;
                            }
                        }
                        Effect::Project { matrix, anchor } => {
                            style.kind = 24;
                            style.args[..2].copy_from_slice(&anchor);
                            node.operands.extend(scene.matrices.get(matrix as usize)?.0);
                        }
                        Effect::Replicate { copies, frame } => {
                            style.kind = 25;
                            style.rect(frame);
                            style.flags = u32::from(copies.count);
                            style.args = [
                                copies.offset[0],
                                copies.offset[1],
                                copies.rotation,
                                copies.scale,
                                copies.delay,
                                copies.opacity_step,
                            ];
                        }
                        Effect::AlphaFilter(index) => {
                            style.kind = 26;
                            for filter in scene.filters.get(index as usize)?.filters() {
                                let stage = match filter {
                                    AlphaFilter::Morphology(radius) => [1., radius, 0., 0., 0., 0.],
                                    AlphaFilter::Blur(radius) => [2., radius, 0., 0., 0., 0.],
                                    AlphaFilter::Matrix { gain, bias, rgb: [r, g, b] } => {
                                        [3., gain, bias, r, g, b]
                                    }
                                    AlphaFilter::Clamp => [4., 0., 0., 0., 0., 0.],
                                };
                                node.operands.extend(stage);
                            }
                        }
                        Effect::Shader { .. } => {
                            self.reason = format!("Unsupported shader at element {}", cmd.element);
                            return None;
                        }
                        Effect::Mix(mode) => {
                            style.kind = 27;
                            node.name = match mode {
                                Mixing::DestinationOut => "destinationOut".into(),
                                Mixing::Copy => "copy".into(),
                                Mixing::SourceOut => {
                                    style.flags = 1;
                                    "CISourceOutCompositing".into()
                                }
                                Mixing::Mode { linear, .. } => {
                                    let props = item.properties.slice(s.session.properties())?;
                                    let blend = props
                                        .iter()
                                        .rev()
                                        .find(|p| p.key == 86 && p.action.is_none())?;
                                    let Value::String(id) = blend.value else {
                                        return None;
                                    };
                                    let name = s.session.values().string(id).ok()?;
                                    if linear {
                                        style.flags = 1;
                                        let (first, rest) = name.split_at_checked(1)?;
                                        format!("CI{}{rest}BlendMode", first.to_ascii_uppercase())
                                    } else {
                                        name.into()
                                    }
                                }
                            };
                        }
                    }
                }
                Step::Content(op) => {
                    let layer = loom_render::runtime::DisplayLayer {
                        instance: cmd.instance,
                        element: cmd.element,
                        frame: canvas,
                        clip: canvas,
                        opacity: 1.,
                        ops: 0,
                    };
                    node.resource = s.resources;
                    match op {
                        Op::Text {
                            frame,
                            color,
                            align,
                        } => {
                            style.kind = 9;
                            style.color = color;
                            style.flags = align as u32;
                            let pad = s.layout.insets(cmd.element);
                            style.frame = [
                                frame.x + pad.leading,
                                frame.y + pad.top,
                                (frame.width - pad.horizontal()).max(0.),
                                (frame.height - pad.vertical()).max(0.),
                            ];
                            let (label, spans) = s.layout.content(s.session, cmd.instance).ok()?;
                            node.name = label;
                            let props = item.properties.slice(s.session.properties())?;
                            let values = s.session.values();
                            let last = |key| {
                                props
                                    .iter()
                                    .rev()
                                    .find(|p| p.action.is_none() && p.key == key)
                                    .map(|p| p.value)
                                    .unwrap_or(Value::Null)
                            };
                            let text = |key| match last(key) {
                                Value::String(i) => values.string(i).unwrap_or(""),
                                _ => "",
                            };
                            let single_line = values.integer(last(27)) == Some(1)
                                && !node.name.contains(['\r', '\n'])
                                && props.iter().all(|p| {
                                    p.action.is_some()
                                        || matches!(p.key, 0..=28 | 38..=48 | 57 | 111)
                                        || p.key == 145
                                            && matches!(p.value, Value::Null | Value::Bool(false))
                                });
                            style.args[2] = f64::from(single_line);
                            let (base, weight) = match text(24) {
                                "largeTitle" => (26., 0.4),
                                "title" => (20., 0.3),
                                "title2" => (17., 0.3),
                                "headline" => (15., 0.3),
                                "callout" | "subheadline" => (12., 0.),
                                "caption" => (11., 0.),
                                "footnote" => (10., 0.),
                                _ => (13., 0.),
                            };
                            style.args[0] = values
                                .double(last(25))
                                .or_else(|| values.double(last(24)))
                                .filter(|v| v.is_finite())
                                .unwrap_or(base)
                                .clamp(1., 200.);
                            style.args[1] = font_weight(text(26), weight);
                            apply_uniform_span(style, spans, values, &s.layout.theme);
                        }
                        Op::Fill {
                            frame,
                            color,
                            radius,
                            ellipse,
                        } => {
                            style.kind = 1;
                            style.rect(frame);
                            style.color = color;
                            style.radii = [if ellipse {
                                0.5 * frame.width.min(frame.height)
                            } else {
                                radius
                            }; 4];
                        }
                        Op::Picture { frame, radius } => {
                            style.rect(frame);
                            style.radii = [radius; 4];
                            if let Some(slot) = page.media_slot(&layer).ok()? {
                                style.kind = 11;
                                node.name = slot.source.into_owned();
                            } else {
                                style.kind = 10;
                                node.name = page.image_name(&layer).ok()?.unwrap_or("").into();
                            }
                        }
                        Op::Vector {
                            frame,
                            picture,
                            color,
                            tint,
                        } => {
                            style.kind = 12;
                            style.rect(frame);
                            style.args[0] = picture as f64;
                            style.color = tint.unwrap_or(color);
                        }
                        Op::Corners { .. } | Op::Stroke { .. } => {
                            self.reason = format!(
                                "Unsupported content stroke or corners at element {}",
                                cmd.element
                            );
                            return None;
                        }
                    }
                }
                Step::Control { kind: loom_runtime::layout::tree::Kind::Scene3D, frame } => {
                    let picture = self.pictures.images().iter().find(|p| p.instance == cmd.instance)?;
                    style.kind = 32;
                    style.rect(frame);
                    style.args[..2].copy_from_slice(&[picture.width as f64,picture.height as f64]);
                    node.rgba = Some(picture.pixels.clone());
                }
                Step::Control { kind, frame } => {
                    if kind == loom_runtime::layout::tree::Kind::Media {
                        let layer = loom_render::runtime::DisplayLayer {
                            instance: cmd.instance,
                            element: cmd.element,
                            frame,
                            clip: canvas,
                            opacity: 1.,
                            ops: 0,
                        };
                        node.name = page.media_slot(&layer).ok()??.source.into_owned();
                        style.kind = 11;
                    } else {
                        style.kind = 13;
                    }
                    style.rect(frame);
                    style.flags = kind as u32;
                    node.resource = s.resources;
                }
                Step::Path { frame, fill: None, stroke: Some(_), .. }
                    if item.kind == Kind::Spinner as u8 =>
                {
                    if i > 0 && scene.commands.get(i - 1).is_some_and(|prior| {
                        prior.instance == cmd.instance
                            && matches!(prior.step, Step::Path { fill: None, stroke: Some(_), .. })
                    }) {
                        continue;
                    }
                    style.kind = 13;
                    style.rect(frame);
                    style.flags = Kind::Spinner as u32;
                    node.resource = s.resources;
                }
                Step::Path {
                    path,
                    frame,
                    fits,
                    fill,
                    even_odd,
                    stroke,
                } => {
                    let data = scene.paths.get(path as usize)?;
                    node.path = mac_path(data)?;
                    style.kind = 20;
                    style.rect(frame);
                    style.flags =
                        u32::from(fits) | u32::from(even_odd) << 1 | u32::from(fill.is_some()) << 2;
                    style.color = fill.unwrap_or_default();
                    if let Some(line) = stroke {
                        style.flags |= 8 | (line.cap as u32) << 4 | (line.join as u32) << 6;
                        style.radii = line.color;
                        let [start, end] = line.trim.unwrap_or([0., 1.]);
                        style.args = [line.width, start, end, line.phase, 0., 0.];
                        for &dash in line.dash.slice(&scene.dashes)? {
                            node.path.push([5., dash, 0., 0., 0., 0., 0.]);
                        }
                    }
                }
                Step::Shader { shell, shader } => {
                    let program = scene.shaders.get(shader as usize)?;
                    style.kind = 29;
                    style.shell(shell);
                    style.args[5] = scale;
                    node.resource = s.resources;
                    node.name = program.name.to_string();
                    node.operands.push(f64::from(program.seconds));
                    node.operands.extend(program.arguments.iter().flatten().copied().map(f64::from));
                }
                Step::Pattern { .. } => {
                    self.reason = format!("Unsupported wallpaper pattern at element {}", cmd.element);
                    return None;
                }
            }
            if !style
                .frame
                .iter()
                .chain(&style.args)
                .chain(&style.radii)
                .chain(&style.color)
                .chain(&node.operands)
                .all(|v| v.is_finite())
            {
                return None;
            }
            if matches!(style.kind, 9..=13) {
                style.args[5] = scale;
            }
            let ordinal = occurrences.entry((node.identity, style.kind)).or_insert(0);
            let key = (node.identity, style.kind, *ordinal);
            *ordinal += 1;
            let id = if let Some(id) = self.previous.keys.get(&key) {
                *id
            } else {
                self.next = self.next.checked_add(1)?;
                self.next
            };
            let owner = &mut tree.nodes.get_mut(parent)?.1;
            if stencil_starts.get(&parent).is_some_and(|&start| i < start) {
                owner.style.args[0] += 1.;
            }
            owner.children.push(id);
            if let Some(end) = end {
                groups.push((end, tree.nodes.len()));
            }
            tree.keys.insert(key, id);
            tree.nodes.push((id, node));
        }
        Some(tree)
    }
}

fn present(handle: u64, page: u64, scale: f64, ctx: usize, sink: Sink) -> Option<u32> {
    if !scale.is_finite() || scale <= 0. {
        return None;
    }
    let state = find::<Mutex<Presenter>>(handle)?;
    let mut state = state.try_lock().ok()?;
    state.reason.clear();
    let mut command = None;
    let snapshot = with_page_snapshot(page, |s| {
        let stamp = (s.session_id, s.revision, s.resources, scale.to_bits());
        if Some(stamp) == state.stamp {
            return Some((stamp, None));
        }
        Some((stamp, Some(state.collect(s, scale, &mut command)?)))
    });
    let Some(Some((stamp, next))) = snapshot else {
        let name = if !state.reason.is_empty() {
            std::mem::take(&mut state.reason)
        } else if let Some((index, element, instance)) = command {
            format!("Invalid display operands in command {index} at element {element}, instance {instance}")
        } else if snapshot.is_none() {
            "Rust page snapshot unavailable".into()
        } else {
            "Display surface unavailable".into()
        };
        send(sink, ctx, 7, 0, &Node { name, ..Node::default() });
        return None;
    };
    let Some(next) = next else { return Some(0) };
    let old: HashMap<_, _> = state
        .previous
        .nodes
        .iter()
        .map(|(id, n)| (*id, n))
        .collect();
    let mut changes = Vec::new();
    let mut orders = Vec::new();
    for (id, n) in &next.nodes {
        let before = old.get(id);
        if *id != 0
            && before.is_none_or(|o| {
                o.style != n.style
                    || o.pixels != n.pixels
                    || o.path != n.path
                    || o.rgba != n.rgba
                    || o.stops != n.stops
                    || o.operands != n.operands
                    || o.name != n.name
                    || o.resource != n.resource
                    || o.instance != n.instance
            })
        {
            changes.push((*id, n));
        }
        if before.map_or(&[][..], |o| o.children.as_slice()) != n.children
            || n.style.kind == 19 && before.is_none_or(|o| o.style.args[0] != n.style.args[0])
        {
            orders.push((*id, n));
        }
    }
    let gone: Vec<_> = state
        .previous
        .keys
        .iter()
        .filter(|(k, _)| !next.keys.contains_key(k))
        .map(|(_, id)| *id)
        .collect();
    let changed = !(changes.is_empty() && orders.is_empty() && gone.is_empty());
    let empty = Node::default();
    if changed {
        for &(id, n) in &changes {
            if !send(sink, ctx, 0, id, n) {
                send(sink, ctx, 6, 0, &empty);
                return None;
            }
        }
        send(sink, ctx, 1, 0, &empty);
        for (id, n) in changes {
            send(sink, ctx, 2, id, n);
        }
        for (id, n) in orders {
            send(sink, ctx, 3, id, n);
        }
        for id in gone {
            send(sink, ctx, 4, id, &empty);
        }
        send(sink, ctx, 5, 0, &empty);
    }
    state.previous = next;
    state.stamp = Some(stamp);
    Some(changed.into())
}

#[test]
fn mac_path_clears_malformed_geometry_but_keeps_the_byte_limit() {
    let limit = loom_vectors::path::MAX_BYTES;
    assert_eq!(mac_path("M0 0 H V H0 Z"), Some(Vec::new()));
    assert_eq!(mac_path(""), Some(Vec::new()));
    let mut path = String::from("M0 0 L2 3");
    path.push_str(&" ".repeat(limit - path.len()));
    assert_eq!(mac_path(&path).map(|rows| rows.len()), Some(2));
    path.push(' ');
    assert_eq!(mac_path(&path), None);
}
