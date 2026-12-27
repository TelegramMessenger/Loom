#![forbid(unsafe_code)]
use loom_runtime::binary::DecodeProfile;
use loom_runtime::display::{Display, Grid, Rgba, Scene, Stage, Theme};
use loom_runtime::document::decode;
use loom_runtime::layout::box_model::Size;
use loom_runtime::layout::engine::TextAnswer;
use loom_runtime::layout::page::{PageLayout, TextHost, TextItem};
use loom_runtime::model::Trust;
use loom_runtime::session::Session;
use std::collections::HashMap;

const PAGE: &str = include_str!("fixtures/theme-colors.txt");
const USED: [&str; 7] = [
    "text",
    "separator",
    "accent",
    "surface",
    "card",
    "secondary",
    "track",
];
const OWN: [u32; 4] = [0xff8800ff, 0x123456ff, 0x654321ff, 0x0a0b0cff];
const SIZE: Size = Size {
    width: 300.0,
    height: 500.0,
};

struct Lines;

impl TextHost for Lines {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        let size = Size {
            width: item.text.len() as f64 * 7.0,
            height: 16.0,
        };
        TextAnswer {
            size,
            reusable: true,
        }
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

struct Shown {
    display: Display,
    scene: Scene,
}

impl Shown {
    fn draw(&mut self, page: &mut PageLayout, session: &mut Session<'_>) -> String {
        session.show(page, &mut Lines, SIZE).unwrap();
        page.display(SIZE, Grid::default(), &mut self.display);
        page.scene_at(Stage::at(1.0), SIZE, Grid::default(), &mut self.scene);
        let scene = &self.scene;
        format!(
            "{:?} {:?} {:?}",
            self.display.ops, scene.commands, scene.stops
        )
    }
}

fn changed(from: &Theme, dark: bool) -> Theme {
    let names = USED
        .into_iter()
        .chain(["background", "black", "white", "clear", "red"]);
    let color = |(at, name)| {
        let at = (at + 1) as f64 / 100.0;
        let [r, g, b, a] = from.token(name);
        (String::from(name), [r * 0.5 + at, g * 0.5 + at, b * 0.5, a])
    };
    Theme::new(
        dark,
        names.enumerate().map(color).collect::<HashMap<_, _>>(),
    )
}

fn shows(drawn: &str, color: Rgba) -> bool {
    let [r, g, b, _] = color;
    drawn.contains(&format!("[{r:?}, {g:?}, {b:?}, "))
}

#[test]
fn a_change_of_the_theme_reaches_the_default_colors_and_leaves_the_own_ones() {
    let hex = PAGE.trim();
    let byte = |i: usize| u8::from_str_radix(&hex[i..i + 2], 16).unwrap();
    let bytes: Vec<u8> = (0..hex.len()).step_by(2).map(byte).collect();
    let document = decode(&bytes, DecodeProfile::Bundled).unwrap();
    let mut session = Session::open(document, Trust::App).unwrap();
    let mut page = PageLayout::default();
    let mut shown = Shown {
        display: Display::default(),
        scene: Scene::default(),
    };
    let [light, night] = [false, true].map(Theme::standard);
    let base = changed(&light, false);
    let own = OWN.map(|rgba| rgba.to_be_bytes().map(|byte| f64::from(byte) / 255.0));
    page.wear(base.clone(), &session).unwrap();
    let first = shown.draw(&mut page, &mut session);
    for theme in [changed(&night, true), night, light] {
        page.wear(theme.clone(), &session).unwrap();
        let drawn = shown.draw(&mut page, &mut session);
        for name in USED {
            let (old, new) = (base.token(name), theme.token(name));
            assert!(shows(&first, old), "{name} at first");
            assert!(shows(&drawn, new), "{name}");
            assert!(old == new || !shows(&drawn, old), "{name} is old");
        }
        assert!(own.iter().all(|&color| shows(&drawn, color)));
    }
    page.wear(base, &session).unwrap();
    assert_eq!(shown.draw(&mut page, &mut session), first);
    let default = |drawn: String, theme: &Theme| {
        ["text", "separator"]
            .iter()
            .all(|name| shows(&drawn, theme.token(name)))
    };
    page.theme = changed(&Theme::standard(true), true);
    let mut scene = Scene::default();
    page.scene_at(Stage::at(2.0), SIZE, Grid::default(), &mut scene);
    assert!(default(format!("{:?}", scene.commands), &page.theme));
    page.theme = changed(&Theme::standard(false), false);
    let mut display = Display::default();
    page.display(SIZE, Grid::default(), &mut display);
    assert!(default(format!("{:?}", display.ops), &page.theme));
}
