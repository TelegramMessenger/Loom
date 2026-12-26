use loom_runtime::layout::box_model::Size;
use loom_runtime::layout::engine::{Layout, Measurer, TextAnswer};
use loom_runtime::layout::style::{Input, LayoutStyle};
use loom_runtime::layout::tree::{Kind, NIL, Tree};
use std::io::BufRead;

const VALUE: u16 = 30;

#[derive(Clone, Copy, Default)]
struct Content {
    letters: i64,
    advance: f64,
    line: f64,
}

#[derive(Default)]
struct Host {
    content: Vec<Content>,
    broke: Vec<Option<bool>>,
}

impl Measurer for Host {
    fn text(&mut self, _: &Tree, e: u32, max_width: f64) -> TextAnswer {
        let c = self.content[e as usize];
        let ideal = c.letters as f64 * c.advance;
        self.broke[e as usize] = Some(max_width < ideal);
        let size = if max_width >= ideal {
            Size { width: ideal, height: c.line }
        } else {
            let per_line = 1.max((max_width / c.advance).floor() as i64);
            let lines = (c.letters + per_line - 1) / per_line;
            Size {
                width: (per_line as f64 * c.advance).min(max_width),
                height: lines as f64 * c.line,
            }
        };
        TextAnswer { size, reusable: true }
    }
    fn text_broke(&mut self, _: &Tree, e: u32) -> Option<bool> {
        self.broke[e as usize]
    }
    fn image(&mut self, _: &Tree, e: u32) -> Size {
        let c = self.content[e as usize];
        Size { width: c.advance * 3.0, height: c.line }
    }
    fn control(&mut self, tree: &Tree, e: u32, max_width: f64) -> Option<Size> {
        let finite = max_width.is_finite();
        match tree.n(e).kind {
            Kind::TextField => Some(Size {
                width: if finite { max_width } else { 180.0 },
                height: self.content[e as usize].line + 8.0,
            }),
            Kind::Media if finite => Some(Size { width: max_width, height: max_width * 0.5 }),
            _ => None,
        }
    }
    fn first_baseline(&mut self, _: &Tree, e: u32) -> Option<f64> {
        Some(self.content[e as usize].line * 0.75)
    }
    fn field_baseline(&mut self, _: &Tree, _: u32, height: f64) -> Option<f64> {
        Some(height / 2.0 + 4.0)
    }
}

fn bits(text: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(text, 16).unwrap())
}

struct Replay {
    layout: Layout,
    host: Host,
    styles: Vec<LayoutStyle>,
    root: u32,
    seed: String,
    step: usize,
    failure: Option<String>,
    work_differs: Option<String>,
}

impl Replay {
    fn compare(&mut self, words: &[&str]) {
        let e = words[0].parse::<u32>().unwrap();
        let mut want: Vec<f64> = words[1..5].iter().map(|w| bits(w)).collect();
        let f = self.layout.n(e).frame;
        let mut got = vec![f.x, f.y, f.width, f.height];
        let mut rest = &words[5..];
        let kind = self.layout.n(e).kind;
        if matches!(kind, Kind::Scroll | Kind::HScroll) {
            want.extend(rest[..4].iter().map(|w| bits(w)));
            let (o, c) = (self.layout.offset(e), self.layout.content(e));
            got.extend([o.x, o.y, c.width, c.height]);
            rest = &rest[4..];
        }
        if self.layout.is_lazy(e) {
            want.push(bits(rest[0]));
            want.extend(rest[2..].iter().map(|w| bits(w)));
            let rows = self.layout.rows(e);
            got.push(rows.total);
            got.extend(&rows.offsets);
        }
        if want != got && self.failure.is_none() {
            let mut path = String::new();
            let mut at = e;
            while at != NIL {
                path += &format!(" {at}:{:?}", self.layout.n(at).kind);
                at = self.layout.n(at).parent;
            }
            want.truncate(12);
            got.truncate(12);
            self.failure = Some(format!(
                "scenario {} step {}:{path}\n  swift {want:?}\n  rust  {got:?}",
                self.seed, self.step
            ));
        }
    }

    fn set(&mut self, e: u32, id: u16, input: Input) {
        if id == VALUE {
            let value = input.double().unwrap_or(0.0);
            self.layout.own_scroll(e).value = value;
            return;
        }
        assert!(self.styles[e as usize].apply(id, input), "property {id}");
        let style = self.styles[e as usize];
        self.layout.set_style(e, style);
    }
}

