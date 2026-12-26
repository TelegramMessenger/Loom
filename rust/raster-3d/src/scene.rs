mod workers;

use crate::{gloss, grass, lane, panel, shading, shadow};
use std::{fmt, num::NonZeroUsize, ops::Range, thread};

pub type Matrix = [[f32; 4]; 4];

pub const IDENTITY: Matrix = [
    [1.0, 0.0, 0.0, 0.0],
    [0.0, 1.0, 0.0, 0.0],
    [0.0, 0.0, 1.0, 0.0],
    [0.0, 0.0, 0.0, 1.0],
];
pub const MAX_SIDE: usize = 16_384;
pub const MAX_WORKERS: usize = 6;
pub use lane::BAND_HEIGHT;
const PIXELS_PER_WORKER: usize = 32_768;
const GUARD_BAND: f32 = 8.0;
const NEAR: u8 = lane::NEAR;
const WIDE: u8 = lane::WIDE;
const OUTSIDE: u8 = lane::OUTSIDE;
const INVALID: u8 = lane::INVALID;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RenderError {
    InvalidDimensions,
    InvalidIndices,
    InvalidBands,
    FrameNotStarted,
    AllocationFailed,
    WorkerFailed,
}

impl fmt::Display for RenderError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(match self {
            Self::InvalidDimensions => "недопустимый размер кадра",
            Self::InvalidIndices => "недопустимые индексы вершин",
            Self::InvalidBands => "недопустимый диапазон полос",
            Self::FrameNotStarted => "кадр не начат",
            Self::AllocationFailed => "не удалось выделить память для кадра",
            Self::WorkerFailed => "рабочий поток растеризации завершился с ошибкой",
        })
    }
}

impl std::error::Error for RenderError {}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Face {
    #[default]
    Both,
    Front,
    Back,
}

#[derive(Clone, Copy, Debug)]
pub struct Surface {
    pub culls: bool,
    pub flips_back: bool,
    pub face: Face,
    pub material: usize,
}

impl Default for Surface {
    fn default() -> Self {
        Self {
            culls: true,
            flips_back: false,
            face: Face::Both,
            material: 0,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct View {
    pub view_projection: Matrix,
    pub background: u32,
    pub right: [f32; 3],
    pub up: [f32; 3],
    pub triangle_budget: usize,
    pub vignette: f32,
}

impl Default for View {
    fn default() -> Self {
        Self {
            view_projection: IDENTITY,
            background: 0,
            right: [1.0, 0.0, 0.0],
            up: [0.0, 1.0, 0.0],
            triangle_budget: usize::MAX,
            vignette: 0.0,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct MeshVertex {
    pub position: [f32; 3],
    pub normal: u32,
    pub color: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct Vertex {
    pub clip: [f32; 4],
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub color: [f32; 4],
    pub uv: [f32; 2],
}

#[derive(Clone, Copy, Debug)]
pub struct Mesh<'a> {
    pub vertices: &'a [MeshVertex],
    pub indices: &'a [u32],
}

#[derive(Clone, Copy, Debug)]
pub struct Instance<'a> {
    pub mesh: Mesh<'a>,
    pub transform: Matrix,
    pub color: u32,
    pub surface: Surface,
}

#[derive(Clone, Copy, Debug)]
pub struct ModelVertex {
    pub position: [f32; 3],
    pub normal: [f32; 3],
    pub uv: [f32; 2],
    pub joints: [u16; 4],
    pub weights: [f32; 4],
    pub card_offset: u32,
    pub inverted_color: u32,
}

#[derive(Clone, Copy, Debug)]
pub struct ModelInstance<'a> {
    pub vertices: &'a [ModelVertex],
    pub indices: &'a [u32],
    pub bones: &'a [Matrix],
    pub transform: Matrix,
    pub surface: Surface,
    pub color: u32,
    pub reads_alpha: bool,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Scene<'a> {
    pub instances: &'a [Instance<'a>],
}

#[derive(Clone, Copy, Debug)]
pub struct Fragment {
    pub pixel: [usize; 2],
    pub material: usize,
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub color: [f32; 4],
    pub uv: [f32; 2],
    pub turned: bool,
}

pub struct PanelLayer<'a> {
    pub triangle: &'a panel::PanelTriangle,
    pub paint: &'a panel::Paint<'a>,
}

pub struct GrassLayer<'a> {
    pub card: &'a grass::ProjectedCard,
    pub glyph: grass::Glyph<'a>,
}

pub struct Layers<'a> {
    pub panels: &'a [PanelLayer<'a>],
    pub grass: &'a [GrassLayer<'a>],
    pub eye: [f32; 3],
}

#[derive(Default)]
struct BandLayers {
    grass: Vec<usize>,
    panels: Vec<usize>,
}

struct PreparedLayers<'a> {
    layers: &'a Layers<'a>,
    bands: Vec<BandLayers>,
}

impl<'a> PreparedLayers<'a> {
    fn new(layers: &'a Layers<'a>, height: usize) -> Self {
        let mut bands: Vec<_> = (0..height.div_ceil(BAND_HEIGHT))
            .map(|_| BandLayers::default())
            .collect();
        for (index, layer) in layers.grass.iter().enumerate() {
            let start = layer.card.y.start.min(height);
            let end = layer.card.y.end.min(height);
            if start < end {
                for band in &mut bands[start / BAND_HEIGHT..end.div_ceil(BAND_HEIGHT)] {
                    band.grass.push(index);
                }
            }
        }
        for (index, layer) in layers.panels.iter().enumerate() {
            let [start, end] = layer.triangle.y;
            let start = (start.max(0) as usize).min(height);
            let end = (end.saturating_add(1).max(0) as usize).min(height);
            if start < end {
                for band in &mut bands[start / BAND_HEIGHT..end.div_ceil(BAND_HEIGHT)] {
                    band.panels.push(index);
                }
            }
        }
        Self { layers, bands }
    }
}

#[derive(Debug, Default, PartialEq)]
pub struct Image {
    width: usize,
    height: usize,
    rgba: Vec<u8>,
    depth: Vec<f32>,
}

impl Image {
    pub fn width(&self) -> usize {
        self.width
    }

    pub fn height(&self) -> usize {
        self.height
    }

    pub fn rgba(&self) -> &[u8] {
        &self.rgba
    }

    pub fn depth(&self) -> &[f32] {
        &self.depth
    }
}

#[derive(Default)]
struct BandBuffers {
    sample_depth: Vec<[f32; 4]>,
    owners: Vec<[u32; 4]>,
    composition: Vec<panel::Pixel>,
}

#[derive(Default)]
pub struct SceneRaster {
    buffers: Vec<BandBuffers>,
    pool: Option<workers::Pool>,
    view: View,
    image: Image,
    submitted: usize,
    geometry: Geometry,
}

#[derive(Default)]
struct Geometry {
    width: usize,
    height: usize,
    clear: [u8; 4],
    vignette: f32,
    vertices: Vec<lane::Vertex>,
    triangles: Vec<Triangle>,
    bands: Vec<Vec<u32>>,
    flat_colors: Vec<u32>,
}

impl Geometry {
    fn frame(&self) -> Frame<'_> {
        Frame {
            width: self.width,
            height: self.height,
            vertices: &self.vertices,
            triangles: &self.triangles,
            bands: &self.bands,
            clear: self.clear,
            flat_colors: (!self.flat_colors.is_empty()).then_some(self.flat_colors.as_slice()),
            layers: None,
            mask: None,
            linear: false,
            vignette: self.vignette,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Coverage {
    pub material: usize,
    pub world: [f32; 3],
    pub uv: [f32; 2],
    pub alpha: f32,
}

type Shade<'a> = &'a (dyn Fn(Fragment) -> [u8; 4] + Sync);

type Mask<'a> = &'a (dyn Fn(Coverage) -> bool + Sync);

#[derive(Default)]
struct Passes<'a> {
    shade: Option<Shade<'a>>,
    mask: Option<Mask<'a>>,
    layers: Option<&'a Layers<'a>>,
    linear: bool,
}

impl SceneRaster {
    pub fn begin(&mut self, view: View, width: usize, height: usize) -> Result<(), RenderError> {
        if !(1..=MAX_SIDE).contains(&width) || !(1..=MAX_SIDE).contains(&height) {
            return Err(RenderError::InvalidDimensions);
        }

        let bands = height.div_ceil(BAND_HEIGHT);
        self.geometry.bands.resize_with(bands, Vec::new);
        for band in &mut self.geometry.bands {
            band.clear();
        }
        self.view = view;
        self.geometry.width = width;
        self.geometry.height = height;
        self.submitted = 0;
        self.geometry.vertices.clear();
        self.geometry.triangles.clear();
        Ok(())
    }

