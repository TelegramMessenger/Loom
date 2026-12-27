use super::{Codegen, Location, Record, Result, Value, Values, atlas_layout, error, record, size};
use std::fmt::Write;
use std::rc::Rc;

fn integer(value: usize) -> Value {
    Value::Int(value as i64)
}

fn sheet(
    image: &str,
    frame: (usize, usize),
    atlas: (usize, usize, usize),
    clips: Vec<Value>,
    pixels: Option<Value>,
) -> Value {
    let mut fields = vec![
        ("image", Value::string(image)),
        ("fw", integer(frame.0)),
        ("fh", integer(frame.1)),
        ("cols", integer(atlas.0)),
        ("margin", integer(atlas.1)),
        ("spacing", integer(atlas.2)),
        ("clips", Value::list(clips)),
    ];
    if let Some(art) = pixels {
        fields.push(("pixels", art));
    }
    Value::Record(Record::from_pairs(fields.into_iter().map(|(k, v)| (Rc::from(k), v))))
}

fn clip(
    name: &str,
    frames: Vec<Value>,
    fps: f32,
    looping: bool,
    next: &str,
    events: Vec<Value>,
    holds: Vec<Value>,
) -> Value {
    let mut items = vec![
        Value::string(name),
        Value::list(frames),
        Value::Double(fps as f64),
        Value::Bool(looping),
        Value::string(next),
        Value::list(events),
    ];
    if !holds.is_empty() {
        items.push(Value::list(holds));
    }
    Value::list(items)
}

fn read_clip(name: &str, clips: &Record, at: Location) -> Result<Value> {
    let loc = Some(at);
    let c = clips
        .get(name)
        .and_then(Value::as_record)
        .ok_or_else(|| error(format!("clip {name} is a record with frames:, fps:, loop:, next: and events:"), loc))?;
    for (k, _) in c.iter() {
        if !matches!(&**k, "events" | "fps" | "frames" | "holds" | "loop" | "next") {
            return Err(error(format!("unknown clip argument {k} (events, fps, frames, holds, loop, next)"), loc));
        }
    }
    let index = |value: &Value| {
        value
            .as_int()
            .filter(|n| (0..65536).contains(n))
            .map(Value::Int)
            .ok_or_else(|| error(format!("clip {name} frames are frame indexes 0…65535"), loc))
    };
    let frames = match c.get("frames") {
        Some(v) if v.as_int().is_some() => vec![index(v)?],
        Some(Value::List(l)) if (1..=256).contains(&l.len()) => l.iter().map(index).collect::<Result<Vec<_>>>()?,
        _ => return Err(error(format!("clip {name} needs frames: [index, …] (1…256)"), loc)),
    };
    let mut events = Vec::new();
    if let Some(value) = c.get("events") {
        let Some(items) = value.as_record() else {
            return Err(error(
                format!(
                    "clip {name} events: is a record [\"1\": \"step\"], got {}",
                    crate::dump::value_description(value)
                ),
                loc,
            ));
        };
        for (k, v) in items.iter() {
            let (Some(pos), Some(event)) =
                (k.parse::<i32>().ok().filter(|n| *n >= 0 && (*n as usize) < frames.len()), v.as_str())
            else {
                return Err(error(
                    format!(
                        "clip {name} events: maps a frame position \"0\"…\"{}\" to an event name",
                        frames.len() - 1
                    ),
                    loc,
                ));
            };
            events.push((pos, event));
        }
    }
    if events.len() > 32 {
        return Err(error("at most 32 events per clip", loc));
    }
    events.sort_by_key(|(pos, _)| *pos);
    let events = events
        .into_iter()
        .map(|(pos, event)| Value::list(vec![Value::Int(pos.into()), Value::string(event)]))
        .collect();
    let next = c.get("next").and_then(Value::as_str);
    if let Some(n) = next
        && clips.get(n).is_none()
    {
        return Err(error(format!("clip {name} next: {n} is not a clip of this sheet"), loc));
    }
    let fps = c.get("fps").and_then(Value::as_double).unwrap_or(10.0);
    if !(0.0..=240.0).contains(&fps) {
        return Err(error(format!("clip {name} fps: is 0…240"), loc));
    }
    let mut holds = Vec::new();
    if let Some(value) = c.get("holds") {
        let Some(list) = value.as_list().filter(|l| l.len() == frames.len()) else {
            return Err(error(
                format!("clip {name} holds: is one duration in seconds for each of its {} frames", frames.len()),
                loc,
            ));
        };
        for item in list {
            let Some(hold) = item.as_double().filter(|n| *n > 0.0 && *n <= 3600.0) else {
                return Err(error(format!("clip {name} holds: are durations above 0 and at most 3600 seconds"), loc));
            };
            holds.push(Value::Double(hold.max(0.001)));
        }
    }
    Ok(clip(name, frames, fps as f32, c.get("loop").is_none_or(Value::is_truthy), next.unwrap_or(""), events, holds))
}

