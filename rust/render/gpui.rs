#![forbid(unsafe_code)]

use super::{Fill, Item, Scene, Shape, Stage, corners, finite, layer, rect, soft, stage};
use crate::desktop::{glass, media, text};
use gpui::{App, CornerCurve, Edges, Window, px, rgba};
pub use loom_render::{Frame, TableRange, list::*};

#[path = "damage.rs"]
mod damage;
pub use damage::Damage;

#[path = "resources.rs"]
pub mod resources;

#[derive(Default)]
pub struct Presenter {
    stage: Stage,
    scene: Option<Scene>,
    last: Option<(Surface, Revision)>,
}

impl Presenter {
    pub fn present(
        &mut self,
        window: &mut Window,
        app: &mut App,
        surface: Surface,
        revision: Revision,
        list: DisplayList<'_>,
    ) -> Result<Damage, Error> {
        if self.last == Some((surface, revision)) {
            return Ok(Damage::None);
        }
        text::install(window.text_system().clone());
        media::sweep(app, window);
        let damage = self.update(surface, revision, list);
        media::read_asked();
        if damage.as_ref().is_ok_and(|damage| *damage != Damage::None) {
            self.paint(window, app);
        }
        damage
    }

    pub fn invalidate(&mut self) {
        self.last = None;
    }

    pub fn update(
        &mut self,
        surface: Surface,
        revision: Revision,
        list: DisplayList<'_>,
    ) -> Result<Damage, Error> {
        if self.last == Some((surface, revision)) {
            return Ok(Damage::None);
        }
        surface.validate()?;
        list.validate()?;
        let effects = glass::loom_glass_supported();
        glass::set_window_effects(surface.effects);
        super::swap(&mut self.stage);
        super::begin(rect(0., 0., surface.width, surface.height), surface.scale);
        let compiled = Batch::new(list, surface.effects).draw(list.commands, 1.);
        let committed = compiled.map(|()| {
            let next = super::end();
            let same_environment = self.last.is_some_and(|(previous, stamp)| {
                previous == surface
                    && stamp.session == revision.session
                    && stamp.resources == revision.resources
            });
            let changed = self
                .scene
                .as_ref()
                .filter(|_| same_environment)
                .map_or(Damage::Full, |old| damage::changed(old, &next, surface));
            self.scene = Some(next);
            self.last = Some((surface, revision));
            changed
        });
        super::swap(&mut self.stage);
        glass::set_window_effects(effects);
        if committed.is_err() {
            self.stage = Stage::default();
        }
        committed
    }

    pub fn paint(&mut self, window: &mut Window, app: &mut App) {
        super::swap(&mut self.stage);
        super::sweep(app, window);
        if let Some(scene) = &self.scene {
            scene.paint(window, app);
        }
        super::swap(&mut self.stage);
    }
}

impl Drop for Presenter {
    fn drop(&mut self) {
        super::swap(&mut self.stage);
        drop(self.scene.take());
        super::swap(&mut self.stage);
    }
}

fn placement(f: Frame) -> [f32; 4] {
    [f.x as f32, f.y as f32, f.width as f32, f.height as f32]
}

fn faded(color: u32, opacity: f64) -> u32 {
    if opacity == 1. {
        return color;
    }
    let alpha = (f64::from(color & 255) / 255. * opacity * 255.).round() as u32;
    color & !255 | alpha
}

struct Batch<'a> {
    list: DisplayList<'a>,
    effects: bool,
    remaining: usize,
}

impl<'a> Batch<'a> {
    fn new(list: DisplayList<'a>, effects: bool) -> Self {
        Self {
            list,
            effects,
            remaining: MAX_COMMANDS * 2,
        }
    }

