use super::{Finding, Item, Lens, Moment, Picture};
use std::collections::{HashMap, HashSet};

type Pixel = [u8; 4];

#[derive(PartialEq)]
struct Place {
    source: Option<String>,
    line: i64,
    bounds: [f64; 4],
}

struct Sample {
    place: Place,
    pixels: Vec<Pixel>,
    blank: bool,
}

#[derive(Default)]
pub(super) struct Flashes {
    previous: HashMap<String, Sample>,
    missing: HashMap<String, Sample>,
    last: Option<(usize, &'static str)>,
}

impl Flashes {
    pub(super) const NAME: &str = "flashes";

    pub(super) fn see(&mut self, frame: &Moment<'_>, lens: &mut Lens<'_, '_>) -> Result<Vec<Finding>, String> {
        let follows = self.last.is_some_and(|(index, step)| index + 1 == frame.index && step == frame.step);
        self.last = Some((frame.index, frame.step));
        if !follows || frame.rows_changed || frame.resized || frame.scrolled.is_some() {
            self.previous.clear();
            self.missing.clear();
        }
        let current = samples(frame, lens)?;
        let missing = std::mem::take(&mut self.missing);
        let mut findings = Vec::new();
        for item in &frame.items {
            let Some(sample) = current.get(&item.name) else {
                continue;
            };
            if sample.blank {
                if let Some(before) = self.previous.remove(&item.name)
                    && !before.blank
                    && before.place == sample.place
                    && differs(&before.pixels, sample.pixels[0])
                {
                    self.missing.insert(item.name.clone(), before);
                }
            } else if let Some(before) = missing.get(&item.name)
                && before.place == sample.place
                && before.pixels == sample.pixels
            {
                let what = if item.image.is_some() { "picture" } else { "row" };
                let message = format!("{what} goes blank for one frame and returns unchanged");
                let size = [("width", item.size.width), ("height", item.size.height)];
                let mut finding = frame.finding(Self::NAME, item, message, &size);
                finding.frame -= 1;
                findings.push(finding);
            }
        }
        self.previous = current;
        findings.sort_by(|a, b| (a.line, &a.element).cmp(&(b.line, &b.element)));
        Ok(findings)
    }
}

fn differs(pixels: &[Pixel], background: Pixel) -> bool {
    let differs = |pixel: &&Pixel| pixel.iter().zip(background).any(|(a, b)| a.abs_diff(b) >= 48);
    pixels.iter().filter(differs).count() >= 5
}

fn samples(frame: &Moment<'_>, lens: &mut Lens<'_, '_>) -> Result<HashMap<String, Sample>, String> {
    let mut samples = HashMap::new();
    if frame.animating || frame.scrolled.is_some() || frame.resized {
        return Ok(samples);
    }
    let mut seen = HashSet::new();
    for item in frame.items.iter().filter(|item| is_watched(item, frame)) {
        if !seen.insert(&item.name) {
            samples.remove(&item.name);
        } else if let Some(sample) = sample(item, &*lens.picture()?) {
            samples.insert(item.name.clone(), sample);
        }
    }
    Ok(samples)
}

fn is_watched(item: &Item, frame: &Moment<'_>) -> bool {
    (item.image.is_some() || item.is_row)
        && !item.hidden
        && item.size.width >= 8.
        && item.size.height >= 8.
        && item.origin.x >= 0.
        && item.origin.y >= 0.
        && item.origin.x + item.size.width <= frame.view.width
        && item.origin.y + item.size.height <= frame.view.height
}

fn sample(item: &Item, picture: &Picture) -> Option<Sample> {
    let (columns, rows) = if item.image.is_some() { (3, 3) } else { (24, 9) };
    let at = |origin: f64, side: f64, step: usize, steps: usize| (origin + step as f64 * side / (steps + 1) as f64) as usize;
    let mut pixels = Vec::with_capacity(columns * rows);
    for row in 1..=rows {
        for column in 1..=columns {
            let x = at(item.origin.x, item.size.width, column, columns);
            let y = at(item.origin.y, item.size.height, row, rows);
            pixels.push(picture.pixel(x, y)?);
        }
    }
    let first = pixels[0];
    let [a, b, c, alpha] = first;
    let is_neutral = a.max(b).max(c) - a.min(b).min(c) <= 8;
    Some(Sample {
        place: Place {
            source: item.image.clone(),
            line: item.line,
            bounds: [item.origin.x, item.origin.y, item.size.width, item.size.height],
        },
        blank: (alpha == 0 || is_neutral) && pixels.iter().all(|pixel| *pixel == first),
        pixels,
    })
}
