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
    pub fn moving(&self) -> bool {
        !self.row.run.motion.is_at_rest()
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
            r.row.run.catch_up(now.max(r.row.run.time));
            r.row.run.motion.state() != SwipeState::Closed
        });
    }

    pub(super) fn row_flight(&self, e: u32) -> Option<&RowFlight> {
        self.row_flights.iter().find(|r| r.element == e)
    }
}
