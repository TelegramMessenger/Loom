mod border;
use crate::{LoomBridgeAnswer, find, keep, with_page_snapshot};
use loom_render::page_paint::PagePaint;
use loom_runtime::display::{AlphaFilter, Effect, MaskKind, MaskOperand, Mixing, Op, Outline, Scene, Shell, Step};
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
    fn control(&mut self, frame: Frame, kind: u8) {
        self.kind = 13;
        self.rect(frame);
        self.flags = u32::from(kind);
    }

    fn moving_mask(&mut self, bounds: Frame, operand: &MaskOperand) -> Option<()> {
        self.kind = 33;
        self.rect(bounds);
        match operand {
            MaskOperand::Sweep { thinking, band, alpha, period } => {
                let default = if *thinking { bounds.width.max(80.) } else { 80. };
                let band = band.unwrap_or(default).max(1.);
                let travel = bounds.width + band;
                let width = bounds.width + 2. * travel;
                let dip = if width > 0. { band / 2. / width } else { 0. };
                self.color = [1., alpha.clamp(0., 1.), 1., 1.];
                self.radii = [0.5 - dip, 0.5, 0.5 + dip, period.clamp(0.05, 60.)];
                self.args = [bounds.x - band / 2., bounds.y + bounds.height / 2.,
                             width, bounds.height, travel, 0.];
                self.flags = u32::from(*thinking);
            }
            MaskOperand::Shimmer => {
                self.color = [0.35, 1., 0.35, 1.];
                self.radii = [0., 0.15, 0.3, 1.6];
                self.args = [-0.6, -0.3, 0., 1., 1.3, 1.6];
                self.flags = 2;
            }
            _ => return None,
        }
        Some(())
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
    look: u64,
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
    underlays: std::collections::HashSet<(u64, u64)>,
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

fn snapped(frame: Frame, scale: f64) -> Frame {
    let edge = |v: f64| (v * scale).round() / scale;
    let (x, y) = (edge(frame.x), edge(frame.y));
    Frame {
        x,
        y,
        width: (edge(frame.x + frame.width) - x).max(0.),
        height: (edge(frame.y + frame.height) - y).max(0.),
    }
}

fn wallpaper_axis(
    size: [f64; 2],
    direction: [f64; 2],
    stops: &mut [[f64; 5]],
) -> Option<([f64; 2], [f64; 2])> {
    let [first, last] = stops else { return None };
    let [x, y] = [size[0] * direction[0], size[1] * direction[1]];
    let span = x.abs() + y.abs();
    let norm = x * x + y * y;
    if !(norm > 0. && last[0] > first[0]) {
        return None;
    }
    let point = |at: f64| {
        let offset = (at - 0.5) * span;
        [0.5 + x * offset / norm, 0.5 + y * offset / norm]
    };
    let axis = (point(first[0]), point(last[0]));
    first[0] = 0.;
    last[0] = 1.;
    Some(axis)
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

fn mac_path(data: Outline<'_>) -> Option<Vec<[f64; 7]>> {
    use loom_vectors::path::{CLOSE, CUBIC, LINE, MOVE, QUAD};
    let (path, whole) = data.prefix()?;
    if !whole {
        return Some(Vec::new());
    }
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
        let mut outside_shimmers = std::collections::HashSet::new();
        let mut gradient_tracks = std::collections::HashSet::new();
        if !scene.missing.is_empty() {
            const KEYFRAMES: u16 = 72;
            const GRADIENT: u16 = 75;
            const MASK: u16 = 79;
            const PARTICLES: u16 = 82;
            const SHADER: u16 = 135;
            let native: std::collections::HashSet<_> = scene
                .commands
                .iter()
                .filter_map(|cmd| match cmd.step {
                    Step::Fill { .. }
                        if s.session.instances().get(cmd.instance as usize)?.kind == Kind::Rect as u8 =>
                    {
                        Some((cmd.element, GRADIENT))
                    }
                    Step::Shade { .. } => {
                        let item = s.session.instances().get(cmd.instance as usize)?;
                        if item.kind != Kind::Rect as u8 {
                            return None;
                        }
                        let props = item.properties.slice(s.session.properties())?;
                        let prop = props.iter().rev().find(|p| p.action.is_none() && p.key == KEYFRAMES)?;
                        let Value::Record(record) = prop.value else { return None };
                        let values = s.session.values();
                        let (keys, fields) = values.record(record).ok()?;
                        keys.iter().zip(fields).any(|(&key, field)| {
                            matches!(values.string(key), Ok("gradientColors" | "gradientStops"))
                                && matches!(field, Value::List(range) if range.count >= 2)
                        }).then_some((cmd.element, KEYFRAMES))
                    }
                    Step::Control { kind: Kind::Particles, .. } => Some((cmd.element, PARTICLES)),
                    Step::Shader { .. } => Some((cmd.element, SHADER)),
                    Step::Group {
                        effect: Effect::Mask { kind: MaskKind::Sweep | MaskKind::Shimmer, .. },
                        ..
                    } => Some((cmd.element, MASK)),
                    _ => None,
                })
                .collect();
            for &(element, key) in &scene.missing {
                if !native.contains(&(element, key)) {
                    self.reason = format!("Missing display operands {key:#x} at element {element}");
                    return None;
                }
                if key == GRADIENT {
                    outside_shimmers.insert(element);
                } else if key == KEYFRAMES {
                    gradient_tracks.insert(element);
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
        let initial = self.stamp.is_none_or(|stamp| stamp.0 != s.session_id);
        let mut first_child = HashMap::new();
        let mut clip_fill = None;
        let mut clip_borders = std::collections::HashSet::new();
        let mut toggle_shadow = None;
        let page = PagePaint::new(s.session);
        let glass: HashMap<usize, usize> = scene
            .glass
            .iter()
            .map(|(range, _)| (range.start as usize, (range.start + range.count) as usize))
            .collect();
        let mut painted = 0;
        for (i, cmd) in scene.commands.iter().enumerate() {
            *command = Some((i, cmd.element, cmd.instance));
            while groups.last().is_some_and(|p| p.0 == i) {
                groups.pop();
            }
            if i < painted || clip_borders.remove(&i) {
                continue;
            }
            let mut panel = None;
            if let Some(&end) = glass.get(&i) {
                painted = end;
                panel = scene.commands[i..end].iter().find_map(|c| match c.step {
                    Step::Fill { shell, .. } => Some(shell),
                    _ => None,
                });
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
                _ if panel.is_some() => {
                    style.kind = 40;
                    style.rect(panel?.frame);
                    node.resource = s.resources;
                }
                Step::Fill { shell, .. } if outside_shimmers.contains(&cmd.element) => {
                    style.control(shell.frame, item.kind);
                    node.resource = s.resources;
                }
                Step::Shade { .. } if outside_shimmers.contains(&cmd.element) => continue,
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
                Step::Shade { shell, .. } if gradient_tracks.contains(&cmd.element) => {
                    style.control(shell.frame, item.kind);
                    node.resource = s.resources;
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
                                if s.layout.has_wallpaper(cmd.element) {
                                    let (start, end) = wallpaper_axis([w, h], [dx, dy], &mut node.stops)?;
                                    Shape::Axial { start, end }
                                } else {
                                    let half = (dx.abs() * w + dy.abs() * h) / 2.;
                                    let (x, y) = (half * dx / w, half * dy / h);
                                    Shape::Axial {
                                        start: [0.5 - x, 0.5 - y],
                                        end: [0.5 + x, 0.5 + y],
                                    }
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
                    let uniform = shell.radii.iter().all(|&r| r == shell.radii[0]);
                    let hard = uniform && shell.radii[0] > 0. && hard_edges()?;
                    if scene.commands.get(i + 1).is_some_and(|next| {
                        next.instance == cmd.instance
                            && matches!(next.step, Step::Group { effect: Effect::Clip(clip), .. } if clip == shell)
                    }) {
                        clip_fill = Some((i + 1, color, hard));
                        continue;
                    }
                    style.kind = if uniform { 28 } else { 1 };
                    style.shell(shell);
                    if uniform && item.kind == Kind::SearchField as u8
                        && scene.commands.get(i + 1).is_some_and(|next| {
                            next.instance == cmd.instance
                                && matches!(next.step, Step::Control { kind: Kind::SearchField, frame } if frame == shell.frame)
                        })
                    {
                        style.flags |= 4;
                    }
                    style.flags |= u32::from(hard) << 1;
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
                    if item.kind == Kind::SearchField as u8 {
                        style.flags |= 4;
                    }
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
                Step::Shader { shell, shader }
                | Step::Group { effect: Effect::Shader { shell, shader }, .. } => {
                    let program = scene.shaders.get(shader as usize)?;
                    style.kind = if let Step::Group { end: stop, .. } = cmd.step {
                        end = Some(stop as usize);
                        41
                    } else {
                        29
                    };
                    style.shell(shell);
                    style.args[5] = scale;
                    node.resource = s.resources;
                    node.name = program.name.to_string();
                    node.operands.push(f64::from(program.seconds));
                    node.operands.extend(program.arguments.iter().flatten().copied().map(f64::from));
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
                                let edge = stop as usize;
                                if shell.radii.iter().all(|&r| r == shell.radii[0])
                                    && let Some(next) = scene.commands.get(edge)
                                    && next.instance == cmd.instance
                                    && let Step::Border { shell: panel, stroke } = next.step
                                    && panel == shell && stroke.dash.count == 0 && stroke.trim.is_none()
                                {
                                    style.args[0] = metrics.stroke(stroke.width);
                                    style.args[1..5].copy_from_slice(&stroke.color);
                                    clip_borders.insert(edge);
                                }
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
                            if matches!(kind, MaskKind::Sweep | MaskKind::Shimmer) {
                                style.moving_mask(bounds, scene.masks.get(operand as usize)?)?;
                            } else if kind == MaskKind::Content {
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
                                node.path = mac_path(Outline::Text(data))?;
                                if !outline.is_empty() {
                                    style.flags |= (*cap as u32) << 4 | (*join as u32) << 6;
                                    node.path.extend(outline.iter().map(|&width| [6., width, 0., 0., 0., 0., 0.]));
                                }
                            } else if let Some(shell) = kind.shell(bounds) {
                                style.kind = 14;
                                style.shell(shell);
                            } else if let Some(loom_runtime::display::MaskOperand::Image {
                                name,
                                asset_scale,
                                ..
                            }) = scene.masks.get(operand as usize)
                            {
                                style.kind = 18;
                                style.rect(bounds);
                                style.args[0] = f64::from(cmd.element);
                                style.args[1] = asset_scale.unwrap_or(1.);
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
                        Effect::Shader { .. } => return None,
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
                    let props = item.properties.slice(s.session.properties())?;
                    let last = |key| {
                        props
                            .iter()
                            .rev()
                            .find(|p| p.action.is_none() && p.key == key)
                            .map(|p| p.value)
                            .unwrap_or(Value::Null)
                    };
                    let snap = !s.layout.moves(cmd.element)
                        && last(loom_runtime::layout::style::key::PIXEL_SNAP) != Value::Bool(false);
                    let content_frame = |frame| if snap { snapped(frame, scale) } else { frame };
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
                            let frame = content_frame(frame);
                            style.rect(content_frame(Frame {
                                x: frame.x + pad.leading,
                                y: frame.y + pad.top,
                                width: (frame.width - pad.horizontal()).max(0.),
                                height: (frame.height - pad.vertical()).max(0.),
                            }));
                            let (label, spans) = s.layout.content(s.session, cmd.instance).ok()?;
                            node.name = label;
                            let values = s.session.values();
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
                            style.radii = [radius; 4];
                            if let Some(slot) = page.media_slot(&layer).ok()? {
                                style.rect(frame);
                                style.kind = 11;
                                node.name = slot.source.into_owned();
                            } else {
                                style.kind = 10;
                                style.rect(content_frame(frame));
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
                        style.rect(frame);
                        style.flags = kind as u32;
                    } else {
                        style.control(frame, kind as u8);
                    }
                    node.resource = s.resources;
                }
                Step::Path { frame, fill: None, stroke: Some(_), .. }
                    if item.kind == Kind::Spinner as u8 || item.kind == Kind::InfiniteProgress as u8 =>
                {
                    if i > 0 && scene.commands.get(i - 1).is_some_and(|prior| {
                        prior.instance == cmd.instance
                            && matches!(prior.step, Step::Path { fill: None, stroke: Some(_), .. })
                    }) {
                        continue;
                    }
                    style.control(frame, item.kind);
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
                    let data = scene.outline(path)?;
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
                Step::Pattern { shell, pattern, frame } => {
                    let pattern = scene.patterns.get(pattern as usize)?;
                    let Some(size) = pattern.size else {
                        self.reason = format!("Missing wallpaper image size at element {}", cmd.element);
                        return None;
                    };
                    let tiles = pattern.tiles(size, frame);
                    if tiles.is_empty() {
                        self.reason = format!("Invalid wallpaper size at element {}", cmd.element);
                        return None;
                    }
                    style.kind = 42;
                    style.shell(shell);
                    style.args[0] = pattern.opacity;
                    style.args[1] = f64::from(pattern.blends);
                    style.args[2] = f64::from(cmd.element);
                    style.args[5] = scale;
                    node.resource = s.resources;
                    if let Some(name) = &pattern.name {
                        node.name = name.to_string();
                    }
                    for tile in tiles {
                        node.operands.extend([
                            tile.x - shell.frame.x,
                            tile.y - shell.frame.y,
                            tile.width,
                            tile.height,
                        ]);
                    }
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
            if matches!(style.kind, 9..=13 | 40) {
                style.args[5] = scale;
                use std::hash::{DefaultHasher, Hash, Hasher};
                let mut hasher = DefaultHasher::new();
                crate::page::host::element(s.session, cmd.instance).hash(&mut hasher);
                node.look = hasher.finish();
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
            let mut ancestor = item.parent;
            while let Some(container) = ancestor {
                let std::collections::hash_map::Entry::Vacant(start) = first_child.entry((parent, container)) else {
                    break;
                };
                start.insert((owner.children.len(), node.identity));
                ancestor = s.session.instances().get(container as usize)?.parent;
            }
            const BORDER_SIDES: u16 = 110;
            if matches!(cmd.step, Step::Fill { .. })
                && let Some((index, child)) = first_child.get_mut(&(parent, cmd.instance))
                && (initial || self.previous.underlays.contains(&(node.identity, *child)))
                && item.properties.slice(s.session.properties())?.iter().any(|p| {
                    p.key == BORDER_SIDES && p.action.is_none() && p.value != Value::Null
                })
            {
                tree.underlays.insert((node.identity, *child));
                owner.children.insert(*index, id);
                *index += 1;
            } else {
                owner.children.push(id);
            }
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
                    || o.look != n.look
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
    assert_eq!(mac_path("M0 0 H V H0 Z".into()), Some(Vec::new()));
    assert_eq!(mac_path("".into()), Some(Vec::new()));
    let mut path = String::from("M0 0 L2 3");
    path.push_str(&" ".repeat(limit - path.len()));
    assert_eq!(mac_path(path.as_str().into()).map(|rows| rows.len()), Some(2));
    path.push(' ');
    assert_eq!(mac_path(path.as_str().into()), None);
}

#[test]
fn mac_moving_mask_geometry_and_limits() {
    let bounds = Frame { x: 7., y: 13., width: 120., height: 30. };
    let mut style = Style::default();
    let pending = MaskOperand::Sweep {
        thinking: false, band: None, alpha: 0.3, period: 1.,
    };
    assert_eq!(style.moving_mask(bounds, &pending), Some(()));
    assert_eq!(style.args, [-33., 28., 520., 30., 200., 0.]);
    assert_eq!(style.radii, [0.5 - 40. / 520., 0.5, 0.5 + 40. / 520., 1.]);
    let thinking = MaskOperand::Sweep {
        thinking: true, band: None, alpha: 2., period: -1.,
    };
    assert_eq!(style.moving_mask(bounds, &thinking), Some(()));
    assert_eq!(style.args, [-53., 28., 600., 30., 240., 0.]);
    assert_eq!(style.color[1], 1.);
    assert_eq!(style.radii[3], 0.05);
    let narrow = MaskOperand::Sweep {
        thinking: true, band: Some(0.5), alpha: -1., period: 61.,
    };
    assert_eq!(style.moving_mask(bounds, &narrow), Some(()));
    assert_eq!(style.args, [6.5, 28., 362., 30., 121., 0.]);
    assert_eq!(style.color[1], 0.);
    assert_eq!(style.radii[3], 60.);
    assert_eq!(style.moving_mask(bounds, &MaskOperand::Shimmer), Some(()));
    assert_eq!(style.radii, [0., 0.15, 0.3, 1.6]);
    assert_eq!(style.args, [-0.6, -0.3, 0., 1., 1.3, 1.6]);
}

#[test]
fn wallpaper_axis_preserves_the_ramp_beyond_the_clip() {
    let mut stops = [[-0.375, 1., 0., 0., 1.], [1.375, 0., 1., 0., 1.]];
    assert_eq!(
        wallpaper_axis([400., 700.], [1., 0.], &mut stops),
        Some(([-0.375, 0.5], [1.375, 0.5]))
    );
    assert_eq!(stops, [[0., 1., 0., 0., 1.], [1., 0., 1., 0., 1.]]);
    assert_eq!(
        wallpaper_axis([400., 200.], [0.5, -1.], &mut stops),
        Some(([0., 1.], [1., 0.]))
    );
    assert_eq!(wallpaper_axis([0.; 2], [1., 0.], &mut stops), None);
    assert_eq!(wallpaper_axis([10.; 2], [1., 0.], &mut []), None);
}

#[test]
fn static_content_rounds_opposite_edges_at_the_backing_scale() {
    let frame = Frame { x: -1.5, y: 2.25, width: 3.75, height: 2.25 };
    let one = snapped(frame, 1.);
    assert_eq!([one.x, one.y, one.width, one.height], [-2., 2., 4., 3.]);
    let two = snapped(frame, 2.);
    assert_eq!([two.x, two.y, two.width, two.height], [-1.5, 2.5, 4., 2.]);
}