    pub fn add(&mut self, instance: Instance<'_>) -> Result<bool, RenderError> {
        let Instance {
            mesh,
            transform,
            color,
            surface,
        } = instance;
        if !self.check_submission(mesh.vertices.len(), mesh.indices)? {
            return Ok(false);
        }
        let whole = transform.map(|column| mul(self.view.view_projection, column));
        let normal_matrix = normal_columns(transform);
        let tint = unpack_color(color);
        let mut last_normal = None;
        let mut last_color = None;
        let mut normal = [0.0; 3];
        let mut color = [0.0; 4];
        let origin = self.geometry.vertices.len();
        let half = self.half();
        self.geometry
            .vertices
            .try_reserve(mesh.vertices.len())
            .map_err(|_| RenderError::AllocationFailed)?;
        for vertex in mesh.vertices {
            if last_normal != Some(vertex.normal) {
                last_normal = Some(vertex.normal);
                let packed: [f32; 3] = std::array::from_fn(|axis| {
                    f32::from((vertex.normal >> (axis * 8)) as i8) / 127.0
                });
                normal = turn_normal(normal_matrix, packed);
            }
            if last_color != Some(vertex.color) {
                last_color = Some(vertex.color);
                color = unpack_color(vertex.color);
                for channel in 0..3 {
                    color[channel] *= tint[channel];
                }
            }
            let [x, y, z] = vertex.position;
            let [wx, wy, wz, _] = mul(transform, [x, y, z, 1.0]);
            self.geometry.vertices.push(project_vertex(
                Vertex {
                    clip: mul(whole, [x, y, z, 1.0]),
                    world: [wx, wy, wz],
                    normal,
                    color,
                    uv: [0.0; 2],
                },
                half,
            ));
        }
        self.submit_indices(origin, mesh.indices, surface);
        Ok(true)
    }

    pub fn add_with_shadow(
        &mut self,
        instance: Instance<'_>,
        map: &mut shadow::ShadowMap,
    ) -> Result<bool, RenderError> {
        let origin = self.geometry.vertices.len();
        let added = self.add(instance)?;
        if added {
            for triangle in instance.mesh.indices.as_chunks::<3>().0 {
                let points = triangle.map(|id| self.geometry.vertices[origin + id as usize].world);
                if points.iter().flatten().all(|value| value.is_finite()) {
                    map.cast(points, instance.surface.culls, None, None);
                }
            }
        }
        Ok(added)
    }

    pub fn add_model(&mut self, model: ModelInstance<'_>) -> Result<bool, RenderError> {
        if !self.check_submission(model.vertices.len(), model.indices)? {
            return Ok(false);
        }
        let origin = self.geometry.vertices.len();
        self.geometry
            .vertices
            .try_reserve(model.vertices.len())
            .map_err(|_| RenderError::AllocationFailed)?;
        let normals = normal_columns(model.transform);
        let [x, y, z, _] = model.transform[0];
        let card_scale = (x * x + y * y + z * z).sqrt() / 1024.0;
        let mut tint = unpack_color(model.color);
        if !model.reads_alpha {
            tint[3] = 1.0;
        }
        let view = self.view;
        let half = self.half();
        self.geometry
            .vertices
            .extend(model.vertices.iter().map(|vertex| {
                let (position, normal) = vertex.pose(model.bones);
                let [x, y, z, _] = mul(
                    model.transform,
                    [position[0], position[1], position[2], 1.0],
                );
                let mut world = [x, y, z];
                if vertex.card_offset != 0 {
                    let horizontal = f32::from(vertex.card_offset as i16) * card_scale;
                    let vertical = f32::from((vertex.card_offset >> 16) as i16) * card_scale;
                    for (axis, component) in world.iter_mut().enumerate() {
                        *component += view.right[axis] * horizontal + view.up[axis] * vertical;
                    }
                }
                let mut color = tint;
                if vertex.inverted_color != 0 {
                    let own = unpack_color(!vertex.inverted_color);
                    for channel in 0..if model.reads_alpha { 4 } else { 3 } {
                        color[channel] *= own[channel];
                    }
                }
                project_vertex(
                    Vertex {
                        clip: mul(view.view_projection, [world[0], world[1], world[2], 1.0]),
                        world,
                        normal: turn_normal(normals, normal),
                        color,
                        uv: [vertex.uv[0], 1.0 - vertex.uv[1]],
                    },
                    half,
                )
            }));
        self.submit_indices(origin, model.indices, model.surface);
        Ok(true)
    }

    pub fn add_projected(
        &mut self,
        vertices: &[Vertex],
        indices: &[u32],
        surface: Surface,
    ) -> Result<bool, RenderError> {
        if !self.check_submission(vertices.len(), indices)? {
            return Ok(false);
        }
        let origin = self.geometry.vertices.len();
        let half = self.half();
        self.geometry
            .vertices
            .try_reserve(vertices.len())
            .map_err(|_| RenderError::AllocationFailed)?;
        self.geometry
            .vertices
            .extend(vertices.iter().map(|&vertex| project_vertex(vertex, half)));
        self.submit_indices(origin, indices, surface);
        Ok(true)
    }

    pub fn draw(
        &mut self,
        scene: &Scene<'_>,
        view: View,
        width: usize,
        height: usize,
        workers: Option<NonZeroUsize>,
    ) -> Result<&Image, RenderError> {
        self.begin(view, width, height)?;
        for &instance in scene.instances {
            self.add(instance)?;
        }
        self.finish(workers)
    }

    pub fn finish(&mut self, workers: Option<NonZeroUsize>) -> Result<&Image, RenderError> {
        self.render_bands(0..self.geometry.bands.len(), workers, Passes::default())
    }

