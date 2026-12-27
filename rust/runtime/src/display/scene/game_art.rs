use super::{Frame, Grid, Pen, Pixels, Shell, Step};
use crate::display::effects::Fields;
use crate::model::Value;
use loom_game::{self as game, PixelArt, TileLayer, Tilemap, Tileset};
use loom_scene_2d::{Layout, Picture, Pixels as Atlas};
use std::sync::Arc;

#[derive(Debug, PartialEq)]
pub(in crate::display) struct GameArt {
    map: Tilemap,
    atlases: Vec<Option<Atlas>>,
    scale: f32,
    draw: Option<std::collections::BTreeSet<String>>,
}

pub(super) fn record<'a>(source: &Fields<'a>, record: Value) -> Fields<'a> {
    Fields {
        values: source.values,
        record,
    }
}

pub(super) fn integer(f: &Fields<'_>, key: &str) -> Option<i64> {
    f.values.integer(f.find(key).ok()??)
}

pub(super) fn image(f: &Fields<'_>) -> Option<Atlas> {
    let art = record(f, f.find("pixels").ok()??);
    let width = usize::try_from(integer(&art, "w")?).ok()?;
    let height = usize::try_from(integer(&art, "h")?).ok()?;
    if !(1..=game::MAX_ART_SIDE).contains(&width) || !(1..=game::MAX_ART_SIDE).contains(&height) {
        return None;
    }
    let colors = art.list("palette").ok()??;
    if colors.is_empty() || colors.len() > game::MAX_ART_COLORS + 1 {
        return None;
    }
    let palette = colors
        .iter()
        .map(|&color| u32::try_from(f.values.integer(color)?).ok())
        .collect::<Option<Vec<_>>>()?;
    let grid = art.input("grid").ok()?;
    let indices = PixelArt::decode(grid.text()?, width, height, palette.len())?;
    let art = PixelArt {
        width,
        height,
        palette,
        indices,
    };
    Atlas::new([width as i64, height as i64], art.premultiplied_rgba())
}

fn tileset(f: &Fields<'_>) -> Option<Tileset> {
    Some(Tileset {
        first_gid: u32::try_from(integer(f, "first")?).ok()?,
        image_width: integer(f, "iw")?,
        image_height: integer(f, "ih")?,
        tile_width: integer(f, "tw")?,
        tile_height: integer(f, "th")?,
        columns: integer(f, "cols")?,
        tile_count: integer(f, "count")?,
        margin: integer(f, "margin")?,
        spacing: integer(f, "spacing")?,
        ..Tileset::default()
    })
}

fn layer(f: &Fields<'_>) -> Option<TileLayer> {
    let width = integer(f, "w")?;
    let height = integer(f, "h")?;
    if !(1..=game::MAX_SIDE as i64).contains(&width)
        || !(1..=game::MAX_SIDE as i64).contains(&height)
    {
        return None;
    }
    let count = (width * height) as usize;
    if count > game::MAX_CELLS {
        return None;
    }
    let codes = f.input("gids").ok()?;
    Some(TileLayer {
        width,
        height,
        gids: game::decode_gids(codes.text()?, count)?,
        visible: f.input("visible").ok()?.truthy(),
        opacity: f.input("opacity").ok()?.double()?.clamp(0., 1.) as f32,
        name: f.input("name").ok()?.text()?.to_owned(),
        ..TileLayer::default()
    })
}

impl GameArt {
    pub(in crate::display) fn read(f: &Fields<'_>) -> Option<Self> {
        if f.input("kind").ok()?.text()? != "tilemap" {
            return None;
        }
        let scale = f.input("scale").ok()?.double().unwrap_or(1.) as f32;
        if !(scale > 0. && scale <= 64.) {
            return None;
        }
        let fields = record(f, f.find("map").ok()??);
        let mut map = Tilemap {
            width: integer(&fields, "w")?,
            height: integer(&fields, "h")?,
            tile_width: integer(&fields, "tw")?,
            tile_height: integer(&fields, "th")?,
            ..Tilemap::default()
        };
        Layout::new(&map, [0.; 2], scale)?;
        let sets = fields.list("tilesets").ok()??;
        let layers = fields.list("layers").ok()??;
        if sets.len() > game::MAX_TILESETS || layers.len() > game::MAX_LAYERS {
            return None;
        }
        if map.tile_width.max(map.tile_height)
            > loom_scene_2d::MAX_IMAGE_SIDE / loom_scene_2d::CHUNK
        {
            return None;
        }
        let mut atlases = Vec::new();
        for &value in sets {
            let fields = record(f, value);
            map.tilesets.push(tileset(&fields)?);
            atlases.push(image(&fields));
        }
        let mut remaining = game::MAX_CELLS;
        for &value in layers {
            let layer = layer(&record(f, value))?;
            remaining = remaining.checked_sub(layer.gids.len())?;
            map.layers.push(layer);
        }
        let draw = match f.list("draw").ok()? {
            Some(names) => Some(
                names
                    .iter()
                    .filter_map(|name| match *name {
                        Value::String(id) => f.values.string(id).ok().map(str::to_owned),
                        _ => None,
                    })
                    .collect(),
            ),
            None => None,
        };
        atlases.iter().any(Option::is_some).then_some(Self {
            map,
            atlases,
            scale,
            draw,
        })
    }

