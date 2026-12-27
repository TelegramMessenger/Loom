use crate::binary::DecodeProfile;
use crate::display::{Command, Effect, Grid, Op, PathSource, Scene, Stage, Step, Theme};
use crate::document::decode;
use crate::layout::box_model::Size;
use crate::layout::engine::TextAnswer;
use crate::layout::page::{PageLayout, TextHost, TextItem};
use crate::layout::tree::Kind;
use crate::model::{Frame, Trust};
use crate::session::{Event, Input, Session};

const NAPS_PAGE: &str = include_str!("../../../tests/fixtures/scene-naps.txt");
const EXITS_PAGE: &str = include_str!("../../../tests/fixtures/scene-exits.txt");
const FRAME: f64 = 1.0 / 60.0;
const EPS: f64 = 1e-9;

struct FractionalLines;

impl TextHost for FractionalLines {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        let size = Size { width: item.text.len() as f64 * 7.3, height: 16.6 };
        TextAnswer { size, reusable: true }
    }

    fn image(&mut self, _: &str) -> Size {
        Size { width: 16.0, height: 16.0 }
    }
}

fn hex_bytes(text: &str) -> Vec<u8> {
    let hex = text.trim();
    (0..hex.len()).step_by(2).map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap()).collect()
}

fn close(a: f64, b: f64) -> bool {
    (a - b).abs() <= EPS || a.to_bits() == b.to_bits()
}

fn frames_close(a: Frame, b: Frame) -> bool {
    close(a.x, b.x) && close(a.y, b.y) && a.width.to_bits() == b.width.to_bits() && a.height.to_bits() == b.height.to_bits()
}

fn normalize_frame(frame: &mut Frame, other: Frame) {
    assert!(frames_close(*frame, other), "frame mismatch: {frame:?} vs {other:?}");
    frame.x = other.x;
    frame.y = other.y;
}

fn op_frame(op: &mut Op) -> &mut Frame {
    match op {
        Op::Fill { frame, .. }
        | Op::Corners { frame, .. }
        | Op::Stroke { frame, .. }
        | Op::Text { frame, .. }
        | Op::Picture { frame, .. }
        | Op::Vector { frame, .. } => frame,
    }
}

fn normalize_op(op: &mut Op, mut other: Op) {
    normalize_frame(op_frame(op), *op_frame(&mut other));
}

fn resolve_command(scene: &Scene, command: Command) -> (Command, String) {
    let mut command = command;
    let mut extra = String::new();
    match &mut command.step {
        Step::Shade { gradient, .. } => {
            let g = scene.gradients[std::mem::take(gradient) as usize];
            let s = g.stops.start as usize;
            let e = s + g.stops.count as usize;
            extra = format!("{:?}:{:?}", g.shape, &scene.stops[s..e]);
        }
        Step::Border { stroke, .. } if stroke.dash.count > 0 => {
            let s = stroke.dash.start as usize;
            let e = s + stroke.dash.count as usize;
            stroke.dash.start = 0;
            extra = format!("{:?}", &scene.dashes[s..e]);
        }
        Step::Path { path, stroke, .. } => {
            let p = match &scene.paths[std::mem::take(path) as usize] {
                PathSource::Text(text) => format!("T:{text}"),
                PathSource::Drawn { verbs, points, whole } => {
                    format!("D:{whole}:{:?}:{:?}", verbs.count, points.count)
                }
            };
            let d = if let Some(stroke) = stroke && stroke.dash.count > 0 {
                let s = stroke.dash.start as usize;
                let e = s + stroke.dash.count as usize;
                stroke.dash.start = 0;
                format!("{:?}", &scene.dashes[s..e])
            } else {
                String::new()
            };
            extra = format!("{p}|{d}");
        }
        Step::Group { effect, .. } => match effect {
            Effect::Mask { operand, .. } => {
                extra = format!("{:?}", scene.masks[std::mem::take(operand) as usize]);
            }
            Effect::Project { matrix, .. } => {
                extra = format!("{:?}", scene.matrices[std::mem::take(matrix) as usize]);
            }
            _ => {}
        },
        _ => {}
    }
    (command, extra)
}

