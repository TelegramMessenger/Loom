use super::*;
use cache::GUTTER;
use gpu::GpuTexture;

fn transform(p: &[u8]) -> Transform {
    let [a, b, c, d, x, y] = floats(p, 0);
    Transform::from_row(a, b, c, d, x, y)
}

fn map(bounds: Rect, m: Transform) -> Rect {
    tiny_skia::Rect::from_xywh(
        bounds.left().0,
        bounds.top().0,
        bounds.size.width.0,
        bounds.size.height.0,
    )
    .and_then(|r| r.transform(m))
    .map(|r| rect(r.left(), r.top(), r.width(), r.height()))
    .unwrap_or_default()
}

fn cover(bounds: Rect) -> Rect {
    if bounds.is_empty() {
        return Rect::default();
    }
    let x = bounds.left().0.floor();
    let y = bounds.top().0.floor();
    rect(
        x,
        y,
        bounds.right().0.ceil() - x,
        bounds.bottom().0.ceil() - y,
    )
}

fn extent(area: Rect) -> (u32, u32) {
    (area.size.width.0 as u32, area.size.height.0 as u32)
}

fn path_bounds(item: &Record) -> Rect {
    let p = item.p;
    let margin = if word(p, 16) == 1 {
        scalar(p, 24).abs() * scalar(p, 40).max(1.)
    } else {
        0.
    };
    let mut bounds = Rect::default();
    for cmd in item.path.as_ref().unwrap().as_chunks::<28>().0 {
        let n = match word(cmd, 0) {
            0 | 1 => 1,
            2 => 2,
            3 => 3,
            _ => 0,
        };
        for j in 0..n {
            let [x, y] = floats(cmd, 4 + 8 * j);
            bounds = bounds.join(&rect(x - 1., y - 1., 2., 2.));
        }
    }
    bounds.dilate(Px(margin))
}

fn measure(items: &[Record], range: Range<usize>, m: Transform) -> Rect {
    let mut total = Rect::default();
    let mut i = range.start;
    while i < range.end {
        let item = &items[i];
        let p = item.p;
        let children = i + 1..item.end;
        let area = match item.op {
            6 => map(path_bounds(item), m),
            9 => measure(items, children, m),
            11 => measure(items, children, m.pre_concat(transform(p))),
            66 => measure(items, i + 1..item.split, m).intersect(&measure(
                items,
                item.split + 1..item.end,
                m,
            )),
            _ => {
                let [x, y, w, h] = floats(p, if item.op == 5 { 16 } else { 0 });
                let mut r = rect(x, y, w, h);
                if item.op == 3 && word(p, 60) & 255 != 0 {
                    let [dx, dy, blur, spread] = floats(p, 44);
                    r = r.join(&(r + point(Px(dx), Px(dy))).dilate(Px(spread + 3. * blur.max(0.))));
                }
                map(r, m)
            }
        };
        total = total.join(&area);
        i = item.end + 1;
    }
    total
}

fn apply(m: Transform, x: f32, y: f32) -> [f32; 2] {
    [m.sx * x + m.kx * y + m.tx, m.ky * x + m.sy * y + m.ty]
}

#[derive(Clone, Default)]
struct Target {
    requested: (u32, u32),
    size: (u32, u32),
    texture: Option<GpuTexture>,
}

struct Pending {
    target: usize,
    layer: gpu::Layer,
}

fn bind_layers(
    renderer: &mut MetalRenderer,
    scene: &mut Scene,
    targets: &[Target],
    scratch: &mut Scene,
) -> Result<()> {
    for custom in &mut scene.customs {
        let Some(pending) = custom.data.downcast_ref::<Pending>() else {
            continue;
        };
        let target = &targets[pending.target];
        let texture = target.texture.as_ref().context("missing scratch target")?;
        let (w, h) = (target.size.0 as f32, target.size.1 as f32);
        let mut layer = pending.layer;
        let [x, y, right, bottom] = layer.uv;
        layer.uv = [x / w, y / h, right / w, bottom / h];
        let mask = (layer.mask_offset[0] != 0.).then_some(texture);
        layer.mask_offset[0] /= w;
        gpu::layer(renderer, scratch, custom.content_mask, layer, texture, mask)?;
        custom.data = scratch.customs.pop().context("missing scratch draw")?.data;
        scratch.clear();
    }
    Ok(())
}

fn render_target(
    renderer: &mut MetalRenderer,
    scene: &Scene,
    size: Size<DevicePixels>,
    spare: Option<GpuTexture>,
) -> Result<GpuTexture> {
    let previous = renderer.take_scene_texture();
    renderer.set_scene_texture(spare);
    let result = renderer.render_scene(scene, size);
    let texture = renderer.take_scene_texture();
    renderer.set_scene_texture(previous);
    result?;
    texture.context("missing offscreen target")
}

