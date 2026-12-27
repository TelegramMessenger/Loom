use super::{Error, resources::DecodedPicture};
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
        snapshot: &Snapshot<'_, '_>,
        handles: &mut Vec<(u32, u32)>,
    ) -> Result<(), Error> {
        let scale = snapshot.display.surface().ok_or(Error::Surface)?.1.backing;
        if !self.frames.prepare(snapshot, scale)? && self.uploaded {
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
