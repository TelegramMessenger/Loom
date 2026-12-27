use super::{Affine, Rgba, Shell};
use crate::{
    controls::{
        reveal::{Gesture, Paint, Row},
        swipe::drawing_order,
        wheel::Phase,
    },
    layout::page::{PageLayout, TextHost, TextItem},
    model::Frame,
    session::Session,
    values::Result,
};
use loom_motion::{
    ButtonLabel, Size, SwipeIcon, SwipeLayout, SwipeMetrics, SwipeMotion, SwipeState,
};

pub(crate) struct RowFlight {
    element: u32,
    row: Row<SwipeMotion>,
    layout: SwipeLayout,
    colors: Vec<Rgba>,
}

impl RowFlight {
    pub fn element(&self) -> u32 {
        self.element
    }
    pub(crate) fn controls(&mut self) -> (&mut Row<SwipeMotion>, &SwipeLayout) {
        (&mut self.row, &self.layout)
    }
    pub fn moving(&self) -> bool {
        self.row.moving()
    }
    pub fn offset(&self) -> f64 {
        self.layout.header(&self.row.run.motion).offset
    }

    pub fn buttons(&self, frame: Frame, mut put: impl FnMut(Frame, Shell, Rgba)) {
        let motion = &self.row.run.motion;
        let header = self.layout.header(motion);
        if header.distance <= 0. {
            return;
        }
        let clip = Frame {
            x: frame.x + header.strip.min_x(),
            y: frame.y + header.strip.min_y(),
            width: header.strip.width(),
            height: header.strip.height(),
        };
        for i in drawing_order(self.layout.direction, self.layout.buttons.len()) {
            let b = self.layout.button_frame(motion, i, header.distance);
            if b.opacity <= 0. {
                continue;
            }
            let x = b.slot.width() * 0.5;
            let y = b.slot.height() * 0.5;
            let transform = Affine::moved(-x, -y)
                .then(Affine::scaled(b.scale, b.scale))
                .then(Affine::moved(x + clip.x + b.slot.min_x(), y + frame.y));
            let shape = transform.bounds(Frame {
                x: b.background.min_x(),
                y: b.background.min_y(),
                width: b.background.width(),
                height: b.background.height(),
            });
            let mut color = self.colors[i];
            if self.row.highlighted == Some(i) {
                for component in &mut color[..3] {
                    *component *= 0.9;
                }
            }
            color[3] *= b.opacity;
            let radius = (b.radius * b.scale)
                .min(shape.width * 0.5)
                .min(shape.height * 0.5);
            put(
                clip,
                Shell {
                    frame: shape,
                    radii: [radius; 4],
                    smooth: false,
                },
                color,
            );
        }
    }
}

impl PageLayout {
    pub(crate) fn track_row(
        &mut self,
        gesture: Gesture,
        session: &Session<'_>,
        host: &mut impl TextHost,
        reduces: bool,
    ) -> Result<bool> {
        let Some(element) = self.element(gesture.instance as usize) else {
            return Ok(false);
        };
        if self.identity(element) != gesture.identity {
            return Ok(false);
        }
        if gesture.phase == Phase::Began {
            let Some(snapshot) = gesture.options(session)? else {
                return Ok(false);
            };
            let f = self.layout.tree.n(element).frame;
            let size = Size {
                width: f.width,
                height: f.height,
            };
            let mut layout = None;
            let row = snapshot.row(gesture, |items, destructive| {
                let measure = |host: &mut _, text: &str| {
                    TextHost::text(
                        host,
                        TextItem {
                            text,
                            line_limit: 1,
                            instance: gesture.instance,
                        },
                        f.width,
                    )
                    .size
                };
                let line = measure(host, "").height.ceil();
                let buttons: Vec<_> = items
                    .iter()
                    .map(|item| {
                        let title = measure(host, &item.title);
                        let icon = (!item.icon.is_empty())
                            .then(|| host.image(&item.icon))
                            .filter(|s| s.width > 0. && s.height > 0.)
                            .map(|s| SwipeIcon {
                                size: Size {
                                    width: s.width,
                                    height: s.height,
                                },
                                offset: 0.,
                                fits: true,
                            });
                        ButtonLabel {
                            title: Size {
                                width: title.width.ceil(),
                                height: title.height.ceil(),
                            },
                            icon,
                        }
                    })
                    .collect();
                let metrics = SwipeMetrics::fitting(f.height, &buttons, snapshot.pills(), line);
                let placed = SwipeLayout {
                    metrics,
                    buttons,
                    size,
                    direction: gesture.direction,
                    scale: 2.,
                };
                let params = placed.parameters(destructive);
                layout = Some(placed);
                params
            })?;
            if let (Some(row), Some(layout)) = (row, layout) {
                for old in &mut self.row_flights {
                    if old.element != element {
                        old.row.close(gesture.time, !reduces);
                    }
                }
                if let Some(old) = self
                    .row_flights
                    .iter_mut()
                    .find(|r| r.element == element && r.layout.direction == gesture.direction)
                {
                    old.row.run.catch_up(gesture.time);
                } else {
                    self.row_flights.retain(|old| old.element != element);
                    let colors = row
                        .options
                        .iter()
                        .map(|item| match &item.color {
                            Some(Paint::Token(s)) => self.theme.token(s),
                            Some(Paint::Expression(s)) => {
                                let ink = self.theme.ink(s, false);
                                self.theme.rgba(ink)
                            }
                            Some(Paint::Rgba(p)) => p.to_be_bytes().map(|v| f64::from(v) / 255.),
                            None => self.theme.token("accent"),
                        })
                        .collect();
                    self.row_flights.push(RowFlight {
                        element,
                        row,
                        layout,
                        colors,
                    });
                }
            }
        }
        if let Some(r) = self.row_flights.iter_mut().find(|r| r.element == element) {
            r.row.track(gesture, reduces);
            return Ok(true);
        }
        Ok(false)
    }