impl Painter<'_, '_> {
    /// Renders children into a private texture on the GPU. The command buffer
    /// is committed to the queue that later draws the frame, so the frame sees
    /// the finished texture without the CPU waiting for it.
    /// The children are clipped to the area inset by the gutter.
    fn raster(&mut self, range: Range<usize>, area: Rect, m: Transform) -> Result<GpuTexture> {
        let (w, h) = extent(area);
        let size = dimensions(w, h)?;
        let g = GUTTER as f32;
        let state = State {
            matrix: m.post_translate(-area.left().0, -area.top().0),
            clip: rect(g, g, w as f32 - 2. * g, h as f32 - 2. * g),
            alpha: 1.,
            rounded: None,
        };
        let mut scene = Scene::default();
        self.immediate += 1;
        let drawn = self.draw(&mut scene, state, range);
        self.immediate -= 1;
        drawn?;
        scene.finish();
        self.cache.rasters += 1;
        render_target(self.renderer, &scene, size, self.cache.take((w, h)))
    }

    fn isolate(&mut self, scene: &mut Scene, state: State, i: usize) -> Result<()> {
        let item = &self.items[i];
        let mut children = i + 1..item.end;
        let mut m = state.matrix;
        let mut projection = Transform::identity();
        if item.op == 11 {
            let scale = m.sx.hypot(m.ky).max(m.sy.hypot(m.kx));
            projection = m.pre_scale(1. / scale, 1. / scale);
            m = Transform::from_scale(scale, scale);
        }
        let Some(inverse) = projection.invert() else {
            return Ok(());
        };
        let mut bounds = measure(
            self.items,
            i + 1..if item.op == 66 { item.split } else { item.end },
            m,
        );
        if item.op == 66 {
            children.start = item.split + 1;
            bounds = bounds.intersect(&measure(self.items, children.clone(), m));
        }
        let source = cover(bounds.intersect(&map(state.clip, inverse)));
        let dest = cover(map(source, projection).intersect(&state.clip));
        if source.is_empty() || dest.is_empty() {
            return Ok(());
        }
        let size = extent(source);
        // The texture depends on the children, scale, subpixel offset and
        // source rectangle. Projection, opacity and clip corners are applied
        // when compositing, so rotating or fading a group reuses its texture.
        let key = if item.op == 11 {
            cache::source_key(&self.items[children.clone()], m.sx, source)
        } else {
            cache::key(
                &self.items[i..=item.end],
                &[
                    m.sx,
                    m.sy,
                    m.tx - source.left().0,
                    m.ty - source.top().0,
                    source.size.width.0,
                    source.size.height.0,
                ],
            )
        };
        let (sw, sh) = size;
        // Own textures carry a transparent border like scratch slots, so the
        // filtered edges of a rotated group match whichever one it uses.
        let padded = (sw + 2 * GUTTER, sh + 2 * GUTTER);
        let g = GUTTER as f32;
        let (l, t, r, b) = (
            source.left().0,
            source.top().0,
            source.right().0,
            source.bottom().0,
        );
        let mut layer = gpu::Layer {
            corners: [
                apply(projection, l, t),
                apply(projection, r, t),
                apply(projection, r, b),
                apply(projection, l, b),
            ],
            bounds: dest,
            uv: [
                g / padded.0 as f32,
                g / padded.1 as f32,
                (g + sw as f32) / padded.0 as f32,
                (g + sh as f32) / padded.1 as f32,
            ],
            mask_offset: [0., 0.],
            opacity: state.alpha,
            rounded: (item.op == 7).then(|| state.shape(item.p)),
        };
        let cached = self
            .cache
            .layer(&key)
            .map(|layer| (layer.content.clone(), layer.mask.clone()));
        let masked = item.op == 66;
        let wide = if masked { 2 * sw + 2 * GUTTER } else { sw };
        let slot = match cached {
            Some(_) => None,
            None if self.immediate > 0 || self.cache.layer_stable(&key) => None,
            // Children that change every frame share a scratch page.
            None => self.cache.slot(self.level, wide, sh)?,
        };
        let (content, mask) = if let Some(layer) = cached {
            layer
        } else if let Some((page, x, y)) = slot {
            self.cache.rasters += 1;
            let mut target = std::mem::take(&mut self.cache.pages[page].scene);
            let at = |x: u32| State {
                matrix: m.post_translate(x as f32 - source.left().0, y as f32 - source.top().0),
                clip: rect(x as f32, y as f32, sw as f32, sh as f32),
                alpha: 1.,
                rounded: None,
            };
            self.level += 1;
            let mut drawn = self.draw(&mut target, at(x), children);
            if masked && drawn.is_ok() {
                drawn = self.draw(&mut target, at(x + sw + 2 * GUTTER), i + 1..item.split);
            }
            self.level -= 1;
            self.cache.pages[page].scene = target;
            drawn?;
            layer.uv = [x as f32, y as f32, (x + sw) as f32, (y + sh) as f32];
            if masked {
                layer.mask_offset[0] = (sw + 2 * GUTTER) as f32;
            }
            scene.insert_primitive(gpui::PaintCustom {
                order: 0,
                bounds: dest,
                content_mask: state.mask(),
                reads_target: false,
                data: Rc::new(Pending {
                    target: self.cache.pages[page].target,
                    layer,
                }),
            });
            return Ok(());
        } else {
            let area = source.dilate(Px(g));
            let content = self.raster(children, area, m)?;
            let mask = if masked {
                Some(self.raster(i + 1..item.split, area, m)?)
            } else {
                None
            };
            if self.immediate > 0 {
                self.cache
                    .store_transient_layer(padded, content.clone(), mask.clone());
            } else {
                self.cache
                    .store_layer(key, padded, content.clone(), mask.clone());
            }
            (content, mask)
        };
        gpu::layer(self.renderer, scene, state.mask(), layer, &content, mask.as_ref())
    }

