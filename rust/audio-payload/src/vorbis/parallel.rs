use super::{Bits, Decoder};
use crate::{Error, Payload};

impl Decoder {
    fn copy_packets(
        &mut self,
        packets: &[&[u8]],
        mut skip: usize,
        output: &mut [&mut [f32]],
    ) -> Result<(), Error> {
        let mut planes = vec![Vec::new(); output.len()];
        let mut written = 0;
        for packet in packets {
            for plane in &mut planes {
                plane.clear();
            }
            self.decode(packet, &mut planes)?;
            let n = planes[0].len();
            let silent = skip.min(n);
            skip -= silent;
            let count = (n - silent).min(output[0].len() - written);
            for (to, from) in output.iter_mut().zip(&planes) {
                to[written..written + count].copy_from_slice(&from[silent..silent + count]);
            }
            written += count;
            if written == output[0].len() {
                return Ok(());
            }
        }
        Err(Error::BadFormat)
    }

    pub(super) fn decode_parallel(
        &mut self,
        rate: u32,
        packets: &[&[u8]],
        skipped: usize,
        end: usize,
    ) -> Result<Payload, Error> {
        let frames = end - skipped;
        let center = skipped + frames / 2;
        let mut previous = 0;
        let mut position = 0usize;
        let mut split = None;
        for (index, packet) in packets.iter().enumerate() {
            let (long, _) = self.mode(&mut Bits::new(packet)?)?;
            let size = self.setup.sizes[usize::from(long)];
            if index > 0 {
                position = position
                    .checked_add((previous + size) / 4)
                    .ok_or(Error::LimitExceeded)?;
            }
            if position >= center && position < end {
                split = Some((index + 1, position - skipped));
                break;
            }
            previous = size;
        }
        let channels = self.spectra.len();
        let count = frames.checked_mul(channels).ok_or(Error::LimitExceeded)?;
        let mut samples = Vec::new();
        samples
            .try_reserve_exact(count)
            .map_err(|_| Error::LimitExceeded)?;
        samples.resize(count, 0.0);
        let mut left = Vec::with_capacity(channels);
        let mut right = Vec::with_capacity(channels);
        let (boundary, first_frames) = split.unwrap_or((packets.len(), frames));
        for plane in samples.chunks_exact_mut(frames) {
            let (front, back) = plane.split_at_mut(first_frames);
            left.push(front);
            right.push(back);
        }
        if first_frames == frames {
            self.copy_packets(packets, skipped, &mut left)?;
        } else {
            let mut other = Decoder::from_setup(self.setup.clone(), channels)?;
            let ran = std::thread::scope(|scope| {
                let worker = std::thread::Builder::new().spawn_scoped(scope, || {
                    other.copy_packets(&packets[boundary - 1..], 0, &mut right)
                });
                let first = self.copy_packets(&packets[..boundary], skipped, &mut left);
                match worker {
                    Ok(worker) => {
                        let second = worker.join().map_err(|_| Error::BadFormat)?;
                        first.and(second).map(|_| true)
                    }
                    Err(_) => first.map(|_| false),
                }
            })?;
            if !ran {
                other.copy_packets(&packets[boundary - 1..], 0, &mut right)?;
            }
        }
        crate::track::clip(&mut samples)?;
        Ok(Payload {
            rate: i64::from(rate),
            channels: channels as i64,
            frames: frames as i64,
            samples,
        })
    }
}