    pub(crate) fn tick_rows(&mut self, now: f64) {
        self.row_flights.retain_mut(|r| {
            r.row.tick(now);
            r.row.run.motion.state() != SwipeState::Closed
        });
    }

    pub(super) fn row_flight(&self, e: u32) -> Option<&RowFlight> {
        self.row_flights.iter().find(|r| r.element == e)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        binary::DecodeProfile,
        display::{Display, Grid, Stage},
        document::decode,
        layout::{box_model, engine::TextAnswer, tree::Kind},
        model::Trust,
    };

    struct Lines;

    impl TextHost for Lines {
        fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
            let size = box_model::Size { width: item.text.len() as f64 * 7.25, height: 16.0 };
            TextAnswer { size, reusable: true }
        }

        fn image(&mut self, _: &str) -> box_model::Size {
            box_model::Size::default()
        }
    }

    #[test]
    fn a_swiped_row_is_not_kept_while_the_list_scrolls() {
        let hex = include_str!("../../tests/fixtures/display-swipes.txt").trim();
        let byte = |i: usize| u8::from_str_radix(&hex[i..i + 2], 16).unwrap();
        let bytes: Vec<u8> = (0..hex.len()).step_by(2).map(byte).collect();
        let viewport = box_model::Size { width: 420.0, height: 700.0 };
        let mut pages = [(); 2].map(|_| {
            let document = decode(&bytes, DecodeProfile::Bundled).unwrap();
            let session = Session::open(document, Trust::App).unwrap();
            (session, PageLayout::default(), Display::default())
        });
        let (mut swiped, mut kept, mut row) = (0, [0; 2], None);
        for turn in 0..130 {
            pages[1].2 = Display::default();
            let time = f64::from(turn) / 60.0;
            for (session, page, display) in &mut pages {
                let find = |page: &PageLayout, kind, at: f64| {
                    let elements = (0..session.instances().len()).filter_map(|i| page.element(i));
                    let mut found = elements.filter(|&e| page.layout.n(e).kind == kind);
                    found.find(|&e| page.layout.n(e).frame.y >= at)
                };
                if let Some(scroll) = find(page, Kind::Scroll, 0.0) {
                    page.scroll_by(scroll, 3.0);
                }
                if turn == 20 {
                    let e = find(page, Kind::HStack, 400.0).unwrap();
                    row = Some((page.instance_of(e), page.identity(e)));
                }
                let phase = match turn {
                    20 => Some((Phase::Began, 0.0)),
                    21..40 => Some((Phase::Changed, -2.0 * f64::from((turn - 20).min(40 - turn)))),
                    40 => Some((Phase::Ended, 0.0)),
                    _ => None,
                };
                if let Some((phase, translation)) = phase {
                    let (instance, identity) = row.unwrap();
                    let gesture =
                        Gesture { instance, identity, rtl: false, phase, direction: -1.0, translation, time };
                    page.track_row(gesture, session, &mut Lines, false).unwrap();
                }
                session.show(page, &mut Lines, viewport).unwrap();
                page.display_at(Stage::at(time), viewport, Grid::default(), display);
            }
            let [(.., kept_page, shown), (.., anew)] = &pages;
            assert_eq!(shown.layers, anew.layers, "{turn}");
            assert_eq!(shown.ops, anew.ops, "{turn}");
            let flights = |display: &Display| format!("{:?}", display.flight_groups());
            assert_eq!(flights(shown), flights(anew), "{turn}");
            if !kept_page.row_flights.is_empty() {
                assert_eq!(shown.kept_layers(), 0, "{turn}");
                swiped += usize::from(!shown.flight_groups().is_empty());
            } else if shown.kept_layers() > 0 {
                kept[usize::from(turn > 40)] += 1;
            }
        }
        assert!(swiped > 15 && kept[0] > 10 && kept[1] > 3, "{swiped} {kept:?}");
    }
}