    pub(super) fn draw(&self, frame: Frame, clip: Frame, grid: Grid, pen: &mut Pen<'_>) {
        let Some(layout) = Layout::new(&self.map, [frame.x, frame.y], self.scale) else {
            return;
        };
        let Some([l, t, r, b]) = layout.chunks([clip.x, clip.y, clip.width, clip.height]) else {
            return;
        };
        let picture = Picture {
            map: &self.map,
            atlases: &self.atlases,
            draw: self.draw.as_ref(),
        };
        let Some([w, h]) = picture.chunk_size() else {
            return;
        };
        let scale = grid.backing;
        if !(scale > 0. && scale.is_finite()) {
            return;
        }
        let [cw, ch] = layout.chunk_size();
        let cols = cuts(cw * scale, w);
        let rows = cuts(ch * scale, h);
        for y in t..=b {
            for x in l..=r {
                let index = y as usize * layout.columns() + x as usize;
                let [ox, oy, ..] = layout.chunk_frame(x as usize, y as usize);
                for (top, bottom) in parts(ch, frame.y + oy, clip.y, clip.height, h, rows) {
                    for (left, right) in parts(cw, frame.x + ox, clip.x, clip.width, w, cols) {
                        let part = game::Frame {
                            x: left,
                            y: top,
                            width: right - left,
                            height: bottom - top,
                        };
                        let area = Frame {
                            x: frame.x + ox + left as f64 * cw / w as f64,
                            y: frame.y + oy + top as f64 * ch / h as f64,
                            width: part.width as f64 * cw / w as f64,
                            height: part.height as f64 * ch / h as f64,
                        };
                        place(area, scale, pen, |size| picture.pixels(index, part, size));
                    }
                }
            }
        }
    }
}

fn cuts(side: f64, texels: i64) -> i64 {
    ((side / 1024.).ceil() as i64).clamp(1, texels)
}

fn parts(
    side: f64,
    origin: f64,
    start: f64,
    length: f64,
    texels: i64,
    count: i64,
) -> impl Iterator<Item = (i64, i64)> {
    (0..count)
        .map(move |i| (i * texels / count, (i + 1) * texels / count))
        .filter(move |&(a, b)| {
            origin + b as f64 * side / texels as f64 > start
                && origin + a as f64 * side / (texels as f64) < start + length
        })
}

pub(super) fn place(
    frame: Frame,
    scale: f64,
    pen: &mut Pen<'_>,
    draw: impl FnOnce([i64; 2]) -> Option<Atlas>,
) {
    let w = (frame.width * scale - 0.01).ceil();
    let h = (frame.height * scale - 0.01).ceil();
    if !(w > 0. && h > 0. && w.is_finite() && h.is_finite()) {
        return;
    }
    let Some(image) = draw([w.min(2048.) as i64, h.min(2048.) as i64]) else {
        return;
    };
    let [width, height] = image.size();
    let mut bgra = image.bytes().to_vec();
    for pixel in bgra.chunks_exact_mut(4) {
        pixel.swap(0, 2)
    }
    let frame = Frame {
        x: (frame.x * scale).round() / scale,
        y: (frame.y * scale).round() / scale,
        width: w / scale,
        height: h / scale,
    };
    let picture = pen.into.pixels.len() as u32;
    pen.into.pixels.push(Arc::new(Pixels {
        width: width as u32,
        height: height as u32,
        bgra,
    }));
    pen.put(Step::Pixels {
        shell: Shell {
            frame,
            radii: [0.; 4],
            smooth: false,
        },
        picture,
        frame,
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::display::Scene;

    #[test]
    fn tile_parts_cover_whole_texels_and_skip_hidden_chunks() {
        assert_eq!(cuts(1024., 128), 1);
        assert_eq!(cuts(1024.01, 128), 2);
        assert_eq!(cuts(f64::MAX, 3), 3);
        assert_eq!(
            parts(1600., 0., 0., 1600., 15, 2).collect::<Vec<_>>(),
            [(0, 7), (7, 15)]
        );
        assert_eq!(
            parts(1600., 0., 800., 800., 16, 2).collect::<Vec<_>>(),
            [(8, 16)]
        );
    }

    #[test]
    fn pixel_art_keeps_alpha_and_orders_blue_before_red() {
        let mut scene = Scene::default();
        let mut pen = Pen {
            element: 0,
            instance: 0,
            into: &mut scene,
        };
        let frame = Frame {
            x: 1.25,
            y: 0.,
            width: 1.,
            height: 1.,
        };
        place(frame, 2., &mut pen, |size| {
            assert_eq!(size, [2, 2]);
            Atlas::new(size, [9, 41, 75, 127].repeat(4))
        });
        assert_eq!(scene.pixels[0].bgra, [75, 41, 9, 127].repeat(4));
        assert!(matches!(scene.commands[0].step,Step::Pixels{frame,..} if frame.x==1.5));
    }
}
