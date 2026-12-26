use loom_ascii_3d::{Analyzer, Cell, Config, Frame, Glyphs};
use std::io::{self, BufRead, Error, Read, Result};

struct Input<R>(R);

impl<R: Read> Input<R> {
    fn word(&mut self) -> Result<u32> {
        let mut b = [0; 4];
        self.0.read_exact(&mut b)?;
        Ok(u32::from_le_bytes(b))
    }
    fn size(&mut self) -> Result<usize> {
        Ok(self.word()? as usize)
    }
    fn flag(&mut self) -> Result<bool> {
        Ok(self.word()? != 0)
    }
    fn float(&mut self) -> Result<f32> {
        Ok(f32::from_bits(self.word()?))
    }
    fn color(&mut self) -> Result<Option<u32>> {
        Ok(self.flag()?.then_some(self.word()?))
    }
    fn range(&mut self) -> Result<Option<[f32; 2]>> {
        Ok(self.flag()?.then_some([self.float()?, self.float()?]))
    }
    fn bytes(&mut self, stride: usize) -> Result<Vec<u8>> {
        let len = self.size()?.checked_mul(stride).filter(|&n| n <= 64 << 20).ok_or(Error::other("bad size"))?;
        let mut v = vec![0; len];
        self.0.read_exact(&mut v)?;
        Ok(v)
    }
    fn words(&mut self) -> Result<Vec<u32>> {
        Ok(self.bytes(4)?.as_chunks::<4>().0.iter().copied().map(u32::from_le_bytes).collect())
    }
    fn vectors(&mut self) -> Result<Vec<[f32; 4]>> {
        Ok(self
            .bytes(16)?
            .as_chunks::<16>()
            .0
            .iter()
            .map(|v| std::array::from_fn(|i| f32::from_le_bytes(v.as_chunks::<4>().0[i])))
            .collect())
    }
    fn cells(&mut self) -> Result<Vec<Cell>> {
        Ok(self
            .bytes(8)?
            .as_chunks::<8>()
            .0
            .iter()
            .map(|&[r, g, b, glyph, x, y, z, mode]| Cell { ink: [r, g, b], glyph, paper: [x, y, z], mode })
            .collect())
    }

    fn table(&mut self, analyzer: &mut Analyzer, index: usize) -> Result<usize> {
        let (width, height, cols, rows) = (self.size()?, self.size()?, self.size()?, self.size()?);
        let cell = [self.size()?, self.size()?];
        let fine_level = self.size()?;
        let time = self.float()?;
        let background = self.word()?;
        let fog_color = self.word()?;
        let glyphs = Glyphs {
            ramp: self.word()? as u8,
            water: self.word()? as u8,
            grass: self.word()? as u8,
            stars: self.word()? as u8,
        };
        let config = Config {
            edges: self.flag()?,
            animate: self.flag()?,
            stars: self.float()?,
            hue_shift: self.float()?,
            shade: self.float()?,
            exposure: self.float()?,
            edge_threshold: self.float()?,
            glow: self.float()?,
            quiet: self.float()?,
            outline: self.float()?,
            focus: self.float()?,
            ground_dim: self.float()?,
            aerial: self.float()?,
            fog: self.range()?,
            aerial_range: self.range()?,
            background: self.color()?,
            horizon: self.color()?,
            fog_color: self.color()?,
            outline_color: self.color()?,
            palette: &self.words()?,
        };
        let sets = self.vectors()?;
        let tints = self.vectors()?;
        let fine_rects = self.vectors()?;
        let pixels = self.bytes(1)?;
        let info = self.bytes(4)?;
        let depth: Vec<_> = self.words()?.into_iter().map(f32::from_bits).collect();
        let frame = Frame {
            width,
            height,
            cols,
            rows,
            cell,
            fine_level,
            time,
            background,
            fog_color,
            config,
            sets: &sets,
            tints: &tints,
            fine_rects: &fine_rects,
            pixels: &pixels,
            info: info.as_chunks::<4>().0,
            depth: &depth,
        };
        let edges = self.bytes(1)?;
        let coarse = self.cells()?;
        let detail = self.cells()?;
        let mut output = vec![Cell::default(); coarse.len()];
        let table = analyzer.analyze(&frame, glyphs, Some(glyphs), &mut output);
        if coarse.is_empty() && frame.validate().is_err() && table.is_err() {
            return Ok(0);
        }
        let table = table.map_err(|e| Error::other(format!("table {index}: {e:?}")))?;
        if edges != table.edges {
            let pos = edges.iter().zip(table.edges).take_while(|(a, b)| a == b).count();
            return Err(Error::other(format!(
                "table {index} edge {pos}: Swift {:?}, Rust {:?}",
                edges.get(pos),
                table.edges.get(pos)
            )));
        }
        for (name, expected, actual) in
            [("coarse", coarse.as_slice(), table.coarse), ("detail", detail.as_slice(), table.detail)]
        {
            if actual != expected {
                let pos = actual.iter().zip(expected).take_while(|(a, b)| a == b).count();
                return Err(Error::other(format!(
                    "table {index} ({width}x{height} -> {cols}x{rows}), {name} cell {pos}: Swift {:?}, Rust {:?}",
                    expected.get(pos),
                    actual.get(pos)
                )));
            }
        }
        Ok(coarse.len() + detail.len())
    }
}

fn main() -> Result<()> {
    let mut input = Input(io::stdin().lock());
    let mut analyzer = Analyzer::default();
    let (mut count, mut cells) = (0, 0);
    while !input.0.fill_buf()?.is_empty() {
        cells += input.table(&mut analyzer, count)?;
        count += 1;
    }
    if count < 3000 || cells == 0 {
        return Err(Error::other("incomplete corpus"));
    }
    println!("{count} tables, {cells} cells matched");
    Ok(())
}
