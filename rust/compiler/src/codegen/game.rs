mod sprite;
mod tilemap;

use super::{Codegen, Result, Scope, error};
use crate::syntax::{Arg, ArgValue, Expr as Ast, Location};
use crate::{Prop, PropKey, PropValue, Record, Value};
use std::collections::HashMap;
use std::rc::Rc;

type Values = HashMap<String, Value>;

fn record<const N: usize>(fields: [(&str, Value); N]) -> Value {
    Value::Record(Record::from_pairs(fields.into_iter().map(|(k, v)| (Rc::from(k), v))))
}

fn ordered<'a>(record: &'a Record, order: Option<&[&'a str]>) -> Vec<&'a str> {
    match order {
        Some(keys) if keys.len() == record.len() && keys.iter().all(|k| record.get(k).is_some()) => keys.to_vec(),
        _ => record.iter().map(|(k, _)| k.as_ref()).collect(),
    }
}

fn size(value: Option<&Value>, fallback: i64, max: i64) -> Option<(usize, usize)> {
    let (w, h) = if let Some(v) = value {
        if let Some(n) = v.as_int() {
            (n, n)
        } else {
            let [w, h] = v.as_list()? else { return None };
            (w.as_int()?, h.as_int()?)
        }
    } else {
        (fallback, fallback)
    };
    ((1..=max).contains(&w) && (1..=max).contains(&h)).then_some((w as usize, h as usize))
}

fn atlas_layout(
    v: &Values,
    keyword: &str,
    width: Option<usize>,
    cell: usize,
    loc: Location,
) -> Result<(usize, usize, usize)> {
    let inset = |label: &str| match v.get(label) {
        None => Ok(0),
        Some(v) => v
            .as_int()
            .filter(|n| (0..=1024).contains(n))
            .map(|n| n as usize)
            .ok_or_else(|| error(format!("{keyword} {label}: is 0…1024 pixels"), Some(loc))),
    };
    let margin = inset("margin")?;
    let spacing = inset("spacing")?;
    let columns = v
        .get("columns")
        .and_then(Value::as_int)
        .or_else(|| width.map(|w| grid_count(w, cell, margin, spacing) as i64))
        .ok_or_else(|| error(format!("{keyword} columns: is required for an image atlas"), Some(loc)))?;
    if !(1..=4096).contains(&columns) {
        return Err(error(format!("{keyword} columns: is 1…4096"), Some(loc)));
    }
    Ok((columns as usize, margin, spacing))
}

fn grid_count(total: usize, cell: usize, margin: usize, spacing: usize) -> usize {
    ((total + spacing).saturating_sub(2 * margin) / (cell + spacing)).max(1)
}

fn pixel_art(values: &Values, at: Location) -> Result<Value> {
    let failure = |message| error(message, Some(at));
    let entries = values
        .get("palette")
        .and_then(Value::as_record)
        .ok_or_else(|| failure(r##"pixels palette: is a record ["a": "#rrggbb", …]"##))?;
    let mut palette = Vec::with_capacity(entries.len());
    for (key, value) in entries.iter() {
        let rgba = value
            .as_str()
            .and_then(loom_game::PixelArt::color)
            .filter(|_| crate::text::count(key) == 1)
            .ok_or_else(|| failure(r##"pixels palette maps single characters to "#rrggbb" or "#rrggbbaa""##))?;
        palette.push((key.as_ref(), rgba));
    }
    let dimensions = values
        .get("size")
        .and_then(Value::as_list)
        .and_then(|dims| {
            let [w, h] = dims else { return None };
            Some((w.as_int()?, h.as_int()?))
        })
        .ok_or_else(|| failure("pixels size: is [width, height]"))?;
    let data = values.get("data").and_then(Value::as_str).ok_or_else(|| failure("pixels data: is a string"))?;
    fn characters(s: &str) -> Vec<&str> {
        crate::text::clusters(s).into_iter().map(|(a, b)| &s[a as usize..b as usize]).collect()
    }
    let art = loom_game::PixelArt::parse(
        data,
        dimensions.0.try_into().unwrap_or(0),
        dimensions.1.try_into().unwrap_or(0),
        &palette,
        characters,
    )
    .map_err(|message| error(message, Some(at)))?;
    let grid = Value::string(&art.encoded());
    Ok(record([
        ("w", Value::Int(art.width as i64)),
        ("h", Value::Int(art.height as i64)),
        ("palette", Value::list(art.palette.into_iter().map(|c| Value::Int(i64::from(c))).collect())),
        ("grid", grid),
    ]))
}

fn art_dimension(art: Option<&Value>, key: &str) -> Option<usize> {
    art?.as_record()?.get(key)?.as_int()?.try_into().ok()
}

impl Codegen<'_> {
    pub(super) fn game_view(&mut self, name: &str, args: &[Arg], scope: &Scope, loc: Location) -> Result<Vec<Prop>> {
        let tilemap = name == "Tilemap";
        let (keyword, kind, key, allowed): (_, _, _, &[&str]) = if tilemap {
            ("tilemap", "tilemap", "map", &["collide", "collidesWith", "draw", "friction", "layer", "scale"])
        } else {
            ("spritesheet", "sprite", "sheet", &["clip", "flip", "playing", "scale", "speed"])
        };
        let mut fields = vec![("kind".into(), Ast::Literal(Value::string(kind)))];
        let mut asset = None;
        let mut scale = 1.0;
        for (i, a) in args.iter().enumerate() {
            let loc = a.loc.unwrap_or(loc);
            let ArgValue::Expr(e) = &a.value else { return Err(error(format!("{name} takes values"), Some(loc))) };
            if i == 0 && a.label.is_none() {
                let Ast::Literal(Value::String(id)) = e else {
                    return Err(error(format!("{name}(\"name\") names a top-level {keyword} declaration"), Some(loc)));
                };
                asset = Some(self.game_asset(keyword, id, loc)?);
                continue;
            }
            let Some(label) = a.label.as_deref().filter(|l| allowed.contains(l)) else {
                return Err(error(format!("{name} takes a {keyword} name, then {}:", allowed.join(":, ")), Some(loc)));
            };
            if label == "scale" {
                scale = self
                    .constant(e, scope)?
                    .and_then(|v| v.as_double())
                    .filter(|n| *n > 0.0 && *n <= 64.0)
                    .ok_or_else(|| {
                        error(format!("{name} scale: is a constant number of points per pixel, 0…64"), Some(loc))
                    })?;
            }
            fields.push((label.to_owned(), e.clone()));
        }
        let Some(Value::Record(r)) = asset else {
            return Err(error(format!("{name}(\"name\") needs the name of a {keyword} declaration"), Some(loc)));
        };
        let dimension = |k, fallback| r.get(k).and_then(Value::as_int).unwrap_or(fallback) as f64;
        let (w, h) = if tilemap {
            (dimension("w", 0) * dimension("tw", 0), dimension("h", 0) * dimension("th", 0))
        } else {
            (dimension("fw", 16), dimension("fh", 16))
        };
        fields.push((key.to_owned(), Ast::Literal(Value::Record(r))));
        Ok(vec![
            Prop::new(PropKey::Game, self.prop_value(&Ast::Record(fields), scope)?),
            Prop::new(PropKey::Width, PropValue::Constant(Value::Double(w * scale))),
            Prop::new(PropKey::Height, PropValue::Constant(Value::Double(h * scale))),
        ])
    }

    fn pixels_for_image(&mut self, image: &str, at: Location) -> Result<Option<Value>> {
        for candidate in std::iter::once(image).chain(image.rsplit_once('.').map(|(stem, _)| stem)) {
            if self.file.game_assets.iter().any(|asset| asset.keyword == "pixels" && asset.name == candidate) {
                return self.game_asset("pixels", candidate, at).map(Some);
            }
        }
        Ok(None)
    }

    fn game_asset(&mut self, keyword: &str, name: &str, at: Location) -> Result<Value> {
        let key = format!("{keyword}:{name}");
        if let Some(v) = self.game_assets.get(&key) {
            return Ok(v.clone());
        }
        let file = self.file.clone();
        let decl = file
            .game_assets
            .iter()
            .find(|a| a.keyword == keyword && a.name == name)
            .ok_or_else(|| error(format!("unknown {keyword} {name}"), Some(at)))?;
        let scope = Scope::root(0);
        let mut values = Values::new();
        let mut order = HashMap::new();
        let allowed: &[&str] = match keyword {
            "tilemap" => &[
                "collides",
                "collision",
                "columns",
                "data",
                "layers",
                "legend",
                "margin",
                "markers",
                "spacing",
                "tile",
                "tiled",
                "tileset",
                "triggers",
            ],
            "pixels" => &["data", "palette", "size"],
            _ => &["aseprite", "clips", "columns", "frame", "image", "margin", "spacing"],
        };
        for a in &decl.args {
            let loc = a.loc.or(Some(decl.loc));
            let (Some(label), ArgValue::Expr(e)) = (&a.label, &a.value) else {
                return Err(error(format!("{keyword} takes labelled values"), loc));
            };
            if !allowed.contains(&label.as_str()) {
                return Err(error(format!("unknown {keyword} argument {label} ({})", allowed.join(", ")), loc));
            }
            if let Ast::Record(items) = e {
                order.insert(label.as_str(), items.iter().map(|(k, _)| k.as_str()).collect::<Vec<_>>());
            }
            let v = self
                .constant(e, &scope)?
                .ok_or_else(|| error(format!("{keyword} {label}: must be a constant"), loc))?;
            values.insert(label.clone(), v);
        }
        let value = if keyword == "pixels" {
            pixel_art(&values, decl.loc)?
        } else if keyword == "spritesheet" {
            self.spritesheet(&values, order.get("clips").map(Vec::as_slice), decl.loc)?
        } else {
            self.tilemap(name, &values, order.get("layers").map(Vec::as_slice), decl.loc)?
        };
        self.game_assets.insert(key, value.clone());
        Ok(value)
    }
}
