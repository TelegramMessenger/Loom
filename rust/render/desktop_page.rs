#[path = "desktop_rows.rs"]
mod desktop_rows;
#[path = "desktop_text.rs"]
mod desktop_text;
use super::{Error, Presenter, Revision, Scene, Surface, TableRange, resources};
use loom_render::{
    bindings::{HostedRevisions, PageResources, PageScene, Prepared},
    page_paint::PagePaint,
    page_text::TextRequest,
    runtime::{HostedPage, Snapshot, packed},
    text::Value,
};

#[derive(Default)]
pub struct NativePage {
    reported: std::collections::HashSet<String>,
    paragraphs: resources::Paragraphs,
    resources: PageResources,
    blocks: Vec<resources::ShapedText>,
    pictures: resources::NamedPictures,
}

fn face<'a>(request: &TextRequest<'a>) -> Result<resources::Face<'a>, Error> {
    let mut size = 13.;
    let mut weight = 400.;
    let mut family = ".SystemUIFont";
    let mut flags = 0;
    let mut explicit_size = None;
    let mut explicit_weight = None;
    for property in request.properties.iter().filter(|p| p.action.is_none()) {
        let value = property.value;
        let text = if let Value::String(id) = value {
            request.values.string(id).map_err(|_| Error::Resource)?
        } else {
            ""
        };
        match property.key {
            24 if matches!(value, Value::String(_)) => {
                (size, weight) = match text {
                    "largeTitle" => (26., 700.),
                    "title" => (20., 600.),
                    "title2" => (17., 600.),
                    "headline" => (15., 600.),
                    "callout" | "subheadline" => (12., 400.),
                    "caption" => (11., 400.),
                    "footnote" => (10., 400.),
                    _ => (13., 400.),
                };
            }
            24 => size = request.values.double(value).unwrap_or(size),
            25 => explicit_size = request.values.double(value),
            26 if !text.is_empty() => {
                explicit_weight = Some(desktop_text::weight(text).ok_or(Error::Resource)?)
            }
            53 if text == "digits" => flags |= 8,
            53 if value == Value::Bool(true) => family = desktop_text::monospaced(),
            54 if value == Value::Bool(true) => flags |= 4,
            55 if value == Value::Bool(true) => flags |= 2,
            _ => {}
        }
    }
    Ok(resources::Face {
        family,
        size: explicit_size.unwrap_or(size).clamp(1., 200.) as f32,
        weight: explicit_weight.unwrap_or(weight),
        flags,
        color: packed(request.color, 1.),
    })
}

impl NativePage {
    fn report_slot(&mut self, name: &str) {
        let message = format!("hosted slot {name}");
        if self.reported.insert(message.clone()) {
            eprintln!("missing {message}");
        }
    }

    fn prepare(&mut self, snapshot: &Snapshot<'_, '_>) -> Result<(), Error> {
        self.prepare_resources(snapshot, false)
            .map_err(|(_, error)| error)
    }

    pub fn proof_scene<'a>(
        &'a mut self,
        snapshot: &Snapshot<'a, '_>,
    ) -> Result<PageScene<'a>, String> {
        self.prepare_resources(snapshot, true)
            .map_err(|(kind, error)| format!("{kind}: {error:?}"))?;
        let paint = PagePaint::new(snapshot.session);
        for layer in snapshot
            .display
            .layers
            .iter()
            .filter(|layer| layer.opacity > 0.)
        {
            if let Some(slot) = paint
                .media_slot(layer)
                .map_err(|e| format!("hosted slot: {e:?}"))?
                && !slot.source.is_empty()
            {
                return Err(format!("hosted slot {}", slot.source));
            }
        }
        Ok(self.resources.scene(snapshot, Prepared::default()))
    }

    fn prepare_resources(
        &mut self,
        snapshot: &Snapshot<'_, '_>,
        strict: bool,
    ) -> Result<(), (String, Error)> {
        if self.resources.text.revision() != Some(snapshot.into()) {
            for layer in snapshot
                .display
                .layers
                .iter()
                .filter(|layer| layer.opacity > 0.)
            {
                let instance = snapshot
                    .session
                    .instances()
                    .get(layer.instance as usize)
                    .ok_or_else(|| ("text instance".into(), Error::Index))?;
                let props = instance
                    .properties
                    .slice(snapshot.session.properties())
                    .ok_or_else(|| ("text properties".into(), Error::Index))?;
                if props.iter().any(|p| {
                    matches!(p.key, 164 | 241 | 244 | 286)
                        && !matches!(p.value, Value::Null | Value::Bool(false))
                }) {
                    return Err(("protected capture".into(), Error::Resource));
                }
            }
            self.blocks.clear();
            let mut palette = snapshot.layout.theme.clone();
            let mut resource = None;

            self.resources
                .text
                .prepare(snapshot, |request, output| {
                    match desktop_rows::shape(
                        &mut self.paragraphs,
                        &request,
                        output,
                        &mut palette,
                        |kind, name| {
                            let message = format!(
                                "{kind} {}",
                                name.chars()
                                    .filter(|c| !c.is_control())
                                    .take(128)
                                    .collect::<String>()
                            );
                            if strict {
                                resource = Some(message);
                                return Err(Error::Resource);
                            }
                            if self.reported.len() < 4096 && self.reported.insert(message.clone()) {
                                eprintln!("missing {message}");
                            }
                            Ok(())
                        },
                    ) {
                        Ok(block) => self.blocks.push(block),
                        Err(Error::Resource) if !strict => {
                            if self.reported.insert("text rows".into()) {
                                eprintln!("missing text rows in desktop page");
                            }
                        }
                        Err(error) => return Err(error),
                    }
                    Ok(())
                })
                .map_err(|e| (resource.unwrap_or_else(|| "text rows".into()), e))?;
        }
        self.pictures.prepare(&mut self.resources.images, snapshot)
            .map_err(|e| ("picture placement".into(), e))?;
        if strict && let Some(name) = self.pictures.missing.first() {
            return Err((format!("picture {name}"), Error::Resource));
        }
        Ok(())
    }
}

