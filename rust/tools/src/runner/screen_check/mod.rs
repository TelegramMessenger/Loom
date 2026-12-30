mod data;
mod flashes;
mod needless_drawing;
mod rows_jump;

use super::{
    Prepared, Screen, drive, registry,
    screen::Surface,
    shot,
    values::{export, reason},
};
use crate::{
    Value,
    check::Environment,
    protocol::{object, printed},
    scenario::Scenario,
};
use loom_compiler::{NodeKind, PropKey};
use loom_runtime::{
    controls::Point,
    display::Display,
    identity::InstanceId,
    layout::{box_model::Size, tree::Kind},
};
use flashes::Flashes;
use needless_drawing::NeedlessDrawing;
use rows_jump::RowsJump;
use std::{
    collections::{HashMap, HashSet},
    path::Path,
    rc::Rc,
    time::Instant,
};

const DATA: &[&str] = &["mock", "none", "one", "many"];
const STEPS: &[&str] = &["open", "scroll", "resize", "close"];
const KINDS: &[&str] = &[RowsJump::NAME, Flashes::NAME, NeedlessDrawing::NAME];
const FRAME: f64 = 1000. / 60.;
const TOO_MANY_VIEWS: usize = 4_000;

pub(crate) struct Request<'a> {
    pub data: Option<&'a str>,
    pub steps: Option<&'a str>,
    pub find: Option<&'a str>,
    pub size: Option<(f64, f64)>,
    pub scale: Option<f64>,
    pub paint: &'a shot::Paint<'a>,
}

#[derive(Clone)]
struct Finding {
    kind: &'static str,
    line: i64,
    element: String,
    data: String,
    step: &'static str,
    frame: usize,
    message: String,
    values: Vec<(&'static str, f64)>,
}

impl Finding {
    fn value(&self) -> Value {
        let values = self.values.iter().map(|&(name, value)| (name.into(), Value::Double(value)));
        object([
            ("kind", Value::string(self.kind)),
            ("line", Value::Int(self.line)),
            ("element", Value::string(&self.element)),
            ("data", Value::string(&self.data)),
            ("step", Value::string(self.step)),
            ("frame", Value::Int(self.frame as i64)),
            ("message", Value::string(&self.message)),
            ("values", Value::Record(crate::Record::from_pairs(values))),
        ])
    }
}

struct Run {
    data: String,
    rows: usize,
    size: Size,
    frames: usize,
    seconds: f64,
}

pub(crate) struct Report {
    document: String,
    steps: Vec<&'static str>,
    runs: Vec<Run>,
    findings: Vec<Finding>,
}

impl Report {
    pub(crate) fn is_clean(&self) -> bool {
        self.findings.is_empty()
    }

    pub(crate) fn text(&self) -> String {
        let file = Path::new(&self.document).file_name().unwrap_or_default().to_string_lossy();
        let line = |finding: &Finding| {
            let Finding { kind, line, element, data, step, frame, message, .. } = finding;
            format!("{file}:{line}: {kind}: {message} ({element}, data {data}, step {step}, frame {frame})")
        };
        self.findings.iter().map(line).collect::<Vec<_>>().join("\n")
    }

    pub(crate) fn runs(&self) -> impl Iterator<Item = String> + '_ {
        self.runs.iter().map(|Run { data, rows, frames, seconds, .. }| {
            format!("{data}: {rows} rows, {frames} frames, {seconds:.1} s")
        })
    }

    pub(crate) fn json(&self) -> String {
        let steps = Value::list(self.steps.iter().map(|step| Value::string(step)).collect());
        let runs = self.runs.iter().map(|run| {
            let size = [run.size.width, run.size.height].map(|side| Value::Int(side as i64));
            object([
                ("data", Value::string(&run.data)),
                ("rows", Value::Int(run.rows as i64)),
                ("size", Value::list(size.to_vec())),
                ("steps", steps.clone()),
                ("frames", Value::Int(run.frames as i64)),
                ("seconds", Value::Double(run.seconds)),
            ])
        });
        printed(&object([
            ("document", Value::string(&self.document)),
            ("runs", Value::list(runs.collect())),
            ("findings", Value::list(self.findings.iter().map(Finding::value).collect())),
        ]))
    }
}

