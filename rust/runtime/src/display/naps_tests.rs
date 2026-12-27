use crate::binary::DecodeProfile;
use crate::display::{Command, Effect, Grid, Scene, Stage, Step, Theme};
use crate::document::decode;
use crate::layout::box_model::Size;
use crate::layout::engine::TextAnswer;
use crate::layout::page::{PageLayout, TextHost, TextItem};
use crate::layout::tree::Kind;
use crate::model::Trust;
use crate::session::{Event, Input, Session};

const PAGE: &str = include_str!("../../tests/fixtures/scene-naps.txt");
const FRAME: f64 = 1.0 / 60.0;

struct Lines;

impl TextHost for Lines {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        let size = Size { width: item.text.len() as f64 * 7.25, height: 16.0 };
        TextAnswer { size, reusable: true }
    }

    fn image(&mut self, _: &str) -> Size {
        Size { width: 16.0, height: 16.0 }
    }
}

#[derive(Clone, Copy, Debug)]
enum Act {
    Rest,
    Wheel(usize, f64),
    Sideways(f64),
    Do(&'static str),
    Row(&'static str, i64),
    Wear(bool),
    Calm(bool),
    Fit(f64),
}

struct Shown<'a> {
    page: PageLayout,
    session: Session<'a>,
    scene: Scene,
    size: Size,
    calm: bool,
    skips: bool,
}

impl<'a> Shown<'a> {
    fn open(bytes: &'a [u8], skips: bool) -> Self {
        let document = decode(bytes, DecodeProfile::Bundled).unwrap();
        let mut page = PageLayout::default();
        page.row_keep = Some(6.0);
        page.layout.right_to_left = true;
        let session = Session::open(document, Trust::App).unwrap();
        let size = Size { width: 420.0, height: 400.0 };
        Self { page, session, scene: Scene::default(), size, calm: false, skips }
    }

    fn act(&mut self, act: Act) {
        match act {
            Act::Sideways(by) => {
                let count = self.session.instances().len();
                let across = |&e: &u32| self.page.layout.n(e).kind == Kind::HScroll;
                let scrolls: Vec<u32> = (0..count).filter_map(|i| self.page.element(i)).filter(across).collect();
                scrolls.into_iter().for_each(|scroll| _ = self.page.scroll_by(scroll, by));
            }
            Act::Rest => {}
            Act::Wheel(at, by) => {
                let count = self.session.instances().len();
                let scrolls = |&e: &u32| matches!(self.page.layout.n(e).kind, Kind::Scroll | Kind::HScroll);
                let found = (0..count).filter_map(|i| self.page.element(i)).filter(scrolls).nth(at);
                if let Some(scroll) = found {
                    self.page.scroll_by(scroll, by);
                }
            }
            Act::Do(name) => self.session.step(&[Event::Handler(name, &[])]).unwrap(),
            Act::Row(name, row) => self.session.step(&[Event::Handler(name, &[Input::Int(row)])]).unwrap(),
            Act::Wear(dark) => self.page.wear(Theme::standard(dark), &self.session).unwrap(),
            Act::Calm(calm) => self.calm = calm,
            Act::Fit(height) => self.size.height = height,
        }
    }

    fn show(&mut self, time: f64) {
        self.session.show(&mut self.page, &mut Lines, self.size).unwrap();
        if !self.skips {
            self.page.movers.naps.key = None;
        }
        let stage = Stage { reduces_motion: self.calm, ..Stage::at(time) };
        self.page.scene_at(stage, self.size, Grid::default(), &mut self.scene);
        assert!(self.scene.is_complete());
    }

    fn drawn(&self) -> Vec<(Command, String)> {
        let resolved = |command: &Command| {
            let mut command = *command;
            let mut table = String::new();
            if let Step::Group { effect, .. } = &mut command.step {
                match effect {
                    Effect::Mask { operand, .. } => {
                        table = format!("{:?}", self.scene.masks[std::mem::take(operand) as usize]);
                    }
                    Effect::Project { matrix, .. } => {
                        table = format!("{:?}", self.scene.matrices[std::mem::take(matrix) as usize]);
                    }
                    _ => {}
                }
            }
            (command, table)
        };
        self.scene.commands.iter().map(resolved).collect()
    }

    fn known(&self) -> Vec<u32> {
        let mut known: Vec<u32> = self.page.movers.motions.keys().copied().collect();
        known.sort_unstable();
        known
    }
}

struct Pair<'a> {
    skips: Shown<'a>,
    never: Shown<'a>,
    time: f64,
    skipped: usize,
}

impl<'a> Pair<'a> {
    fn open(bytes: &'a [u8]) -> Self {
        let mut pair =
            Self { skips: Shown::open(bytes, true), never: Shown::open(bytes, false), time: 0.0, skipped: 0 };
        pair.go(Act::Rest);
        pair
    }

    fn go(&mut self, act: Act) {
        self.go_all(&[act]);
    }

    fn go_all(&mut self, act: &[Act]) {
        self.time += FRAME;
        for shown in [&mut self.skips, &mut self.never] {
            act.iter().for_each(|&act| shown.act(act));
            shown.show(self.time);
        }
        let (skips, never) = (&self.skips, &self.never);
        assert_eq!(skips.drawn(), never.drawn(), "{act:?} at {}", self.time);
        assert_eq!(skips.scene.wake, never.scene.wake, "{act:?} at {}", self.time);
        assert_eq!(skips.known(), never.known(), "{act:?} at {}", self.time);
        assert_eq!(skips.page.movers.lending, never.page.movers.lending, "{act:?} at {}", self.time);
        assert_eq!(never.page.movers.naps.skipped, 0);
        self.skipped += skips.page.movers.naps.skipped;
    }