    fn quad(&self, stage: &mut Stage, q: Quad, opacity: f64) {
        let [x, y, w, h] = placement(q.shape.frame);
        let bounds = rect(x, y, w, h);
        let Some(clip) = stage.visible_clip(Some(bounds)) else {
            return;
        };
        let [a, b, c, d] = q.shape.radii;
        let color = |color| rgba(faded(color, opacity)).into();
        let fill = match q
            .gradient
            .and_then(|g| g.stops.slice(self.list.stops).map(|stops| (g.angle, stops)))
        {
            None | Some((_, [])) => Fill::Solid(color(q.color)),
            Some((_, [stop])) => Fill::Solid(color(stop.color)),
            Some((angle, stops)) => {
                let start = stage.frame.stops.len() as u32;
                stage.frame.stops.extend(
                    stops
                        .iter()
                        .map(|stop| (finite(stop.at), color(stop.color))),
                );
                Fill::Gradient {
                    angle: finite(angle),
                    start,
                    len: stops.len() as u16,
                }
            }
        };
        let edges = Edges::all(px(finite(q.border).max(0.)));
        let curve = if q.shape.smooth {
            CornerCurve::Continuous
        } else {
            CornerCurve::Circular
        };
        stage.frame.items.push(Item {
            clip,
            curve,
            shape: Shape::Quad(
                bounds,
                corners(a, b, c, d),
                fill,
                edges,
                color(q.border_color),
            ),
        });
    }

    fn draw(&mut self, mut commands: &[Command], opacity: f64) -> Result<(), Error> {
        while let Some((&head, rest)) = commands.split_first() {
            if let Command::Quad(_) = head {
                let count = commands
                    .iter()
                    .take_while(|c| matches!(c, Command::Quad(_)))
                    .count();
                self.spend(count)?;
                stage(|s| {
                    for cmd in &commands[..count] {
                        if let Command::Quad(i) = *cmd {
                            self.quad(s, self.list.quads[i as usize], opacity);
                        }
                    }
                });
                commands = &commands[count..];
                continue;
            }
            self.spend(1)?;
            commands = rest;
            match head {
                Command::Quad(_) => unreachable!(),
                Command::Group { layer, children } => {
                    let (inside, after) = rest.split_at(children as usize);
                    self.group(self.list.layers[layer as usize], inside, opacity)?;
                    commands = after;
                }
                Command::Shadow(i) => {
                    let s = self.list.shadows[i as usize];
                    let [x, y, w, h] = placement(s.shape.frame);
                    let [a, b, c, d] = s.shape.radii;
                    super::loom_smooth_corners(s.shape.smooth);
                    super::loom_shadow(
                        x,
                        y,
                        w,
                        h,
                        a,
                        b,
                        c,
                        d,
                        s.offset[0],
                        s.offset[1],
                        s.blur,
                        s.spread,
                        s.inset,
                        faded(s.color, opacity),
                    );
                }
                Command::Text(i) => {
                    let t = self.list.text[i as usize];
                    if text::block(t.block).is_none() {
                        return Err(Error::Resource);
                    }
                    super::loom_text_paint(
                        t.block,
                        t.line,
                        t.x,
                        t.baseline,
                        t.scale,
                        (f64::from(t.opacity) * opacity) as f32,
                        t.tint.is_some(),
                        t.tint.unwrap_or(0),
                    );
                }
                Command::Picture(i) => {
                    let p = self.list.pictures[i as usize];
                    let [x, y, w, h] = placement(p.shape.frame);
                    let [ix, iy, iw, ih] = placement(p.image);
                    let [a, b, c, d] = p.shape.radii;
                    super::loom_smooth_corners(p.shape.smooth);
                    let drawn = media::loom_image_paint(
                        p.handle,
                        p.time,
                        x,
                        y,
                        w,
                        h,
                        ix,
                        iy,
                        iw,
                        ih,
                        a,
                        b,
                        c,
                        d,
                        p.tint,
                        (f64::from(p.opacity) * opacity) as f32,
                        p.grows,
                    );
                    super::loom_smooth_corners(false);
                    if !drawn {
                        return Err(Error::Resource);
                    }
                }
                Command::GradientPicture(i) => {
                    let p = self.list.gradients[i as usize];
                    let steady = |v: f64| ((v * 1_048_576.).round() / 1_048_576. + 0.) as f32;
                    let radius = p
                        .radius
                        .map(|r| r.map(|v| steady(v).max(1. / 1_048_576.)))
                        .unwrap_or([0.; 2]);
                    let color_alpha = if p.radius.is_some() { 1. } else { opacity };
                    let image_alpha = if p.radius.is_some() {
                        opacity as f32
                    } else {
                        1.
                    };
                    let stops = p
                        .gradient
                        .stops
                        .slice(self.list.stops)
                        .ok_or(Error::Index)?;
                    stage(|stage| {
                        stage.stops.clear();
                        stage.angle = finite(p.gradient.angle);
                        stage.stops.extend(stops.iter().map(|stop| {
                            (finite(stop.at), rgba(faded(stop.color, color_alpha)).into())
                        }));
                    });
                    if !super::conic::aligned(
                        placement(p.shape.frame),
                        p.center.map(steady),
                        radius,
                        p.shape.radii,
                        image_alpha,
                    ) {
                        return Err(Error::Effect);
                    }
                }
                Command::Glass(i) => {
                    let g = self.list.glass[i as usize];
                    if self.effects {
                        if opacity != 1. {
                            return Err(Error::Effect);
                        }
                        let bytes = g.program.slice(self.list.programs).ok_or(Error::Index)?;
                        if !glass::loom_glass(bytes.into()) {
                            return Err(Error::Effect);
                        }
                    } else {
                        stage(|s| self.quad(s, g.panel, opacity));
                    }
                }
            }
        }
        Ok(())
    }

