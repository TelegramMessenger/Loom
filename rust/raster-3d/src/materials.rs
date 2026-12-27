use crate::{BAND, Coverage, Error, Frame, Lane, MAX_LANES, Pass, Renderer, Scene};
use std::sync::{Arc, Mutex};

#[derive(Default)]
struct Batch {
    lane: Lane,
    pending: Option<usize>,
}

pub struct MaterialFrame {
    frame: Arc<Frame>,
    scene: Scene,
    shaders: Vec<u32>,
    batches: [Mutex<Batch>; MAX_LANES],
}

impl Renderer {
    pub fn materials(&mut self, scene: Scene, width: usize, height: usize) -> Result<MaterialFrame, Error> {
        self.materials_with_ids(scene, width, height, None)
    }

    pub fn materials_with_ids(
        &mut self,
        scene: Scene,
        width: usize,
        height: usize,
        ids: Option<&[u32]>,
    ) -> Result<MaterialFrame, Error> {
        self.refinement = None;
        Self::area(&scene, width, height)?;
        if scene.view.ascii
            || scene.view.linear
            || scene
                .instances
                .iter()
                .any(|i| i.surface.shader_range.is_some() && i.surface.coverage != Coverage::Opaque)
        {
            return Err(Error::InvalidMesh);
        }
        self.unfiltered = None;
        let frame = Arc::get_mut(&mut self.frame).ok_or(Error::Worker)?;
        frame.prepare(&scene, width, height)?;
        if frame.flat_color.is_some() || !frame.diffuse.is_empty() {
            return Err(Error::InvalidMesh);
        }
        frame.animates_clouds = scene.view.clouds_moving && frame.light.clouds.is_some() && frame.receives_sun(&scene);
        let mut shaders = std::mem::take(&mut frame.shader_ids);
        shaders.resize(frame.first_panel.min(frame.first_blend), 0);
        if let Some(ids) = ids {
            if ids.len() > crate::MAX_TRIANGLES * 2 || !ids.windows(2).all(|pair| pair[0] < pair[1]) {
                return Err(Error::InvalidMesh);
            }
            let mut slot = 0;
            for key in shaders.iter_mut().filter(|key| **key != 0) {
                while slot < ids.len() && ids[slot] < *key {
                    slot += 1;
                }
                *key = if ids.get(slot) == Some(key) { slot as u32 + 1 } else { 0 };
            }
        } else {
            for key in shaders.iter_mut().filter(|key| **key != 0) {
                *key = (*key - 1) / 8 + 1;
            }
        }
        Ok(MaterialFrame { frame: Arc::clone(&self.frame), scene, shaders, batches: Default::default() })
    }
}

impl MaterialFrame {
    fn band(&self, band: usize) -> Result<(usize, usize, usize), Error> {
        if band >= self.frame.bands.len() {
            return Err(Error::InvalidSize);
        }
        let top = band * BAND;
        let bottom = (top + BAND).min(self.frame.height);
        Ok((top, bottom, (bottom - top) * self.frame.width))
    }

    pub fn owners(&self, lane: usize, band: usize, owners: &mut [u32]) -> Result<(), Error> {
        let (top, bottom, len) = self.band(band)?;
        if owners.len() != len * 4 {
            return Err(Error::InvalidSize);
        }
        let mut batch = self.batches.get(lane).ok_or(Error::Worker)?.lock().map_err(|_| Error::Worker)?;
        let pass = Pass { frame: &self.frame, scene: &self.scene };
        batch.lane.cover_band(&pass, top, bottom);
        for (out, ids) in owners.as_chunks_mut::<4>().0.iter_mut().zip(&batch.lane.owner) {
            *out = ids.map(|id| if id == 0 { 0 } else { self.shaders[id as usize - 1] });
        }
        batch.pending = Some(band);
        Ok(())
    }

    pub fn resolve(&self, lane: usize, band: usize, colors: &[u32], pixels: &mut [u8]) -> Result<(), Error> {
        let (top, bottom, len) = self.band(band)?;
        if colors.len() != len * 4 || pixels.len() != len * 4 {
            return Err(Error::InvalidSize);
        }
        let mut batch = self.batches.get(lane).ok_or(Error::Worker)?.lock().map_err(|_| Error::Worker)?;
        if batch.pending.take() != Some(band) {
            return Err(Error::Worker);
        }
        let pass = Pass { frame: &self.frame, scene: &self.scene };
        let lane = &mut batch.lane;
        lane.samples.resize(len, [0; 4]);
        for (i, (out, colors)) in lane.samples.iter_mut().zip(colors.as_chunks::<4>().0).enumerate() {
            let ids = lane.owner[i];
            let x = i % pass.width;
            let y = top + i / pass.width;
            for j in 0..4 {
                let id = ids[j];
                out[j] = if id != 0 && self.shaders[id as usize - 1] != 0 {
                    colors[j]
                } else if j > 0 && id == ids[j - 1] {
                    out[j - 1]
                } else {
                    pass.pixel(id, x, y, None)
                };
            }
        }
        let ids = &pass.bands[band];
        let start = ids.partition_point(|&id| (id as usize) < self.shaders.len());
        lane.overlays(&pass, top, bottom, &ids[start..], pixels.as_chunks_mut::<4>().0);
        Ok(())
    }
}
