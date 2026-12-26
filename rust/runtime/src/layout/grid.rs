use crate::model::Frame;

#[derive(Clone, Copy, Debug)]
pub struct GridStyle {
    pub columns: i64,
    pub spacing: Option<f64>,
    pub row_spacing: Option<f64>,
    pub minimum_cell_width: f64,
    pub cell_height: f64,
    pub width: Option<f64>,
    pub horizontal_padding: f64,
}

impl Default for GridStyle {
    fn default() -> Self {
        Self {
            columns: 2,
            spacing: None,
            row_spacing: None,
            minimum_cell_width: 0.0,
            cell_height: 0.0,
            width: None,
            horizontal_padding: 0.0,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct GridGeometry {
    columns: usize,
    pub cell_width: f64,
    pub spacing: f64,
    pub row_spacing: f64,
    pub width: f64,
    pub cell_height: f64,
}

impl GridGeometry {
    pub fn resolve(style: GridStyle, proposed_width: f64) -> Self {
        let mut columns = style.columns.clamp(1, 64) as usize;
        let spacing = style.spacing.filter(|x| x.is_finite()).unwrap_or(8.0);
        let row_spacing = style
            .row_spacing
            .filter(|x| x.is_finite())
            .unwrap_or(spacing);
        let mut width = if proposed_width.is_finite() {
            proposed_width
        } else {
            columns as f64 * 80.0 + spacing * (columns - 1) as f64
        };
        if let Some(fixed) = style.width.filter(|x| x.is_finite()) {
            width = width.min((fixed - style.horizontal_padding).max(0.0));
        }
        if style.minimum_cell_width.is_finite() && style.minimum_cell_width > 0.0 {
            let pitch = style.minimum_cell_width + spacing;
            let adaptive = if pitch == 0.0 {
                1.0
            } else {
                (width + spacing) / pitch
            };
            columns = (adaptive as usize).clamp(1, 64);
        }
        let cell_width = ((width - spacing * (columns - 1) as f64) / columns as f64).max(0.0);
        let cell_height = if style.cell_height.is_finite() {
            style.cell_height.max(0.0)
        } else {
            0.0
        };
        Self {
            columns,
            cell_width,
            spacing,
            row_spacing,
            width,
            cell_height,
        }
    }

    pub fn columns(self) -> usize {
        self.columns
    }

    fn x(self, column: usize) -> f64 {
        column as f64 * (self.cell_width + self.spacing)
    }
}

#[derive(Clone, Copy)]
pub struct GridSections<'a> {
    headers: &'a [usize],
    count: usize,
}

impl<'a> GridSections<'a> {
    pub fn new(headers: &'a [usize], count: usize) -> Option<Self> {
        if headers.len() > count
            || headers.last().is_some_and(|&i| i >= count)
            || headers.windows(2).any(|pair| pair[0] >= pair[1])
        {
            return None;
        }
        Some(Self { headers, count })
    }

    pub fn column(self, geometry: GridGeometry, index: usize) -> Option<usize> {
        if index >= self.count {
            return None;
        }
        let end = self.headers.partition_point(|&header| header <= index);
        let start = match end.checked_sub(1).map(|i| self.headers[i]) {
            Some(header) if header == index => return None,
            Some(header) => header + 1,
            None => 0,
        };
        Some((index - start) % geometry.columns)
    }

    fn start(self, geometry: GridGeometry, index: usize) -> usize {
        index - self.column(geometry, index).unwrap_or(0)
    }

    pub fn hit(self, geometry: GridGeometry, offsets: &[f64], x: f64, y: f64) -> Option<usize> {
        if offsets.len() != self.count {
            return None;
        }
        let first = *offsets.first()?;
        let top = if y < first { first } else { y };
        let last = offsets
            .partition_point(|&offset| offset <= top)
            .saturating_sub(1);
        let Some(column) = self.column(geometry, last) else {
            return Some(last);
        };
        let start = last - column;
        let pitch = geometry.cell_width + geometry.spacing;
        if pitch == 0.0 || x.is_nan() {
            return Some(start);
        }
        let requested = ((x + geometry.spacing / 2.0) / pitch) as usize;
        Some(start + requested.min(column))
    }
}

#[derive(Clone, Copy)]
pub struct GridRows<'a> {
    geometry: GridGeometry,
    sections: GridSections<'a>,
    heights: &'a [f64],
    estimate: f64,
    header_estimate: f64,
}

impl<'a> GridRows<'a> {
    pub fn new(
        geometry: GridGeometry,
        sections: GridSections<'a>,
        heights: &'a [f64],
        estimate: f64,
        header_estimate: f64,
    ) -> Option<Self> {
        if sections.count != heights.len() {
            return None;
        }
        let estimate = if geometry.cell_height > 0.0 {
            geometry.cell_height
        } else if estimate > 0.0 {
            estimate
        } else {
            44.0
        };
        let header_estimate = if header_estimate > 0.0 {
            header_estimate
        } else {
            estimate
        };
        Some(Self {
            geometry,
            sections,
            heights,
            estimate,
            header_estimate,
        })
    }

