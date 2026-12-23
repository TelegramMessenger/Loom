use super::{
    MAX_FRAMES, MAX_INFO, MAX_PIXELS, Media, SECOND, Size, frames::Frames, process, read_bounded,
};
use std::{
    io::{BufRead, BufReader, Read, Write},
    process::{ChildStderr, ChildStdout},
    sync::mpsc::{Receiver, Sender, channel},
};

pub(super) fn decode(data: &[u8], demuxer: &str, decoder: &str) -> Option<Media> {
    let mut input = tempfile::NamedTempFile::new().ok()?;
    input.write_all(data).ok()?;
    let mut command = process::command();
    command
        .args(["-max_pixels", &MAX_PIXELS.to_string()])
        .args(["-codec_whitelist", decoder, "-threads", "1"])
        .args(["-f", demuxer, "-c:v", decoder])
        .arg("-i")
        .arg(input.path())
        .args(["-map", "0:v:0", "-map_metadata", "-1", "-threads", "1"])
        .args(["-frames:v", &(MAX_FRAMES + 1).to_string()])
        .args(["-vf", "scale=round(iw*sar):ih"])
        .args(["-fps_mode", "passthrough", "-enc_time_base", "1:1000000"])
        .args(["-pix_fmt", "rgba", "-c:v", "rawvideo"])
        .args([
            "-f",
            "tee",
            "[f=framecrc:flush_packets=1]pipe:2|[f=rawvideo]pipe:1",
        ]);
    let (send, size) = channel();
    let (frames, info) = process::run(
        command,
        |output| read_frames(output, size),
        |info| read_info(info, send),
    )?;
    from_streams(std::str::from_utf8(&info).ok()?, frames)
}

fn read_info(info: ChildStderr, size: Sender<Size>) -> Option<Vec<u8>> {
    let mut info = BufReader::new(info);
    let mut header = Vec::new();
    loop {
        let start = header.len();
        let mut line = info.by_ref().take((MAX_INFO - start) as u64);
        if line.read_until(b'\n', &mut header).ok()? == 0 {
            break;
        }
        if let Some(found) = dimensions(std::str::from_utf8(&header[start..]).ok()?) {
            size.send(found).ok()?;
            break;
        }
    }
    drop(size);
    read_bounded(header.as_slice().chain(info), MAX_INFO)
}

fn read_frames(mut output: ChildStdout, size: Receiver<Size>) -> Option<Frames> {
    let mut frames = Frames::new(size.recv().ok()?);
    let mut frame = Vec::new();
    loop {
        frame.clear();
        let mut input = output.by_ref().take(frames.size.bytes as u64);
        if input.read_to_end(&mut frame).ok()? == 0 {
            return Some(frames);
        }
        frame = frames.push(frame)?;
    }
}

fn dimensions(info: &str) -> Option<Size> {
    let dimensions = info
        .lines()
        .find_map(|line| line.strip_prefix("#dimensions 0: "))?;
    let (w, h) = dimensions.split_once('x')?;
    Size::new(w.parse().ok()?, h.parse().ok()?)
}

fn from_streams(info: &str, frames: Frames) -> Option<Media> {
    let size = dimensions(info)?;
    if !info.lines().any(|line| line == "#tb 0: 1/1000000") {
        return None;
    }
    let mut first = None;
    let mut starts = Vec::new();
    let mut delay = 0;
    for line in info.lines().filter(|s| !s.starts_with('#')) {
        let mut fields = line.split(',').map(str::trim);
        if fields.next()? != "0" || starts.len() >= MAX_FRAMES {
            return None;
        }
        let pts: i64 = fields.nth(1)?.parse().ok()?;
        let start = u64::try_from(pts.checked_sub(*first.get_or_insert(pts))?).ok()?;
        delay = fields.next()?.parse::<u64>().ok()?;
        if fields.next()?.parse::<usize>().ok()? != size.bytes
            || starts.last().is_some_and(|&previous| start <= previous)
        {
            return None;
        }
        starts.push(start);
    }
    let last = *starts.last()?;
    if delay <= 1 {
        delay = starts
            .iter()
            .rev()
            .nth(1)
            .map_or(SECOND / 30, |&prev| last - prev);
    }
    Media::animation(starts, last.checked_add(delay)?, frames)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn black(count: usize) -> Frames {
        let mut frames = Frames::new(Size::new(1, 1).unwrap());
        for _ in 0..count {
            frames.push(vec![0; 4]).unwrap();
        }
        frames
    }

    #[test]
    fn variable_pts_and_malformed_output() {
        let header = "#dimensions 0: 1x1\n#tb 0: 1/1000000\n";
        let valid = format!("{header}0,0,90,10,4,0\n0,0,100,35,4,0\n0,0,135,25,4,0");
        let media = from_streams(&valid, black(3)).unwrap();
        assert_eq!(media.starts, [0, 10, 45]);
        assert_eq!(media.duration, 70);
        assert!(from_streams(&valid, black(2)).is_none());
        for bad in [
            "",
            "0,0,0,10,4,0\n0,0,-1,10,4,0",
            "0,0,0,10,7,0",
            "0,0,-1,10,4,0\n0,0,9223372036854775807,10,4,0",
            "0,0,0,10,4,0\n0,0,5,18446744073709551615,4,0",
        ] {
            assert!(from_streams(&format!("{header}{bad}"), black(2)).is_none());
        }
    }

    #[test]
    #[cfg(unix)]
    fn a_partial_last_frame_is_refused() {
        for (bytes, count) in [("12345678", Some(2)), ("1234567", None)] {
            let mut child = std::process::Command::new("printf")
                .arg(bytes)
                .stdout(std::process::Stdio::piped())
                .spawn()
                .unwrap();
            let (send, size) = channel();
            send.send(Size::new(1, 1).unwrap()).unwrap();
            let frames = read_frames(child.stdout.take().unwrap(), size);
            assert_eq!(frames.map(|frames| frames.len()), count);
            child.wait().unwrap();
        }
    }
}
