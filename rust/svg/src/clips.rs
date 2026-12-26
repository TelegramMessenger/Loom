use crate::attributes::Name;
use crate::build::Builder;
use crate::geometry::Transform;
use crate::shapes::is_shape;
use crate::style::{Style, keyword};
use crate::vector::{Clip, Node, Paint};
use crate::{Error, error, text};

fn is_url(raw: &str) -> bool {
    text::lowercased(raw).contains("url(")
}

impl<'a> Builder<'a> {
    pub fn reference(&mut self, raw: Option<&str>, kind: &str) -> Option<usize> {
        let raw = text::trimmed(raw?);
        if !text::starts_with(&text::lowercased(raw), "url(") {
            return None;
        }
        let close = text::find_char(raw, ')')?;
        let mut reference = text::trimmed(raw.get(text::offset(raw, 4)..close).unwrap_or(""));
        if text::starts_with(reference, "\"") || text::starts_with(reference, "'") {
            reference = text::drop_ends(reference);
        }
        if !text::starts_with(reference, "#") {
            self.warn("external references are ignored");
            return None;
        }
        let found = self
            .ids
            .get(text::drop_first(reference, 1))
            .copied()
            .filter(|&target| self.tree[target].name == kind);
        if found.is_none() && kind == "marker" {
            self.warn("missing marker reference");
        }
        found
    }

    pub fn clip_reference(&mut self, raw: Option<&str>) -> Result<i32, Error> {
        if let Some(shape) = raw.map(keyword)
            && !text::starts_with(&shape, "url(")
            && (text::contains_char(&shape, '(') || text::ends_with(&shape, "-box"))
        {
            self.warn(format!(
                "clip-path takes only url(#id); {} is ignored",
                text::prefix(&shape, 32)
            ));
        }
        let Some(target) = self.reference(raw, "clipPath") else {
            return Ok(-1);
        };
        let user_space =
            self.tree[target].attrs.get(Name::ClipPathUnits) != Some("objectBoundingBox");
        let key = self.paint_key(target, user_space);
        if let Some(&index) = self.clip_index.get(&key) {
            return Ok(index);
        }
        if self.expanding.contains(&target) {
            self.warn("a clip-path cycle is ignored");
            return Ok(-1);
        }
        self.expanding.insert(target);
        let siblings = std::mem::take(&mut self.inner_clips);
        let index = self.new_clip(target, user_space);
        self.expanding.remove(&target);
        self.inner_clips = siblings;
        let (index, around) = index?;
        self.clip_index.insert(key, index);
        self.outer_clips.insert(index, around);
        Ok(index)
    }

    fn new_clip(&mut self, target: usize, user_space: bool) -> Result<(i32, Vec<i32>), Error> {
        let attrs = self.tree[target].attrs.clone();
        let own = self.transform(&attrs);
        let p = self.props(target);
        let mut around = self.clips(p.get(Name::ClipPath), own, true)?;
        let mut k = Clip {
            user_space,
            ..Clip::default()
        };
        k.transform = self.add_transform(own);
        k.start = self.c.clip_nodes.len() as i32;
        let base = self.inherited_style(target);
        let outer = self.viewport;
        if !user_space {
            self.viewport = (1.0, 1.0);
        }
        let children = self.tree[target].children.clone();
        let result = self
            .clip_shapes(&children, &base, Transform::IDENTITY, 0)
            .and_then(|()| {
                k.end = self.c.clip_nodes.len() as i32;
                if k.end - k.start == 1 {
                    let inner = std::mem::take(&mut self.inner_clips);
                    for (reference, transform) in &inner {
                        around.extend(self.clips(
                            Some(reference),
                            transform.then(own),
                            user_space,
                        )?);
                    }
                } else if !self.inner_clips.is_empty() {
                    self.warn("clip-path on one of several shapes in a clipPath is ignored");
                }
                self.add_clip(k)
            });
        self.viewport = outer;
        Ok((result?, around))
    }

    pub fn add_clip(&mut self, clip: Clip) -> Result<i32, Error> {
        if self.c.clips.len() >= self.limits.max_clips {
            return error(format!("more than {} clip paths", self.limits.max_clips));
        }
        self.c.clips.push(clip);
        Ok(self.c.clips.len() as i32 - 1)
    }