    pub fn finish_lit(
        &mut self,
        workers: Option<NonZeroUsize>,
        light: &shading::Light<'_>,
        surfaces: &[shading::Surface],
        textures: &[shading::Texture<'_>],
    ) -> Result<&Image, RenderError> {
        let unlit = shading::Surface::new(shading::Surface::UNLIT, 128, 0, false);
        self.finish_bands(0..self.geometry.bands.len(), workers, |fragment| {
            let surface = surfaces.get(fragment.material).unwrap_or(&unlit);
            let mut base = fragment.color;
            if let Ok(texture) = usize::try_from(surface.texture)
                && let Some(texture) = textures.get(texture)
            {
                let texel = texture.sample(fragment.uv, shading::Wrap::default());
                for channel in 0..3 {
                    base[channel] *= texel[channel];
                }
            }
            let [x, y, z] = fragment.world;
            let world = [x, y, z, 0.0];
            let [nx, ny, nz] = fragment.normal;
            let normal = if fragment.turned {
                [-nx, -ny, -nz, 0.0]
            } else {
                [nx, ny, nz, 0.0]
            };
            let color = light.color(surface, base, base[3], world, normal);
            lane::bytes(light.fogged(color, world))
        })
    }

    pub fn band_count(&self) -> usize {
        self.geometry.bands.len()
    }

    pub fn finish_bands(
        &mut self,
        bands: Range<usize>,
        workers: Option<NonZeroUsize>,
        shade: impl Fn(Fragment) -> [u8; 4] + Sync,
    ) -> Result<&Image, RenderError> {
        self.render_bands(
            bands,
            workers,
            Passes {
                shade: Some(&shade),
                ..Passes::default()
            },
        )
    }

    pub fn finish_composited(
        &mut self,
        workers: Option<NonZeroUsize>,
        shade: impl Fn(Fragment) -> [u8; 4] + Sync,
        layers: &Layers<'_>,
    ) -> Result<&Image, RenderError> {
        self.render_bands(
            0..self.geometry.bands.len(),
            workers,
            Passes {
                shade: Some(&shade),
                layers: Some(layers),
                ..Passes::default()
            },
        )
    }

    pub fn finish_masked(
        &mut self,
        workers: Option<NonZeroUsize>,
        shade: impl Fn(Fragment) -> [u8; 4] + Sync,
        mask: impl Fn(Coverage) -> bool + Sync,
    ) -> Result<&Image, RenderError> {
        self.render_bands(
            0..self.geometry.bands.len(),
            workers,
            Passes {
                shade: Some(&shade),
                mask: Some(&mask),
                ..Passes::default()
            },
        )
    }

    pub fn finish_linear(
        &mut self,
        workers: Option<NonZeroUsize>,
        shade: impl Fn(Fragment) -> [f32; 3] + Sync,
    ) -> Result<&Image, RenderError> {
        self.render_bands(
            0..self.geometry.bands.len(),
            workers,
            Passes {
                shade: Some(&|fragment| gloss::encode_color(shade(fragment))),
                linear: true,
                ..Passes::default()
            },
        )
    }

    fn render_bands(
        &mut self,
        bands: Range<usize>,
        workers: Option<NonZeroUsize>,
        passes: Passes<'_>,
    ) -> Result<&Image, RenderError> {
        let width = self.geometry.width;
        let height = self.geometry.height;
        if width == 0 {
            return Err(RenderError::FrameNotStarted);
        }
        if bands.start > bands.end || bands.end > self.geometry.bands.len() {
            return Err(RenderError::InvalidBands);
        }
        let size = width * height;
        let clear = premultiplied_clear(self.view.background);
        if self.image.width != width || self.image.height != height {
            reserve_length(&mut self.image.rgba, size * 4)?;
            reserve_length(&mut self.image.depth, size)?;
            self.image.rgba.resize(size * 4, 0);
            self.image.depth.resize(size, 1.0);
            if bands.len() != self.geometry.bands.len() {
                for pixel in self.image.rgba.as_chunks_mut::<4>().0 {
                    pixel.copy_from_slice(&clear);
                }
                self.image.depth.fill(1.0);
            }
            self.image.width = width;
            self.image.height = height;
        }
        if bands.is_empty() {
            return Ok(&self.image);
        }

        let requested = workers.map_or_else(
            || {
                thread::available_parallelism()
                    .map_or(1, NonZeroUsize::get)
                    .min((size / PIXELS_PER_WORKER).max(1))
            },
            NonZeroUsize::get,
        );
        let lanes = requested.min(MAX_WORKERS).min(bands.len());
        let shade = passes.shade;
        let layers = passes
            .layers
            .map(|layers| PreparedLayers::new(layers, height));
        let geometry = &mut self.geometry;
        geometry.flat_colors.clear();
        if shade.is_none()
            && !passes.linear
            && geometry
                .triangles
                .iter()
                .all(|triangle| triangle.flat.is_some())
        {
            reserve_length(&mut geometry.flat_colors, geometry.triangles.len() + 1)?;
            geometry.flat_colors.push(u32::from_le_bytes(clear));
            geometry.flat_colors.extend(
                geometry
                    .triangles
                    .iter()
                    .map(|triangle| u32::from_le_bytes(triangle.flat.unwrap())),
            );
        }
        geometry.clear = clear;
        geometry.vignette = if self.view.vignette.is_finite() && !passes.linear {
            self.view.vignette.clamp(0.0, 1.0)
        } else {
            0.0
        };
        if lanes > 1
            && shade.is_none()
            && passes.mask.is_none()
            && layers.is_none()
            && !passes.linear
            && bands.len() == self.geometry.bands.len()
        {
            if self.buffers.is_empty() {
                self.buffers.push(BandBuffers::default());
            }
            self.pool.get_or_insert_with(workers::Pool::default).paint(
                lanes,
                &mut self.geometry,
                &mut self.image,
                &mut self.buffers[0],
            )?;
            return Ok(&self.image);
        }
        let from = bands.start * BAND_HEIGHT * width;
        let to = (bands.end * BAND_HEIGHT).min(height) * width;
        let mut output = (
            &mut self.image.rgba[from * 4..to * 4],
            &mut self.image.depth[from..to],
        );
        let frame = Frame {
            layers: layers.as_ref(),
            mask: passes.mask,
            linear: passes.linear,
            ..self.geometry.frame()
        };
        if self.buffers.len() < lanes {
            self.buffers.resize_with(lanes, BandBuffers::default);
        }
        let (main, workers) = self.buffers[..lanes].split_at_mut(1);
        if lanes == 1 {
            frame.paint(bands, output, shade, &mut main[0])?;
        } else {
            thread::scope(|scope| {
                let mut start = bands.start;
                let mut jobs = Vec::with_capacity(lanes - 1);
                for (lane, buffers) in workers.iter_mut().enumerate() {
                    let count = (bands.end - start).div_ceil(lanes - lane);
                    let pixels = count * BAND_HEIGHT * width;
                    let (rgba, remaining_rgba) = output.0.split_at_mut(pixels * 4);
                    let (depth, remaining_depth) = output.1.split_at_mut(pixels);
                    let job = thread::Builder::new()
                        .spawn_scoped(scope, move || {
                            frame.paint(start..start + count, (rgba, depth), shade, buffers)
                        })
                        .map_err(|_| RenderError::WorkerFailed)?;
                    jobs.push(job);
                    output = (remaining_rgba, remaining_depth);
                    start += count;
                }
                let mut result = frame.paint(start..bands.end, output, shade, &mut main[0]);
                for job in jobs {
                    result = result.and(
                        job.join()
                            .map_err(|_| RenderError::WorkerFailed)
                            .and_then(|result| result),
                    );
                }
                result
            })?;
        }
        Ok(&self.image)
    }

    pub fn release(&mut self) {
        *self = Self::default();
    }

    fn check_submission(&self, vertices: usize, indices: &[u32]) -> Result<bool, RenderError> {
        if self.geometry.width == 0 {
            return Err(RenderError::FrameNotStarted);
        }
        if indices.len() % 3 != 0 || indices.iter().any(|&index| index as usize >= vertices) {
            return Err(RenderError::InvalidIndices);
        }
        Ok(!indices.is_empty() && indices.len() / 3 <= self.view.triangle_budget - self.submitted)
    }

    fn half(&self) -> [f32; 2] {
        [
            self.geometry.width as f32 * 0.5,
            self.geometry.height as f32 * 0.5,
        ]
    }

    fn submit_indices(&mut self, origin: usize, indices: &[u32], surface: Surface) {
        self.submitted += indices.len() / 3;
        for triangle in indices.as_chunks::<3>().0 {
            let ids = std::array::from_fn(|i| origin + triangle[i] as usize);
            let [a, b, c] = ids.map(|id| self.geometry.vertices[id].code);
            if (a | b | c) & INVALID != 0 || a & b & c & OUTSIDE != 0 {
                continue;
            }
            if (a | b | c) & (NEAR | WIDE) == 0 {
                self.submit(ids, surface);
            } else {
                self.clip(ids, surface);
            }
        }
    }

    fn clip(&mut self, ids: [usize; 3], surface: Surface) {
        let [a, b, c] = ids.map(|id| self.geometry.vertices[id]);
        let mut polygon = [a; 8];
        let mut clipped = [a; 8];
        polygon[..3].copy_from_slice(&[a, b, c]);
        let mut count = 3;
        for plane in 0..5 {
            let mut next_count = 0;
            for i in 0..count {
                let a = polygon[i];
                let b = polygon[(i + 1) % count];
                let here = reach(a.clip, plane);
                let there = reach(b.clip, plane);
                if !here.is_finite() || !there.is_finite() {
                    return;
                }
                if here >= 0.0 {
                    let Some(slot) = clipped.get_mut(next_count) else {
                        return;
                    };
                    *slot = a;
                    next_count += 1;
                }
                if (here >= 0.0) != (there >= 0.0) {
                    let (inside, outside, positive, negative) = if here >= 0.0 {
                        (a, b, here, there)
                    } else {
                        (b, a, there, here)
                    };
                    let Some(slot) = clipped.get_mut(next_count) else {
                        return;
                    };
                    *slot = inside.mixed(outside, positive / (positive - negative));
                    next_count += 1;
                }
            }
            std::mem::swap(&mut polygon, &mut clipped);
            count = next_count;
            if count < 3 {
                return;
            }
        }

        let origin = self.geometry.vertices.len();
        let half = self.half();
        for mut vertex in polygon[..count].iter().copied() {
            vertex.code = 0;
            vertex.project(half);
            if vertex.code != 0 {
                self.geometry.vertices.truncate(origin);
                return;
            }
            self.geometry.vertices.push(vertex);
        }
        for i in 1..count - 1 {
            self.submit([origin, origin + i, origin + i + 1], surface);
        }
    }

    fn submit(&mut self, ids: [usize; 3], surface: Surface) {
        let positions = ids.map(|id| self.geometry.vertices[id].screen);
        if let Some(mut triangle) = Triangle::new(
            ids,
            positions,
            surface,
            self.geometry.width,
            self.geometry.height,
        ) {
            let [first, second, third] = ids.map(|id| self.geometry.vertices[id].color);
            if first == second && first == third {
                triangle.flat = Some(vertex_rgba(first));
            }
            let Ok(id) = u32::try_from(self.geometry.triangles.len() + 1) else {
                return;
            };
            let bands = triangle.raster.min_y as usize / BAND_HEIGHT
                ..=triangle.raster.max_y as usize / BAND_HEIGHT;
            for band in &mut self.geometry.bands[bands] {
                band.push(id);
            }
            self.geometry.triangles.push(triangle);
        }
    }
}

fn reserve_length<T>(buffer: &mut Vec<T>, len: usize) -> Result<(), RenderError> {
    buffer
        .try_reserve(len.saturating_sub(buffer.len()))
        .map_err(|_| RenderError::AllocationFailed)
}

fn mul(matrix: Matrix, vector: [f32; 4]) -> [f32; 4] {
    std::array::from_fn(|i| {
        matrix[0][i] * vector[0]
            + matrix[1][i] * vector[1]
            + matrix[2][i] * vector[2]
            + matrix[3][i] * vector[3]
    })
}

fn normal_columns(matrix: Matrix) -> [[f32; 3]; 3] {
    std::array::from_fn(|i| {
        let [x, y, z, _] = matrix[i];
        let length = (x * x + y * y + z * z).max(1e-8);
        [x / length, y / length, z / length]
    })
}

fn turn_normal(matrix: [[f32; 3]; 3], [x, y, z]: [f32; 3]) -> [f32; 3] {
    std::array::from_fn(|axis| matrix[0][axis] * x + matrix[1][axis] * y + matrix[2][axis] * z)
}

impl ModelVertex {
    fn pose(&self, bones: &[Matrix]) -> ([f32; 3], [f32; 3]) {
        if bones.is_empty() {
            return (self.position, self.normal);
        }
        let mut skin = [[0.0; 4]; 4];
        for (joint, weight) in self.joints.into_iter().zip(self.weights) {
            if weight != 0.0 {
                let bone = bones[usize::from(joint).min(bones.len() - 1)];
                for (column, bone_column) in skin.iter_mut().zip(bone) {
                    for (component, weight_component) in column.iter_mut().zip(bone_column) {
                        *component += weight_component * weight;
                    }
                }
            }
        }
        let [x, y, z] = self.position;
        let [px, py, pz, _] = mul(skin, [x, y, z, 1.0]);
        let [nx, ny, nz] = self.normal;
        let [rx, ry, rz, _] =
            std::array::from_fn(|i| skin[0][i] * nx + skin[1][i] * ny + skin[2][i] * nz);
        ([px, py, pz], [rx, ry, rz])
    }
}

fn unpack_color(color: u32) -> [f32; 4] {
    color.to_le_bytes().map(|byte| f32::from(byte) / 255.0)
}

fn premultiplied_clear(color: u32) -> [u8; 4] {
    let [red, green, blue, alpha] = color.to_le_bytes();
    let premultiply = |byte: u8| ((u16::from(byte) * u16::from(alpha) + 127) / 255) as u8;
    [
        premultiply(red),
        premultiply(green),
        premultiply(blue),
        alpha,
    ]
}

fn vertex_rgba(color: [f32; 4]) -> [u8; 4] {
    lane::bytes(color)
}

fn project_vertex(vertex: Vertex, half: [f32; 2]) -> lane::Vertex {
    lane::Vertex::new(
        vertex.clip,
        vertex.world,
        vertex.normal,
        vertex.color,
        vertex.uv,
        half,
    )
}

fn reach([x, y, z, w]: [f32; 4], plane: usize) -> f32 {
    match plane {
        0 => z,
        1 => w * GUARD_BAND - x,
        2 => w * GUARD_BAND + x,
        3 => w * GUARD_BAND - y,
        _ => w * GUARD_BAND + y,
    }
}

struct Triangle {
    ids: [usize; 3],
    surface: Surface,
    turned: bool,
    flat: Option<[u8; 4]>,
    raster: lane::Triangle,
}

impl Triangle {
    fn new(
        mut ids: [usize; 3],
        mut positions: [[f32; 4]; 3],
        surface: Surface,
        width: usize,
        height: usize,
    ) -> Option<Self> {
        let [[ax, ay], [mut bx, mut by], [mut cx, mut cy]] =
            positions.map(|[x, y, _, _]| [f64::from(x), f64::from(y)]);
        let mut area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
        let front = area < 0.0;
        if !area.is_finite()
            || area == 0.0
            || !front && surface.culls
            || surface.face != Face::Both && (surface.face == Face::Front) != front
        {
            return None;
        }
        if front {
            positions.swap(1, 2);
            ids.swap(1, 2);
            std::mem::swap(&mut bx, &mut cx);
            std::mem::swap(&mut by, &mut cy);
            area = -area;
        }

        let max_x = (width - 1) as f64;
        let max_y = (height - 1) as f64;
        let low_x = ax.min(bx.min(cx)) - 0.875;
        let high_x = ax.max(bx.max(cx)) - 0.125;
        let low_y = ay.min(by.min(cy)) - 0.875;
        let high_y = ay.max(by.max(cy)) - 0.125;
        if low_x > max_x || high_x < 0.0 || low_y > max_y || high_y < 0.0 {
            return None;
        }
        let left = low_x.max(0.0).ceil() as usize;
        let right = high_x.min(max_x) as usize;
        let top = low_y.max(0.0).ceil() as usize;
        let bottom = high_y.min(max_y) as usize;
        if left > right || top > bottom {
            return None;
        }

        let across = [by - cy, cy - ay, ay - by].map(|v| v / area);
        let down = [cx - bx, ax - cx, bx - ax].map(|v| v / area);
        let offset = [bx * cy - cx * by, cx * ay - ax * cy, ax * by - bx * ay].map(|v| v / area);
        let start: [f64; 3] =
            std::array::from_fn(|i| across[i] * left as f64 + down[i] * top as f64 + offset[i]);
        let dot_depth = |coefficient: [f64; 3]| {
            let [a, b, c] = std::array::from_fn(|i| coefficient[i] * f64::from(positions[i][2]));
            (a + b + c) as f32
        };
        let with_inverse = |coefficients: [f64; 3]| {
            std::array::from_fn(|i| (coefficients[i] * f64::from(positions[i][3])) as f32)
        };
        Some(Self {
            ids,
            surface,
            turned: surface.flips_back && !front,
            flat: None,
            raster: lane::Triangle {
                min_x: left as i32,
                max_x: right as i32,
                min_y: top as i32,
                max_y: bottom as i32,
                edges: [
                    lane::Edge::new([bx, by], [cx, cy]),
                    lane::Edge::new([cx, cy], [ax, ay]),
                    lane::Edge::new([ax, ay], [bx, by]),
                ],
                depth: [dot_depth(start), dot_depth(across), dot_depth(down)],
                weight: with_inverse(std::array::from_fn(|i| {
                    start[i] + (across[i] + down[i]) * 0.5
                })),
                weight_x: with_inverse(across),
                weight_y: with_inverse(down),
            },
        })
    }

