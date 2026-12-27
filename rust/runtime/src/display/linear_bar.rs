use super::{Effect, Grid, Ink, Paint, Shell, Theme, effects::Fields, scene::Pen, slider::put};
use crate::{
    layout::{box_model::Insets, page::input, style::COORDINATE},
    model::{Frame, Value},
    values::{Result, Values},
};
use loom_motion::{
    Align, Curve, LinearGeometry, LinearGlide, LinearOptions, LinearParts, Range, Rect,
};

#[derive(Clone, Debug, PartialEq)]
pub(super) struct Bar {
    options: LinearOptions,
    scrubber: std::sync::Arc<str>,
    fetching: Ink,
    preview: Ink,
}

pub(super) struct Animation {
    pub id: crate::identity::InstanceId,
    pub time: f64,
    pub curve: Option<Curve>,
    pub target: Frame,
}

#[derive(Default)]
pub(super) struct Motion {
    pub drawn: bool,
    shown: Option<LinearParts>,
    end: Option<LinearParts>,
    glide: Option<LinearGlide>,
}

impl Motion {
    fn sample(
        &mut self,
        mut parts: LinearParts,
        target: LinearParts,
        curve: Option<Curve>,
        time: f64,
        scale: f64,
    ) -> LinearParts {
        self.drawn = true;
        if self.end != Some(target) {
            let from = self
                .shown
                .map(|p| self.glide.map_or(p, |g| g.place(p, time)));
            self.glide = LinearGlide::new(from.as_ref(), &target, curve, time);
            self.end = Some(target);
        }
        if self.glide.is_some_and(|g| g.is_over(time)) {
            self.glide = None;
        }
        if let Some(glide) = self.glide {
            parts = glide.place(parts, time);
            parts.progress.size.width = (parts.progress.width() * scale).floor() / scale;
        }
        self.shown = Some(parts);
        parts
    }
}

impl Bar {
    pub fn read(values: Values<'_>, record: Value, theme: &mut Theme) -> Result<Self> {
        let fields = Fields { values, record };
        let color =
            |name, theme: &mut Theme| fields.ink(fields.find(name)?.unwrap_or(Value::Null), theme);
        let mut options = LinearOptions {
            align: match fields.input("align")?.text() {
                Some("center") => Align::Center,
                Some("top") => Align::Top,
                _ => Align::Bottom,
            },
            round: fields.input("round")?.truthy(),
            radius: fields.input("radius")?.double(),
            minimum: fields.input("minimum")?.truthy(),
            fetching: fields.input("fetching")?.double().unwrap_or(0.),
            preview: fields.input("preview")?.double(),
            ..Default::default()
        };
        let coordinate = |v| -> Result<Option<f64>> {
            Ok(input(values, v)?
                .double()
                .filter(|v| !v.is_nan())
                .map(|v| v.clamp(-COORDINATE, COORDINATE)))
        };
        for item in fields.list("ranges")?.unwrap_or_default() {
            if let Value::List(pair) = item
                && let &[a, b] = values.list(*pair)?
                && let (Some(start), Some(end)) = (coordinate(a)?, coordinate(b)?)
                && start <= end
            {
                options.ranges.push(Range { start, end });
            }
        }
        Ok(Self {
            options,
            scrubber: fields.input("scrubber")?.text().unwrap_or_default().into(),
            fetching: color("fetchingColor", theme)?,
            preview: color("previewColor", theme)?,
        })
    }

    pub fn draw(
        &self,
        frame: Frame,
        padding: Insets,
        height: f64,
        fraction: f64,
        grid: Grid,
        paint: &Paint,
        theme: &Theme,
        animation: Option<Animation>,
        pen: &mut Pen<'_>,
    ) {
        let scale = grid.backing.max(1.);
        let geometry = LinearGeometry {
            height,
            options: self.options.clone(),
            insets: loom_motion::Insets {
                leading: padding.leading,
                trailing: padding.trailing,
                ..Default::default()
            },
        };
        let layout =
            |f: Frame| geometry.parts(fraction, &Rect::new(0., 0., f.width, f.height), scale, None);
        let mut parts = layout(frame);
        if let Some(animation) = animation {
            let state = pen.bar(animation.id);
            let target = if frame.width == animation.target.width
                && frame.height == animation.target.height
            {
                parts
            } else {
                layout(animation.target)
            };
            parts = state.sample(parts, target, animation.curve, animation.time, scale);
            if state.glide.is_some() {
                pen.again(super::motion::FRAME);
            }
        }
        let track = parts.container;
        let shell = |x: f64, y: f64, rect: Rect, radius: f64| Shell {
            frame: Frame {
                x: x + rect.origin.x,
                y: y + rect.origin.y,
                width: rect.size.width,
                height: rect.size.height,
            },
            radii: [radius.max(0.).min(rect.width().min(rect.height()) / 2.); 4],
            smooth: false,
        };
        if track.size.width <= 0. || track.size.height <= 0. {
            return;
        }
        let radius = geometry.radius();
        let clip = shell(frame.x, frame.y, track, radius);
        let level = pen.level();
        pen.open(Effect::Clip(clip));
        if let Some(ink) = paint.background.shown() {
            put(pen, clip, theme.rgba(ink));
        }
        let fill = |rect, radius| shell(clip.frame.x, clip.frame.y, rect, radius);
        let loaded = theme.color(self.fetching, "disabledTrack");
        put(pen, fill(parts.fetching, radius), loaded);
        for range in geometry.visible_ranges(fraction) {
            put(
                pen,
                fill(geometry.range_frame(range, &track, scale), radius),
                loaded,
            );
        }
        if let Some(preview) = parts.preview
            && let Some(ink) = self.preview.shown()
        {
            put(pen, fill(preview, 0.), theme.rgba(ink));
        }
        put(
            pen,
            fill(parts.progress, geometry.progress_radius()),
            theme.color(paint.tint, "accent"),
        );
        pen.close(level);
        if !self.scrubber.is_empty() {
            pen.scrubber(
                Scrubber {
                    name: self.scrubber.clone(),
                    frame,
                    track,
                    progress: parts.progress.width(),
                    scale,
                },
                frame,
            );
        }
    }
}

