mod damage;
mod frame;
mod paint;

use anyhow::{Context, Result, bail, ensure};
use frame::{Resources, Texture};
use gpui::{DevicePixels, Scene, Size, size};
use gpui_renderer_metal::MetalRenderer;
use objc2_metal::MTLCommandBuffer;
use objc2_quartz_core::CAMetalLayer;
use safer_ffi::{layout::Opaque, prelude::*};
use std::{
    cell::RefCell,
    collections::HashMap,
    panic::AssertUnwindSafe,
    rc::Rc,
    sync::{
        Arc,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
};

fn dimensions(w: u32, h: u32) -> Result<Size<DevicePixels>> {
    ensure!(
        (1..=16384).contains(&w) && (1..=16384).contains(&h) && w * h <= 33_554_432,
        "invalid dimensions"
    );
    Ok(size(DevicePixels(w as i32), DevicePixels(h as i32)))
}

struct Surface {
    renderer: MetalRenderer,
    viewport: Size<DevicePixels>,
    scale: f32,
    resources: Resources,
    cache: paint::Cache,
    scene: Scene,
    last: Option<Vec<u8>>,
    last_damage: damage::Damage,
    needs_draw: bool,
    headless_frame: Option<Vec<u8>>,
}

impl Surface {
    fn new(mut renderer: MetalRenderer, w: u32, h: u32, scale: f32) -> Result<Self> {
        renderer.update_transparency(true);
        let mut surface = Self {
            renderer,
            viewport: Default::default(),
            scale,
            resources: Default::default(),
            cache: Default::default(),
            scene: Scene::default(),
            last: None,
            last_damage: damage::Damage::Full,
            needs_draw: true,
            headless_frame: None,
        };
        surface.resize(w, h, scale)?;
        Ok(surface)
    }

    fn resize(&mut self, w: u32, h: u32, scale: f32) -> Result<()> {
        ensure!(
            scale.is_finite() && scale > 0. && scale <= 64.,
            "invalid scale"
        );
        self.viewport = dimensions(w, h)?;
        self.scale = scale;
        self.renderer.update_drawable_size(self.viewport);
        self.last = None;
        self.last_damage = damage::Damage::Full;
        self.needs_draw = true;
        self.headless_frame = None;
        Ok(())
    }

    fn stage(&mut self, bytes: &[u8]) -> Result<()> {
        let mut pending = None;
        frame::parse(
            frame::body(bytes)?,
            &self.renderer,
            &self.resources,
            &mut pending,
        )?;
        // Cache keys name resources by handle and generation, so new or
        // released resources never alias cached work and need no reset.
        if let Some(resources) = pending {
            self.resources = resources;
            self.last = None;
            self.last_damage = damage::Damage::Full;
            self.needs_draw = true;
            self.headless_frame = None;
        }
        Ok(())
    }

    fn prepare(&mut self, bytes: &[u8]) -> Result<()> {
        let body = frame::body(bytes)?;
        if self.last.as_deref() == Some(body) {
            self.last_damage = damage::Damage::None;
            return Ok(());
        }
        #[cfg(has_effects)]
        self.cache.clear_gradient_damage();
        let computed_damage = match self.last.as_deref() {
            Some(prev) => damage::diff(
                prev,
                body,
                self.viewport.width.0,
                self.viewport.height.0,
                self.scale,
            ),
            None => damage::Damage::Full,
        };
        let mut pending = None;
        let items = frame::parse(body, &self.renderer, &self.resources, &mut pending)?;
        self.scene.clear();
        self.cache.begin(false);
        let mut last = self.last.take().unwrap_or_default();
        paint::paint(
            &mut self.renderer,
            &mut self.scene,
            &mut self.cache,
            self.viewport,
            self.scale,
            &items,
        )?;
        self.scene.finish();
        if let Some(resources) = pending {
            self.resources = resources;
            self.last_damage = damage::Damage::Full;
            self.needs_draw = true;
        } else {
            self.last_damage = computed_damage;
            #[cfg(has_effects)]
            {
                self.last_damage = damage::include_logical_rects(
                    self.last_damage,
                    self.cache.gradient_damage(),
                    self.viewport.width.0,
                    self.viewport.height.0,
                );
            }
            if self.last_damage != damage::Damage::None {
                self.needs_draw = true;
            }
            last.clear();
            last.extend_from_slice(body);
            self.last = Some(last);
        }
        Ok(())
    }

    fn draw_if_needed(&mut self) {
        if !self.needs_draw && self.last_damage == damage::Damage::None {
            self.renderer.observer = None;
            return;
        }
        let encoded = Arc::new(AtomicBool::new(false));
        let previous = self.renderer.observer.take();
        let encoded_flag = encoded.clone();
        self.renderer.observer = Some(Arc::new(move |event| {
            if matches!(event, gpui_renderer_metal::FrameEvent::Encoded { .. }) {
                encoded_flag.store(true, Ordering::Release);
            }
            if let Some(observer) = &previous {
                observer(event);
            }
        }));
        self.renderer
            .draw_damaged(&self.scene, self.present_damage());
        self.needs_draw = !encoded.load(Ordering::Acquire);
    }

    fn present_damage(&self) -> Option<gpui::Bounds<DevicePixels>> {
        match self.last_damage {
            damage::Damage::Rect(rect) => Some(rect),
            damage::Damage::None | damage::Damage::Full => None,
        }
    }

    fn read(&mut self, bytes: &[u8]) -> Result<Vec<u8>> {
        self.prepare(bytes)?;
        let body = frame::body(bytes)?;
        let mut kind = match self.headless_frame.as_deref() {
            Some(prev) if prev == body => damage::Damage::None,
            Some(prev) => damage::diff(
                prev,
                body,
                self.viewport.width.0,
                self.viewport.height.0,
                self.scale,
            ),
            None => damage::Damage::Full,
        };
        #[cfg(has_effects)]
        {
            kind = damage::include_logical_rects(
                kind,
                self.cache.gradient_damage(),
                self.viewport.width.0,
                self.viewport.height.0,
            );
        }
        if kind == damage::Damage::None {
            return Ok(self.renderer.read_headless_image()?.into_bytes());
        }
        let damage = match kind {
            damage::Damage::Rect(rect) => Some(rect),
            damage::Damage::None | damage::Damage::Full => None,
        };
        let command_buffer =
            self.renderer
                .render_scene_damaged(&self.scene, self.viewport, damage)?;
        command_buffer.waitUntilCompleted();
        let pixels = self.renderer.read_headless_image()?.into_bytes();
        self.headless_frame = Some(body.to_vec());
        Ok(pixels)
    }
}

thread_local! {
    static SURFACES: RefCell<HashMap<u64, Surface>> = RefCell::new(HashMap::new());
}

fn guard<T: Default>(f: impl FnOnce() -> Result<T>) -> T {
    match std::panic::catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(value)) => value,
        Ok(Err(err)) => {
            eprintln!("Loom GPUI v2: {err:#}");
            T::default()
        }
        Err(_) => T::default(),
    }
}

