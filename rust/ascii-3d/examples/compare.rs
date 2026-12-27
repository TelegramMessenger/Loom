use loom_ascii_3d::{Analyzer, Cell, Composer, Config, Frame, Glyphs, Image, Masks};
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

    fn layout(&mut self, index: usize) -> Result<()> {
        let pair = self.flag()?;
        let values = self.words()?;
        let [
            w,
            h,
            stars,
            hue_shift,
            shade,
            exposure,
            edge_threshold,
            glow,
            vignette,
            quiet,
            focus,
            ground_dim,
            aerial,
            levels,
            near,
            far,
        ] = <[u32; 16]>::try_from(values).map_err(|_| Error::other("number count"))?.map(f32::from_bits);
        let c = Config {
            cell: if pair { [w, h] } else { Config::scalar_cell(w) },
            stars,
            hue_shift,
            shade,
            exposure,
            edge_threshold,
            glow,
            vignette,
            quiet,
            focus,
            ground_dim,
            aerial,
            levels: levels as u8,
            fog: Some([near, far]),
            aerial_range: Some([far, near]),
            ..Config::default()
        }
        .normalized();
        let [n, f] = c.fog.ok_or(Error::other("fog"))?;
        let [a, b] = c.aerial_range.ok_or(Error::other("aerial"))?;
        let result = [
            c.cell[0],
            c.cell[1],
            c.stars,
            c.hue_shift,
            c.shade,
            c.exposure,
            c.edge_threshold,
            c.glow,
            c.vignette,
            c.quiet,
            c.focus,
            c.ground_dim,
            c.aerial,
            c.levels as f32,
            n,
            f,
            a,
            b,
        ]
        .map(f32::to_bits);
        if self.words()? != result {
            return Err(Error::other(format!("config {index}")));
        }
        let view = [self.size()?, self.size()?];
        let scale = self.float()?;
        let budget = self.size()?;
        let grid = loom_ascii_3d::Grid::desktop(view, scale, &c, budget);
        if self.flag()? != grid.is_some() {
            return Err(Error::other(format!("layout {index}: availability")));
        }
        if let Some(g) = grid {
            for pair in [g.cell, g.size, g.scene] {
                if [self.size()?, self.size()?] != pair {
                    return Err(Error::other(format!("layout {index}: {g:?}")));
                }
            }
            if self.vectors()? != g.projection(view) {
                return Err(Error::other(format!("projection {index}")));
            }
            let mut rects = [[0.; 4]; loom_ascii_3d::MAX_FINE_RECTS];
            let count = g.fine_rects(view, &self.vectors()?, &mut rects);
            if self.vectors()? != rects[..count] {
                return Err(Error::other(format!("rects {index}")));
            }
        }
        Ok(())
    }

    fn record(&mut self, analyzer: &mut Analyzer, composer: &mut Composer, counts: &mut Counts) -> Result<()> {
        let kind = self.word()?;
        if kind == 2 {
            counts.layouts += 1;
            return self.layout(counts.layouts - 1);
        }
        let index = counts.tables;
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
            cell: [6., 10.],
            crisp: self.flag()?,
            levels: self.word()? as u8,
            vignette: self.float()?,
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
        if kind == 1 {
            let (w, h) = (self.size()?, self.size()?);
            let alpha = self.bytes(1)?;
            let atlas = Masks { slot: cell, alpha: &alpha };
            let fine_alpha;
            let fine = if self.flag()? {
                let slot = [self.size()?, self.size()?];
                fine_alpha = self.bytes(1)?;
                Some(Masks { slot, alpha: &fine_alpha })
            } else {
                None
            };
            let coarse = self.cells()?;
            let detail = self.cells()?;
            let expected = self.bytes(1)?;
            let image = Image { frame: &frame, atlas, coarse: &coarse, fine, detail: &detail };
            let mut result = vec![0; expected.len()];
            composer
                .compose(&image, w, h, &mut result)
                .map_err(|e| Error::other(format!("image {}: {e:?}", counts.images)))?;
            if result != expected {
                let pos = result.iter().zip(&expected).take_while(|(a, b)| a == b).count();
                return Err(Error::other(format!(
                    "image {} ({w}x{h}) cell {cell:?}, byte {pos}: Swift {}, Rust {}",
                    counts.images, expected[pos], result[pos]
                )));
            }
            counts.images += 1;
            counts.pixels += expected.len() / 4;
            return Ok(());
        }
        counts.tables += 1;
        let edges = self.bytes(1)?;
        let coarse = self.cells()?;
        let detail = self.cells()?;
        let mut output = vec![Cell::default(); coarse.len()];
        let table = analyzer.analyze(&frame, glyphs, Some(glyphs), &mut output);
        if coarse.is_empty() && frame.validate().is_err() && table.is_err() {
            return Ok(());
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
            if actual != expected && counts.is_system_root && actual.len() == expected.len() {
                counts.changed(actual, expected);
            } else if actual != expected {
                let pos = actual.iter().zip(expected).take_while(|(a, b)| a == b).count();
                return Err(Error::other(format!(
                    "table {index} ({width}x{height} -> {cols}x{rows}), {name} cell {pos}: Swift {:?}, Rust {:?}",
                    expected.get(pos),
                    actual.get(pos)
                )));
            }
        }
        let mut streamed = vec![Cell::default(); output.len()];
        analyzer
            .analyze_cells(&frame, glyphs, &mut streamed)
            .map_err(|e| Error::other(format!("streaming table {index}: {e:?}")))?;
        if streamed != output {
            return Err(Error::other(format!("streaming table {index} differs from full analysis")));
        }
        let rows = analyzer
            .analyze_detail(&frame, glyphs, Some(glyphs), &mut streamed)
            .map_err(|e| Error::other(format!("detail table {index}: {e:?}")))?
            .to_vec();
        let table = analyzer
            .analyze(&frame, glyphs, Some(glyphs), &mut output)
            .map_err(|e| Error::other(format!("table {index}: {e:?}")))?;
        if rows != table.detail || streamed != table.coarse {
            return Err(Error::other(format!("detail table {index} differs from full analysis")));
        }
        counts.cells += coarse.len() + detail.len();
        counts.edges += edges.len();
        Ok(())
    }
}

