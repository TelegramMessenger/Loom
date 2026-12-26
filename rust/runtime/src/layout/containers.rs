use super::box_model::{BoxStyle, Length, Size};
use super::grid::{GridGeometry, GridStyle};
use crate::model::Frame;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GridKind {
    Grid,
    LazyGrid,
}

pub fn grid<E>(
    kind: GridKind,
    style: GridStyle,
    inner_width: f64,
    origin: (f64, f64),
    children: &[BoxStyle],
    mut measure: impl FnMut(usize, Size) -> Result<Size, E>,
    mut place: impl FnMut(usize, Frame) -> Result<(), E>,
) -> Result<Size, E> {
    let geometry = if kind == GridKind::Grid {
        let width = if inner_width.is_finite() {
            inner_width
        } else {
            style.columns.clamp(1, 64) as f64 * 80.0
        };
        GridGeometry::resolve(
            GridStyle {
                width: None,
                ..style
            },
            width,
        )
    } else {
        GridGeometry::resolve(style, inner_width)
    };
    let fixed = geometry.cell_height > 0.0;
    let proposal = Size {
        width: geometry.cell_width,
        height: if fixed {
            geometry.cell_height
        } else {
            f64::INFINITY
        },
    };
    let mut measured = [Size::default(); 64];
    let mut y = 0.0;
    let mut first = 0;
    for row in children.chunks(geometry.columns()) {
        let mut row_height = geometry.cell_height;
        for (column, size) in measured[..row.len()].iter_mut().enumerate() {
            *size = measure(first + column, proposal)?;
            if !fixed {
                row_height = row_height.max(size.height);
            }
        }
        for (column, child) in row.iter().enumerate() {
            let size = measured[column];
            let fills = matches!(child.width.length, Length::Content)
                || matches!(child.width.length, Length::Fraction(p) if p >= 1.0);
            let width = if fills {
                geometry.cell_width
            } else {
                size.width.min(geometry.cell_width)
            };
            let height = match kind {
                GridKind::Grid if !matches!(child.height.length, Length::Points(h) if h.is_finite()) => {
                    row_height
                }
                GridKind::LazyGrid
                    if fixed
                        && child.height.length == Length::Content
                        && !child.height.max.is_some_and(f64::is_finite) =>
                {
                    geometry.cell_height
                }
                _ => size.height,
            };
            place(
                first + column,
                Frame {
                    x: origin.0 + column as f64 * (geometry.cell_width + geometry.spacing),
                    y: origin.1 + y,
                    width,
                    height,
                },
            )?;
        }
        y += row_height + geometry.row_spacing;
        first += row.len();
    }
    Ok(Size {
        width: geometry.width,
        height: if children.is_empty() {
            0.0
        } else {
            (y - geometry.row_spacing).max(0.0)
        },
    })
}

pub fn wrap<E>(
    inner_width: f64,
    spacing: f64,
    origin: (f64, f64),
    children: &[BoxStyle],
    mut measure: impl FnMut(usize, Size) -> Result<Size, E>,
    mut place: impl FnMut(usize, Frame) -> Result<(), E>,
) -> Result<Size, E> {
    let limit = if inner_width.is_finite() {
        inner_width
    } else {
        f64::MAX
    };
    let magnitude = limit.abs();
    let ulp = if magnitude == f64::MAX {
        magnitude - magnitude.next_down()
    } else {
        magnitude.next_up() - magnitude
    };
    let tolerance = ulp * 4.0;
    let mut x = 0.0;
    let mut y = 0.0;
    let mut line_height = 0.0_f64;
    let mut widest = 0.0_f64;
    for (i, child) in children.iter().enumerate() {
        let fill = child.width.length == Length::Fill || child.width.max == Some(f64::INFINITY);
        let minimum = if fill && inner_width.is_finite() {
            child.width.min
        } else {
            None
        };
        if x > 0.0 && minimum.is_some_and(|width| limit - x < width) {
            y += line_height + spacing;
            x = 0.0;
            line_height = 0.0;
        }
        let offered = if minimum.is_some() {
            (limit - x).max(0.0)
        } else {
            inner_width
        };
        let mut size = measure(
            i,
            Size {
                width: offered,
                height: f64::INFINITY,
            },
        )?;
        if x > 0.0 && x + size.width > limit + tolerance {
            y += line_height + spacing;
            x = 0.0;
            line_height = 0.0;
            if minimum.is_some() {
                size = measure(
                    i,
                    Size {
                        width: inner_width,
                        height: f64::INFINITY,
                    },
                )?;
            }
        }
        place(
            i,
            Frame {
                x: origin.0 + x,
                y: origin.1 + y,
                width: size.width,
                height: size.height,
            },
        )?;
        x += size.width + spacing;
        line_height = line_height.max(size.height);
        widest = widest.max(x - spacing);
        if inner_width.is_finite()
            && matches!(child.width.length, Length::Fraction(share) if share < 1.0)
        {
            widest = widest.max(inner_width);
        }
    }
    Ok(Size {
        width: widest,
        height: y + line_height,
    })
}