    fn spend(&mut self, count: usize) -> Result<(), Error> {
        self.remaining = self.remaining.checked_sub(count).ok_or(Error::Limit)?;
        Ok(())
    }

    fn group(&mut self, layer: Layer, children: &[Command], opacity: f64) -> Result<(), Error> {
        match layer {
            Layer::Opacity(0.) => Ok(()),
            Layer::Opacity(1.) | Layer::Blur(0.) => self.draw(children, opacity),
            Layer::Opacity(alpha) => {
                if children.len() > 1 && layer::loom_fade_begin() {
                    self.draw(children, 1.)?;
                    if layer::loom_fade_end((opacity * f64::from(alpha)) as f32) {
                        return Ok(());
                    }
                }
                self.draw(children, opacity * f64::from(alpha))
            }
            Layer::Clip(f) => {
                let [x, y, w, h] = placement(f);
                super::loom_clip_push(x, y, w, h);
                self.draw(children, opacity)?;
                super::loom_clip_pop();
                Ok(())
            }
            Layer::RoundedClip(s) => {
                let [x, y, w, h] = placement(s.frame);
                let [a, b, c, d] = s.radii;
                super::loom_clip_push(x, y, w, h);
                layer::loom_round_begin();
                self.draw(children, opacity)?;
                layer::loom_round_end(x, y, w, h, a, b, c, d, s.smooth);
                super::loom_clip_pop();
                Ok(())
            }
            Layer::Transform(t) => {
                if !soft::loom_turn_begin() {
                    return Err(Error::Effect);
                }
                self.draw(children, 1.)?;
                if !soft::loom_turn_end(
                    t.a as f32,
                    t.b as f32,
                    t.c as f32,
                    t.d as f32,
                    t.tx as f32,
                    t.ty as f32,
                    opacity as f32,
                ) {
                    return Err(Error::Effect);
                }
                Ok(())
            }
            Layer::Blur(sigma) => {
                soft::loom_blur_begin();
                self.draw(children, opacity)?;
                if !soft::loom_blur_end(sigma) {
                    return Err(Error::Effect);
                }
                Ok(())
            }
        }
    }
}

#[cfg(all(test, feature = "capture"))]
#[path = "gpui_tests.rs"]
mod tests;

pub fn window_surface(window: &Window) -> Surface {
    let size = window.viewport_size();
    Surface {
        width: size.width.into(),
        height: size.height.into(),
        scale: window.scale_factor(),
        effects: window.supports_backdrop_effects()
            && glass::is_allowed()
            && window
                .gpu_specs()
                .is_some_and(|gpu| !gpu.is_software_emulated),
    }
}