#[derive(Default)]
pub(crate) struct DesktopPage {
    root: NativePage,
    children: Vec<(String, u64, NativePage)>,
    empty: Vec<String>,
    empty_used: usize,
    used: usize,
    revisions: HostedRevisions,
    presenter: Presenter,
    pending: Option<Scene>,
    last: Option<(Surface, Revision)>,
}

impl DesktopPage {
    pub(crate) fn begin(&mut self) {
        self.pending = None;
        self.used = 0;
        self.empty_used = 0;
    }
    pub(crate) fn child(&mut self, name: &str, handle: u64) -> bool {
        if name.is_empty()
            || name.len() > 4096
            || self.used + self.empty_used >= 64
            || self.empty[..self.empty_used]
                .iter()
                .any(|slot| slot == name)
            || self.children[..self.used]
                .iter()
                .any(|c| c.0 == name || c.1 == handle)
        {
            return false;
        }
        if handle == 0 {
            if self.empty_used == self.empty.len() {
                self.empty.push(name.to_owned());
                self.last = None;
            } else if self.empty[self.empty_used] != name {
                self.empty[self.empty_used] = name.to_owned();
                self.last = None;
            }
            self.empty_used += 1;
            return true;
        }
        if self.used == self.children.len() {
            self.last = None;
            self.children
                .push((name.to_owned(), handle, NativePage::default()));
        } else if self.children[self.used].0 != name || self.children[self.used].1 != handle {
            self.last = None;
            self.children[self.used] = (name.to_owned(), handle, NativePage::default());
        }
        self.used += 1;
        true
    }

    pub(crate) fn draw(&mut self, handle: u64, surface: Surface) -> Result<(), Error> {
        if self.empty.len() != self.empty_used {
            self.last = None;
            self.empty.truncate(self.empty_used);
        }
        if self.children.len() != self.used {
            self.last = None;
            self.children.truncate(self.used);
        }
        self.pending = None;
        loom_bridge::with_page_snapshot(handle, |snapshot| {
            let stamp = (surface, Revision::from(&snapshot));
            if self.last == Some(stamp)
                && self.children.iter().all(|(_, id, page)| {
                    loom_bridge::with_page_snapshot(*id, |s| {
                        page.resources.text.revision() == Some((&s).into())
                    }) == Some(true)
                })
            {
                self.pending = self.presenter.scene.clone();
                return Ok(());
            }
            self.last = None;
            self.root.prepare(&snapshot)?;
            let paint = PagePaint::new(snapshot.session);
            let mut slots = Vec::new();
            for layer in &snapshot.display.layers {
                if let Some(slot) = paint.media_slot(layer)? {
                    if let Some(index) = self.children.iter().position(|c| c.0 == slot.source) {
                        slots.push((layer.instance, index));
                    } else if layer.opacity > 0.
                        && !slot.source.is_empty()
                        && !self.empty.iter().any(|s| s == slot.source.as_ref())
                    {
                        self.root.report_slot(&slot.source);
                    }
                }
            }
            slots.sort_unstable();
            borrow_children(&mut self.children, &self.empty, 0, &[], &mut |pages| {
                let mut hosts = Vec::with_capacity(slots.len());
                let mut stamps = Vec::with_capacity(slots.len());
                for &(instance, index) in &slots {
                    let (frame, stamp) = pages[index];
                    hosts.push(HostedPage {
                        instance,
                        page: frame,
                    });
                    stamps.push((instance, stamp));
                }
                let scene = self
                    .root
                    .resources
                    .scene(
                        &snapshot,
                        Prepared {
                            hosted: &hosts,
                            ..Default::default()
                        },
                    )
                    .track_children(&mut self.revisions, &stamps)?;
                self.presenter
                    .update(surface, scene.revision(), scene.frame())?;
                self.last = Some(stamp);
                self.pending = self.presenter.scene.clone();
                Ok(())
            })
        })
        .ok_or(Error::Resource)?
    }

