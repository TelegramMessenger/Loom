#![forbid(unsafe_code)]

use loom_aseprite_import::{Layout, parse};
use std::borrow::Cow;
use std::io::{self, BufRead, BufWriter, Write};

struct Output(Vec<u8>);
impl Output {
    fn word(&mut self, v: u32) {
        self.0.extend_from_slice(&v.to_le_bytes())
    }
    fn fields(&mut self, entries: &[usize]) {
        for &v in entries {
            self.word(v as u32)
        }
    }
    fn bytes(&mut self, v: &[u8]) {
        self.word(v.len() as u32);
        self.0.extend_from_slice(v)
    }
    fn text(&mut self, s: &str) {
        self.bytes(s.as_bytes())
    }
    fn run(&mut self, bytes: &[u8]) {
        let d = match parse(bytes) {
            Ok(d) => d,
            Err(error) => {
                self.text(&error);
                return;
            }
        };
        self.fields(&[
            d.width(),
            d.height(),
            d.depth(),
            d.transparent_index().map_or(usize::MAX, usize::from),
            d.composites_groups() as usize,
            d.layers().len(),
        ]);
        for l in d.layers() {
            self.text(l.name);
            self.fields(&[
                l.kind as usize,
                l.visible as usize,
                l.opacity as usize,
                l.blend as usize,
                l.level as usize,
                l.background as usize,
            ]);
        }
        self.word(d.frames().len() as u32);
        for f in d.frames() {
            self.fields(&[f.duration as usize, f.cels.len()]);
            for c in &f.cels {
                self.fields(&[
                    c.layer,
                    c.x as usize,
                    c.y as usize,
                    c.opacity as usize,
                    c.z as usize,
                    c.width,
                    c.height,
                ]);
                match c.linked {
                    Some(index) => self.fields(&[1, index]),
                    None => self.word(if matches!(c.pixels, Cow::Owned(_)) {
                        2
                    } else {
                        0
                    }),
                }
                self.bytes(&c.pixels);
            }
        }
        self.word(d.tags().len() as u32);
        for t in d.tags() {
            self.text(t.name);
            self.fields(&[t.from, t.to, t.direction as usize, t.repeats as usize]);
        }
        self.word(d.slices().len() as u32);
        for s in d.slices() {
            self.text(s.name);
            self.word(s.frame);
            for v in s.rect {
                self.word(v as u32)
            }
            self.word(s.patch.is_some() as u32);
            for v in s.patch.into_iter().flatten() {
                self.word(v as u32)
            }
            self.word(s.pivot.is_some() as u32);
            for v in s.pivot.into_iter().flatten() {
                self.word(v as u32)
            }
        }
        self.word(d.palette().len() as u32);
        for &v in d.palette() {
            self.word(v)
        }
        let start = self.0.len();
        self.word(1);
        if let Err(error) = d.compose_frames(|_, canvas| {
            for &pixel in canvas {
                self.0.extend_from_slice(&pixel.to_be_bytes())
            }
        }) {
            self.0.truncate(start);
            self.word(0);
            self.text(&error);
        }
        match d.make_sprite_sheet("fuzz", Layout::default()) {
            Err(error) => {
                self.word(0);
                self.text(&error)
            }
            Ok(s) => {
                self.fields(&[
                    1,
                    s.width,
                    s.height,
                    s.frame_width,
                    s.frame_height,
                    s.columns,
                    s.margin as usize,
                    s.spacing as usize,
                    s.palette.len(),
                ]);
                for color in s.palette {
                    self.word(color)
                }
                self.0.extend_from_slice(&s.indices);
                self.word(s.clips.len() as u32);
                for c in s.clips {
                    self.text(&c.name);
                    self.fields(&[c.fps.to_bits() as usize, c.looping as usize, c.frames.len()]);
                    for index in c.frames {
                        self.word(index as u32)
                    }
                    self.word(c.holds.len() as u32);
                    for hold in c.holds {
                        self.0.extend_from_slice(&hold.to_le_bytes());
                    }
                }
            }
        }
    }
}
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut output = BufWriter::new(io::stdout().lock());
    let mut data = Output(Vec::new());
    for row in io::stdin().lock().lines() {
        let row = row?;
        let mut bytes = Vec::with_capacity(row.len() / 2);
        for pair in row.as_bytes().chunks_exact(2) {
            bytes.push(u8::from_str_radix(std::str::from_utf8(pair)?, 16)?)
        }
        data.0.clear();
        data.run(&bytes);
        output.write_all(&(data.0.len() as u64).to_le_bytes())?;
        output.write_all(&data.0)?;
    }
    Ok(())
}
