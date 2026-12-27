use crate::{BAND, Error, Frame, Lane, Pass, Scene, resize};
use std::sync::{
    Arc, Mutex,
    mpsc::{Receiver, SyncSender, TrySendError, sync_channel},
};
use std::thread::{self, JoinHandle};

struct Job {
    frame: Arc<Frame>,
    scene: Arc<Scene>,
    step: usize,
    result: Output,
}

#[derive(Default)]
struct Output {
    pixels: Vec<u8>,
    depth: Vec<f32>,
    info: Vec<[u8; 4]>,
    scratch: usize,
}

impl Frame {
    pub(crate) fn active(&self, band: usize) -> bool {
        self.ascii || !self.bands[band].is_empty() || self.cards.draws(band)
    }
}

impl Output {
    fn bytes(&self) -> usize {
        self.pixels.capacity() + 4 * (self.depth.capacity() + self.info.capacity()) + self.scratch
    }

    fn draw(&mut self, pass: &Pass<'_>, lane: &mut Lane, index: usize, step: usize) -> Result<(), Error> {
        let block = pass.width * BAND;
        let busy = (index..pass.bands.len()).step_by(step).filter(|&i| pass.active(i));
        let size = busy.clone().count() * block;
        resize(&mut self.pixels, size * 4, 0)?;
        if pass.ascii {
            resize(&mut self.depth, size, 1.)?;
            resize(&mut self.info, size, [0; 4])?;
        } else if !self.depth.is_empty() {
            self.depth = Vec::new();
            self.info = Vec::new();
        }
        for (slot, band) in busy.enumerate() {
            let n = block.min(pass.width * pass.height - band * block);
            let begin = slot * block;
            let end = begin + n;
            let range = if pass.ascii { begin..end } else { 0..0 };
            lane.draw(
                pass,
                band * BAND,
                &mut self.pixels[begin * 4..end * 4],
                &mut self.depth[range.clone()],
                &mut self.info[range],
            );
        }
        self.scratch = lane.bytes();
        Ok(())
    }
}

struct Worker {
    wake: Option<SyncSender<()>>,
    job: Arc<Mutex<Option<Job>>>,
    returns: Receiver<Result<Output, Error>>,
    thread: Option<JoinHandle<()>>,
    output: Output,
}

impl Worker {
    fn new(index: usize) -> Result<Self, Error> {
        let (wake, inbox) = sync_channel(1);
        let job = Arc::new(Mutex::new(None));
        let slot = Arc::clone(&job);
        let (done, returns) = sync_channel(1);
        let thread = thread::Builder::new()
            .name(format!("raster-{index}"))
            .spawn(move || {
                let mut lane = Lane::default();
                while inbox.recv().is_ok() {
                    let task = match slot.lock() {
                        Ok(mut slot) => slot.take(),
                        Err(_) => break,
                    };
                    let Some(Job { frame, scene, step, mut result }) = task else { continue };
                    let pass = Pass { frame: &frame, scene: &scene };
                    let status = result.draw(&pass, &mut lane, index, step);
                    drop(frame);
                    drop(scene);
                    if done.send(status.map(|_| result)).is_err() {
                        break;
                    }
                }
            })
            .map_err(|_| Error::Worker)?;
        Ok(Self { wake: Some(wake), job, returns, thread: Some(thread), output: Output::default() })
    }
}

impl Drop for Worker {
    fn drop(&mut self) {
        self.wake.take();
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

#[derive(Default)]
pub(crate) struct Pool {
    workers: Vec<Worker>,
}

impl Pool {
    pub fn bytes(&self) -> usize {
        self.workers.iter().map(|w| w.output.bytes()).sum()
    }
    pub fn resize(&mut self, count: usize) -> Result<(), Error> {
        self.workers.truncate(count);
        while self.workers.len() < count {
            self.workers.push(Worker::new(self.workers.len() + 1)?);
        }
        Ok(())
    }
}

impl crate::Renderer {
    pub(crate) fn parallel(
        &mut self,
        scene: &Arc<Scene>,
        count: usize,
        pixels: &mut [u8],
        depth: &mut [f32],
        info: &mut [[u8; 4]],
    ) -> Result<(), Error> {
        self.pool.resize(count - 1)?;
        self.lanes.resize_with(1, Lane::default);
        let frame = &self.frame;
        for worker in &mut self.pool.workers {
            let job = Job {
                frame: Arc::clone(frame),
                scene: Arc::clone(scene),
                step: count,
                result: std::mem::take(&mut worker.output),
            };
            *worker.job.lock().map_err(|_| Error::Worker)? = Some(job);
            if let Err(TrySendError::Disconnected(_)) = worker.wake.as_ref().ok_or(Error::Worker)?.try_send(()) {
                return Err(Error::Worker);
            }
        }
        let block = frame.width * BAND;
        let size = frame.width * frame.height;
        let pass = Pass { frame, scene };
        let mut local = |index| {
            for band in (index..frame.bands.len()).step_by(count) {
                let start = band * block;
                let end = (start + block).min(size);
                let range = if frame.ascii { start..end } else { 0..0 };
                self.lanes[0].draw(
                    &pass,
                    band * BAND,
                    &mut pixels[start * 4..end * 4],
                    &mut depth[range.clone()],
                    &mut info[range],
                );
            }
        };
        local(0);
        let mut pending = [false; crate::MAX_LANES];
        for (i, worker) in self.pool.workers.iter_mut().enumerate() {
            let unclaimed = worker.job.lock().map_err(|_| Error::Worker)?.take();
            if let Some(job) = unclaimed {
                worker.output = job.result;
                local(i + 1);
            } else {
                pending[i] = true;
            }
        }
        for (i, worker) in self.pool.workers.iter_mut().enumerate() {
            if !pending[i] {
                continue;
            }
            let out = worker.returns.recv().map_err(|_| Error::Worker)??;
            let mut from = 0;
            for band in (i + 1..frame.bands.len()).step_by(count) {
                let to = band * block;
                let n = block.min(size - to);
                if !frame.active(band) {
                    pixels[to * 4..(to + n) * 4].as_chunks_mut::<4>().0.fill(frame.clear.to_le_bytes());
                    continue;
                }
                pixels[to * 4..(to + n) * 4].copy_from_slice(&out.pixels[from * 4..(from + n) * 4]);
                if frame.ascii {
                    depth[to..to + n].copy_from_slice(&out.depth[from..from + n]);
                    info[to..to + n].copy_from_slice(&out.info[from..from + n]);
                }
                from += block;
            }
            worker.output = out;
        }
        Ok(())
    }
}