    fn height(self, index: usize, estimate: f64) -> f64 {
        let measured = self.heights[index];
        if measured.to_bits() != 0 {
            measured
        } else {
            estimate
        }
    }

    fn band_height(self, from: usize, to: usize, estimate: f64) -> f64 {
        (from..to).fold(0.0_f64, |h, i| h.max(self.height(i, estimate)))
    }

    pub fn reflow(self, offsets: &mut [f64], changed: usize) -> Option<f64> {
        let count = self.heights.len();
        if offsets.len() != count {
            return None;
        }
        if count == 0 {
            return Some(0.0);
        }
        let g = self.geometry;
        let mut i = self.sections.start(g, changed.min(count - 1));
        let mut y = if i == 0 {
            0.0
        } else {
            let previous = self.sections.start(g, i - 1);
            let estimate = if self.sections.column(g, previous).is_none() {
                self.header_estimate
            } else {
                self.estimate
            };
            offsets[previous] + self.band_height(previous, i, estimate) + g.row_spacing
        };
        let headers = self.sections.headers;
        let first = headers.partition_point(|&header| header < i);
        for &header in &headers[first..] {
            while i < header {
                let end = i + g.columns.min(header - i);
                let height = if g.cell_height > 0.0 {
                    g.cell_height
                } else {
                    self.band_height(i, end, self.estimate)
                };
                offsets[i..end].fill(y);
                y += height + g.row_spacing;
                i = end;
            }
            offsets[i] = y;
            y += self.height(i, self.header_estimate) + g.row_spacing;
            i += 1;
        }
        if g.cell_height > 0.0 {
            let pitch = g.cell_height + g.row_spacing;
            for (row, band) in offsets[i..].chunks_mut(g.columns).enumerate() {
                band.fill(if i == 0 {
                    row as f64 * pitch
                } else {
                    y + row as f64 * pitch
                });
            }
            y += (count - i).div_ceil(g.columns) as f64 * pitch;
        } else {
            while i < count {
                let end = i + g.columns.min(count - i);
                offsets[i..end].fill(y);
                y += self.band_height(i, end, self.estimate) + g.row_spacing;
                i = end;
            }
        }
        Some((y - g.row_spacing).max(0.0))
    }

    pub fn frame(self, offsets: &[f64], index: usize) -> Option<Frame> {
        if offsets.len() != self.sections.count {
            return None;
        }
        let y = *offsets.get(index)?;
        let (x, width, estimate) = match self.sections.column(self.geometry, index) {
            Some(column) => (
                self.geometry.x(column),
                self.geometry.cell_width,
                self.estimate,
            ),
            None => (0.0, self.geometry.width, self.header_estimate),
        };
        Some(Frame {
            x,
            y,
            width,
            height: self.height(index, estimate),
        })
    }
}