struct Item {
    identity: InstanceId,
    kind: NodeKind,
    name: String,
    line: i64,
    origin: Point,
    size: Size,
    parent: Option<usize>,
    scrollers: Vec<InstanceId>,
    is_painted: bool,
    is_row: bool,
    hidden: bool,
    image: Option<String>,
    stamp: u32,
    plays: bool,
}

#[derive(PartialEq)]
struct Picture {
    columns: usize,
    pixels: Vec<u8>,
}

impl Picture {
    fn pixel(&self, x: usize, y: usize) -> Option<[u8; 4]> {
        let at = (x < self.columns).then_some(y * self.columns + x)?;
        self.pixels.as_chunks().0.get(at).copied()
    }
}

struct Lens<'s, 'a> {
    screen: &'s mut Screen<'a>,
    paint: &'s shot::Paint<'s>,
    taken: Option<Rc<Picture>>,
}

impl Lens<'_, '_> {
    fn picture(&mut self) -> Result<Rc<Picture>, String> {
        if let Some(taken) = &self.taken {
            return Ok(taken.clone());
        }
        let (_, image) = shot::rasterize_screen(self.screen, 1., None, self.paint)?;
        let columns = image.area().columns.end - image.area().columns.start;
        let taken = Rc::new(Picture {
            columns: usize::try_from(columns).unwrap_or_default(),
            pixels: image.bgra().to_vec(),
        });
        if taken.pixels.is_empty() {
            return Err("could not take the picture of a frame".into());
        }
        self.taken = Some(taken.clone());
        Ok(taken)
    }
}

struct Moment<'a> {
    data: &'a str,
    step: &'static str,
    index: usize,
    view: Size,
    items: Vec<Item>,
    scrolled: Option<(InstanceId, Point)>,
    resized: bool,
    rows_changed: bool,
    animating: bool,
}

impl Moment<'_> {
    fn finding(&self, kind: &'static str, item: &Item, message: String, values: &[(&'static str, f64)]) -> Finding {
        Finding {
            kind,
            line: item.line,
            element: item.name.clone(),
            data: self.data.into(),
            step: self.step,
            frame: self.index,
            message,
            values: values.to_vec(),
        }
    }

    fn shows(&self, item: &Item, before: Point) -> bool {
        [before, item.origin].iter().any(|origin| {
            origin.x < self.view.width
                && origin.y < self.view.height
                && origin.x + item.size.width > 0.
                && origin.y + item.size.height > 0.
        })
    }
}

#[derive(Clone, Copy)]
enum Turn {
    Rest,
    Scroll(f64),
    Resize(f64),
}

fn turns(steps: &[&'static str], width: f64) -> Vec<(&'static str, Turn)> {
    use Turn::{Resize, Rest, Scroll};
    let mut turns = Vec::new();
    for &step in steps {
        let mut add = |turn, count| turns.extend(std::iter::repeat_n((step, turn), count));
        match step {
            "open" => add(Rest, 45),
            "scroll" => {
                for (turn, count) in [(Scroll(-40.), 60), (Scroll(40.), 30), (Rest, 20), (Scroll(40.), 30), (Rest, 20)] {
                    add(turn, count);
                }
            }
            "resize" => {
                for width in [width - 60., width + 120., width] {
                    add(Resize(width.max(200.)), 1);
                    add(Rest, 10);
                }
            }
            _ => {}
        }
    }
    turns
}

fn chosen(text: Option<&str>, known: &'static [&'static str], what: &str, all: &str) -> Result<Vec<&'static str>, String> {
    let Some(text) = text else {
        return Ok(known.to_vec());
    };
    text.split(',')
        .filter(|name| !name.is_empty())
        .map(|name| {
            known
                .iter()
                .copied()
                .find(|known| *known == name)
                .ok_or_else(|| format!("unknown {what} {name}; {all}: {}", known.join(", ")))
        })
        .collect()
}

