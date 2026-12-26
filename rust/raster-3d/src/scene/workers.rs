use super::{BAND_HEIGHT, BandBuffers, Geometry, Image, RenderError, reserve_length};
use std::mem;
use std::ops::Range;
use std::sync::mpsc::{Receiver, SyncSender, sync_channel};
use std::sync::{Arc, Mutex};
use std::thread::{Builder, JoinHandle};

#[derive(Default)]
pub(super) struct Pool {
    geometry: Arc<Geometry>,
    workers: Vec<Worker>,
}

#[derive(Default)]
struct Strip {
    start: usize,
    rgba: Vec<u8>,
    depth: Vec<f32>,
}

struct Job {
    geometry: Arc<Geometry>,
    bands: Range<usize>,
    strip: Strip,
}

impl Job {
    fn paint(mut self, buffers: &mut BandBuffers) -> Result<Strip, RenderError> {
        let frame = self.geometry.frame();
        let pixels = self.bands.len() * BAND_HEIGHT * frame.width;
        self.strip.start = self.bands.start * BAND_HEIGHT * frame.width;
        let Strip { rgba, depth, .. } = &mut self.strip;
        reserve_length(rgba, pixels * 4)?;
        reserve_length(depth, pixels)?;
        rgba.resize(pixels * 4, 0);
        depth.resize(pixels, 1.0);
        frame.paint(self.bands, (rgba, depth), None, buffers)?;
        Ok(self.strip)
    }
}

struct Worker {
    input: SyncSender<Option<Job>>,
    result: Mutex<Receiver<Result<Strip, RenderError>>>,
    handle: Option<JoinHandle<()>>,
    strip: Strip,
}

impl Worker {
    fn start() -> Result<Self, RenderError> {
        let (input, jobs) = sync_channel::<Option<Job>>(1);
        let (reply, result) = sync_channel(1);
        let handle = Builder::new()
            .spawn(move || {
                let mut buffers = BandBuffers::default();
                while let Ok(Some(job)) = jobs.recv() {
                    if reply.send(job.paint(&mut buffers)).is_err() {
                        break;
                    }
                }
            })
            .map_err(|_| RenderError::WorkerFailed)?;
        Ok(Self {
            input,
            result: Mutex::new(result),
            handle: Some(handle),
            strip: Strip::default(),
        })
    }

    fn collect(&mut self, image: &mut Image) -> Result<(), RenderError> {
        self.strip = self
            .result
            .get_mut()
            .map_err(|_| RenderError::WorkerFailed)?
            .recv()
            .map_err(|_| RenderError::WorkerFailed)??;
        let start = self.strip.start;
        let end = start + self.strip.depth.len();
        image.rgba[start * 4..end * 4].copy_from_slice(&self.strip.rgba);
        image.depth[start..end].copy_from_slice(&self.strip.depth);
        Ok(())
    }
}

impl Drop for Worker {
    fn drop(&mut self) {
        drop(self.input.send(None));
        if let Some(handle) = self.handle.take() {
            drop(handle.join());
        }
    }
}

impl Pool {
    pub(super) fn paint(
        &mut self,
        lanes: usize,
        geometry: &mut Geometry,
        image: &mut Image,
        main: &mut BandBuffers,
    ) -> Result<(), RenderError> {
        while self.workers.len() < lanes - 1 {
            self.workers.push(Worker::start()?);
        }
        let frame = Arc::get_mut(&mut self.geometry).ok_or(RenderError::WorkerFailed)?;
        mem::swap(frame, geometry);
        let result = self.dispatch(lanes, image, main);
        let frame = Arc::get_mut(&mut self.geometry).ok_or(RenderError::WorkerFailed)?;
        mem::swap(frame, geometry);
        if result == Err(RenderError::WorkerFailed) {
            self.workers.clear();
        }
        result
    }

    fn dispatch(
        &mut self,
        lanes: usize,
        image: &mut Image,
        main: &mut BandBuffers,
    ) -> Result<(), RenderError> {
        let frame = self.geometry.frame();
        let end = frame.bands.len();
        let mut first = 0;
        let mut sent = 0;
        let mut result = Ok(());
        for worker in &mut self.workers[..lanes - 1] {
            let next = first + (end - first).div_ceil(lanes - sent);
            let job = Job {
                geometry: Arc::clone(&self.geometry),
                bands: first..next,
                strip: mem::take(&mut worker.strip),
            };
            if worker.input.send(Some(job)).is_err() {
                result = Err(RenderError::WorkerFailed);
                break;
            }
            first = next;
            sent += 1;
        }
        if result.is_ok() {
            let offset = first * BAND_HEIGHT * frame.width;
            let output = (&mut image.rgba[offset * 4..], &mut image.depth[offset..]);
            result = frame.paint(first..end, output, None, main);
        }
        for worker in &mut self.workers[..sent] {
            if let Err(error) = worker.collect(image)
                && (result.is_ok() || error == RenderError::WorkerFailed)
            {
                result = Err(error);
            }
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::super::{SceneRaster, View};
    use super::RenderError;
    use std::num::NonZeroUsize;
    use std::thread::ThreadId;

    fn threads(raster: &SceneRaster) -> Vec<ThreadId> {
        raster
            .pool
            .iter()
            .flat_map(|pool| &pool.workers)
            .filter_map(|worker| worker.handle.as_ref().map(|handle| handle.thread().id()))
            .collect()
    }

    #[test]
    fn повторные_кадры_используют_те_же_потоки_до_освобождения() {
        let mut raster = SceneRaster::default();
        raster.begin(View::default(), 64, 99).unwrap();
        raster.finish(NonZeroUsize::new(1)).unwrap();
        assert!(raster.pool.is_none());
        raster.finish(NonZeroUsize::new(6)).unwrap();
        let ids = threads(&raster);
        assert_eq!(ids.len(), 5);
        for count in [1, 6, 2, 6] {
            raster.finish(NonZeroUsize::new(count)).unwrap();
            assert_eq!(threads(&raster), ids);
        }
        raster.release();
        assert!(raster.pool.is_none());
    }

    #[test]
    fn отключение_потока_не_теряет_геометрию_и_позволяет_повторить_кадр() {
        let mut raster = SceneRaster::default();
        raster.begin(View::default(), 50, 81).unwrap();
        let lanes = NonZeroUsize::new(3);
        raster.finish(lanes).unwrap();
        let worker = &mut raster.pool.as_mut().unwrap().workers[1];
        worker.input.send(None).unwrap();
        worker.handle.take().unwrap().join().unwrap();
        assert_eq!(raster.finish(lanes), Err(RenderError::WorkerFailed));
        assert!(threads(&raster).is_empty());
        let image = raster.finish(lanes).unwrap();
        assert_eq!((image.width(), image.height()), (50, 81));
        assert_eq!(threads(&raster).len(), 2);
    }
}