    pub(crate) fn place(
        &mut self,
        handle: u64,
        surface: Surface,
        x: f32,
        y: f32,
        background: u32,
    ) -> Result<(), Error> {
        if !x.is_finite() || !y.is_finite() {
            return Err(Error::Geometry);
        }
        self.draw(handle, surface)?;
        let scene = self.take().ok_or(Error::Resource)?;
        let by = gpui::point(gpui::px(x), gpui::px(y));
        super::stage(|stage| {
            if !stage.is_painting || stage.blend.is_some() {
                return Err(Error::Effect);
            }
            let outer = *stage.clips.last().ok_or(Error::Geometry)?;
            let before = stage.frame.items.len();
            let stops = stage.frame.stops.len();
            let specks = scene.frame.as_ref().map_or(0, |f| f.specks);
            if before + scene.items().len() + usize::from(background & 255 != 0)
                > super::super::MAX_ITEMS
                || stage.frame.specks + specks > super::super::MAX_ITEMS
            {
                return Err(Error::Limit);
            }
            if background & 255 != 0 {
                let bounds = super::rect(x, y, surface.width, surface.height);
                stage.frame.items.push(super::Item {
                    clip: outer.intersect(&bounds),
                    shape: super::Shape::Quad(
                        bounds,
                        Default::default(),
                        super::Fill::Solid(super::rgba(background).into()),
                        Default::default(),
                        Default::default(),
                    ),
                    curve: gpui::CornerCurve::Circular,
                });
            }
            for item in scene.items() {
                let clip = (item.clip + by).intersect(&outer);
                let shape = match &item.shape {
                    super::Shape::Specks(items) => Some(super::Shape::Specks(
                        items
                            .iter()
                            .map(|s| super::LoomSpeck {
                                x: s.x + x,
                                y: s.y + y,
                                ..*s
                            })
                            .collect(),
                    )),
                    super::Shape::Group(..) => None,
                    shape => super::super::replay::moved(shape, by, |at, len| {
                        let next = stage.frame.stops.len() as u32;
                        stage.frame.stops.extend_from_slice(
                            &scene.stops()[at as usize..at as usize + len as usize],
                        );
                        next
                    }),
                };
                let Some(shape) = shape else {
                    stage.frame.items.truncate(before);
                    stage.frame.stops.truncate(stops);
                    return Err(Error::Effect);
                };
                stage.frame.items.push(super::Item {
                    clip,
                    shape,
                    curve: item.curve,
                });
            }
            stage.frame.specks += specks;
            stage.frame.page_text.push(self.presenter.blocks.clone());
            Ok(())
        })
    }

    pub(crate) fn take(&mut self) -> Option<Scene> {
        self.pending.take()
    }
}

type ChildFrame<'a> = (loom_render::runtime::RuntimeFrame<'a>, Revision);

fn borrow_children(
    children: &mut [(String, u64, NativePage)],
    empty: &[String],
    index: usize,
    previous: &[ChildFrame<'_>],
    draw: &mut dyn FnMut(&[ChildFrame<'_>]) -> Result<(), Error>,
) -> Result<(), Error> {
    let Some(((_, handle, page), rest)) = children.split_first_mut() else {
        return draw(previous);
    };
    loom_bridge::with_page_snapshot(*handle, |snapshot| {
        let paint = PagePaint::new(snapshot.session);
        for layer in snapshot
            .display
            .layers
            .iter()
            .filter(|layer| layer.opacity > 0.)
        {
            if let Some(slot) = paint.media_slot(layer)?
                && !slot.source.is_empty()
                && !empty.iter().any(|s| s == slot.source.as_ref())
            {
                page.report_slot(&slot.source);
            }
        }
        page.prepare(&snapshot)?;
        let scene: PageScene<'_> = page.resources.scene(&snapshot, Prepared::default());
        let mut frames = Vec::with_capacity(index + 1);
        frames.extend_from_slice(previous);
        frames.push((scene.frame(), scene.revision()));
        borrow_children(rest, empty, index + 1, &frames, draw)
    })
    .ok_or(Error::Resource)?
}