    fn rest(&mut self, frames: usize) {
        (0..frames).for_each(|_| self.go(Act::Rest));
    }

    fn quiet(&mut self) -> usize {
        self.go(Act::Wheel(0, 0.5));
        self.skips.page.movers.naps.skipped
    }

    fn sticks(&self) -> bool {
        self.skips.scene.commands.iter().any(|command| {
            matches!(command.step, Step::Fill { shell, .. } if shell.frame.y == 30.0 && shell.frame.height == 24.0)
        })
    }

    fn moving(&self) -> usize {
        let commands = &self.skips.scene.commands;
        commands.iter().filter(|command| self.skips.page.moves(command.element)).count()
    }
}

fn page() -> Vec<u8> {
    let hex = PAGE.trim();
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn an_animation_that_starts_outside_is_seen_in_its_middle() {
    let bytes = page();
    let mut pair = Pair::open(&bytes);
    pair.rest(90);
    assert!(pair.quiet() > 0);
    pair.go(Act::Do("all"));
    pair.rest(12);
    let before = pair.skips.known();
    pair.go(Act::Wheel(0, 230.0));
    assert!(pair.skips.known().iter().any(|e| before.contains(e)));
    assert!(pair.moving() > 3, "{}", pair.moving());
    pair.rest(90);
    assert_eq!(pair.moving(), 0);
}

#[test]
fn an_animation_that_ends_outside_has_ended_when_its_row_comes_back() {
    let bytes = page();
    let mut pair = Pair::open(&bytes);
    pair.go(Act::Wheel(0, 300.0));
    pair.rest(60);
    pair.go(Act::Do("all"));
    pair.rest(6);
    assert!(pair.moving() > 3);
    pair.go(Act::Wheel(0, 230.0));
    pair.rest(120);
    assert!(pair.quiet() > 0);
    pair.go(Act::Wheel(0, -230.0));
    assert_eq!(pair.moving(), 0);
    pair.go(Act::Do("all"));
    pair.rest(6);
    assert!(pair.moving() > 3);
}

#[test]
fn a_page_that_skips_draws_what_a_page_that_never_skips_draws() {
    let bytes = page();
    let mut pair = Pair::open(&bytes);
    let (mut seed, mut stuck) = (7_u64, 0);
    let mut next = |count: u64| {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (seed >> 33) % count
    };
    for _ in 0..400 {
        let row = next(40) as i64;
        let act = match next(22) {
            0 | 1 => Act::Do("all"),
            2 => Act::Row("pick", row),
            3 => Act::Row("grow", row),
            4 => Act::Row("jump", row),
            5 => Act::Do("drop"),
            6 => Act::Row("hide", row),
            7 => Act::Do("paint"),
            8 => Act::Do("turn"),
            9 => Act::Do("beat"),
            10 => Act::Wear(next(2) == 0),
            11 => Act::Do("all"),
            12 => Act::Calm(next(2) == 0),
            13 => Act::Fit(300.0 + next(3) as f64 * 100.0),
            14 => Act::Sideways(next(3) as f64 * 9.0 - 9.0),
            15..=17 => Act::Wheel(0, next(500) as f64 - 250.0),
            _ => Act::Rest,
        };
        pair.go(act);
        for _ in 0..next(3) * next(40) {
            let by = [0.0, 6.5, -6.5, 0.0][next(4) as usize];
            pair.go(Act::Wheel(0, by));
            stuck += usize::from(pair.sticks());
        }
    }
    assert!(stuck > 200, "{stuck}");
    assert!(pair.skipped > 10_000, "{}", pair.skipped);
}

#[test]
fn keyframes_that_start_again_outside_are_seen_in_their_middle() {
    let bytes = page();
    let mut pair = Pair::open(&bytes);
    pair.go(Act::Wheel(0, 250.0));
    pair.rest(90);
    pair.go(Act::Wheel(0, 700.0));
    pair.rest(60);
    assert!(pair.quiet() > 0);
    pair.go(Act::Calm(true));
    pair.rest(3);
    pair.go(Act::Calm(false));
    pair.rest(12);
    pair.go(Act::Wheel(0, -700.0));
    assert!(pair.moving() > 0);
    pair.rest(60);
    assert_eq!(pair.moving(), 0);
}

#[test]
fn bodies_fall_on_outside_the_window() {
    let bytes = page();
    let mut pair = Pair::open(&bytes);
    pair.go(Act::Wheel(0, 620.0));
    pair.rest(10);
    pair.go(Act::Wheel(0, 700.0));
    pair.rest(30);
    assert!(pair.quiet() > 0);
    pair.go(Act::Wheel(0, -700.0));
    pair.rest(30);
}

#[test]
fn a_change_of_direction_or_an_animated_update_reaches_rows_that_just_left() {
    let bytes = page();
    let mut pair = Pair::open(&bytes);
    for act in [Act::Do("turn"), Act::Row("jump", 1), Act::Do("turn"), Act::Row("jump", 3)] {
        for by in [330.0, 420.0] {
            pair.rest(60);
            pair.go(Act::Wheel(0, by));
            pair.go(act);
            pair.rest(60);
            assert!(pair.quiet() > 0);
            pair.go(Act::Wheel(0, -by));
        }
    }
}