    fn fragment(&self, x: usize, y: usize, vertices: &[lane::Vertex]) -> Fragment {
        let across = x as f32 - self.raster.min_x as f32;
        let down = y as f32 - self.raster.min_y as f32;
        let mut shares: [f32; 3] = std::array::from_fn(|i| {
            self.raster.weight[i]
                + self.raster.weight_x[i] * across
                + self.raster.weight_y[i] * down
        });
        let sum = shares[0] + shares[1] + shares[2];
        shares = if sum > 0.0 && sum.is_finite() {
            shares.map(|value| value / sum)
        } else {
            [1.0 / 3.0; 3]
        };
        let [a, b, c] = self.ids.map(|id| vertices[id]);
        Fragment {
            pixel: [x, y],
            material: self.surface.material,
            world: interpolate(a.world, b.world, c.world, shares),
            normal: interpolate(a.normal, b.normal, c.normal, shares),
            color: interpolate(a.color, b.color, c.color, shares),
            uv: interpolate(a.uv, b.uv, c.uv, shares),
            turned: self.turned,
        }
    }
}

fn interpolate<const N: usize>(
    a: [f32; N],
    b: [f32; N],
    c: [f32; N],
    shares: [f32; 3],
) -> [f32; N] {
    std::array::from_fn(|i| a[i] * shares[0] + b[i] * shares[1] + c[i] * shares[2])
}

#[derive(Clone, Copy)]
struct Frame<'a> {
    width: usize,
    height: usize,
    vertices: &'a [lane::Vertex],
    triangles: &'a [Triangle],
    bands: &'a [Vec<u32>],
    clear: [u8; 4],
    flat_colors: Option<&'a [u32]>,
    layers: Option<&'a PreparedLayers<'a>>,
    mask: Option<Mask<'a>>,
    linear: bool,
    vignette: f32,
}

impl Frame<'_> {
    fn paint(
        self,
        bands: Range<usize>,
        output: (&mut [u8], &mut [f32]),
        shade: Option<Shade<'_>>,
        buffers: &mut BandBuffers,
    ) -> Result<(), RenderError> {
        let (rgba, depth) = output;
        let BandBuffers {
            sample_depth,
            owners,
            composition,
        } = buffers;
        for band in bands.clone() {
            let top = band * BAND_HEIGHT;
            let bottom = (top + BAND_HEIGHT).min(self.height);
            let start = (band - bands.start) * BAND_HEIGHT * self.width;
            let length = (bottom - top) * self.width;
            let rgba = &mut rgba[start * 4..(start + length) * 4];
            let depth = &mut depth[start..start + length];
            let layers = self.layers.and_then(|layers| {
                let present = &layers.bands[band];
                (!present.grass.is_empty() || !present.panels.is_empty())
                    .then_some((layers.layers, present))
            });
            if self.bands[band].is_empty() && layers.is_none() {
                rgba.as_chunks_mut::<4>().0.fill(self.clear);
                depth.fill(1.0);
            } else {
                if sample_depth.len() < length {
                    reserve_length(sample_depth, length)?;
                    sample_depth.resize(length, [1.0; 4]);
                }
                if owners.len() < length {
                    reserve_length(owners, length)?;
                    owners.resize(length, [0; 4]);
                }
                let sample_depth = &mut sample_depth[..length];
                let owners = &mut owners[..length];
                sample_depth.fill([1.0; 4]);
                owners.fill([0; 4]);
                for &id in &self.bands[band] {
                    let triangle = &self.triangles[id as usize - 1];
                    if let Some(mask) = self.mask {
                        self.cover_masked(triangle, id, top..bottom, sample_depth, owners, mask);
                    } else {
                        lane::cover(
                            &triangle.raster,
                            id,
                            top as i32..bottom as i32,
                            self.width,
                            sample_depth,
                            owners,
                        );
                    }
                }
                match layers {
                    Some((layers, present)) => {
                        reserve_length(composition, length)?;
                        composition.clear();
                        composition.extend(owners.iter().zip(sample_depth.iter()).enumerate().map(
                            |(i, (&owner, &depth))| panel::Pixel {
                                depth,
                                samples: self.colors(
                                    owner,
                                    i % self.width,
                                    top + i / self.width,
                                    shade,
                                ),
                            },
                        ));
                        self.compose(layers, present, top..bottom, composition);
                        for (i, pixel) in composition.iter().enumerate() {
                            let color = self.resolve(pixel.samples);
                            rgba[i * 4..i * 4 + 4].copy_from_slice(&color);
                            depth[i] = pixel.depth.into_iter().fold(1.0, f32::min);
                        }
                    }
                    None => {
                        for (dst, &[a, b, c, d]) in depth.iter_mut().zip(sample_depth.iter()) {
                            let ab = if b < a { b } else { a };
                            let cd = if d < c { d } else { c };
                            *dst = if cd < ab { cd } else { ab };
                        }
                        if let Some(colors) = self.flat_colors {
                            for (&ids, pixel) in owners.iter().zip(rgba.as_chunks_mut::<4>().0) {
                                let color = if ids == [ids[0]; 4] {
                                    colors[ids[0] as usize]
                                } else {
                                    lane::average(ids.map(|id| colors[id as usize]))
                                };
                                *pixel = color.to_le_bytes();
                            }
                            if self.vignette > 0.0 {
                                self.apply_vignette(top, rgba);
                            }
                            continue;
                        }
                        for (row, (ids, pixels)) in owners
                            .chunks_exact(self.width)
                            .zip(rgba.as_chunks_mut::<4>().0.chunks_exact_mut(self.width))
                            .enumerate()
                        {
                            for (x, (&ids, pixel)) in ids.iter().zip(pixels).enumerate() {
                                if !self.linear && ids == [ids[0]; 4] {
                                    if ids[0] == 0 {
                                        *pixel = self.clear;
                                        continue;
                                    }
                                    if shade.is_none()
                                        && let Some(color) =
                                            self.triangles[ids[0] as usize - 1].flat
                                    {
                                        *pixel = color;
                                        continue;
                                    }
                                }
                                *pixel = self.resolve(self.colors(ids, x, top + row, shade));
                            }
                        }
                    }
                }
            }
            if self.vignette > 0.0 {
                self.apply_vignette(top, rgba);
            }
        }
        Ok(())
    }