#[derive(Clone, Debug)]
pub(super) struct Scrubber {
    name: std::sync::Arc<str>,
    frame: Frame,
    track: Rect,
    progress: f64,
    scale: f64,
}

impl super::Scene {
    pub fn scrubber_name(&self, element: u32) -> Option<&str> {
        Some(&self.scrubbers.get(&element)?.name)
    }

    pub fn scrubber_frame(
        &self,
        element: u32,
        size: crate::layout::box_model::Size,
    ) -> Option<Frame> {
        let part = self.scrubbers.get(&element)?;
        let f = part.frame;
        let placed = LinearGeometry::default().scrubber(
            loom_motion::Size {
                width: size.width,
                height: size.height,
            },
            part.progress,
            &part.track,
            &Rect::new(0., 0., f.width, f.height),
            part.scale,
        );
        Some(Frame {
            x: f.x + placed.origin.x,
            y: f.y + placed.origin.y,
            width: size.width,
            height: size.height,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{binary::Constants, session::Input, values::Arena};

    #[test]
    fn linear_bar_retargets_from_its_current_width_and_stops_at_the_end() {
        let geometry = LinearGeometry::default();
        let bounds = Rect::new(0., 0., 101., 4.);
        let curve = Some(Curve::named("linear", 1., 0.));
        for scale in [1., 2.] {
            let mut state = Motion::default();
            let mut show = |time, value| {
                let parts = geometry.parts(value, &bounds, scale, None);
                state
                    .sample(parts, parts, curve, time, scale)
                    .progress
                    .width()
            };
            assert_eq!(show(0., 1.), 101.);
            assert_eq!(show(1., 0.), 101.);
            let middle = (50.5 * scale).floor() / scale;
            assert_eq!(show(1.5, 0.), middle);
            assert_eq!(show(1.5, 1.), middle);
            assert_eq!(show(2., 1.), (75.75 * scale).floor() / scale);
            assert_eq!(show(2.5, 1.), 101.);
            assert!(state.glide.is_none());
        }
    }

    #[test]
    fn scrubber_stays_inside_the_track_and_snaps_the_vertical_center() {
        use crate::{display::Scene, layout::box_model::Size};
        let mut scene = Scene::default();
        let size = Size {
            width: 8.,
            height: 8.,
        };
        for (progress, x) in [(0., 12.), (15.5, 25.5), (38., 44.)] {
            scene.scrubbers.insert(
                3,
                Scrubber {
                    name: "scrubber".into(),
                    frame: Frame {
                        x: 12.,
                        y: 3.,
                        width: 40.,
                        height: 15.,
                    },
                    track: Rect::new(2., 5., 38., 5.),
                    progress,
                    scale: 2.,
                },
            );
            assert_eq!(scene.scrubber_name(3), Some("scrubber"));
            assert_eq!(
                scene.scrubber_frame(3, size),
                Some(Frame {
                    x,
                    y: 6.5,
                    width: 8.,
                    height: 8.
                })
            );
        }
        assert!(scene.scrubber_frame(5, size).is_none());
    }

    #[test]
    fn linear_tracks_preserve_valid_buffered_intervals_and_preview_ink() {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let ranges = [
            Input::List(&[Input::Double(0.2), Input::Double(0.7)]),
            Input::List(&[Input::Double(0.7), Input::Double(0.1)]),
            Input::List(&[Input::Int(0)]),
            Input::List(&[Input::Null, Input::Int(1)]),
        ];
        let record = Input::Record(&[
            ("align", Input::Text("center")),
            ("round", Input::Bool(true)),
            ("radius", Input::Int(0)),
            ("preview", Input::Double(0.6)),
            ("previewColor", Input::Text("#ff0000")),
            ("ranges", Input::List(&ranges)),
        ])
        .value(&constants, &mut arena)
        .unwrap();
        let mut theme = Theme::standard(false);
        let bar = Bar::read(
            Values {
                constants: &constants,
                arena: &arena,
            },
            record,
            &mut theme,
        )
        .unwrap();
        assert_eq!(bar.options.align, Align::Center);
        assert!(bar.options.round);
        assert_eq!(bar.options.radius, Some(0.));
        assert_eq!(
            bar.options.ranges,
            [Range {
                start: 0.2,
                end: 0.7
            }]
        );
        assert_eq!(bar.options.preview, Some(0.6));
        assert_eq!(theme.rgba(bar.preview), [1., 0., 0., 1.]);
    }
}
