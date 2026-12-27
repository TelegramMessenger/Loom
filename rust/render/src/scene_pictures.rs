use crate::{
    Frame,
    list::{Error, Revision},
    runtime::Snapshot,
};
use loom_raster_3d::Renderer;
use loom_runtime::{
    display::{Effect, Step},
    layout::tree::Kind,
};
use loom_scene_3d::{DocumentScene, Driver, NoPhysics, Rest, Trust};
use std::sync::Arc;

pub struct SceneImage {
    pub instance: u32,
    pub width: usize,
    pub height: usize,
    pub pixels: Arc<[u8]>,
}

struct Retained {
    identity: u64,
    document: DocumentScene,
    raster: Renderer,
    time: f64,
}

#[derive(Default)]
pub struct ScenePictures {
    revision: Option<(Revision, u64)>,
    session: Option<u64>,
    retained: Vec<Retained>,
    images: Vec<SceneImage>,
}

fn dimensions(frame: Frame, scale: f64) -> Option<[usize; 2]> {
    let w = frame.width * scale;
    let h = frame.height * scale;
    if !w.is_finite() || !h.is_finite() || w < 1. || h < 1. {
        return None;
    }
    let fit = (2048. / w.max(h)).min(1.);
    Some([w, h].map(|n| (n * fit).round().max(1.) as usize))
}

impl ScenePictures {
    pub fn images(&self) -> &[SceneImage] {
        &self.images
    }

    pub fn prepare(&mut self, snapshot: &Snapshot<'_, '_>, scale: f64) -> Result<bool, Error> {
        let stamp = (Revision::from(snapshot), scale.to_bits());
        if self.revision == Some(stamp) {
            return Ok(false);
        }
        self.revision = None;
        self.images.clear();
        if self.session != Some(snapshot.session_id) {
            self.retained.clear();
            self.session = Some(snapshot.session_id);
        }
        if let Some(scene) = snapshot.display.drawing() {
            let mut transforms = Vec::new();
            let mut magnitude = scale;
            let mut containers = None;
            for (index, cmd) in scene.commands.iter().enumerate() {
                while transforms.last().is_some_and(|&(end, _)| end == index) {
                    if let Some((_, previous)) = transforms.pop() {
                        magnitude = previous;
                    }
                }
                if let Step::Group {
                    effect: Effect::Transform(t),
                    end,
                } = cmd.step
                {
                    transforms.push((end as usize, magnitude));
                    magnitude *= (t.a * t.d - t.b * t.c).abs().sqrt();
                }
                let Step::Control {
                    kind: Kind::Scene3D,
                    frame,
                } = cmd.step
                else {
                    continue;
                };
                let Some([width, height]) = dimensions(frame, magnitude) else {
                    continue;
                };
                let roots = containers.get_or_insert_with(|| {
                    DocumentScene::containers(
                        snapshot.session,
                        0,
                        self.retained.first().map(|r| r.identity),
                        Driver::MAX_SCENES,
                    )
                });
                self.retained.retain(|r| roots.iter().any(|&i| {
                    snapshot.session.instances().get(i).is_some_and(|v| v.identity.0 == r.identity)
                }));
                if !roots.contains(&(cmd.instance as usize)) {
                    continue;
                }
                let identity = snapshot
                    .session
                    .instances()
                    .get(cmd.instance as usize)
                    .ok_or(Error::Index)?
                    .identity
                    .0;
                let now = scene.frame_time().unwrap_or(0.);
                let slot = self.retained.iter().position(|r| r.identity == identity);
                let i = slot.unwrap_or_else(|| {
                    let trust = match snapshot.session.trust() {
                        loom_runtime::model::Trust::App => Trust::App,
                        loom_runtime::model::Trust::User => Trust::User,
                        loom_runtime::model::Trust::Untrusted => Trust::Untrusted,
                    };
                    self.retained.push(Retained {
                        identity,
                        document: DocumentScene::new(trust),
                        raster: Renderer::default(),
                        time: now,
                    });
                    self.retained.len() - 1
                });
                let state = &mut self.retained[i];
                state.document.driver.raster_size = Some([width, height]);
                let drawn = state
                    .document
                    .frame(
                        snapshot,
                        cmd.instance as usize,
                        now - state.time,
                        [frame.width as f32, frame.height as f32],
                        &mut NoPhysics,
                        &mut Rest,
                    )
                    .map_err(|_| Error::Resource)?;
                if drawn.picture.view.ascii {
                    return Err(Error::Resource);
                }
                let image = state
                    .raster
                    .draw(drawn.picture, width, height)
                    .map_err(|_| Error::Resource)?;
                self.images.push(SceneImage {
                    instance: cmd.instance,
                    width,
                    height,
                    pixels: Arc::from(image.pixels),
                });
                state.time = now;
            }
        }
        self.retained.retain(|r| {
            self.images.iter().any(|i| {
                snapshot
                    .session
                    .instances()
                    .get(i.instance as usize)
                    .is_some_and(|v| v.identity.0 == r.identity)
            })
        });
        self.revision = Some(stamp);
        Ok(true)
    }
}