    fn clips(
        &mut self,
        reference: Option<&str>,
        moved: Transform,
        user_space: bool,
    ) -> Result<Vec<i32>, Error> {
        let index = self.clip_reference(reference)?;
        if index < 0 {
            return Ok(Vec::new());
        }
        let mut list = self.outer_clips.get(&index).cloned().unwrap_or_default();
        list.push(index);
        for slot in &mut list {
            let mut clip = self.c.clips[*slot as usize];
            if clip.user_space && (!moved.is_identity() || !user_space) {
                clip.user_space = user_space;
                clip.transform = self.add_transform(self.c.transform(clip.transform).then(moved));
                *slot = self.add_clip(clip)?;
            }
        }
        Ok(list)
    }

    fn clip_shapes(
        &mut self,
        list: &[usize],
        style: &Style,
        pending: Transform,
        depth: usize,
    ) -> Result<(), Error> {
        if depth >= 8 {
            return Ok(());
        }
        let saved = self.font_size;
        let result = list
            .iter()
            .try_for_each(|&e| self.clip_shape(e, style, pending, depth));
        self.font_size = saved;
        result
    }

    fn clip_shape(
        &mut self,
        e: usize,
        style: &Style,
        pending: Transform,
        depth: usize,
    ) -> Result<(), Error> {
        self.spend_visit(1)?;
        if !self.tree[e].is_for_english() {
            return Ok(());
        }
        let p = self.props(e);
        if self.reference(p.get(Name::Mask), "mask").is_some() {
            self.warn("a mask inside a clipPath is ignored");
        }
        if p.get(Name::Display)
            .is_some_and(|v| text::trimmed(v).eq_ignore_ascii_case("none"))
        {
            return Ok(());
        }
        let s = self.inherit(style, &p, false);
        self.font_size = s.font_size;
        let t = self.transform(&p).then(pending);
        let name = self.tree[e].name.clone();
        match name.as_ref() {
            name if is_shape(name) => {
                if !s.visible {
                    return Ok(());
                }
                let (verb_start, point_start) = (self.c.verbs.len(), self.c.points.len());
                self.shape(e, &p, false);
                if self.c.verbs.len() <= verb_start {
                    return Ok(());
                }
                self.spend()?;
                let n = Node {
                    end: self.c.clip_nodes.len() as i32 + 1,
                    transform: self.add_transform(t),
                    verb_start: verb_start as i32,
                    verb_count: (self.c.verbs.len() - verb_start) as i32,
                    point_start: point_start as i32,
                    even_odd: s.clip_even_odd,
                    stroke: Paint::None,
                    ..Node::default()
                };
                self.c.clip_nodes.push(n);
                if let Some(reference) = p.get(Name::ClipPath).filter(|r| is_url(r)) {
                    self.inner_clips.push((reference.to_string(), t));
                }
            }
            "use" => {
                let attrs = self.tree[e].attrs.clone();
                let Some(href) = attrs
                    .get(Name::Href)
                    .or_else(|| attrs.get(Name::XlinkHref))
                    .filter(|h| text::starts_with(h, "#"))
                else {
                    return Ok(());
                };
                let Some(&target) = self.ids.get(text::drop_first(href, 1)) else {
                    return Ok(());
                };
                if self.expanding.contains(&target) {
                    self.warn("a <use> cycle is ignored");
                    return Ok(());
                }
                if self.use_depth >= self.limits.max_use_depth {
                    return error(format!(
                        "<use> nested deeper than {}",
                        self.limits.max_use_depth
                    ));
                }
                self.expanding.insert(target);
                self.use_depth += 1;
                let placed = self.use_placement(&p).then(t);
                if let Some(reference) = p.get(Name::ClipPath).filter(|r| is_url(r)) {
                    self.inner_clips.push((reference.to_string(), placed));
                }
                let result = self.clip_shapes(&[target], &s, placed, depth + 1);
                self.expanding.remove(&target);
                self.use_depth -= 1;
                result?;
            }
            "g" => {
                self.warn("a <g> in a clipPath is drawn here, but browsers leave it out");
                let children = self.tree[e].children.clone();
                self.clip_shapes(&children, &s, t, depth + 1)?;
            }
            "text" => self.warn("text is not supported; convert it to paths"),
            _ => {}
        }
        Ok(())
    }
}