fn grid(indices: &[u8]) -> String {
    let mut out = String::new();
    let mut i = 0;
    while i < indices.len() {
        let mut end = i + 1;
        while end < indices.len() && indices[i] == indices[end] {
            end += 1;
        }
        if end - i > 1 {
            let _ = write!(out, "{}", end - i);
        }
        if let Some(c) = char::from_u32(65 + u32::from(indices[i])) {
            out.push(c);
        }
        i = end;
    }
    out
}

impl Codegen<'_> {
    pub(super) fn spritesheet(&mut self, v: &Values, order: Option<&[&str]>, at: Location) -> Result<Value> {
        let loc = Some(at);
        if let Some(source) = v.get("aseprite").and_then(Value::as_str).filter(|s| !s.is_empty()) {
            return self.aseprite(source, v, at);
        }
        let image = v
            .get("image")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| error("spritesheet image: names a pixels declaration or an image", loc))?;
        let frame = size(v.get("frame"), 16, 4096)
            .ok_or_else(|| error("spritesheet frame: is a size or [width, height]", loc))?;
        let art = self.pixels_for_image(image, at)?;
        let atlas = atlas_layout(v, "spritesheet", super::art_dimension(art.as_ref(), "w"), frame.0, at)?;
        let mut clips = Vec::new();
        if let Some(c) = v.get("clips") {
            let r = c.as_record().ok_or_else(|| {
                error("spritesheet clips: is a record [\"run\": [\"frames\": [0, 1], \"fps\": 10], …]", loc)
            })?;
            for key in super::ordered(r, order) {
                clips.push(read_clip(key, r, at)?);
            }
        }
        if clips.len() > 64 {
            return Err(error("at most 64 clips per sheet", loc));
        }
        if clips.is_empty() {
            clips.push(clip("default", vec![Value::Int(0)], 0.0, true, "", vec![], vec![]));
        }
        Ok(sheet(image, frame, atlas, clips, art))
    }

    fn aseprite(&self, source: &str, v: &Values, at: Location) -> Result<Value> {
        let loc = Some(at);
        let path = source.trim();
        let lower = path.to_lowercase();
        if !(lower.ends_with(".ase") || lower.ends_with(".aseprite")) {
            return Err(error("spritesheet aseprite: is a path to a .ase/.aseprite file", loc));
        }
        let failure = |e: String| error(format!("spritesheet aseprite: {e}"), loc);
        let bytes = if let Some(load) = self.binary_assets {
            load(path, self.source_id).map_err(failure)?
        } else if let Some(resolve) = self.module_resolver {
            resolve(path, self.source_id).map_err(failure)?.text.into_bytes()
        } else {
            return Err(error(
                format!(
                    "spritesheet aseprite: \"{source}\" needs a file resolver; pass the file or compile with modules"
                ),
                loc,
            ));
        };
        let doc = loom_aseprite_import::parse(&bytes).map_err(failure)?;
        let frame = if v.contains_key("frame") {
            size(v.get("frame"), 0, 4096)
                .ok_or_else(|| error("spritesheet frame: is a size or [width, height]", loc))?
        } else {
            (doc.width(), doc.height())
        };
        let inset = |label: &str| match v.get(label) {
            None => Ok(0),
            Some(v) => v
                .as_int()
                .filter(|n| (0..=1024).contains(n))
                .map(|n| n as usize)
                .ok_or_else(|| error(format!("spritesheet {label}: is 0…1024 pixels"), loc)),
        };
        let margin = inset("margin")?;
        let spacing = inset("spacing")?;
        let columns = v
            .get("columns")
            .and_then(Value::as_int)
            .unwrap_or_else(|| (doc.frames().len() as f64).sqrt().round().max(1.0) as i64);
        if !(1..=4096).contains(&columns) {
            return Err(error("spritesheet columns: is 1…4096", loc));
        }
        let layout = loom_aseprite_import::Layout {
            columns: Some(columns as usize),
            frame_width: Some(frame.0),
            frame_height: Some(frame.1),
            margin,
            spacing,
        };
        let build = doc.make_sprite_sheet(path, layout).map_err(failure)?;
        let pixels = record([
            ("w", integer(build.width)),
            ("h", integer(build.height)),
            ("palette", Value::list(build.palette.into_iter().map(|p| Value::Int(p.into())).collect())),
            ("grid", Value::string(&grid(&build.indices))),
        ]);
        let clips = build
            .clips
            .into_iter()
            .map(|c| {
                clip(
                    &c.name,
                    c.frames.into_iter().map(|i| Value::Int(i.into())).collect(),
                    c.fps,
                    c.looping,
                    "",
                    vec![],
                    c.holds.into_iter().map(Value::Double).collect(),
                )
            })
            .collect();
        Ok(sheet(
            &build.image,
            (build.frame_width, build.frame_height),
            (build.columns, build.margin, build.spacing),
            clips,
            Some(pixels),
        ))
    }
}
