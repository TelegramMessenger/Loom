use crate::binary::DecodeProfile;
use crate::display::{Command, Effect, Grid, Scene, Stage, Step, Theme};
use crate::document::decode;
use crate::layout::box_model::Size;
use crate::layout::engine::TextAnswer;
use crate::layout::page::{PageLayout, TextHost, TextItem};
use crate::layout::tree::Kind;
use crate::model::{Frame, Trust};
use crate::session::{Event, Input, Session};

const PAGE: &str = include_str!("../../tests/fixtures/scene-naps.txt");
const LENT: &str = include_str!("../../tests/fixtures/scene-naps-lent.txt");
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
    bytes(PAGE)
}

fn bytes(hex: &str) -> Vec<u8> {
    let hex = hex.trim();
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

fn repeaters(count: usize) -> PageLayout {
    let bytes = bytes(include_str!("../../tests/fixtures/display-effects.txt"));
    let mut shown = Shown::open(&bytes, true);
    let page = &mut shown.page;
    shown.size.height = 10000.;
    shown.session.show(page, &mut Lines, shown.size).unwrap();
    let elements = (0..shown.session.instances().len()).filter_map(|i| page.element(i));
    let pulses = elements.clone().find_map(|e| {
        let effects = page.effects.get(&e)?;
        effects.motions.as_ref()?.keyframes.as_ref()?;
        Some(effects.clone())
    }).unwrap();
    let dots: Vec<_> = elements.filter(|&e| page.layout.n(e).kind == Kind::Circle).take(count).collect();
    assert_eq!(dots.len(), count);
    page.layout.tree.set_children(page.root(), &dots);
    for (i, e) in dots.into_iter().enumerate() {
        page.effects.insert(e, pulses.clone());
        let frame = Frame { x: 10., y: 200. + i as f64 * 20., width: 12., height: 12. };
        page.layout.tree.put(e, frame);
    }
    shown.page
}

fn requested_frames(page: &mut PageLayout, scene: &mut Scene, size: Size, seconds: usize) -> usize {
    for tick in 0..60 * seconds {
        if scene.wake.is_none() {
            return tick;
        }
        page.scene_at(Stage::at((tick + 1) as f64 * FRAME), size, Grid::default(), scene);
    }
    60 * seconds
}

#[test]
fn repeats_below_the_window_request_no_frames_in_ten_seconds() {
    let mut page = repeaters(1);
    let mut scene = Scene::default();
    for height in [100., 180.] {
        let size = Size { width: 420., height };
        page.scene_at(Stage::at(0.), size, Grid::default(), &mut scene);
        assert_eq!(requested_frames(&mut page, &mut scene, size, 10), 0);
    }
}

fn animate(page: &mut PageLayout, e: u32, fields: &[(&str, Input<'_>)]) {
    use crate::display::{Effects, keyframes::Keyframes, motion::Motions};
    use crate::values::{Arena, Values};

    let constants = crate::binary::Constants::default();
    let mut arena = Arena::default();
    let value = Input::Record(fields).value(&constants, &mut arena).unwrap();
    let values = Values { constants: &constants, arena: &arena };
    let keys = Keyframes::read(values, &mut page.theme, value, &page.limits).unwrap();
    let motions = Motions { keyframes: Some(keys.into()), ..Default::default() };
    page.effects.insert(e, Effects { motions: Some(motions), ..Default::default() }.into());
    page.layout.tree.forget_reach(e);
}

#[test]
fn either_the_parent_or_the_dot_can_move_into_view() {
    for parent in [false, true] {
        let mut page = repeaters(1);
        let root = page.root();
        let dot = page.layout.tree.children(root)[0];
        let mover = if parent { root } else { dot };
        let y = Input::List(&[Input::Int(0), Input::Int(-180), Input::Int(0)]);
        animate(&mut page, mover, &[("y", y), ("repeat", Input::Bool(true))]);
        let mut scene = Scene::default();
        let size = Size { width: 420., height: 100. };
        for time in [0., 0.001, 0.002, 0.5] {
            page.scene_at(Stage::at(time), size, Grid::default(), &mut scene);
            assert_eq!(scene.wake, Some(FRAME));
            assert_eq!(scene.commands.iter().any(|c| c.element == dot), time == 0.5);
            if parent && time == 0.002 {
                assert_eq!(page.movers.naps.skipped, 1);
            }
        }
    }
}

#[test]
fn distant_keyframes_keep_waking_for_visible_extremes_and_page_work() {
    let mut page = repeaters(1);
    let dot = page.layout.tree.children(page.root())[0];
    let size = Size { width: 420., height: 100. };
    let repeat = ("repeat", Input::Bool(true));
    let fade = ("opacity", Input::List(&[Input::Int(0), Input::Int(1)]));
    let curve = Input::List(&[Input::Int(0), Input::Int(6), Input::Int(1), Input::Int(6)]);
    for fields in [
        &[fade][..],
        &[fade, repeat, ("events", Input::List(&[]))],
        &[("scale", Input::List(&[Input::Int(1), Input::Int(40)])), repeat],
        &[("y", Input::List(&[Input::Int(0), Input::Int(-30)])), ("yCurve", curve), repeat],
        &[("blur", Input::List(&[Input::Int(0), Input::Int(50)])), repeat],
    ] {
        animate(&mut page, dot, fields);
        let mut scene = Scene::default();
        page.scene_at(Stage::at(0.), size, Grid::default(), &mut scene);
        assert_eq!(scene.wake, Some(FRAME), "{fields:?}");
    }
    let mut scene = Scene::default();
    page.scene_at(Stage::at(0.8), size, Grid::default(), &mut scene);
    assert!(scene.commands.iter().any(|c| matches!(c.step, Step::Group { effect: Effect::Blur(40.), .. })));
    let frame = page.layout.n(dot).frame;
    page.layout.tree.put(dot, Frame { width: 260., ..frame });
    animate(&mut page, dot, &[("rotation", Input::List(&[Input::Int(0), Input::Int(90)])), repeat]);
    page.scene_at(Stage::at(1.), size, Grid::default(), &mut scene);
    assert_eq!(scene.wake, Some(FRAME));
}

#[test]
fn repeats_cannot_hide_a_transition_on_the_same_dot() {
    let mut page = repeaters(1);
    let dot = page.layout.tree.children(page.root())[0];
    let mut fx = page.effects.remove(&dot).unwrap();
    std::sync::Arc::make_mut(&mut fx).motions.as_mut().unwrap().duration = 0.5;
    page.effects.insert(dot, fx);
    let size = Size { width: 420., height: 100. };
    for (time, opacity, wake) in [(0., 1., None), (0.1, 0.5, Some(FRAME)), (1., 0.5, None)] {
        page.paints[dot as usize].opacity = opacity;
        let mut scene = Scene::default();
        page.scene_at(Stage::at(time), size, Grid::default(), &mut scene);
        assert_eq!(scene.wake, wake);
    }
}

#[test]
fn random_windows_match_a_scene_that_always_wakes() {
    let (mut page, mut reference) = (repeaters(20), repeaters(20));
    let (mut scene, mut always) = (Scene::default(), Scene::default());
    let mut seed = 7_u64;
    let mut next = || {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1);
        (seed >> 32) % 700
    };
    for e in page.layout.tree.children(page.root()).to_vec() {
        let frame = Frame { x: 10., y: 210. + next() as f64, width: 12., height: 12. };
        page.layout.tree.put(e, frame);
        reference.layout.tree.put(e, frame);
    }
    let mut rested = 0;
    for tick in 0..200 {
        let stage = Stage::at(tick as f64 * FRAME);
        let size = Size { width: 420., height: next() as f64 + 1. };
        page.scene_at(stage, size, Grid::default(), &mut scene);
        reference.scene_at(stage, size, Grid::default(), &mut always);
        for reach in &mut reference.reaches {
            reach.spill = f32::INFINITY;
        }
        assert_eq!(scene.commands, always.commands, "tick {tick}");
        rested += usize::from(scene.wake.is_none() && always.wake.is_some());
    }
    assert!(rested > 0);
}

#[test]
fn invisible_repeats_rejoin_the_continuously_drawn_scene() {
    let (mut page, mut reference) = (repeaters(20), repeaters(20));
    let (mut scene, mut always) = (Scene::default(), Scene::default());
    let root = page.root();
    let full = Size { width: 420., height: 800. };
    let mut skips = 0;
    for (i, time) in [0., 0.1, 0.2, 0.3, 10.1, 11., 11.1, 11.2, 12.8].into_iter().enumerate() {
        let clipped = (1..=3).contains(&i);
        let hidden = (5..=7).contains(&i);
        page.paints[root as usize].clips = clipped;
        page.paints[root as usize].opacity = if hidden { 0. } else { 1. };
        let height = if clipped { 100. } else { full.height };
        page.layout.tree.put(root, Frame { x: 0., y: 0., width: full.width, height });
        let stage = Stage::at(time);
        page.scene_at(stage, Size { width: full.width + i as f64, ..full }, Grid::default(), &mut scene);
        reference.scene_at(stage, full, Grid::default(), &mut always);
        skips += page.movers.naps.skipped;
        if clipped || hidden {
            assert_eq!(scene.wake, None);
        } else {
            assert_eq!(scene.wake, Some(FRAME));
            assert_eq!(scene.commands, always.commands);
        }
    }
    assert!(skips >= 20);
    let dot = page.layout.tree.children(root)[0];
    page.effects.remove(&dot);
    for time in [13., 14.] {
        page.scene_at(Stage::at(time), full, Grid::default(), &mut Scene::default());
    }
    assert!(!page.movers.motions.contains_key(&dot));
}

#[test]
fn a_change_made_while_the_parent_was_hidden_is_over_when_it_returns() {
    let mut page = repeaters(1);
    let root = page.root();
    let dot = page.layout.tree.children(root)[0];
    let mut fx = page.effects.remove(&dot).unwrap();
    std::sync::Arc::make_mut(&mut fx).motions.as_mut().unwrap().duration = 0.5;
    page.effects.insert(dot, fx);
    let size = Size { width: 420., height: 800. };
    let shows = |page: &mut PageLayout, time| {
        page.scene_at(Stage::at(time), size, Grid::default(), &mut Scene::default());
        page.movers.shown(dot).map(|shown| shown.border)
    };
    page.paints[dot as usize].border = 1.;
    assert_eq!(shows(&mut page, 0.), Some(1.));
    page.paints[root as usize].opacity = 0.;
    shows(&mut page, 0.1);
    page.paints[dot as usize].border = 5.;
    shows(&mut page, 0.2);
    page.paints[root as usize].opacity = 1.;
    assert_eq!(shows(&mut page, 3.), Some(5.));
    page.paints[dot as usize].border = 1.;
    shows(&mut page, 3.1);
    assert!((1.01..4.99).contains(&shows(&mut page, 3.3).unwrap()));
}

#[test]
fn a_change_inside_a_strip_just_outside_the_window_keeps_its_time() {
    for (y, follows) in [(210., true), (-50., true), (270., false), (-90., false)] {
        let mut page = repeaters(2);
        let root = page.root();
        let [strip, dot] = page.layout.tree.children(root)[..] else { panic!() };
        let mut fx = page.effects.remove(&dot).unwrap();
        let motions = std::sync::Arc::make_mut(&mut fx).motions.as_mut().unwrap();
        motions.duration = 0.5;
        page.effects.insert(dot, fx);
        page.effects.remove(&strip);
        page.paints[strip as usize].clips = true;
        page.layout.tree.set_children(root, &[strip]);
        page.layout.tree.set_children(strip, &[dot]);
        page.layout.tree.put(strip, Frame { x: 10., y, width: 40., height: 20. });
        page.layout.tree.put(dot, Frame { x: 4., y: 4., width: 12., height: 12. });
        page.paints[dot as usize].border = 1.;
        let show = |page: &mut PageLayout, time| {
            let size = Size { width: 420., height: 200. };
            page.scene_at(Stage::at(time), size, Grid::default(), &mut Scene::default());
            page.movers.shown(dot).map(|shown| shown.border)
        };
        show(&mut page, 0.);
        page.paints[dot as usize].border = 5.;
        page.movers.naps = Default::default();
        show(&mut page, 0.1);
        let middle = show(&mut page, 0.3);
        assert_eq!(middle.is_some_and(|border| (1.01..4.99).contains(&border)), follows, "{y} {middle:?}");
    }
}

#[test]
fn a_moving_path_of_its_own_size_stays_awake() {
    let mut page = repeaters(1);
    let dot = page.layout.tree.children(page.root())[0];
    let size = Size { width: 420., height: 100. };
    let paths = Input::List(&[Input::Text("M0 0 L10 0 L10 10 Z"), Input::Text("M0 -190 L10 -190 L10 -100 Z")]);
    animate(&mut page, dot, &[("path", paths), ("repeat", Input::Bool(true))]);
    for own in [false, true] {
        let mut fx = page.effects.remove(&dot).unwrap();
        std::sync::Arc::make_mut(&mut fx).original_size = own;
        page.effects.insert(dot, fx);
        page.layout.tree.forget_reach(dot);
        page.scene_at(Stage::at(0.), size, Grid::default(), &mut Scene::default());
        let spill = page.reaches[dot as usize].spill;
        assert_eq!(spill.is_finite(), !own);
    }
}

#[test]
fn random_cycles_never_hide_what_can_be_seen() {
    let mut seed = 11_u64;
    let mut next = |n: u64| {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1);
        (seed >> 33) % n
    };
    let mut asleep = 0;
    for round in 0..100 {
        let many = 1 + next(3) as usize;
        let (mut page, mut reference) = (repeaters(many), repeaters(many));
        let root = page.root();
        let dots = page.layout.tree.children(root).to_vec();
        let mut story = String::new();
        for &e in dots.iter().chain(next(4).eq(&0).then_some(&root)) {
            let v = |next: &mut dyn FnMut(u64) -> u64, span: f64, low: f64| Input::Double(low + next(1000) as f64 / 1000. * span);
            let names: [(&str, f64, f64); 9] = [("scale", 6., -1.), ("scaleX", 5., 0.), ("scaleY", 5., 0.), ("x", 400., -200.), ("y", 500., -250.), ("rotation", 720., -360.), ("blur", 20., 0.), ("width", 120., 0.), ("height", 160., 0.)];
            let mut lists = Vec::new();
            for (name, span, low) in names {
                if next(4) == 0 {
                    let count = 2 + next(3) as usize;
                    lists.push((name, (0..count).map(|_| v(&mut next, span, low)).collect::<Vec<_>>()));
                }
            }
            if lists.is_empty() { lists.push(("opacity", vec![Input::Int(0), Input::Int(1)])); }
            let mut fields: Vec<(&str, Input<'_>)> = lists.iter().map(|(name, list)| (*name, Input::List(list))).collect();
            fields.push(("duration", Input::Double(0.2 + next(20) as f64 / 10.)));
            fields.push(("repeat", Input::Bool(true)));
            if next(3) == 0 { fields.push(("autoreverses", Input::Bool(true))); }
            if next(3) == 0 { fields.push(("delay", Input::Double(next(30) as f64 / 10.))); }
            let curve: Vec<Input<'_>> = (0..4).map(|i| Input::Double(if i % 2 == 0 { next(100) as f64 / 100. } else { next(400) as f64 / 100. - 1.5 })).collect();
            if next(3) == 0 { fields.push(("curve", Input::List(&curve))); }
            let own: Vec<Input<'_>> = (0..4).map(|i| Input::Double(if i % 2 == 0 { next(100) as f64 / 100. } else { next(500) as f64 / 100. - 2. })).collect();
            if next(3) == 0 { fields.push(("yCurve", Input::List(&own))); }
            let pose = (next(3) == 0).then(|| crate::display::paint::Pose {
                offset: [next(200) as f64 - 100., next(300) as f64 - 150.],
                scale: [next(30) as f64 / 10., 0.5 + next(20) as f64 / 10., 0.5 + next(20) as f64 / 10.],
                rotation: if next(2) == 0 { next(360) as f64 } else { 0. },
                flips: next(4) == 0,
            });
            let shadow = (next(4) == 0).then(|| (next(20) as f64, [next(60) as f64 - 30., next(60) as f64 - 30.]));
            let frame = Frame { x: next(300) as f64, y: next(if round % 2 == 0 { 600 } else { 1800 }) as f64, width: 4. + next(60) as f64, height: 4. + next(60) as f64 };
            story += &format!("{e} {fields:?} {pose:?} {shadow:?} {frame:?}\n");
            for page in [&mut page, &mut reference] {
                animate(page, e, &fields);
                if let Some((radius, offset)) = shadow {
                    let mut fx = page.effects.remove(&e).unwrap();
                    std::sync::Arc::make_mut(&mut fx).shadow = Some(crate::display::effects::Shadow { ink: crate::display::theme::Ink::UNKNOWN, radius, opacity: 0.8, offset, follows_content: radius > 10. });
                    page.effects.insert(e, fx);
                }
                match pose { Some(pose) => _ = page.poses.insert(e, pose), None => _ = page.poses.remove(&e) }
                if e != root { page.layout.tree.put(e, frame); }
                page.layout.tree.forget_reach(e);
            }
        }
        let (mut scene, mut always) = (Scene::default(), Scene::default());
        let mut size = Size { width: 420., height: 60. + next(300) as f64 };
        let mut due = 0.;
        let mut fresh = true;
        for tick in 0..260 {
            let time = tick as f64 * FRAME;
            if next(40) == 0 { size.height = 60. + next(400) as f64; fresh = true; }
            for reach in &mut reference.reaches { reach.spill = f32::INFINITY; }
            reference.scene_at(Stage::at(time), size, Grid::default(), &mut always);
            if fresh || due <= time + 1e-9 {
                page.scene_at(Stage::at(time), size, Grid::default(), &mut scene);
                due = scene.wake.map_or(f64::INFINITY, |wake| time + wake);
                fresh = false;
            } else {
                asleep += 1;
            }
            if due.is_infinite() || due <= time + FRAME + 1e-9 {
                let (mine, all) = (parts(&scene, size), parts(&always, size));
                for e in &dots {
                    let (mine, all) = (mine.get(e), all.get(e));
                    let differs = match (mine, all) {
                        (Some(a), Some(b)) => (a.1 || b.1) && a.0 != b.0,
                        (None, Some(b)) => b.1,
                        (Some(a), None) => a.1,
                        (None, None) => false,
                    };
                    assert!(!differs, "round {round} tick {tick} time {time} size {size:?} wake {:?} element {e}\n{mine:?}\n{all:?}\n{story}", scene.wake);
                }
            }
        }
    }
    assert!(asleep > 1000);
}

fn parts(scene: &Scene, size: Size) -> std::collections::HashMap<u32, (Vec<Step>, bool)> {
    use crate::display::Affine;
    let mut found = std::collections::HashMap::<u32, (Vec<Step>, bool)>::new();
    let mut open: Vec<(u32, Affine)> = Vec::new();
    for (i, command) in scene.commands.iter().enumerate() {
        while open.last().is_some_and(|(end, _)| *end as usize <= i) { open.pop(); }
        let mut step = command.step;
        let at = open.last().map_or(Affine::moved(0., 0.), |o| o.1);
        let mut area = None;
        match &mut step {
            Step::Group { effect, end } => {
                let own = if let Effect::Transform(t) = effect { t.then(at) } else { at };
                open.push((*end, own));
                *end = 0;
            }
            Step::Shadow { shell, offset, .. } => area = Some(Frame { x: shell.frame.x + offset[0], y: shell.frame.y + offset[1], ..shell.frame }),
            Step::Fill { shell, .. } | Step::Border { shell, .. } => area = Some(shell.frame),
            _ => {}
        }
        let part = found.entry(command.element).or_default();
        if let Some(area) = area {
            let b = at.bounds(area);
            part.1 |= b.x + b.width > 0.01 && b.y + b.height > 0.01 && b.x < size.width - 0.01 && b.y < size.height - 0.01 && b.width > 0.01 && b.height > 0.01;
        }
        part.0.push(step);
    }
    found
}

#[test]
#[ignore]
fn time_repeating_frames() {
    for count in [1, 20, 200] {
        for height in [100., 5000.] {
            let mut page = repeaters(count);
            let mut scene = Scene::default();
            let size = Size { width: 420., height };
            page.scene_at(Stage::at(0.), size, Grid::default(), &mut scene);
            let batches = 1000 / count;
            println!("ready {count} {height} {batches}");
            if std::env::var_os("LOOM_MEASURE_CPU").is_some() {
                std::io::stdin().read_line(&mut String::new()).unwrap();
            }
            let start = std::time::Instant::now();
            let frames = requested_frames(&mut page, &mut scene, size, 10 * batches);
            println!("frames {} {:?}", frames / batches, start.elapsed() / batches as u32);
        }
    }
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

#[test]
fn a_row_that_falls_asleep_as_a_borrowed_curve_ends_draws_like_one_that_never_sleeps() {
    let bytes = bytes(LENT);
    let mut pair = Pair::open(&bytes);
    let lent = |shown: &Shown<'_>| shown.page.movers.motions.values().filter(|motion| motion.lent).count();
    for turn in 0..6 {
        pair.go(Act::Do("paint"));
        for _ in 0..30 {
            pair.go(Act::Wheel(0, 1.0));
        }
        assert!(lent(&pair.skips) > 0 && lent(&pair.never) == 0, "{turn}");
        assert!(pair.skips.page.movers.naps.skipped > 0, "{turn}");
        pair.go(Act::Wheel(0, if turn % 2 == 0 { 120.0 } else { -200.0 }));
        pair.rest(3);
    }
}
