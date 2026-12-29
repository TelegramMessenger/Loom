#![forbid(unsafe_code)]
use loom_runtime::binary::DecodeProfile;
use loom_runtime::display::{Display, Grid};
use loom_runtime::document::decode;
use loom_runtime::layout::box_model::Size;
use loom_runtime::layout::engine::TextAnswer;
use loom_runtime::layout::flights::Moment;
use loom_runtime::layout::page::{PageLayout, TextHost, TextItem};
use loom_runtime::layout::request::{Aim, Anchor, ScrollRequest};
use loom_runtime::layout::tree::Kind;
use loom_runtime::model::Trust;
use loom_runtime::session::{Event, Input, Session};

const SWIFT: &str = include_str!("fixtures/scroll-requests.txt");
const JUMPS_OF_ONE_TO_TWO_VIEWS: &[(usize, &str, &str)] = &[
    (78, "2786.0", "2782.743489394703"),
    (237, "5012.0", "4818.0"),
    (238, "5019.743489394703", "4829.499081751133"),
    (239, "5192.805319387205", "5086.495899289998"),
    (240, "5244.281411181307", "5162.937895604241"),
    (264, "5546.0 56", "5169.0 74"),
    (457, "102.0", "0.0"),
    (458, "129.01215361735137", "33.90025278977595"),
    (459, "129.01215361735137", "33.90025278977595"),
    (460, "129.01215361735137", "33.90025278977595"),
    (793, "2626.0", "2524.0"),
];
const VIEWPORT: Size = Size {
    width: 300.0,
    height: 400.0,
};

struct Cells;

impl TextHost for Cells {
    fn text(&mut self, _: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer { size: Size { width: 8.0, height: 16.0 }, reusable: true }
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

fn bytes(hex: &str) -> Vec<u8> {
    let digits = (0..hex.len()).step_by(2);
    digits.map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

fn aim(words: &[&str]) -> Aim {
    let number = || words[words.len() - 1].parse().unwrap();
    match words[0] {
        "anchor" => Aim::Anchor(Anchor::named(words[1]), number()),
        "reveal" => Aim::Reveal(number()),
        "offset" => Aim::Offset(number()),
        "by" => Aim::By(number()),
        other => panic!("{other}"),
    }
}

struct Replay<'a> {
    page: PageLayout,
    session: Session<'a>,
    turns: usize,
}

impl Replay<'_> {
    fn scrolls(&self) -> Vec<u32> {
        let elements = (0..self.session.instances().len()).filter_map(|i| self.page.element(i));
        let scrolls =
            |&e: &u32| matches!(self.page.layout.n(e).kind, Kind::Scroll | Kind::HScroll);
        elements.filter(scrolls).collect()
    }

    fn act(&mut self, step: &str) {
        let words: Vec<_> = step.split(' ').collect();
        match words[0] {
            "ask" => self.page.scroll_to(ScrollRequest {
                id: words[1].to_owned(),
                aim: aim(&words[3..]),
                animated: words[2] == "true",
            }),
            "glide" => {
                let id = words[1].to_owned();
                let scrolls = self.scrolls();
                let scroll = scrolls.into_iter().find(|&e| self.page.id(&self.session, e) == id);
                let request = ScrollRequest { id, aim: aim(&words[2..]), animated: true };
                self.page.glide(scroll.unwrap(), request);
            }
            "wheel" => {
                let index: usize = words[1].parse().unwrap();
                let mut scrolls = self.scrolls();
                scrolls.retain(|&e| !self.page.layout.is_pager(e));
                self.page.cancel_scroll(scrolls[index]);
                self.page.scroll_by(scrolls[index], words[2].parse().unwrap());
            }
            "do" => {
                let args = words[2..].iter().map(|w| Input::Int(w.parse().unwrap()));
                let args: Vec<_> = args.collect();
                self.session.step(&[Event::Handler(words[1], &args)]).unwrap();
            }
            other => panic!("{other}"),
        }
    }

    fn frame(&mut self, now: f64) -> String {
        self.session.show(&mut self.page, &mut Cells, VIEWPORT).unwrap();
        let moment = Moment { now, reduces_motion: false };
        let session = &mut self.session;
        let moved = self.page.move_scrolls(session, &mut Cells, VIEWPORT, moment).unwrap();
        self.turns += moved.turns.len();
        self.page.display(VIEWPORT, Grid::default(), &mut Display::default());
        let places = self.scrolls().into_iter().map(|e| {
            let (tree, offset) = (&self.page.layout, self.page.layout.offset(e));
            let across = tree.n(e).kind == Kind::HScroll;
            format!("{:?}", if across { offset.x } else { offset.y })
        });
        let places: Vec<_> = places.collect();
        let lists = self.session.instances().iter();
        let lists = lists.filter_map(|i| self.session.lazy_rows(i.identity).map(|l| (i, l.1)));
        let rows: usize = lists
            .map(|(i, range)| {
                range.len() + self.session.retained_rows(i.identity).unwrap_or_default().len()
            })
            .sum();
        format!("{} {} {rows} {}", moved.moves_on, places.join(","), self.turns)
    }
}

fn differences(recorded: &str, known: &[(usize, &str, &str)], stops: bool) -> (usize, usize) {
    let (mut steps, mut wrong) = (0, 0);
    for recorded in recorded.split("page 4c4f").skip(1) {
        let mut lines = recorded.lines();
        let page = bytes(&format!("4c4f{}", lines.next().unwrap()));
        let mut replay = None;
        let mut lost = false;
        for line in lines {
            if let Some(mirrored) = line.strip_prefix("open ") {
                let document = decode(&page, DecodeProfile::Bundled).unwrap();
                let mut session = Session::open(document, Trust::App).unwrap();
                let mut page = PageLayout::default();
                page.row_keep = Some(4.0);
                page.layout.scale = 2.0;
                page.layout.right_to_left = mirrored == "true";
                session.show(&mut page, &mut Cells, VIEWPORT).unwrap();
                replay = Some(Replay { page, session, turns: 0 });
                lost = false;
                continue;
            }
            if lost {
                continue;
            }
            let replay = replay.as_mut().unwrap();
            let (step, expected) = line.split_once(" = ").unwrap();
            let (acts, time) = step.rsplit_once(';').unwrap_or(("", step));
            acts.split(';').filter(|a| !a.is_empty()).for_each(|a| replay.act(a));
            let answer = replay.frame(time.parse().unwrap());
            steps += 1;
            let known = known.iter().find(|known| known.0 == steps);
            let expected = known.map_or(expected.to_owned(), |(_, swift, rust)| {
                assert!(expected.contains(swift), "step {steps}: {step}\n swift {expected}");
                expected.replacen(swift, rust, 1)
            });
            if answer != expected {
                assert!(!stops, "step {steps}: {step}\n rust  {answer}\n swift {expected}");
                println!("step {steps}: {step}\n rust  {answer}\n swift {expected}");
                wrong += 1;
                lost = true;
            }
        }
    }
    (steps, wrong)
}

#[test]
fn a_page_goes_where_swift_goes_for_the_same_requests() {
    let (steps, _) = differences(SWIFT, JUMPS_OF_ONE_TO_TWO_VIEWS, true);
    assert!(steps > 400);
}

#[test]
#[ignore = "takes a recording of the Swift reference"]
fn a_recording_is_the_same() {
    let path = std::env::var("LOOM_SCROLLS").unwrap();
    let (steps, wrong) = differences(&std::fs::read_to_string(path).unwrap(), &[], false);
    println!("{steps} steps, {wrong} runs differ");
}