    fn cover_masked(
        self,
        triangle: &Triangle,
        id: u32,
        rows: Range<usize>,
        depth: &mut [[f32; 4]],
        owners: &mut [[u32; 4]],
        mask: Mask<'_>,
    ) {
        let [a, b, c] = triangle.ids.map(|id| self.vertices[id]);
        let raster = &triangle.raster;
        for y in lane::rows(raster, rows.start as i32, rows.end as i32) {
            let offset = (y as usize - rows.start) * self.width;
            lane::cover_cutout_row(
                raster,
                y,
                id,
                &mut depth[offset..][..self.width],
                &mut owners[offset..][..self.width],
                |shares| {
                    let sum: f32 = shares.into_iter().sum();
                    if !(sum.is_finite() && sum > 0.0) {
                        return false;
                    }
                    let shares = shares.map(|weight| weight / sum);
                    let [alpha] = interpolate([a.color[3]], [b.color[3]], [c.color[3]], shares);
                    mask(Coverage {
                        material: triangle.surface.material,
                        world: interpolate(a.world, b.world, c.world, shares),
                        uv: interpolate(a.uv, b.uv, c.uv, shares),
                        alpha,
                    })
                },
            );
        }
    }

    fn resolve(self, colors: [u32; 4]) -> [u8; 4] {
        if self.linear {
            gloss::resolve_samples(colors)
        } else {
            lane::average(colors).to_le_bytes()
        }
    }

    fn colors(self, owners: [u32; 4], x: usize, y: usize, shade: Option<Shade<'_>>) -> [u32; 4] {
        lane::shade_pixel(owners, |id| {
            let rgba = if id == 0 {
                self.clear
            } else {
                let triangle = &self.triangles[id as usize - 1];
                if let Some(shader) = shade {
                    shader(triangle.fragment(x, y, self.vertices))
                } else if let Some(flat) = triangle.flat {
                    flat
                } else {
                    vertex_rgba(triangle.fragment(x, y, self.vertices).color)
                }
            };
            u32::from_le_bytes(rgba)
        })
    }