pub(crate) fn run(file: &Path, env: &Environment, base: &Scenario, request: &Request<'_>) -> Result<Report, String> {
    let steps = chosen(request.steps, STEPS, "step", "steps")?;
    let data = chosen(request.data, DATA, "data", "data")?;
    let kinds = chosen(request.find, KINDS, "finding", "findings")?;
    let libraries = registry(file, env)?;
    let source = std::fs::read_to_string(file).map_err(|error| error.to_string())?;
    let page = shot::prepare_source(Some(file), &source, env, &libraries, true)?;
    let mut base = base.clone();
    if let Some((width, height)) = request.size {
        (base.width, base.height) = (Some(width), Some(height));
    }
    base.width.get_or_insert(380.);
    base.height.get_or_insert(720.);
    let check = Check { page: &page, base: &base, scale: request.scale, paint: request.paint, steps: &steps, kinds: &kinds };
    let mut report = Report {
        document: file.display().to_string(),
        steps: steps.clone(),
        runs: Vec::new(),
        findings: Vec::new(),
    };
    let mut seen = HashSet::new();
    for name in data {
        let (run, findings) = check.data(name)?;
        report.runs.push(run);
        report.findings.extend(findings.into_iter().filter(|finding| seen.insert((finding.kind, finding.line))));
    }
    Ok(report)
}

struct Check<'a> {
    page: &'a Prepared<'a>,
    base: &'a Scenario,
    scale: Option<f64>,
    paint: &'a shot::Paint<'a>,
    steps: &'a [&'static str],
    kinds: &'a [&'static str],
}

impl Check<'_> {
    fn open<T>(&self, data: &str, many: usize, play: impl FnOnce(&mut Screen<'_>, usize) -> Result<T, String>) -> Result<T, String> {
        let mut scenario = self.base.clone();
        let rows = data::fill(data, &self.page.compiled, &mut scenario, many);
        scenario.validate(&self.page.compiled, self.page.registry)?;
        let surface = Surface { scale: self.scale, ..Surface::default() };
        Screen::run_on(self.page, &scenario, surface, |screen| play(screen, rows))
    }

    fn data(&self, name: &str) -> Result<(Run, Vec<Finding>), String> {
        let started = Instant::now();
        let mut many = data::MANY;
        if name == "many" {
            let eager = |many| self.open(name, many, |screen, rows| Ok((rows, eager_rows(screen))));
            let (rows, before) = eager(data::BUILT / 2)?;
            if rows > 0 && eager(data::BUILT)?.1 >= before + (before / 4).max(4) {
                many = data::BUILT;
            }
        }
        let play = |many| self.open(name, many, |screen, rows| self.play(screen, name, rows));
        let played = match play(many)? {
            None => play(data::BUILT)?,
            played => played,
        };
        let (mut run, findings) = played.ok_or("the screen builds too many views")?;
        run.seconds = started.elapsed().as_secs_f64();
        Ok((run, findings))
    }

    fn play(&self, screen: &mut Screen<'_>, data: &str, rows: usize) -> Result<Option<(Run, Vec<Finding>)>, String> {
        let mut jumps = self.kinds.contains(&RowsJump::NAME).then(RowsJump::default);
        let mut flashes = self.kinds.contains(&Flashes::NAME).then(Flashes::default);
        let mut needless = self.kinds.contains(&NeedlessDrawing::NAME).then(NeedlessDrawing::default);
        let mut findings = Vec::new();
        let mut keys = HashMap::new();
        let mut revision = None;
        let mut scroller = None;
        let mut display = Display::default();
        let turns = turns(self.steps, screen.viewport.size.width);
        for (index, &(step, turn)) in turns.iter().enumerate() {
            let mut scrolled = None;
            match turn {
                Turn::Rest => {}
                Turn::Scroll(distance) => {
                    let at = scroller.and_then(|id| screen.viewport.page.mounted_instance(id)).map(|at| at as usize);
                    if let Some(at) = at.or_else(|| largest_scroller(screen)) {
                        let id = screen.runtime.instances()[at].identity;
                        scroller = Some(id);
                        scrolled = Some((id, scroll(screen, at, distance)));
                    }
                }
                Turn::Resize(width) => screen.viewport.size.width = width,
            }
            screen.advance(if index == 0 { 0. } else { FRAME })?;
            screen.draw(&mut display);
            let now = Some(screen.runtime.revision());
            let rows_changed = revision != now && rows_changed(screen, &mut keys)?;
            revision = now;
            let moment = Moment {
                data,
                step,
                index,
                view: screen.viewport.size,
                items: items(screen)?,
                scrolled,
                resized: matches!(turn, Turn::Resize(_)),
                rows_changed,
                animating: screen.seconds() < screen.animated + FRAME / 1000.,
            };
            if index == 0 && rows > data::BUILT && moment.items.len() > TOO_MANY_VIEWS {
                return Ok(None);
            }
            if let Some(jumps) = &mut jumps {
                findings.extend(jumps.see(&moment));
            }
            let mut lens = Lens { screen, paint: self.paint, taken: None };
            if let Some(flashes) = &mut flashes {
                findings.extend(flashes.see(&moment, &mut lens)?);
            }
            if let Some(needless) = &mut needless {
                findings.extend(needless.see(&moment, &mut lens)?);
            }
        }
        if let Some(jumps) = &mut jumps {
            findings.extend(jumps.finish());
        }
        let run = Run {
            data: data.into(),
            rows,
            size: screen.viewport.size,
            frames: turns.len(),
            seconds: 0.,
        };
        Ok(Some((run, findings)))
    }
}