pub fn replay(input: impl BufRead) -> (usize, usize, usize) {
    let mut replay: Option<Replay> = None;
    let (mut scenarios, mut same, mut same_work, mut layouts, mut shown) = (0, 0, 0, 0, 0);
    let mut frames = 0;
    let mut finish = |r: Option<Replay>| {
        let Some(r) = r else { return };
        scenarios += 1;
        match &r.failure {
            None => same += 1,
            Some(failure) if shown < 8 => {
                shown += 1;
                println!("{failure}");
            }
            _ => {}
        }
        if r.failure.is_none() {
            match r.work_differs {
                None => same_work += 1,
                Some(text) if shown < 8 => {
                    shown += 1;
                    println!("scenario {}: {text}", r.seed);
                }
                _ => {}
            }
        }
    };
    for line in input.lines() {
        let line = line.unwrap();
        let words: Vec<&str> = line.split(' ').collect();
        if words[0] == "scenario" {
            finish(replay.take());
            let mut layout = Layout::default();
            layout.scale = bits(words[2]);
            layout.fractional_frames = words[3] == "1";
            layout.interface_scale = bits(words[4]);
            layout.right_to_left = words[5] == "1";
            layout.visible_reflow_only = words[6] == "1";
            layout.holds_hidden_pages = words[7] == "1";
            replay = Some(Replay {
                layout,
                host: Host::default(),
                styles: Vec::new(),
                root: NIL,
                seed: words[1].to_string(),
                step: 0,
                failure: None,
                work_differs: None,
            });
            continue;
        }
        let r = replay.as_mut().unwrap();
        let id = |at: usize| words[at].parse::<u32>().unwrap();
        match words[0] {
            "new" => {
                let kind = Kind::from_code(words[1].parse().unwrap()).unwrap();
                let e = r.layout.create(kind, LayoutStyle::default());
                assert_eq!(e as usize, r.styles.len());
                r.styles.push(LayoutStyle::default());
                r.host.content.push(Content::default());
                r.host.broke.push(None);
                if words[2] != "-1" {
                    r.layout.m(e).row = id(2);
                }
            }
            "content" => {
                r.host.content[id(1) as usize] = Content {
                    letters: words[2].parse().unwrap(),
                    advance: bits(words[3]),
                    line: bits(words[4]),
                }
            }
            "prop" => {
                let name = line.splitn(5, ' ').nth(4).unwrap_or("");
                let input = match words[3] {
                    "b" => Input::Bool(name == "1"),
                    "i" => Input::Int(name.parse().unwrap()),
                    "d" => Input::Double(bits(name)),
                    "s" => Input::Text(name),
                    _ => Input::Null,
                };
                r.set(id(1), id(2) as u16, input);
            }
            "kids" => {
                let kids: Vec<u32> = words[2..].iter().map(|w| w.parse().unwrap()).collect();
                r.layout.set_children(id(1), &kids);
            }
            "lazy" => {
                let count = id(2) as usize;
                let rows = r.layout.make_lazy(id(1));
                rows.elements = vec![NIL; count];
                rows.heights = vec![0.0; count];
            }
            "headers" => {
                r.layout.rows_mut(id(1)).headers = words[2..].iter().map(|w| w.parse().unwrap()).collect()
            }
            "realize" => r.layout.realized(id(1), id(2) as usize, id(3)),
            "unrealize" => r.layout.realized(id(1), id(2) as usize, NIL),
            "open" | "cut" => r.layout.edit_rows(id(1), id(2) as usize, words[0] == "open"),
            "forget" => r.layout.forget_laid(id(1)),
            "mark" => r.layout.invalidate(id(1)),
            "scroll" => {
                let state = r.layout.own_scroll(id(1));
                state.offset.x = bits(words[2]);
                state.offset.y = bits(words[3]);
                if r.layout.anchors_bottom(id(1)) {
                    r.layout.own_scroll(id(1)).sticks_to_bottom = false;
                }
            }
            "live" => r.layout.visible_resize_only = words[1] == "1",
            "settle" => {
                r.layout.take_deferred_resize();
            }
            "root" => r.root = id(1),
            "layout" => {
                r.step += 1;
                layouts += 1;
                let size = Size { width: bits(words[1]), height: bits(words[2]) };
                let root = r.root;
                r.layout.layout(&mut r.host, root, size);
            }
            "counts" => {
                let got = [r.layout.measure_count, r.layout.place_count, r.layout.arrange_count];
                let want: Vec<usize> = words[1..].iter().map(|w| w.parse().unwrap()).collect();
                if want != got && r.work_differs.is_none() {
                    r.work_differs = Some(format!("step {} work {want:?} against {got:?}", r.step));
                }
            }
            _ => {
                frames += 1;
                r.compare(&words)
            }
        }
    }
    finish(replay.take());
    println!("{same} of {scenarios} scenarios the same ({same_work} with the same work), {layouts} layouts, {frames} frames");
    (scenarios, same, same_work)
}

#[allow(dead_code)]
fn main() {
    let (scenarios, same, _) = replay(std::io::stdin().lock());
    if scenarios == 0 || same != scenarios {
        std::process::exit(1);
    }
}