#[ffi_export]
pub fn loom_gpui_v2_attach(layer: &Opaque<CAMetalLayer>, w: u32, h: u32, scale: f32) -> u64 {
    static NEXT: AtomicU64 = AtomicU64::new(1);
    guard(|| {
        let renderer = MetalRenderer::from_layer(Default::default(), layer, true)?;
        let surface = Surface::new(renderer, w, h, scale)?;
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        SURFACES.with_borrow_mut(|surfaces| surfaces.insert(id, surface));
        Ok(id)
    })
}

fn with_surface(id: u64, f: impl FnOnce(&mut Surface) -> Result<()>) -> bool {
    guard(|| {
        SURFACES.with_borrow_mut(|surfaces| {
            f(surfaces.get_mut(&id).context("unknown surface")?)?;
            Ok(true)
        })
    })
}

#[ffi_export]
pub fn loom_gpui_v2_resize(id: u64, w: u32, h: u32, scale: f32) -> bool {
    with_surface(id, |surface| surface.resize(w, h, scale))
}

#[ffi_export]
pub fn loom_gpui_v2_destroy(id: u64) {
    guard(|| {
        SURFACES.with_borrow_mut(|surfaces| surfaces.remove(&id));
        Ok(())
    })
}

#[ffi_export]
pub fn loom_gpui_v2_stage(id: u64, frame: c_slice::Ref<'_, u8>) -> bool {
    with_surface(id, |surface| surface.stage(&frame))
}