    fn compose(
        self,
        layers: &Layers<'_>,
        present: &BandLayers,
        rows: Range<usize>,
        pixels: &mut [panel::Pixel],
    ) {
        for &index in &present.grass {
            let layer = &layers.grass[index];
            let card = layer.card;
            let lanes = card.lanes();
            for y in rows.start.max(card.y.start)..rows.end.min(card.y.end) {
                let origin = card.row(y);
                let offset = (y - rows.start) * self.width;
                for x in card.x.start..card.x.end.min(self.width) {
                    let pixel = &mut pixels[offset + x];
                    if let Some(fragment) =
                        card.lane_fragment(&lanes, origin, x, pixel.depth, layer.glyph)
                    {
                        let rgba = grass::packed_color(fragment.shading.base_color);
                        for (sample, covered) in fragment.covered.into_iter().enumerate() {
                            if covered {
                                pixel.depth[sample] = fragment.depths[sample];
                                pixel.samples[sample] = rgba;
                            }
                        }
                    }
                }
            }
        }

        if let Some(mut band) = panel::Band::new(rows.start as i32, self.width, pixels) {
            for &index in &present.panels {
                let layer = &layers.panels[index];
                band.draw(layer.triangle, layer.paint, layers.eye, |samples| {
                    samples.map(|sample| sample.base)
                });
            }
        }
    }