fn kinds<'a>(screen: &'a Screen<'_>) -> impl Iterator<Item = (usize, NodeKind)> + 'a {
    (0..screen.runtime.instances().len()).filter_map(|at| Some((at, drive::kind_of(screen, at)?)))
}

fn eager_rows(screen: &Screen<'_>) -> usize {
    let page = &screen.viewport.page;
    kinds(screen)
        .filter(|&(_, kind)| kind == NodeKind::ForEach)
        .filter_map(|(at, _)| page.element(at))
        .filter(|&list| !page.layout.tree.is_lazy(list))
        .map(|list| page.layout.tree.children(list).len())
        .sum()
}

fn rows_changed(screen: &mut Screen<'_>, known: &mut HashMap<InstanceId, Vec<Value>>) -> Result<bool, String> {
    let lists = kinds(screen)
        .filter(|&(_, kind)| kind == NodeKind::ForEach)
        .map(|(at, _)| at)
        .collect::<Vec<_>>();
    let mut eager = HashMap::<usize, Vec<Value>>::new();
    for at in 0..screen.runtime.instances().len() {
        let Some(list) = screen.parent(at).filter(|parent| lists.binary_search(parent).is_ok()) else {
            continue;
        };
        let last = screen.runtime.instance_locals(at as u32).and_then(<[_]>::last);
        let key = last.map(|&value| export(screen.runtime.values(), value)).transpose()?;
        eager.entry(list).or_default().push(key.unwrap_or_default());
    }
    let mut changed = false;
    for at in lists {
        let id = screen.runtime.instances()[at].identity;
        let keys = match screen.runtime.lazy_rows(id) {
            Some((count, _)) => screen
                .runtime
                .with_row_keys(id, 0..count, |values, keys| {
                    keys.iter().map(|&key| export(values, key)).collect::<Result<Vec<_>, _>>()
                })
                .map_err(reason)??,
            None => eager.remove(&at).unwrap_or_default(),
        };
        let same = known.get(&id).is_none_or(|before| *before == keys);
        changed |= !same;
        known.insert(id, keys);
    }
    Ok(changed)
}

fn largest_scroller(screen: &Screen<'_>) -> Option<usize> {
    let page = &screen.viewport.page;
    let mut best = (None, 0.);
    for (at, _) in kinds(screen).filter(|(_, kind)| kind.is_scroll()) {
        let Some(element) = page.element(at).filter(|&element| !page.layout.tree.is_pager(element)) else {
            continue;
        };
        let frame = page.layout.tree.n(element).frame;
        let area = frame.width * frame.height;
        if area > best.1 {
            best = (Some(at), area);
        }
    }
    best.0
}