    pub(super) fn flush(&mut self, root: &mut Scene) -> Result<()> {
        if self.cache.pages.is_empty() {
            return Ok(());
        }
        let mut pages = std::mem::take(&mut self.cache.pages);
        let mut targets = vec![Target::default(); pages.len()];
        for page in &pages {
            let target = &mut targets[page.target];
            target.size.0 = target.size.0.max(page.used.0).max(256).next_power_of_two();
            target.size.1 = target.size.1.max(page.used.1).max(256).next_power_of_two();
        }
        for target in targets.iter_mut().filter(|target| target.size != (0, 0)) {
            target.requested = target.size;
            target.texture = self
                .cache
                .take_fitted_page(target.size)
                .or_else(|| self.cache.take(target.size));
        }
        let mut missing = false;
        for target in targets
            .iter_mut()
            .filter(|t| t.size != (0, 0) && t.texture.is_none())
        {
            let (w, h) = target.size;
            for size in [(2 * w, h), (w, 2 * h), (2 * w, 2 * h)] {
                if let Some(texture) = self.cache.take_fitted_page(size) {
                    target.size = size;
                    target.texture = Some(texture);
                    break;
                }
            }
            missing |= target.texture.is_none();
        }
        if missing {
            self.cache.discard_spare_pages();
        }
        pages.sort_by_key(|page| std::cmp::Reverse(page.level));
        let mut scratch = Scene::default();
        for page in &mut pages {
            bind_layers(self.renderer, &mut page.scene, &targets, &mut scratch)?;
            page.scene.finish();
            let target = &mut targets[page.target];
            let size = dimensions(target.size.0, target.size.1)?;
            target.texture = Some(render_target(
                self.renderer,
                &page.scene,
                size,
                target.texture.take(),
            )?);
        }
        bind_layers(self.renderer, root, &targets, &mut scratch)?;
        for target in targets {
            if let Some(texture) = target.texture {
                self.cache.give(target.size, texture, Some(target.requested));
            }
        }
        self.cache.pages = pages;
        Ok(())
    }

    pub(super) fn group(&mut self, scene: &mut Scene, mut state: State, i: usize) -> Result<()> {
        let item = &self.items[i];
        let children = i + 1..item.end;
        if children.is_empty() {
            return Ok(());
        }
        let single = &self.items[i + 1];
        let simple = children.len() == 1
            && match single.op {
                3 => word(single.p, 60) & 255 == 0,
                4 | 5 | 64 | 65 => true,
                _ => false,
            };
        match item.op {
            7 => {
                let (bounds, radii) = state.shape(item.p);
                state = state.with_content_mask(bounds);
                if radii != Radii::default() {
                    if simple
                        && state
                            .shape(&single.p[if single.op == 5 { 16 } else { 0 }..])
                            .0
                            == bounds
                    {
                        state.rounded = Some((bounds, radii));
                    } else {
                        return self.isolate(scene, state, i);
                    }
                }
            }
            9 => {
                let opacity = scalar(item.p, 0).clamp(0., 1.);
                state.alpha *= opacity;
                if opacity > 0. && opacity < 1. && !simple {
                    return self.isolate(scene, state, i);
                }
            }
            11 => {
                let m = state.matrix.pre_concat(transform(item.p));
                ensure!(m.is_finite(), "invalid matrix");
                if m.invert().is_none() {
                    return Ok(());
                }
                state.matrix = m;
                let nonuniform = (m.sx - m.sy).abs() > 1e-5 * m.sx.abs().max(m.sy.abs());
                if (m.kx != 0. || m.ky != 0. || m.sx <= 0. || m.sy <= 0. || nonuniform)
                    && !(children.len() == 1 && single.op == 6)
                {
                    return self.isolate(scene, state, i);
                }
            }
            66 => return self.isolate(scene, state, i),
            _ => bail!("unexpected group"),
        }
        self.draw(scene, state, children)
    }
}
