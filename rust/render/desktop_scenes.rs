use super::super::super::swap;
use super::super::{Batch, DisplayList, Stage, runtime_batch, soft::panel};
use super::{Error, NativePage, Prepared, resources::DecodedPicture};
use loom_render::{
    Kind,
    drawing::Step,
    runtime::{Display, Grid},
    scene_pictures::PanelTexture,
};
use loom_render::{runtime::Snapshot, scene_pictures::ScenePictures};

#[derive(Default)]
pub(super) struct DesktopScenes {
    frames: ScenePictures,
    textures: Vec<DecodedPicture>,
    uploaded: bool,
}

impl DesktopScenes {
    pub fn prepare(
        &mut self,
        capture: bool,
        snapshot: &Snapshot<'_, '_>,
        handles: &mut Vec<(u32, u32)>,
        missing: &mut Option<String>,
    ) -> Result<(), Error> {
        let scale = snapshot.display.surface().ok_or(Error::Surface)?.1.backing;
        let updated =
            self.frames
                .prepare_panels(snapshot, scale, capture, |instance, backing| {
                    texture(snapshot, instance, backing, capture, missing).map(Some)
                })?;
        if !updated && self.uploaded {
            return Ok(());
        }
        self.uploaded = false;
        handles.clear();
        let images = self.frames.images();
        for (index, image) in images.iter().enumerate() {
            let [w, h] = [image.width as u32, image.height as u32];
            if let Some(texture) = self.textures.get(index) {
                texture.replace(w, h, &image.pixels)?;
            } else {
                self.textures
                    .push(DecodedPicture::rgba(w, h, &image.pixels)?);
            }
            handles.push((image.instance, self.textures[index].handle()?));
        }
        self.textures.truncate(images.len());
        self.uploaded = true;
        Ok(())
    }
}

struct PanelStage(Stage);

impl Drop for PanelStage {
    fn drop(&mut self) {
        swap(&mut self.0);
    }
}

fn texture(
    snapshot: &Snapshot<'_, '_>,
    instance: usize,
    backing: f64,
    capture: bool,
    missing: &mut Option<String>,
) -> Result<PanelTexture, Error> {
    let grid = Grid {
        factor: 1.,
        backing,
    };
    let display = Display::panel(snapshot.layout, instance, grid).ok_or(Error::Resource)?;
    let drawing = display.drawing().ok_or(Error::Resource)?;
    if drawing.commands.iter().any(|cmd| {
        matches!(
            cmd.step,
            Step::Control {
                kind: Kind::Scene3D,
                ..
            }
        )
    }) {
        return Err(Error::Resource);
    }
    let (size, _) = display.surface().ok_or(Error::Surface)?;
    let inner = Snapshot {
        display: &display,
        ..*snapshot
    };
    let mut page = NativePage::default();
    page.prepare_resources(&inner, capture)
        .map_err(|(name, error)| {
            *missing = Some(name);
            error
        })?;
    let prepared = page.resources.scene(&inner, Prepared::default());
    let mut stage = PanelStage(Stage::default());
    swap(&mut stage.0);
    panel::loom_panel_begin(size.width as f32, size.height as f32);
    let mut batch = Batch::new(DisplayList::default(), false);
    runtime_batch::submit(prepared.frame(), &mut batch, None)?;
    let (width, height, pixels) = panel::finish_texture(backing as f32).ok_or(Error::Resource)?;
    PanelTexture::new(width, height, pixels).map_err(|_| Error::Resource)
}