#[ffi_export]
pub fn loom_gpui_v2(id: u64, frame: c_slice::Ref<'_, u8>) -> bool {
    with_surface(id, |surface| {
        surface.prepare(&frame)?;
        surface.draw_if_needed();
        Ok(())
    })
}

fn headless(w: u32, h: u32, scale: f32, frame: &[u8]) -> Result<Vec<u8>> {
    Surface::new(
        MetalRenderer::new_headless(Default::default())?,
        w,
        h,
        scale,
    )?
    .read(frame)
}

#[ffi_export]
pub fn loom_gpui_v2_render(
    w: u32,
    h: u32,
    scale: f32,
    frame: c_slice::Ref<'_, u8>,
    mut output: c_slice::Mut<'_, u8>,
) -> bool {
    guard(|| {
        dimensions(w, h)?;
        ensure!(
            output.len() == (w * h * 4) as usize,
            "invalid output buffer"
        );
        let data = headless(w, h, scale, &frame)?;
        for (src, dst) in data
            .as_chunks::<4>()
            .0
            .iter()
            .zip(output.as_chunks_mut::<4>().0)
        {
            let a = src[3] as u16;
            for c in 0..3 {
                dst[c] = ((src[c] as u16 * a + 127) / 255) as u8;
            }
            dst[3] = src[3];
        }
        Ok(true)
    })
}

#[cfg(test)]
pub(crate) fn render_png(
    width: u32,
    height: u32,
    scale: f32,
    frame: &[u8],
    path: &std::path::Path,
) -> bool {
    guard(|| {
        let mut pixels = headless(width, height, scale, frame)?;
        for p in pixels.as_chunks_mut::<4>().0 {
            p.swap(0, 2);
        }
        let mut encoder = png::Encoder::new(std::fs::File::create(path)?, width, height);
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        let mut writer = encoder.write_header()?;
        writer.write_image_data(&pixels)?;
        writer.finish()?;
        Ok(true)
    })
}

#[cfg(test)]
mod tests;
#[cfg(any(test, feature = "demo"))]
mod demo;

#[cfg(feature = "demo")]
mod live {
    use super::*;
    use std::sync::{Arc, Mutex};

    static EVENTS: Mutex<Vec<f64>> = Mutex::new(Vec::new());

    /// Draws a demo frame through the same path as `loom_gpui_v2` and returns
    /// the milliseconds spent preparing and encoding it.
    #[ffi_export]
    pub fn loom_gpui_v2_demo(id: u64, seconds: f64, width: f32, height: f32, scene: i32) -> f64 {
        let frame = if scene < 0 {
            demo::grid(seconds as f32, width, height)
        } else {
            demo::single(scene as usize, seconds as f32, width, height)
        };
        thread_local! {
            static READY: RefCell<std::collections::HashSet<u64>> = Default::default();
        }
        let start = std::time::Instant::now();
        let ok = with_surface(id, |surface| {
            if READY.with_borrow_mut(|ready| ready.insert(id)) {
                surface.stage(&demo::setup())?;
            }
            surface.renderer.observer = Some(Arc::new(|event| {
                use gpui_renderer_metal::FrameEvent;
                let record = match event {
                    FrameEvent::Encoded { waited, encoded } => [0., waited, encoded],
                    FrameEvent::Completed { started, ended } => [1., ended - started, 0.],
                    FrameEvent::Presented(at) => [2., at, 0.],
                };
                EVENTS.lock().unwrap().extend(record);
            }));
            surface.prepare(&frame)?;
            surface
                .renderer
                .draw_damaged(&surface.scene, surface.present_damage());
            Ok(())
        });
        if ok {
            start.elapsed().as_secs_f64() * 1000.
        } else {
            -1.
        }
    }

    #[ffi_export]
    pub fn loom_gpui_v2_demo_events(mut out: c_slice::Mut<'_, f64>) -> u32 {
        let mut events = EVENTS.lock().unwrap();
        let n = (out.len() / 3 * 3).min(events.len());
        out[..n].copy_from_slice(&events[..n]);
        events.drain(..n);
        n as u32
    }
}
