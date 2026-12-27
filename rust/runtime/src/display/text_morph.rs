use super::Stage;
use crate::hashing::Map;
use crate::layout::page::PageLayout;
use loom_motion::{Curve, CurveKind};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct GlyphPose {
    pub y: f64,
    pub scale: f64,
    pub opacity: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct TextMorph {
    from_empty: bool,
    start: f64,
    elapsed: f64,
    curve: Option<Curve>,
}

impl TextMorph {
    fn duration(self) -> f64 {
        self.curve.map_or(0.32, |c| c.duration.clamp(0.15, 0.6))
    }

    pub(super) fn entry_opacity(self) -> f64 {
        if self.from_empty {
            Curve::named("easeOut", 0.22, 0.).progress(self.elapsed)
        } else {
            1.
        }
    }

    fn end(self) -> f64 {
        if self.from_empty {
            return 0.22;
        }
        let duration = self.duration();
        let settle = match self.curve {
            None => duration,
            Some(Curve {
                kind: CurveKind::Spring { .. },
                duration: spring,
                ..
            }) => duration.max(spring),
            Some(c) => c.duration + c.delay,
        };
        settle.max(duration.max(0.32) * 0.85)
    }

    fn ease(duration: f64, delay: f64) -> Curve {
        Curve::new(CurveKind::Bezier([0.22, 1., 0.36, 1.]), duration, delay)
    }

    pub fn movement(self) -> f64 {
        self.curve
            .unwrap_or_else(|| Self::ease(self.duration(), 0.))
            .progress(self.elapsed)
    }

    pub fn crossfade(self) -> f64 {
        Curve::named("easeOut", self.duration(), 0.).progress(self.elapsed)
    }

    pub fn band(self, entering: bool, line: usize, lines: usize) -> GlyphPose {
        let step = if lines > 1 {
            (0.3 / (lines - 1) as f64).min(0.03)
        } else {
            0.
        };
        let delay = line as f64 * step + if entering { 0.1 } else { 0. };
        let duration = if entering { 0.22 } else { 0.14 };
        let travel = Self::ease(duration, delay).progress(self.elapsed);
        let fade = Curve::named("easeOut", duration, delay).progress(self.elapsed);
        GlyphPose {
            y: if entering {
                3. - 3. * travel
            } else {
                -3. * travel
            },
            scale: 1.,
            opacity: if entering { fade } else { 1. - fade },
        }
    }

    pub fn pose(self, entering: bool, line: usize, lines: usize) -> GlyphPose {
        let fades = self.duration().max(0.32);
        let step = if lines > 1 {
            (fades * 0.4 / (lines - 1) as f64).min(0.025)
        } else {
            0.
        };
        let delay = line as f64 * step + if entering { fades * 0.3 } else { 0. };
        let duration = fades * if entering { 0.55 } else { 0.35 };
        let travel = Self::ease(duration, delay).progress(self.elapsed);
        let fade = Curve::named("easeOut", duration, delay).progress(self.elapsed);
        if entering {
            GlyphPose {
                y: 3. - 3. * travel,
                scale: 0.88 + (1. - 0.88) * travel,
                opacity: fade,
            }
        } else {
            GlyphPose {
                y: -2. * travel,
                scale: 1. + (0.82 - 1.) * travel,
                opacity: 1. - fade,
            }
        }
    }
}

#[derive(Default)]
pub(crate) struct TextMorphs {
    labels: Map<u32, String>,
    pending: Map<u32, (Option<Curve>, bool)>,
    active: Map<u32, TextMorph>,
}

impl TextMorphs {
    pub(crate) fn forget(&mut self, element: u32) {
        if !self.labels.is_empty() {
            self.labels.remove(&element);
        }
        if !self.pending.is_empty() {
            self.pending.remove(&element);
        }
        if !self.active.is_empty() {
            self.active.remove(&element);
        }
    }

    pub(crate) fn update(&mut self, element: u32, text: String, curve: Option<Curve>) {
        if let Some(previous) = self.labels.get(&element) {
            if *previous == text {
                return;
            }
            let empty = self.pending.get(&element).map_or(previous.is_empty(), |p| p.1);
            self.pending.insert(element, (curve, empty));
        }
        self.labels.insert(element, text);
    }

    pub(crate) fn tick(&mut self, stage: Stage) -> bool {
        let mut changed = !self.pending.is_empty();
        if stage.reduces_motion || !stage.time.is_finite() {
            changed |= !self.active.is_empty();
            self.pending.clear();
            self.active.clear();
            return changed;
        }
        for (element, (curve, from_empty)) in self.pending.drain() {
            self.active.insert(
                element,
                TextMorph {
                    from_empty,
                    start: stage.time,
                    elapsed: 0.,
                    curve,
                },
            );
        }
        self.active.retain(|_, sample| {
            let elapsed = stage.time - sample.start;
            changed |= elapsed != sample.elapsed;
            sample.elapsed = elapsed;
            elapsed >= 0. && elapsed < sample.end()
        });
        changed
    }
}

impl PageLayout {
    pub fn text_morphing(&self) -> bool {
        !self.text_morphs.active.is_empty()
    }

    pub fn text_morph(&self, element: u32) -> Option<TextMorph> {
        self.text_morphs.active.get(&element).copied()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn text_morph_without_source_glyphs_uses_the_content_fade() {
        let mut labels = TextMorphs::default();
        labels.update(7, String::new(), None);
        labels.tick(Stage::at(0.));
        labels.update(7, "label".into(), None);
        labels.tick(Stage::at(0.));
        assert_eq!(labels.active[&7].entry_opacity(), 0.);
        labels.tick(Stage::at(0.11));
        assert!((0.5..1.).contains(&labels.active[&7].entry_opacity()));
        labels.tick(Stage::at(0.22));
        assert!(labels.active.is_empty());
    }

    #[test]
    fn text_morph_ticks_only_until_settled() {
        let mut labels = TextMorphs::default();
        labels.update(3, "1".into(), None);
        assert!(!labels.tick(Stage::at(1.)));
        labels.update(3, "2".into(), None);
        assert!(labels.tick(Stage::at(1.)));
        assert_eq!(labels.active[&3].pose(false, 0, 1).opacity, 1.);
        assert!(!labels.tick(Stage::at(1.)));
        labels.update(3, "2".into(), None);
        assert!(labels.tick(Stage::at(1.08)));
        let sample = labels.active[&3];
        assert_eq!(sample.pose(true, 0, 1).opacity, 0.);
        assert!((0.0..1.).contains(&sample.pose(false, 0, 1).opacity));
        assert!(labels.tick(Stage::at(1.18)));
        assert_eq!(labels.active[&3].pose(false, 0, 1).opacity, 0.);
        assert!(labels.active[&3].pose(true, 0, 1).opacity > 0.);
        assert!(labels.tick(Stage::at(1.33)));
        assert!(labels.active.is_empty());
        assert!(!labels.tick(Stage::at(2.)));
    }

    #[test]
    fn text_morph_bands_keep_their_scale_and_stagger() {
        let sample = TextMorph {
            from_empty: false,
            start: 0.,
            elapsed: 0.12,
            curve: None,
        };
        assert_eq!(sample.band(false, 0, 2).scale, 1.);
        assert!(sample.band(false, 0, 2).opacity > 0.);
        assert!(sample.band(true, 0, 2).opacity > 0.);
        assert_eq!(sample.band(true, 1, 2).opacity, 0.);
    }

    #[test]
    fn text_morph_retarget_and_cancel() {
        let mut labels = TextMorphs::default();
        for (i, text) in ["a", "b", "c"].into_iter().enumerate() {
            labels.update(3, text.into(), Some(Curve::named("linear", 0.5, 0.)));
            labels.tick(Stage::at(i as f64 * 0.125));
        }
        assert_eq!(labels.active[&3].movement(), 0.);
        labels.tick(Stage::at(0.5));
        assert_eq!(labels.active[&3].movement(), 0.5);
        assert!(labels.tick(Stage {
            reduces_motion: true,
            ..Stage::at(0.5)
        }));
        assert!(labels.active.is_empty());
        labels.update(3, "d".into(), None);
        labels.forget(3);
        assert!(!labels.tick(Stage::at(1.)));
    }
}