fn assert_scenes_match(kept: &Scene, fresh: &Scene, label: &str) {
    assert_eq!(kept.wake, fresh.wake, "wake mismatch at {label}");
    assert_eq!(kept.commands.len(), fresh.commands.len(), "command count mismatch at {label}");
    for (idx, (&a, &b)) in kept.commands.iter().zip(&fresh.commands).enumerate() {
        let (mut ca, ea) = resolve_command(kept, a);
        let (cb, eb) = resolve_command(fresh, b);
        assert_eq!(ea, eb, "table mismatch at cmd {idx} ({label})");
        match (&mut ca.step, cb.step) {
            (Step::Shadow { shell: sa, .. }, Step::Shadow { shell: sb, .. })
            | (Step::Fill { shell: sa, .. }, Step::Fill { shell: sb, .. })
            | (Step::Shade { shell: sa, .. }, Step::Shade { shell: sb, .. })
            | (Step::Border { shell: sa, .. }, Step::Border { shell: sb, .. }) => {
                normalize_frame(&mut sa.frame, sb.frame);
            }
            (Step::Path { frame: fa, .. }, Step::Path { frame: fb, .. })
            | (Step::Control { frame: fa, .. }, Step::Control { frame: fb, .. }) => {
                normalize_frame(fa, fb);
            }
            (Step::Content(oa), Step::Content(ob)) => normalize_op(oa, ob),
            (Step::Group { effect: Effect::Clip(sa), .. }, Step::Group { effect: Effect::Clip(sb), .. }) => {
                normalize_frame(&mut sa.frame, sb.frame);
            }
            (
                Step::Group { effect: Effect::Mask { bounds: ba, .. }, .. },
                Step::Group { effect: Effect::Mask { bounds: bb, .. }, .. },
            ) => {
                normalize_frame(ba, bb);
            }
            _ => {}
        }
        assert_eq!(ca, cb, "command mismatch at cmd {idx} ({label})");
    }
}

struct Shown<'a> {
    page: PageLayout,
    session: Session<'a>,
    scene: Scene,
    size: Size,
    calm: bool,
}

impl<'a> Shown<'a> {
    fn open(bytes: &'a [u8], skip_keep: bool) -> Self {
        let document = decode(bytes, DecodeProfile::Bundled).unwrap();
        let mut page = PageLayout::default();
        page.row_keep = Some(6.0);
        let session = Session::open(document, Trust::App).unwrap();
        let mut scene = Scene::default();
        scene.skip_keep = skip_keep;
        Self { page, session, scene, size: Size { width: 420.0, height: 480.0 }, calm: false }
    }

    fn wheel(&mut self, by: f64) {
        let count = self.session.instances().len();
        let found = (0..count)
            .filter_map(|i| self.page.element(i))
            .find(|&e| self.page.layout.n(e).kind == Kind::Scroll);
        if let Some(scroll) = found {
            self.page.scroll_by(scroll, by);
        }
    }

    fn draw(&mut self, time: f64) {
        self.session.show(&mut self.page, &mut FractionalLines, self.size).unwrap();
        let stage = Stage { reduces_motion: self.calm, ..Stage::at(time) };
        self.page.scene_at(stage, self.size, Grid::default(), &mut self.scene);
        assert!(self.scene.is_complete());
    }
}

#[test]
fn kept_scene_subtrees_match_fresh_across_non_dyadic_scrolls_and_updates() {
    for (name, raw) in [("naps", NAPS_PAGE), ("exits", EXITS_PAGE)] {
        let bytes = hex_bytes(raw);
        let mut kept = Shown::open(&bytes, false);
        let mut fresh = Shown::open(&bytes, true);
        let mut time = 0.0;
        let mut seed = 19_u64;
        let mut next = |limit: u64| {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            (seed >> 33) % limit
        };
        let mut total_kept = 0usize;
        let mut total_cmds = 0usize;
        for round in 0..240 {
            time += FRAME;
            let choice = next(18);
            let row = if choice == 8 { next(16) as i64 } else { 0 };
            for shown in [&mut kept, &mut fresh] {
                match choice {
                    0..=6 => {
                        let deltas = [37.3, -51.7, 12.6, -88.4, 24.9, -19.1, 63.7];
                        shown.wheel(deltas[choice as usize]);
                    }
                    7 => {
                        if name == "naps" {
                            shown.session.step(&[Event::Handler("paint", &[])]).unwrap();
                        } else {
                            shown.session.step(&[Event::Handler("toggle", &[])]).unwrap();
                        }
                    }
                    8 => {
                        if name == "naps" {
                            shown.session.step(&[Event::Handler("pick", &[Input::Int(row)])]).unwrap();
                        } else {
                            shown.session.step(&[Event::Handler("bump", &[Input::Int(row)])]).unwrap();
                        }
                    }
                    9 => {
                        let dark = round % 2 == 0;
                        shown.page.wear(Theme::standard(dark), &shown.session).unwrap();
                    }
                    10 => {
                        shown.calm = !shown.calm;
                    }
                    11 => {
                        shown.size.height = 420.0 + (round % 3) as f64 * 60.0;
                    }
                    _ => {}
                }
                shown.draw(time);
            }
            assert_eq!(fresh.scene.kept_commands(), 0);
            assert_scenes_match(&kept.scene, &fresh.scene, &format!("{name} round {round} choice {choice}"));
            total_kept += kept.scene.kept_commands();
            total_cmds += kept.scene.commands.len();
        }
        assert!(total_kept > 0, "{name}: expected kept commands > 0 (total_cmds={total_cmds})");
    }
}
