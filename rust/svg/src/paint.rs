use crate::build::Builder;
use crate::style::Paint as SvgPaint;
use crate::vector::Paint;
use crate::{Error, text};

impl Builder<'_> {
    pub fn resolve(&mut self, paint: &SvgPaint, current: Option<u32>) -> Result<Paint, Error> {
        Ok(match paint {
            SvgPaint::None => Paint::None,
            SvgPaint::Color(color) => Paint::Color(*color),
            SvgPaint::Current => current.map_or(Paint::Current, Paint::Color),
            SvgPaint::Context(value) => *value,
            SvgPaint::Url(id, fallback) => {
                if let Some(&target) = self.ids.get(id.as_ref()) {
                    let name = self.tree[target].name.as_ref();
                    let pattern = name == "pattern";
                    if name == "linearGradient" || name == "radialGradient" {
                        let drawn = self.gradient(target)?;
                        if !drawn.is_none() {
                            return Ok(drawn);
                        }
                    }
                    if pattern {
                        self.warn(if self.expands_paints {
                            "patterns on strokes are not supported and are ignored"
                        } else {
                            "patterns need more than the limits allow and are ignored"
                        });
                    }
                }
                match fallback {
                    Paint::Current => current.map_or(Paint::Current, Paint::Color),
                    other => *other,
                }
            }
        })
    }

    pub fn is_box_gradient(&self, paint: Paint) -> bool {
        matches!(paint, Paint::Gradient(index) if !self.c.gradients[index as usize].user_space)
    }

    pub fn is_flat(&self, start: usize) -> bool {
        let points = &self.c.points;
        [start, start + 1].iter().any(|&first| {
            (first..points.len())
                .step_by(2)
                .all(|i| points[i] == points[first])
        })
    }

    pub fn without_box(&self, drawn: Paint, paint: &SvgPaint, current: Option<u32>) -> Paint {
        if !self.is_box_gradient(drawn) {
            return drawn;
        }
        match paint {
            SvgPaint::Url(_, fallback) if !fallback.is_none() => match fallback {
                Paint::Current => current.map_or(Paint::Current, Paint::Color),
                other => *other,
            },
            _ => drawn,
        }
    }

    pub fn chain(&self, e: usize) -> Vec<usize> {
        let mut out = vec![e];
        let mut current = e;
        let pattern = self.tree[e].name == "pattern";
        while out.len() < 8 {
            let attrs = &self.tree[current].attrs;
            let Some(href) = attrs
                .get(crate::attributes::Name::Href)
                .or_else(|| attrs.get(crate::attributes::Name::XlinkHref))
            else {
                break;
            };
            if !text::starts_with(href, "#") {
                break;
            }
            let Some(&next) = self.ids.get(text::drop_first(href, 1)) else {
                break;
            };
            let name = self.tree[next].name.as_ref();
            let fits = if pattern {
                name == "pattern"
            } else {
                text::ends_with(name, "Gradient")
            };
            if out.contains(&next) || !fits {
                break;
            }
            out.push(next);
            current = next;
        }
        out
    }
}
