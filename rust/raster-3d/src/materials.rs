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
    painted: bool,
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
        self.painted_materials(scene, width, height, ids, &[])
    }

    pub fn painted_materials(
        &mut self,
        scene: Scene,
        width: usize,
        height: usize,
        ids: Option<&[u32]>,
        colors: &[u32],
    ) -> Result<MaterialFrame, Error> {
        self.refinement = None;
        Self::area(&scene, width, height)?;
        let painted = !colors.is_empty();
        if (painted && ids.is_none_or(|ids| ids.len() != colors.len()))
            || scene.view.ascii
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
        if painted {
            for (triangle, &id) in frame.triangles.iter_mut().zip(&shaders) {
                if id != 0 {
                    triangle.face.even = Some(colors[id as usize - 1]);
                }
            }
            frame.flat = frame.triangles.iter().all(|t| t.even.is_some());
        }
        Ok(MaterialFrame { frame: Arc::clone(&self.frame), scene, shaders, painted, batches: Default::default() })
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
        if self.painted || owners.len() != len * 4 {
            return Err(Error::InvalidSize);
        }
        let mut batch = self.batches.get(lane).ok_or(Error::Worker)?.lock().map_err(|_| Error::Worker)?;
        let pass = Pass { frame: &self.frame, scene: &self.scene };
        if pass.bands[band].is_empty() && !pass.cards.draws(band) {
            owners.fill(0);
        } else {
            batch.lane.cover_band(&pass, top, bottom);
            let key = |id| if id == 0 { 0 } else { self.shaders[id as usize - 1] };
            for (out, &ids) in owners.as_chunks_mut::<4>().0.iter_mut().zip(&batch.lane.owner) {
                *out = if ids == [ids[0]; 4] { [key(ids[0]); 4] } else { ids.map(key) };
            }
        }
        batch.pending = Some(band);
        Ok(())
    }

    pub fn resolve(&self, lane: usize, band: usize, colors: &[u32], pixels: &mut [u8]) -> Result<(), Error> {
        let (top, bottom, len) = self.band(band)?;
        let expected = if self.painted { 0 } else { len * 4 };
        if colors.len() != expected || pixels.len() != len * 4 {
            return Err(Error::InvalidSize);
        }
        let mut batch = self.batches.get(lane).ok_or(Error::Worker)?.lock().map_err(|_| Error::Worker)?;
        let pass = Pass { frame: &self.frame, scene: &self.scene };
        if self.painted {
            batch.lane.draw(&pass, top, pixels, &mut [], &mut []);
            return Ok(());
        }
        if batch.pending.take() != Some(band) {
            return Err(Error::Worker);
        }
        let ids = &pass.bands[band];
        let rows = pixels.as_chunks_mut::<4>().0;
        let cards = pass.cards.draws(band);
        if ids.is_empty() && !cards {
            rows.fill(pass.clear.to_le_bytes());
            return Ok(());
        }
        let start = ids.partition_point(|&id| (id as usize) < self.shaders.len());
        let lane = &mut batch.lane;
        let samples = |i: usize, colors: [u32; 4]| {
            let ids = lane.owner[i];
            if ids == [0; 4] {
                return [pass.clear; 4];
            }
            if ids == [ids[0]; 4] && self.shaders[ids[0] as usize - 1] != 0 {
                return colors;
            }
            let x = i % pass.width;
            let y = top + i / pass.width;
            let mut out = [0; 4];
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
            out
        };
        let colors = colors.as_chunks::<4>().0;
        if start == ids.len() && !cards {
            for (i, row) in rows.iter_mut().enumerate() {
                let four = samples(i, colors[i]);
                *row = if four == [four[0]; 4] { four[0] } else { crate::lane::average(four) }.to_le_bytes();
            }
        } else {
            lane.samples.resize(len, [0; 4]);
            for (i, out) in lane.samples.iter_mut().enumerate() {
                *out = samples(i, colors[i]);
            }
            lane.overlays(&pass, top, bottom, &ids[start..], rows);
        }
        Ok(())
    }
}