    fn apply_vignette(self, top: usize, rgba: &mut [u8]) {
        const SCALE: u32 = 1 << 24;
        for (row, pixels) in rgba.chunks_exact_mut(self.width * 4).enumerate() {
            let y = top + row;
            let y = y.min(self.height - 1 - y);
            let v = ((y as f32 + 0.5) / self.height as f32 - 0.5) * 1.12;
            for (x, pixel) in pixels.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let x = x.min(self.width - 1 - x);
                let u = (x as f32 + 0.5) / self.width as f32 - 0.5;
                let distance = u * u + v * v;
                if distance > 0.09 {
                    let t = ((distance.sqrt() - 0.3) / (0.79 - 0.3)).clamp(0.0, 1.0);
                    let gain = 1.0 - self.vignette * t * t * (3.0 - 2.0 * t);
                    let gain = (gain * SCALE as f32).round_ties_even() as u32;
                    for channel in &mut pixel[..3] {
                        let product = u32::from(*channel) * gain;
                        let bias = SCALE / 2 - 1 + ((product >> 24) & 1);
                        *channel = ((product + bias) >> 24) as u8;
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const WHITE: u32 = 0xffff_ffff;
    const RED: u32 = 0xff00_00ff;
    const GREEN: u32 = 0xff00_ff00;
    const TRIANGLE: [u32; 3] = [0, 1, 2];

    fn passes(count: usize) -> Option<NonZeroUsize> {
        NonZeroUsize::new(count)
    }

    fn vertices(positions: [[f32; 3]; 3], colors: [u32; 3]) -> [MeshVertex; 3] {
        std::array::from_fn(|i| MeshVertex {
            position: positions[i],
            normal: 0x007f_0000,
            color: colors[i],
        })
    }

    fn instance<'a>(
        vertices: &'a [MeshVertex],
        indices: &'a [u32],
        transform: Matrix,
        color: u32,
    ) -> Instance<'a> {
        Instance {
            mesh: Mesh { vertices, indices },
            transform,
            color,
            surface: Surface::default(),
        }
    }

    fn orthographic() -> View {
        let z = 1.0 / (0.1 - 140.0);
        View {
            background: 0x8000_00ff,
            view_projection: [
                [0.5, 0.0, 0.0, 0.0],
                [0.0, 0.5, 0.0, 0.0],
                [0.0, 0.0, z, 0.0],
                [0.0, 0.0, z * -10.0 + 0.1 * z, 1.0],
            ],
            ..View::default()
        }
    }

    fn perspective() -> View {
        let z = 140.0 / (0.1 - 140.0);
        let axis = (std::f32::consts::FRAC_PI_4.tan()).recip();
        View {
            view_projection: [
                [axis, 0.0, 0.0, 0.0],
                [0.0, axis, 0.0, 0.0],
                [0.0, 0.0, z, -1.0],
                [0.0, 0.0, z * 0.1, 0.0],
            ],
            ..View::default()
        }
    }

    fn cube() -> (Vec<MeshVertex>, Vec<u32>) {
        let faces = [
            ([1, 0, 0], [0, 0, -1], [0, 1, 0]),
            ([-1, 0, 0], [0, 0, 1], [0, 1, 0]),
            ([0, 1, 0], [1, 0, 0], [0, 0, -1]),
            ([0, -1, 0], [1, 0, 0], [0, 0, 1]),
            ([0, 0, 1], [1, 0, 0], [0, 1, 0]),
            ([0, 0, -1], [-1, 0, 0], [0, 1, 0]),
        ];
        let mut vertices = Vec::with_capacity(24);
        let mut indices = Vec::with_capacity(36);
        for (normal, horizontal, vertical) in faces {
            let start = vertices.len() as u32;
            let packed = normal
                .into_iter()
                .enumerate()
                .fold(0, |word, (axis, value)| {
                    word | (u32::from((value * 127) as u8) << (axis * 8))
                });
            for (u, v) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] {
                vertices.push(MeshVertex {
                    position: std::array::from_fn(|i| {
                        (normal[i] + u * horizontal[i] + v * vertical[i]) as f32 * 0.5
                    }),
                    normal: packed,
                    color: WHITE,
                });
            }
            indices.extend([start, start + 1, start + 2, start, start + 2, start + 3]);
        }
        (vertices, indices)
    }

    fn pixel(image: &Image, x: usize, y: usize) -> &[u8] {
        let start = (y * image.width() + x) * 4;
        &image.rgba()[start..start + 4]
    }

    fn matches_swift(raster: &mut SceneRaster, name: &str, hash: u64) {
        raster.finish(passes(1)).unwrap();
        let rgba = raster.image.rgba().to_vec();
        let depth = raster.image.depth().to_vec();
        if let Some(directory) = std::env::var_os("LOOM_RASTER_SWIFT_FRAMES") {
            let expected =
                std::fs::read(std::path::PathBuf::from(directory).join(format!("{name}.rgba")))
                    .unwrap();
            assert_eq!(expected.len(), rgba.len(), "{name}");
            assert_eq!(
                expected.iter().zip(&rgba).position(|(a, b)| a != b),
                None,
                "{name}"
            );
        }
        let actual = rgba.iter().fold(0xcbf2_9ce4_8422_2325u64, |hash, &byte| {
            (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3)
        });
        let image = raster.finish(passes(MAX_WORKERS)).unwrap();
        assert_eq!(image.rgba(), rgba);
        assert_eq!(image.depth(), depth);
        assert_eq!(actual, hash, "{name}");
    }

    #[test]
    fn box_and_crossing_triangles_match_swift() {
        let mut raster = SceneRaster::default();
        let (vertices, indices) = cube();
        let transform = [
            [2.0, 0.0, 0.0, 0.0],
            [0.0, 2.0, 0.0, 0.0],
            [0.0, 0.0, 2.0, 0.0],
            [0.03, 0.0, 0.0, 1.0],
        ];
        let instances = [instance(&vertices, &indices, transform, GREEN)];
        let scene = Scene {
            instances: &instances,
        };
        let image = raster
            .draw(&scene, orthographic(), 64, 64, passes(1))
            .unwrap();
        assert_eq!(pixel(image, 0, 0), [128, 0, 0, 128]);
        assert_eq!(pixel(image, 16, 32), [64, 128, 0, 192]);
        assert_eq!(pixel(image, 32, 32), [0, 255, 0, 255]);
        assert_eq!(image.depth()[0], 1.0);
        assert!(image.depth()[32 * 64 + 32] < 1.0);
        matches_swift(&mut raster, "box", 0x0d7b_9737_46ee_4c25);

        raster.begin(orthographic(), 64, 64).unwrap();
        for (z, color) in [(-1.0, RED), (1.0, GREEN)] {
            let vertices = self::vertices(
                [[-2.0, -2.0, z], [2.0, -2.0, -z], [0.0, 2.0, 0.0]],
                [WHITE; 3],
            );
            raster
                .add(instance(&vertices, &TRIANGLE, IDENTITY, color))
                .unwrap();
        }
        matches_swift(&mut raster, "cross", 0x7398_e8c6_83fa_3825);
        assert_eq!(pixel(&raster.image, 20, 50), [0, 255, 0, 255]);
        assert_eq!(pixel(&raster.image, 44, 50), [255, 0, 0, 255]);
    }

    #[test]
    fn clipping_and_perspective_interpolation_match_swift() {
        let mut raster = SceneRaster::default();
        raster.begin(perspective(), 64, 64).unwrap();
        let a = [-0.3, -0.3, 0.0];
        let b = [0.3, -0.3, 0.0];
        let c = [0.3, 0.3, -0.2];
        let d = [-0.3, 0.3, -0.2];
        for points in [[a, b, c], [a, c, d]] {
            raster
                .add(instance(
                    &vertices(points, [WHITE; 3]),
                    &TRIANGLE,
                    IDENTITY,
                    RED,
                ))
                .unwrap();
        }
        matches_swift(&mut raster, "clipping", 0xab6f_d7aa_ea80_b325);

        raster.begin(perspective(), 117, 93).unwrap();
        let varied = vertices(
            [[-0.8, -0.9, -1.0], [0.9, -0.7, -1.5], [0.1, 1.2, -1.6]],
            [0x8001_02fa, 0xa005_fc03, 0xe0f4_0807],
        );
        raster
            .add(instance(&varied, &TRIANGLE, IDENTITY, WHITE))
            .unwrap();
        matches_swift(&mut raster, "interpolated", 0x3e38_693d_32bb_1048);

        raster.begin(orthographic(), 129, 83).unwrap();
        let huge = vertices(
            [[-1e8, -1e8, 0.0], [1e8, -1e8, 0.0], [0.0, 1e8, 0.0]],
            [WHITE; 3],
        );
        raster
            .add(instance(&huge, &TRIANGLE, IDENTITY, GREEN))
            .unwrap();
        matches_swift(&mut raster, "huge", 0x93d5_8883_0a2a_b27d);
    }

    #[test]
    fn random_triangles_match_swift() {
        let mut raster = SceneRaster::default();
        raster.begin(perspective(), 129, 83).unwrap();
        let mut state = 392_u64;
        let mut sample = || {
            state = state
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            (state >> 40) as f32 / (1 << 24) as f32
        };
        for _ in 0..200 {
            let positions = std::array::from_fn(|_| {
                [
                    sample() * 6.0 - 3.0,
                    sample() * 6.0 - 3.0,
                    0.1 - sample() * 3.0,
                ]
            });
            let color = 0xff00_0000 | (sample() * (1 << 24) as f32) as u32;
            raster
                .add(instance(
                    &vertices(positions, [WHITE; 3]),
                    &TRIANGLE,
                    IDENTITY,
                    color,
                ))
                .unwrap();
        }
        matches_swift(&mut raster, "random", 0xdff2_ec34_aaf5_03f9);
    }

    #[test]
    fn crossing_gradients_with_nonuniform_scale_match_swift() {
        let front = vertices(
            [[-1.5, -1.25, 1.0], [1.25, -1.125, -1.0], [-0.25, 1.5, 0.25]],
            [0xff18_18fc, 0xff28_dc24, 0xffed_281c],
        );
        let back = vertices(
            [
                [-1.375, -1.0, -1.0],
                [1.5, -0.875, 1.0],
                [0.25, 1.625, -0.25],
            ],
            [0xff30_6ca8, 0xffce_7830, 0xff48_dcf0],
        );
        let transform = [
            [1.25, 0.0, 0.0, 0.0],
            [0.0, 0.75, 0.0, 0.0],
            [0.0, 0.0, 0.5, 0.0],
            [0.125, -0.125, 0.25, 1.0],
        ];
        let view = View {
            background: 0xff20_1008,
            ..orthographic()
        };
        let mut raster = SceneRaster::default();
        raster.begin(view, 137, 101).unwrap();
        for mesh in [&front, &back] {
            assert!(
                raster
                    .add(instance(mesh, &TRIANGLE, transform, WHITE))
                    .unwrap()
            );
        }
        matches_swift(&mut raster, "crossing-gradients", 0x7d90_48f1_6ed6_ed4c);
    }

    #[test]
    #[ignore]
    fn benchmark_scene() {
        let workers = std::env::var("LOOM_RASTER_BENCH_WORKERS")
            .unwrap()
            .parse()
            .unwrap();
        let (vertices, indices) = cube();
        let instances: [_; 24] = std::array::from_fn(|index| {
            let x = (index % 6) as f32 * 0.42 - 1.05;
            let y = (index / 6) as f32 * 0.42 - 0.63;
            let z = (index % 7) as f32 * 0.08 + 0.2;
            let transform = [
                [0.55, 0.0, 0.0, 0.0],
                [0.0, 0.55, 0.0, 0.0],
                [0.0, 0.0, 0.55, 0.0],
                [x, y, z, 1.0],
            ];
            let color = if index % 2 == 0 { RED } else { GREEN };
            instance(&vertices, &indices, transform, color)
        });
        let scene = Scene {
            instances: &instances,
        };
        let view = View {
            background: 0x8000_00ff,
            ..View::default()
        };
        for (width, height) in [(320, 180), (640, 360)] {
            let mut raster = SceneRaster::default();
            let mut times = Vec::with_capacity(25);
            for iteration in 0..30 {
                let start = std::time::Instant::now();
                let image = raster
                    .draw(&scene, view, width, height, passes(workers))
                    .unwrap();
                std::hint::black_box(image);
                if iteration >= 5 {
                    times.push(start.elapsed().as_secs_f64() * 1000.0);
                }
            }
            times.sort_by(f64::total_cmp);
            if let Some(directory) = std::env::var_os("LOOM_RASTER_BENCH_FRAMES") {
                let path = std::path::PathBuf::from(directory)
                    .join(format!("rust-{width}x{height}-{workers}.rgba"));
                std::fs::write(path, raster.image.rgba()).unwrap();
            }
            let hash = raster
                .image
                .rgba()
                .iter()
                .fold(0xcbf2_9ce4_8422_2325u64, |hash, &byte| {
                    (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3)
                });
            eprintln!(
                "Rust {width}x{height} {workers} {} {} {} {hash:x}",
                times[12], times[23], times[24]
            );
        }
    }

    #[test]
    fn model_vertices_skin_and_billboard_before_projection() {
        let mut raster = SceneRaster::default();
        raster.begin(View::default(), 64, 64).unwrap();
        let positions = [[-0.5, -0.5, 0.25], [0.5, -0.5, 0.25], [0.0, 0.5, 0.25]];
        let vertices = positions.map(|position| ModelVertex {
            position,
            normal: [0.0, 0.0, 1.0],
            uv: [0.25, 0.125],
            joints: [0, u16::MAX, 0, 0],
            weights: [0.5, 0.5, 0.0, 0.0],
            card_offset: 128,
            inverted_color: !0x8000_80ff,
        });
        let mut bone = IDENTITY;
        bone[3][0] = 0.5;
        raster
            .add_model(ModelInstance {
                vertices: &vertices,
                indices: &TRIANGLE,
                bones: &[IDENTITY, bone],
                transform: IDENTITY,
                surface: Surface {
                    material: 5,
                    ..Surface::default()
                },
                color: 0x80ff_ff80,
                reads_alpha: true,
            })
            .unwrap();

        assert_eq!(raster.geometry.vertices[0].world, [-0.125, -0.5, 0.25]);
        let image = raster
            .finish_bands(0..4, passes(3), |fragment| {
                assert_eq!(fragment.material, 5);
                assert!((fragment.uv[0] - 0.25).abs() < 1e-6);
                assert!((fragment.uv[1] - 0.875).abs() < 1e-6);
                assert!((fragment.normal[2] - 1.0).abs() < 1e-6);
                assert!((fragment.color[3] - (128.0f32 / 255.0).powi(2)).abs() < 1e-6);
                vertex_rgba(fragment.color)
            })
            .unwrap();
        assert_eq!(pixel(image, 44, 32), [128, 128, 0, 255]);
        assert_eq!(image.depth()[32 * 64 + 44], 0.25);
    }

    #[test]
    fn grass_and_lit_mesh_share_sample_depth() {
        let mut raster = SceneRaster::default();
        raster.begin(View::default(), 64, 64).unwrap();
        let vertices = vertices(
            [[-0.4, -0.4, 0.2], [0.4, -0.4, 0.2], [0.0, 0.4, 0.2]],
            [WHITE; 3],
        );
        let mut shadow = shadow::ShadowMap::default();
        shadow.begin(shadow::Projection {
            columns: IDENTITY,
            texel: 0.0,
            bias: 0.0,
        });
        raster
            .add_with_shadow(instance(&vertices, &TRIANGLE, IDENTITY, RED), &mut shadow)
            .unwrap();
        let shadow_center = shadow::MAP_SIZE * (shadow::MAP_SIZE / 2) + shadow::MAP_SIZE / 2;
        assert!((shadow.depth()[shadow_center] - 0.2).abs() < 1e-6);

        let light = shading::Light {
            towards_sun: [0.0, 0.0, 1.0],
            sun: [0.5, 1.0, 1.0, 0.0],
            ..shading::Light::default()
        };
        let surface = shading::Surface::new(1, 128, 0, false);
        let lit = raster
            .finish_lit(passes(2), &light, &[surface], &[])
            .unwrap();
        assert_eq!(pixel(lit, 32, 32), [128, 0, 0, 255]);

        let geometry = grass::CardGeometry {
            origin: [-0.75, 0.75, 0.5],
            across: [1.5, 0.0, 0.0],
            down: [0.0, -1.5, 0.0],
            tint: [0.0, 1.0, 0.0, 1.0],
        };
        let card = grass::ProjectedCard::new(geometry, IDENTITY, [32.0; 2], 1.0).unwrap();
        let texels = [u32::MAX; grass::GLYPH_TEXELS];
        let grass = [GrassLayer {
            card: &card,
            glyph: grass::Glyph::new(&texels),
        }];
        let corners = [[4.0, 4.0], [12.0, 4.0], [4.0, 12.0]];
        let triangle = panel::PanelTriangle {
            vertices: [panel::Place {
                uv: [0.5; 2],
                ..panel::Place::default()
            }; 3],
            turned: false,
            x: [4, 11],
            y: [4, 11],
            edges: std::array::from_fn(|i| panel::Edge::new(corners[i], corners[(i + 1) % 3])),
            depth: [0.25, 0.0, 0.0],
            weight: [1.0; 3],
            weight_x: [0.0; 3],
            weight_y: [0.0; 3],
        };
        let picture = panel::Picture::new(1, 1, [1.0; 2], &[[0, 0, 128, 128]]).unwrap();
        let paint = panel::Paint {
            picture,
            tint: [1.0; 3],
            shade: 0.0,
            bend: None,
        };
        let panels = [PanelLayer {
            triangle: &triangle,
            paint: &paint,
        }];
        let layers = Layers {
            panels: &panels,
            grass: &grass,
            eye: [0.0; 3],
        };
        let image = raster
            .finish_composited(passes(3), |fragment| vertex_rgba(fragment.color), &layers)
            .unwrap();
        assert_eq!(pixel(image, 32, 32), [255, 0, 0, 255]);
        assert!(pixel(image, 16, 16)[1] > 0);
        assert_eq!(image.depth()[16 * 64 + 16], 0.5);
        assert_eq!(pixel(image, 5, 5), [0, 0, 128, 128]);
        assert_eq!(image.depth()[5 * 64 + 5], 0.25);
        assert_eq!(pixel(image, 0, 0), [0; 4]);
    }

    #[test]
    fn masked_surfaces_reveal_the_geometry_behind_them() {
        let mut raster = SceneRaster::default();
        raster.begin(View::default(), 40, 40).unwrap();
        for (depth, color, alpha) in [(0.5, RED, 0xff), (0.25, GREEN, 0x00)] {
            let vertices = vertices(
                [[-0.8, -0.8, depth], [0.8, -0.8, depth], [0.0, 0.8, depth]],
                [0x00ff_ffff | alpha << 24; 3],
            );
            raster
                .add(instance(&vertices, &TRIANGLE, IDENTITY, color))
                .unwrap();
        }
        let image = raster
            .finish_masked(
                passes(2),
                |fragment| vertex_rgba(fragment.color),
                |fragment| fragment.alpha > 0.5,
            )
            .unwrap();
        assert_eq!(pixel(image, 20, 20), [255, 0, 0, 255]);
        assert_eq!(image.depth()[20 * 40 + 20], 0.5);

        let image = raster.finish_linear(passes(2), |_| [0.18; 3]).unwrap();
        assert_eq!(pixel(image, 20, 20), gloss::encode_color([0.18; 3]));
        assert_eq!(image.depth()[20 * 40 + 20], 0.25);
    }

    #[test]
    fn reused_bands_match_fresh_buffers_across_frame_sizes() {
        let (vertices, indices) = cube();
        let mut reused = SceneRaster::default();
        for (width, height, workers, offset, color) in [
            (257, 99, 6, -0.65, RED),
            (29, 17, 1, 0.7, GREEN),
            (128, 64, 3, 0.35, RED),
            (64, 128, 6, -0.1, GREEN),
            (1, 1, 1, 0.0, RED),
            (257, 99, 6, 0.6, GREEN),
        ] {
            let transform = [
                [0.5, 0.0, 0.0, 0.0],
                [0.0, 0.5, 0.0, 0.0],
                [0.0, 0.0, 0.5, 0.0],
                [offset, 0.0, 0.5, 1.0],
            ];
            let instances = [instance(&vertices, &indices, transform, color)];
            let scene = Scene {
                instances: &instances,
            };
            let view = View {
                background: color >> 1,
                ..View::default()
            };
            let mut fresh = SceneRaster::default();
            let expected = fresh.draw(&scene, view, width, height, passes(1)).unwrap();
            let actual = reused
                .draw(&scene, view, width, height, passes(workers))
                .unwrap();
            assert_eq!(actual, expected, "{width}x{height}");
        }
    }

    #[test]
    fn invalid_inputs_and_partial_bands_preserve_output() {
        let mut raster = SceneRaster::default();
        assert_eq!(raster.finish(None), Err(RenderError::FrameNotStarted));
        assert_eq!(
            raster.begin(View::default(), MAX_SIDE + 1, 1),
            Err(RenderError::InvalidDimensions)
        );

        let view = View {
            triangle_budget: 2,
            ..View::default()
        };
        raster.begin(view, 5, 35).unwrap();
        assert_eq!(raster.band_count(), 3);
        let points = vertices(
            [[-1.0, -1.0, 0.2], [1.0, -1.0, 0.2], [0.0, 1.0, 0.2]],
            [WHITE; 3],
        );
        assert_eq!(
            raster.add(instance(&points, &[0, 1, 3], IDENTITY, RED)),
            Err(RenderError::InvalidIndices)
        );
        let invalid = vertices(
            [[f32::NAN, -1.0, 0.1], [1.0, -1.0, 0.1], [0.0, 1.0, 0.1]],
            [WHITE; 3],
        );
        assert!(
            raster
                .add(instance(&invalid, &TRIANGLE, IDENTITY, GREEN))
                .unwrap()
        );
        assert!(
            raster
                .add(instance(&points, &TRIANGLE, IDENTITY, RED))
                .unwrap()
        );
        assert!(
            !raster
                .add(instance(&points, &TRIANGLE, IDENTITY, GREEN))
                .unwrap()
        );

        let result = raster
            .finish_bands(0..2, passes(2), |fragment| vertex_rgba(fragment.color))
            .unwrap();
        assert_eq!(pixel(result, 2, 20), [255, 0, 0, 255]);
        assert_eq!(pixel(result, 2, 34), [0; 4]);
        let result = raster
            .finish_bands(2..3, passes(1), |fragment| vertex_rgba(fragment.color))
            .unwrap();
        assert_eq!(pixel(result, 2, 20), [255, 0, 0, 255]);
        assert_eq!(pixel(result, 2, 34), [255, 0, 0, 255]);
        assert_eq!(
            raster.finish_bands(0..4, None, |_| [0; 4]),
            Err(RenderError::InvalidBands)
        );
    }
}