fn scroll(screen: &mut Screen<'_>, at: usize, distance: f64) -> Point {
    let before = screen.viewport.position(at);
    screen.viewport.scroll(at, distance);
    let moved = screen.viewport.position(at) - before;
    let page = &screen.viewport.page;
    if page.element(at).is_some_and(|element| page.layout.tree.n(element).kind == Kind::HScroll) {
        Point { x: moved, y: 0. }
    } else {
        Point { x: 0., y: moved }
    }
}

fn items(screen: &Screen<'_>) -> Result<Vec<Item>, String> {
    struct Place {
        path: String,
        item: Option<usize>,
        scrollers: Vec<InstanceId>,
    }
    let page = &screen.viewport.page;
    let mut items = Vec::<Item>::new();
    let mut places = Vec::<Place>::with_capacity(screen.runtime.instances().len());
    for (at, kind) in kinds(screen) {
        let instance = &screen.runtime.instances()[at];
        let above = screen.parent(at).map(|parent| &places[parent]);
        let mut place = Place {
            path: above.map_or(String::new(), |place| place.path.clone()),
            item: above.and_then(|place| place.item),
            scrollers: above.map_or(Vec::new(), |place| place.scrollers.clone()),
        };
        if let Some(element) = page.element(at).filter(|_| !kind.is_transparent()) {
            let id = screen.property(at, PropKey::Id).map(|id| id.text()).unwrap_or_default();
            place.path = match (id.is_empty(), place.path.is_empty()) {
                (false, _) => id,
                (true, true) => kind.name().into(),
                (true, false) => format!("{}/{}", place.path, kind.name()),
            };
            let row = screen.runtime.instance_locals(at as u32).and_then(<[_]>::last);
            let is_row = place.item.is_some_and(|parent| items[parent].kind == NodeKind::List);
            if is_row
                && let Some(&row) = row
                && let Value::Int(row) = export(screen.runtime.values(), row)?
            {
                place.path += &format!("[{row}]");
            }
            let frame = page.layout.tree.n(element).frame;
            let paint = page.paint(element);
            let site = screen.sites.get(instance.node.0 as usize).and_then(|site| site.place.as_ref()?.as_str());
            items.push(Item {
                identity: instance.identity,
                kind,
                name: place.path.clone(),
                line: site.and_then(|site| site.rsplit(':').nth(1)?.parse().ok()).unwrap_or(0),
                origin: screen.viewport.origin(element),
                size: Size { width: frame.width, height: frame.height },
                parent: place.item,
                scrollers: place.scrollers.clone(),
                is_row,
                hidden: screen.flag(at, PropKey::Hidden),
                image: (kind == NodeKind::Image)
                    .then(|| screen.property(at, PropKey::Image).map(|name| name.text()))
                    .flatten()
                    .filter(|name| !name.is_empty()),
                stamp: page.described(element).map_or(0, |(_, stamp)| stamp),
                plays: page.plays_keyframes(element, screen.seconds()),
                is_painted: !(paint.background.is_none() && paint.border_ink.is_none()),
            });
            place.item = Some(items.len() - 1);
        }
        if kind.is_scroll() {
            place.scrollers.push(instance.identity);
        }
        places.push(place);
    }
    Ok(items)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_frame_without_a_picture_is_an_error() {
        let file = std::env::temp_dir().join(format!("loom-check-{}.loom", std::process::id()));
        let source = "Rect().frame(width: 20, height: 20).keyframes(rotation: [0, 360], duration: 1, repeat: true)";
        std::fs::write(&file, source).unwrap();
        let check = |find| {
            let request = Request {
                data: Some("mock"),
                steps: Some("open"),
                find: Some(find),
                size: None,
                scale: None,
                paint: &|_, _| Err("no picture".into()),
            };
            let report = run(&file, &Environment::default(), &Scenario::default(), &request);
            report.map(|report| report.is_clean())
        };
        let results = [RowsJump::NAME, NeedlessDrawing::NAME].map(check);
        std::fs::remove_file(&file).unwrap();
        assert_eq!(results, [Ok(true), Err("no picture".into())]);
    }
}