#[derive(Default)]
struct Counts {
    layouts: usize,
    tables: usize,
    cells: usize,
    edges: usize,
    images: usize,
    pixels: usize,
    is_system_root: bool,
    others: usize,
    glyphs: usize,
    tables_changed: usize,
    step: u8,
}

impl Counts {
    fn changed(&mut self, actual: &[Cell], expected: &[Cell]) {
        self.tables_changed += 1;
        for (a, b) in actual.iter().zip(expected).filter(|(a, b)| a != b) {
            self.others += 1;
            self.glyphs += usize::from((a.glyph, a.mode) != (b.glyph, b.mode));
            for (x, y) in a.ink.iter().chain(&a.paper).zip(b.ink.iter().chain(&b.paper)) {
                self.step = self.step.max(x.abs_diff(*y));
            }
        }
    }
}

fn main() -> Result<()> {
    let mut input = Input(io::stdin().lock());
    let mut analyzer = Analyzer::default();
    let mut composer = Composer::default();
    let is_system_root = std::env::args().any(|a| a == "--system-root");
    let mut counts = Counts { is_system_root, ..Counts::default() };
    while !input.0.fill_buf()?.is_empty() {
        input.record(&mut analyzer, &mut composer, &mut counts)?;
    }
    let Counts { layouts, tables, cells, edges, images, pixels, others, glyphs, tables_changed, step, .. } = counts;
    if layouts != 1025 || tables < 3954 || cells == 0 || edges == 0 || images < 584 || pixels == 0 {
        return Err(Error::other("incomplete corpus"));
    }
    if is_system_root {
        println!(
            "With the cube root of this C library {others} of {cells} cells differ, in {tables_changed} tables, {glyphs} of them in the glyph, the largest step is {step} of 255"
        );
        return Ok(());
    }
    println!(
        "{layouts} layouts, {tables} table cases, {cells} cells, {edges} edge bytes, {images} images, {pixels} pixels matched"
    );
    Ok(())
}
