use std::cmp::{max, min};

use crate::program::Writer;
pub use crate::program::{
    Action, Binding, Blend, Entry, Format, Image, ImageContent, MAX_SIDE, Program, Shader, Step,
    Target, Texture,
};
const FIELD_THRESHOLD: f32 = 0.5;
const SEGMENT_LIMIT: usize = 2048;
pub const SCENE_WORDS: usize = 332;
pub const CONTROL_WORDS: usize = 84;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Frame {
    pub origin: [i32; 2],
    pub size: [u32; 2],
}

impl Frame {
    pub fn window(size: [u32; 2]) -> Self {
        Self {
            origin: [0; 2],
            size,
        }
    }

    pub fn whole(self) -> PixelBox {
        PixelBox {
            origin: [0; 2],
            size: self.size,
        }
    }

    pub fn pixel_box(
        self,
        rect: [f64; 4],
        scale: f64,
        outset: u32,
        even: bool,
    ) -> Option<PixelBox> {
        let edges = rect_edges(rect);
        if !edges.iter().all(|edge| edge.is_finite()) || !scale.is_finite() {
            return None;
        }
        let edge = |axis: usize, upper: bool| {
            let position =
                edges[axis + 2 * usize::from(upper)] * scale - f64::from(self.origin[axis]);
            let offset = f64::from(outset);
            let expanded = if upper {
                position.ceil() + offset
            } else {
                position.floor() - offset
            };
            expanded.clamp(0.0, f64::from(self.size[axis])) as u32
        };
        let origin = std::array::from_fn(|axis| {
            let start = edge(axis, false);
            if even { start & !1 } else { start }
        });
        PixelBox::from_edges(origin, std::array::from_fn(|axis| edge(axis, true)))
    }

    pub fn cropped(self, crop: Frame) -> Option<PixelBox> {
        let delta: [i64; 2] =
            std::array::from_fn(|axis| i64::from(crop.origin[axis]) - i64::from(self.origin[axis]));
        let start = delta.map(|value| (value.max(0) as u32) & !1);
        let end = std::array::from_fn(|axis| {
            (delta[axis] + i64::from(crop.size[axis])).clamp(0, i64::from(self.size[axis])) as u32
        });
        PixelBox::from_edges(start, end)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PixelBox {
    pub origin: [u32; 2],
    pub size: [u32; 2],
}

impl PixelBox {
    fn from_edges(origin: [u32; 2], end: [u32; 2]) -> Option<Self> {
        if origin[0] >= end[0] || origin[1] >= end[1] {
            return None;
        }
        Some(Self {
            origin,
            size: [end[0] - origin[0], end[1] - origin[1]],
        })
    }

    pub fn area(self) -> [f32; 4] {
        [
            self.origin[0] as f32,
            self.origin[1] as f32,
            self.size[0] as f32,
            self.size[1] as f32,
        ]
    }

    pub fn union(self, other: Self) -> Self {
        let origin = std::array::from_fn(|axis| min(self.origin[axis], other.origin[axis]));
        let size = std::array::from_fn(|axis| {
            let end = max(
                u64::from(self.origin[axis]) + u64::from(self.size[axis]),
                u64::from(other.origin[axis]) + u64::from(other.size[axis]),
            );
            (end - u64::from(origin[axis])).min(u64::from(u32::MAX)) as u32
        });
        Self { origin, size }
    }
}

fn ordered(a: f64, b: f64) -> [f64; 2] {
    if a > b { [b, a] } else { [a, b] }
}

fn rect_edges([x, y, width, height]: [f64; 4]) -> [f64; 4] {
    let [left, right] = ordered(x, x + width);
    let [top, bottom] = ordered(y, y + height);
    [left, top, right, bottom]
}

fn intersection(a: [f64; 4], b: [f64; 4]) -> Option<[f64; 4]> {
    let [al, at, ar, ab] = rect_edges(a);
    let [bl, bt, br, bb] = rect_edges(b);
    let left = al.max(bl);
    let top = at.max(bt);
    let right = ar.min(br);
    let bottom = ab.min(bb);
    (left <= right && top <= bottom).then_some([left, top, right - left, bottom - top])
}

pub fn padded<const N: usize>(values: &[f32]) -> [f32; N] {
    let mut result = [0.0; N];
    for (output, &value) in result.iter_mut().zip(values) {
        *output = value.clamp(-1e30, 1e30);
    }
    result
}

pub fn control_parameters(
    frame: Frame,
    values: &[f32],
    aux: Option<PixelBox>,
    target: Option<PixelBox>,
    table: [f32; 2],
) -> [f32; CONTROL_WORDS] {
    let mut result = padded::<CONTROL_WORDS>(&values[..values.len().min(76)]);
    result[76..78].copy_from_slice(&frame.origin.map(|value| value as f32));
    result[78..80]
        .copy_from_slice(&aux.map_or([0.0; 2], |area| area.origin.map(|value| value as f32)));
    result[80..82]
        .copy_from_slice(&target.map_or([0.0; 2], |area| area.origin.map(|value| value as f32)));
    result[82..84].copy_from_slice(&table);
    result
}

pub fn field_rect(rect: [f64; 4], canvas_origin: [f64; 2], size: [u32; 2]) -> Option<[f32; 4]> {
    if size.contains(&0) {
        return None;
    }
    let [x, y, w, h] = rect;
    let tw = w / f64::from(size[0]);
    let th = h / f64::from(size[1]);
    Some([
        (x + canvas_origin[0] - tw) as f32,
        (y + canvas_origin[1] - th) as f32,
        (w + 2.0 * tw) as f32,
        (h + 2.0 * th) as f32,
    ])
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum PathStep {
    Move([f64; 2]),
    Line([f64; 2]),
    Quad([f64; 2], [f64; 2]),
    Cubic([f64; 2], [f64; 2], [f64; 2]),
    Close,
}

pub fn local_steps(steps: &[PathStep], rect: [f64; 4]) -> Vec<PathStep> {
    let point = |[x, y]: [f64; 2]| [x - rect[0], rect[1] + rect[3] - y];
    steps
        .iter()
        .map(|step| match *step {
            PathStep::Move(a) => PathStep::Move(point(a)),
            PathStep::Line(a) => PathStep::Line(point(a)),
            PathStep::Quad(a, b) => PathStep::Quad(point(a), point(b)),
            PathStep::Cubic(a, b, c) => PathStep::Cubic(point(a), point(b), point(c)),
            PathStep::Close => PathStep::Close,
        })
        .collect()
}

fn uniform<const N: usize>(values: &[f32]) -> Binding {
    Binding::Uniform(padded::<N>(values).into())
}

pub fn image_hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, byte| {
        (hash ^ u64::from(*byte)).wrapping_mul(0x0000_0100_0000_01b3)
    })
}

pub struct Pyramid {
    pub capture_size: [u32; 2],
    pub capture_origin: [i32; 2],
    pub capture_pixel: f64,
    pub capture_half: bool,
    pub downsample_capture: bool,
    pub y_up: bool,
    pub source_offset: [i32; 2],
    pub edge_mode: i32,
    pub levels: Option<PyramidLevels>,
}

pub struct PyramidLevels {
    pub stored: Texture,
    pub base: Option<[u32; 2]>,
    pub blur: Option<(u32, [u32; 2])>,
    pub downsample: Vec<(u32, [u32; 2])>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FieldImage {
    Distance,
    Seeds,
    SpareSeeds,
    Across,
    Blurred,
}

pub enum FieldPass<'a> {
    Exact(&'a [f32]),
    Edges(FieldImage),
    Jump(u32, FieldImage, FieldImage),
    Nearest(FieldImage),
    Blur([f32; 3], FieldImage, FieldImage),
    Gradients,
}

pub struct PathPlan<'a> {
    pub images: &'a [FieldImage],
    pub passes: &'a [FieldPass<'a>],
    pub coverage: Option<&'a [u8]>,
}

pub struct PathField<'a> {
    pub rect: [f64; 4],
    pub scale: f64,
    pub distances: [f64; 2],
    pub plan: PathPlan<'a>,
}

pub fn field_size(rect: [f64; 4], scale: f64) -> Option<[u32; 2]> {
    let size = [rect[2], rect[3]].map(|side| (side * scale).round());
    size.iter()
        .all(|side| (3.0..=4096.0).contains(side))
        .then(|| size.map(|side| side as u32))
}

pub enum FieldMember<'a> {
    Rounded(&'a [f32]),
    Path(PathPlan<'a>),
}

pub struct UnionPart<'a> {
    pub size: [u32; 2],
    pub parameters: [f32; 4],
    pub member: FieldMember<'a>,
}

pub struct UnionField<'a> {
    pub rect: [f64; 4],
    pub size: [u32; 2],
    pub scale: f64,
    pub distances: [f64; 2],
    pub parts: &'a [UnionPart<'a>],
}

pub enum Shape<'a> {
    Analytic,
    Path(PathField<'a>),
    Group(UnionField<'a>),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Parts(pub u8);

impl Parts {
    pub const BODY: Self = Self(1);
    pub const FRINGE: Self = Self(2);
    pub const RIM: Self = Self(4);
    pub const WHOLE: Self = Self(7);

    pub fn contains(self, part: Self) -> bool {
        self.0 & part.0 == part.0
    }
}

pub struct Content<'a> {
    pub rgba: &'a [u8],
    pub size: [u32; 2],
    pub values: &'a [f32],
}

pub enum Foreground<'a> {
    Content(Content<'a>),
    Frame(&'a [f32]),
}

pub struct Glass<'a> {
    pub crop: Frame,
    pub root_size: [u32; 2],
    pub canvas_origin: [f64; 2],
    pub enabled: bool,
    pub has_elements: bool,
    pub has_content: bool,
    pub pyramid: &'a Pyramid,
    pub uniforms: &'a [f32],
    pub lit_uniforms: Option<&'a [f32]>,
    pub shape: Shape<'a>,
    pub lit_field: Option<UnionField<'a>>,
    pub tint: Option<&'a [f32]>,
    pub fill: Option<&'a [f32]>,
    pub foreground: Option<Foreground<'a>>,
    pub rim: Option<&'a [f32]>,
    pub rim_with_opacity: Option<&'a [f32]>,
    pub opacity: Option<f64>,
    pub parts: Parts,
    pub press: &'a [Vibrant<'a>],
}

pub struct Mask<'a> {
    pub coverage: &'a [u8],
    pub size: [u32; 2],
    pub rect: [f64; 4],
}

pub struct ShadowTable<'a> {
    pub side: u32,
    pub offset: [f32; 2],
    pub texels: &'a [u8],
}

pub struct Vibrant<'a> {
    pub values: &'a [f32],
    pub shape: Option<[f64; 4]>,
    pub clip: Option<[f64; 4]>,
    pub existing_mask: bool,
    pub mask: Option<Mask<'a>>,
    pub shadow_table: Option<ShadowTable<'a>>,
    pub scale: f64,
    pub glow: bool,
    pub direct: bool,
}

pub fn press_point(origin: [f64; 2], point: [f64; 2], scale: f64) -> [f64; 2] {
    std::array::from_fn(|axis| origin[axis] + point[axis] * scale)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BuildError;

pub type BuildResult<T> = Result<T, BuildError>;

#[derive(Clone, Copy)]
struct Field {
    image: usize,
    rect: [f32; 4],
}

pub struct Builder<'a> {
    pub frame: Frame,
    textures: Vec<Texture>,
    images: Vec<Image>,
    steps: Vec<Step>,
    bounds: Option<PixelBox>,
    failed: bool,
    noise: &'a [u8],
    noise_side: u32,
}

impl<'a> Builder<'a> {
    pub fn new(frame: Frame, noise_side: u32, noise: &'a [u8]) -> Self {
        Self {
            frame,
            textures: Vec::new(),
            images: Vec::new(),
            steps: Vec::new(),
            bounds: None,
            failed: false,
            noise,
            noise_side,
        }
    }

    pub fn finish(self) -> Option<Program> {
        if self.failed || self.steps.is_empty() {
            return None;
        }
        let program = Program {
            bounds: self.bounds?.area(),
            textures: self.textures,
            images: self.images,
            steps: self.steps,
        };
        program.is_valid().then_some(program)
    }

    pub fn cover(&mut self, area: PixelBox) {
        self.bounds = Some(self.bounds.map_or(area, |bounds| bounds.union(area)));
    }

    pub fn texture(&mut self, texture: Texture) -> usize {
        let index = self.textures.len();
        self.textures.push(texture);
        index
    }

    pub fn image(&mut self, texture: Texture, content: ImageContent) -> BuildResult<usize> {
        let mut writer = Writer::default();
        writer.texture(texture);
        match &content {
            ImageContent::Pixels(bytes) => {
                writer.word(0);
                writer.0.extend(bytes);
            }
            ImageContent::Steps { textures, steps } => {
                writer.word(1);
                for texture in textures {
                    writer.texture(*texture);
                }
                for step in steps {
                    writer
                        .step(
                            step,
                            Some(&|index| self.images.get(index).map(|image| image.id)),
                        )
                        .ok_or(BuildError)?;
                }
            }
        }
        let id = image_hash(&writer.0);
        if let Some(index) = self.images.iter().position(|image| {
            image.id == id && image.texture == texture && image.content == content
        }) {
            return Ok(index);
        }
        let index = self.images.len();
        self.images.push(Image {
            id,
            texture,
            content,
        });
        Ok(index)
    }

    pub fn pixels(&mut self, texture: Texture, data: &[u8]) -> BuildResult<usize> {
        self.image(texture, ImageContent::Pixels(data.into()))
    }

    fn no_field(&mut self) -> BuildResult<usize> {
        self.pixels(Texture::new([1; 2], Format::Rgba16), &[0; 8])
    }

    pub fn draw(
        &mut self,
        shader: Shader,
        entry: Entry,
        bindings: Vec<Binding>,
        target: Target,
        blend: Blend,
        area: Option<PixelBox>,
    ) {
        self.steps.push(Step {
            shader,
            entry,
            target,
            bindings,
            action: Action::Draw {
                blend,
                first: 0,
                count: 3,
                area: area.map(PixelBox::area),
            },
        });
        if target == Target::Frame
            && let Some(area) = area
        {
            self.cover(area);
        }
    }

    pub fn pyramid(&mut self, pyramid: &Pyramid, root_size: [u32; 2]) -> Binding {
        let capture = self.texture(Texture::new(
            pyramid.capture_size,
            if pyramid.capture_half {
                Format::Rgba16
            } else {
                Format::Rgba8
            },
        ));
        let stored = pyramid
            .levels
            .as_ref()
            .map_or(capture, |levels| self.texture(levels.stored));
        let [w, h] = pyramid.capture_size.map(|value| value as f32);
        let [x, y] = pyramid.capture_origin;
        let y_up = u8::from(pyramid.y_up) as f32;
        let parameters = [
            x as f32,
            y as f32,
            w,
            h,
            pyramid.capture_pixel as f32,
            u8::from(pyramid.downsample_capture) as f32,
            root_size[0] as f32,
            root_size[1] as f32,
            y_up,
            self.frame.origin[0] as f32,
            self.frame.origin[1] as f32,
        ];
        self.steps.push(pyramid_step(
            if pyramid.capture_half {
                Shader::Pyramid16
            } else {
                Shader::Pyramid8
            },
            Entry::Capture,
            Binding::Frame,
            Target::Texture(capture, 0),
            pyramid.capture_size,
            &parameters,
        ));
        let rect = [
            f64::from(x) * pyramid.capture_pixel,
            f64::from(y) * pyramid.capture_pixel,
            f64::from(pyramid.capture_size[0]) * pyramid.capture_pixel,
            f64::from(pyramid.capture_size[1]) * pyramid.capture_pixel,
        ];
        if let Some(area) = self.frame.pixel_box(rect, 1.0, 2, true) {
            self.cover(area);
        }
        if let Some(levels) = &pyramid.levels {
            for (entry, level) in [
                (Entry::CopyBase, levels.base.map(|size| (0, size))),
                (Entry::CopyBlur, levels.blur),
            ] {
                if let Some((mip, size)) = level {
                    let values = [
                        pyramid.source_offset[0] as f32,
                        pyramid.source_offset[1] as f32,
                        (i64::from(pyramid.capture_size[0]) - 1) as f32,
                        (i64::from(pyramid.capture_size[1]) - 1) as f32,
                        size[0] as f32,
                        size[1] as f32,
                        pyramid.edge_mode as f32,
                        y_up,
                        h,
                    ];
                    self.steps.push(pyramid_step(
                        Shader::Pyramid8,
                        entry,
                        Binding::Texture(capture),
                        Target::Texture(stored, mip),
                        size,
                        &values,
                    ));
                }
            }
            for &(mip, size) in &levels.downsample {
                let [w, h] = size.map(|value| value as f32);
                self.steps.push(pyramid_step(
                    Shader::Pyramid8,
                    Entry::Downsample,
                    Binding::Mip(stored, mip.saturating_sub(1)),
                    Target::Texture(stored, mip),
                    size,
                    &[w, h, 1.0 / w, 1.0 / h, y_up],
                ));
            }
        }
        Binding::Texture(stored)
    }

    fn scene_uniforms(&self, values: &[f32], offset: [u32; 2]) -> [f32; SCENE_WORDS] {
        let mut values = padded::<SCENE_WORDS>(values);
        for axis in 0..2 {
            values[134 + axis] =
                (i64::from(self.frame.origin[axis]) + i64::from(offset[axis])) as f32;
        }
        values
    }

    fn glass_bindings(
        &mut self,
        source: Binding,
        scene: [f32; SCENE_WORDS],
        values: &[f32],
        field: Option<Field>,
    ) -> BuildResult<Vec<Binding>> {
        let (image, rect) = match field {
            Some(field) => (field.image, field.rect),
            None => (self.no_field()?, [0.0, 0.0, 1.0, 1.0]),
        };
        Ok(vec![
            source,
            Binding::LinearSampler,
            Binding::Uniform(scene.into()),
            uniform::<52>(values),
            Binding::Image(image),
            Binding::Uniform(rect.into()),
        ])
    }

    fn controls(
        &mut self,
        source: Binding,
        scene: [f32; SCENE_WORDS],
        values: &[f32],
        params: [f32; CONTROL_WORDS],
        aux: Option<Binding>,
        field: Option<Field>,
    ) -> BuildResult<Vec<Binding>> {
        let mut bindings = self.glass_bindings(source, scene, values, field)?;
        let aux = match aux {
            Some(aux) => aux,
            None => Binding::Image(self.no_field()?),
        };
        let noise = self.pixels(Texture::new([self.noise_side; 2], Format::R8), self.noise)?;
        bindings.extend([
            uniform::<CONTROL_WORDS>(&params),
            aux,
            Binding::Image(noise),
        ]);
        Ok(bindings)
    }

    pub fn composite(
        &mut self,
        texture: usize,
        area: PixelBox,
        opacity: f64,
        hardware: bool,
    ) -> BuildResult<()> {
        let params = control_parameters(self.frame, &[opacity as f32], Some(area), None, [0.0; 2]);
        let bindings = self.controls(
            Binding::Frame,
            [0.0; SCENE_WORDS],
            &[],
            params,
            Some(Binding::Texture(texture)),
            None,
        )?;
        let (entry, blend) = if hardware {
            (Entry::Over, Blend::SourceOver)
        } else {
            (Entry::Group, Blend::Replace)
        };
        self.draw(
            Shader::Controls,
            entry,
            bindings,
            Target::Frame,
            blend,
            Some(area),
        );
        Ok(())
    }

    fn mixed(
        &mut self,
        area: PixelBox,
        opacity: Option<f64>,
        body: impl FnOnce(&mut Self) -> BuildResult<()>,
    ) -> BuildResult<()> {
        let Some(opacity) = opacity.filter(|opacity| *opacity < 1.0) else {
            return body(self);
        };
        let kept = self.texture(Texture::new(area.size, Format::Rgba8));
        let values = [
            area.origin[0] as f32,
            area.origin[1] as f32,
            opacity as f32,
            0.0,
        ];
        let field = self.no_field()?;
        self.draw(
            Shader::Opacity,
            Entry::Keep,
            vec![
                Binding::Frame,
                Binding::Image(field),
                Binding::Uniform(values.into()),
            ],
            Target::Texture(kept, 0),
            Blend::Replace,
            None,
        );
        let result = body(self);
        self.draw(
            Shader::Opacity,
            Entry::Mix,
            vec![
                Binding::Frame,
                Binding::Texture(kept),
                Binding::Uniform(values.into()),
            ],
            Target::Frame,
            Blend::Replace,
            Some(area),
        );
        result
    }

    fn path_passes(
        &mut self,
        path: &PathPlan<'_>,
        size: [u32; 2],
        scale: f64,
        distances: [f64; 2],
        target: Target,
        own: &mut Vec<Texture>,
    ) -> BuildResult<Vec<Step>> {
        let first = own.len();
        own.extend(path.images.iter().map(|image| {
            Texture::new(
                size,
                match image {
                    FieldImage::Seeds | FieldImage::SpareSeeds => Format::Rgba8,
                    _ => Format::R32,
                },
            )
        }));
        let mask = if path
            .passes
            .iter()
            .any(|pass| matches!(pass, FieldPass::Edges(_)))
        {
            let coverage = path
                .coverage
                .filter(|coverage| pixel_count(size, 1) == Some(coverage.len()))
                .ok_or(BuildError)?;
            Some(Binding::Image(
                self.pixels(Texture::new(size, Format::R8), coverage)?,
            ))
        } else {
            None
        };
        let index = |image| {
            first
                + path
                    .images
                    .iter()
                    .position(|&item| item == image)
                    .unwrap_or(0)
        };
        let source = |image| Binding::Texture(index(image));
        let into = |image| Target::Texture(index(image), 0);
        let pixel = (1.0 / scale) as f32;
        let mut steps = Vec::with_capacity(path.passes.len());
        for pass in path.passes {
            let (shader, entry, output, bindings) = match *pass {
                FieldPass::Exact(segments) => {
                    let mut storage = [0.0; (SEGMENT_LIMIT + 1) * 4];
                    storage[0] = (segments.len() / 4) as f32;
                    storage[1] = pixel;
                    for (value, &segment) in storage[4..].iter_mut().zip(segments) {
                        *value = segment.clamp(-1e30, 1e30);
                    }
                    (
                        Shader::Sdf,
                        Entry::Path,
                        into(FieldImage::Distance),
                        vec![Binding::Storage(storage.into()), Binding::Target],
                    )
                }
                FieldPass::Edges(output) => (
                    Shader::Flood,
                    Entry::FloodInit,
                    into(output),
                    vec![
                        Binding::Uniform([FIELD_THRESHOLD, 0.0, 0.0, 0.0].into()),
                        Binding::Target,
                        mask.clone().ok_or(BuildError)?,
                    ],
                ),
                FieldPass::Jump(jump, from, to) => (
                    Shader::Flood,
                    Entry::FloodJump,
                    into(to),
                    vec![
                        Binding::Uniform([jump as f32, FIELD_THRESHOLD, 0.0, 0.0].into()),
                        Binding::Target,
                        mask.clone().ok_or(BuildError)?,
                        source(from),
                    ],
                ),
                FieldPass::Nearest(from) => (
                    Shader::Flood,
                    Entry::FloodField,
                    into(FieldImage::Distance),
                    vec![
                        Binding::Uniform([FIELD_THRESHOLD, pixel, 0.0, 0.0].into()),
                        Binding::Target,
                        mask.clone().ok_or(BuildError)?,
                        source(from),
                    ],
                ),
                FieldPass::Blur(values, from, to) => (
                    Shader::Sdf,
                    Entry::Blur,
                    into(to),
                    vec![uniform::<16>(&values), Binding::Target, source(from)],
                ),
                FieldPass::Gradients => (
                    Shader::Sdf,
                    Entry::Gradients,
                    target,
                    vec![
                        uniform::<16>(&distances.map(|value| value as f32)),
                        Binding::Target,
                        source(FieldImage::Distance),
                        source(FieldImage::Blurred),
                    ],
                ),
            };
            steps.push(Step::compute(shader, entry, bindings, output, size));
        }
        Ok(steps)
    }

    fn field(
        &mut self,
        rect: [f64; 4],
        canvas: [f64; 2],
        size: [u32; 2],
        textures: Vec<Texture>,
        steps: Vec<Step>,
    ) -> BuildResult<Field> {
        let rect = field_rect(rect, canvas, size).ok_or(BuildError)?;
        let image = self.image(
            Texture::new(bordered_size(size)?, Format::Rgba16),
            ImageContent::Steps { textures, steps },
        )?;
        Ok(Field { image, rect })
    }

    fn path_field(&mut self, field: &PathField<'_>, canvas: [f64; 2]) -> BuildResult<Field> {
        let size = field_size(field.rect, field.scale).ok_or(BuildError)?;
        let mut own = vec![Texture::new(size, Format::Rgba16)];
        let mut steps = self.path_passes(
            &field.plan,
            size,
            field.scale,
            field.distances,
            Target::Texture(0, 0),
            &mut own,
        )?;
        steps.push(border(0, size)?);
        self.field(field.rect, canvas, size, own, steps)
    }

    fn union_field(&mut self, field: &UnionField<'_>, canvas: [f64; 2]) -> BuildResult<Field> {
        if field.parts.is_empty() {
            return Err(BuildError);
        }
        let own = vec![Texture::new(field.size, Format::Rgba16); 2];
        let mut inner = vec![Step::compute(
            Shader::Sdf,
            Entry::Clear,
            vec![uniform::<16>(&[field.distances[0] as f32]), Binding::Target],
            Target::Texture(0, 0),
            field.size,
        )];
        for (index, part) in field.parts.iter().enumerate() {
            let mut textures = Vec::new();
            let steps = match &part.member {
                FieldMember::Rounded(values) => vec![Step::compute(
                    Shader::Sdf,
                    Entry::Rounded,
                    vec![uniform::<16>(values), Binding::Target],
                    Target::Image,
                    part.size,
                )],
                FieldMember::Path(path) => self.path_passes(
                    path,
                    part.size,
                    field.scale,
                    field.distances,
                    Target::Image,
                    &mut textures,
                )?,
            };
            let made = self.image(
                Texture::new(part.size, Format::Rgba16),
                ImageContent::Steps { textures, steps },
            )?;
            let from = index % 2;
            inner.push(Step::compute(
                Shader::Sdf,
                Entry::Union,
                vec![
                    uniform::<16>(&part.parameters),
                    Binding::Target,
                    Binding::Texture(from),
                    Binding::Image(made),
                ],
                Target::Texture(1 - from, 0),
                field.size,
            ));
        }
        inner.push(border(field.parts.len() % 2, field.size)?);
        self.field(field.rect, canvas, field.size, own, inner)
    }

    pub fn glass(
        &mut self,
        glass: &Glass<'_>,
        before_rim: impl FnOnce(&mut Self) -> BuildResult<()>,
    ) -> BuildResult<()> {
        if !glass.enabled || !glass.has_elements {
            return self.extra(glass, before_rim);
        }
        let Some(area) = self.frame.cropped(glass.crop) else {
            return self.extra(glass, before_rim);
        };
        let result = self.build_glass(glass, area, before_rim);
        self.failed |= result.is_err();
        result
    }

    fn extra(
        &mut self,
        glass: &Glass<'_>,
        before_rim: impl FnOnce(&mut Self) -> BuildResult<()>,
    ) -> BuildResult<()> {
        if glass.parts.contains(Parts::RIM) {
            for press in glass.press {
                let _ = self.vibrant(press);
            }
            before_rim(self)?;
        }
        Ok(())
    }

    fn build_glass(
        &mut self,
        glass: &Glass<'_>,
        area: PixelBox,
        before_rim: impl FnOnce(&mut Self) -> BuildResult<()>,
    ) -> BuildResult<()> {
        let translucent = glass
            .opacity
            .filter(|opacity| *opacity < 1.0 && !glass.has_content);
        if let Some(opacity) = translucent {
            if glass.tint.is_some() || glass.fill.is_some() {
                return self.mixed(area, Some(opacity), |builder| {
                    builder.layers(glass, area, None, before_rim)
                });
            }
            if matches!(glass.shape, Shape::Analytic) && glass.parts == Parts::WHOLE {
                return self.group(glass, area, opacity, before_rim);
            }
        }
        self.layers(glass, area, glass.opacity, before_rim)
    }

    fn layers(
        &mut self,
        glass: &Glass<'_>,
        area: PixelBox,
        opacity: Option<f64>,
        before_rim: impl FnOnce(&mut Self) -> BuildResult<()>,
    ) -> BuildResult<()> {
        let scene = self.scene_uniforms(glass.uniforms, [0; 2]);
        let field = match &glass.shape {
            Shape::Analytic => None,
            Shape::Path(path) => Some(self.path_field(path, glass.canvas_origin)?),
            Shape::Group(union) => Some(self.union_field(union, glass.canvas_origin)?),
        };
        let lit_field = match &glass.lit_field {
            Some(union) if glass.fill.is_some() && matches!(glass.shape, Shape::Group(_)) => {
                Some(self.union_field(union, glass.canvas_origin)?)
            }
            _ => field,
        };
        let overlays = |builder: &mut Self| -> BuildResult<()> {
            for (values, scene, field) in [
                (glass.tint, scene, field),
                (
                    glass.fill,
                    glass
                        .lit_uniforms
                        .map_or(scene, |values| builder.scene_uniforms(values, [0; 2])),
                    lit_field,
                ),
            ] {
                if let Some(values) = values {
                    let bindings = builder.glass_bindings(Binding::Frame, scene, values, field)?;
                    builder.draw(
                        Shader::Overlay,
                        Entry::Tint,
                        bindings,
                        Target::Frame,
                        Blend::Replace,
                        Some(area),
                    );
                }
            }
            Ok(())
        };
        if glass.parts.contains(Parts::BODY) {
            let source = self.pyramid(glass.pyramid, glass.root_size);
            self.mixed(area, opacity, |builder| {
                let bindings = builder.glass_bindings(source, scene, &[], field)?;
                builder.draw(
                    Shader::Body,
                    Entry::Glass,
                    bindings,
                    Target::Frame,
                    Blend::SourceOver,
                    Some(area),
                );
                if glass.has_content {
                    overlays(builder)?;
                }
                Ok(())
            })?;
            if !glass.has_content {
                overlays(self)?;
            }
        }
        if glass.parts.contains(Parts::FRINGE)
            && let Some(foreground) = &glass.foreground
        {
            match foreground {
                Foreground::Content(content) => {
                    if pixel_count(content.size, 4) != Some(content.rgba.len()) {
                        return Err(BuildError);
                    }
                    let picture =
                        self.pixels(Texture::new(content.size, Format::Rgba8), content.rgba)?;
                    let params = control_parameters(self.frame, &[], None, None, [0.0; 2]);
                    let bindings = self.controls(
                        Binding::Image(picture),
                        scene,
                        content.values,
                        params,
                        None,
                        field,
                    )?;
                    self.draw(
                        Shader::Controls,
                        Entry::Foreground,
                        bindings,
                        Target::Frame,
                        Blend::SourceOver,
                        Some(area),
                    );
                }
                Foreground::Frame(values) => {
                    let values = self.foreground_values(values);
                    self.mixed(area, opacity, |builder| {
                        let params = control_parameters(builder.frame, &[], None, None, [0.0; 2]);
                        let bindings = builder.controls(
                            Binding::Frame,
                            scene,
                            &values,
                            params,
                            None,
                            field,
                        )?;
                        builder.draw(
                            Shader::Controls,
                            Entry::Foreground,
                            bindings,
                            Target::Frame,
                            Blend::SourceOver,
                            Some(area),
                        );
                        Ok(())
                    })?;
                }
            }
        }
        self.extra(glass, before_rim)?;
        if glass.parts.contains(Parts::RIM)
            && let Some(rim) = glass.rim
        {
            self.mixed(area, opacity, |builder| {
                let bindings = builder.glass_bindings(Binding::Frame, scene, rim, field)?;
                builder.draw(
                    Shader::Overlay,
                    Entry::Rim,
                    bindings,
                    Target::Frame,
                    Blend::Replace,
                    Some(area),
                );
                Ok(())
            })?;
        }
        Ok(())
    }

    fn foreground_values(&self, values: &[f32]) -> Vec<f32> {
        values
            .iter()
            .copied()
            .chain(self.frame.origin.map(|value| value as f32))
            .collect()
    }

    fn group(
        &mut self,
        glass: &Glass<'_>,
        area: PixelBox,
        opacity: f64,
        before_rim: impl FnOnce(&mut Self) -> BuildResult<()>,
    ) -> BuildResult<()> {
        let source = self.pyramid(glass.pyramid, glass.root_size);
        let off = self.texture(Texture::new(area.size, Format::Rgba8));
        let shifted = self.scene_uniforms(glass.uniforms, area.origin);
        let bindings = self.glass_bindings(source, shifted, &[], None)?;
        self.draw(
            Shader::Body,
            Entry::Glass,
            bindings,
            Target::Texture(off, 0),
            Blend::Replace,
            None,
        );
        self.composite(off, area, opacity, false)?;
        if let Some(Foreground::Frame(values)) = glass.foreground {
            let values = self.foreground_values(values);
            let params = control_parameters(self.frame, &[], None, None, [0.0; 2]);
            let bindings = self.controls(Binding::Frame, shifted, &values, params, None, None)?;
            self.draw(
                Shader::Controls,
                Entry::Foreground,
                bindings,
                Target::Texture(off, 0),
                Blend::Replace,
                None,
            );
            self.composite(off, area, opacity, true)?;
        }
        self.extra(glass, before_rim)?;
        if let Some(rim) = glass.rim_with_opacity {
            let bindings = self.glass_bindings(
                Binding::Frame,
                self.scene_uniforms(glass.uniforms, [0; 2]),
                rim,
                None,
            )?;
            self.draw(
                Shader::Overlay,
                Entry::Rim,
                bindings,
                Target::Frame,
                Blend::Replace,
                Some(area),
            );
        }
        Ok(())
    }

    pub fn vibrant(&mut self, vibrant: &Vibrant<'_>) -> BuildResult<()> {
        let result = self.build_vibrant(vibrant);
        self.failed |= result.is_err();
        result
    }

    fn build_vibrant(&mut self, vibrant: &Vibrant<'_>) -> BuildResult<()> {
        let mut params = padded::<76>(vibrant.values);
        let mut aux = None;
        let mut padded_rect = None;
        let mut table = [0.0; 2];
        if let Some(mask) = &vibrant.mask {
            let (size, bytes, rect) = pad_mask(mask)?;
            let [left, top, right, bottom] = rect_edges(rect);
            params[32..36].copy_from_slice(&[
                left as f32,
                top as f32,
                (right - left) as f32,
                (bottom - top) as f32,
            ]);
            params[36] = 1.0;
            padded_rect = Some(rect);
            aux = Some(Binding::Image(
                self.pixels(Texture::new(size, Format::R8), &bytes)?,
            ));
        } else if vibrant.existing_mask {
            return Err(BuildError);
        } else if let Some(shadow) = &vibrant.shadow_table {
            let size = [shadow.side; 2];
            if pixel_count(size, 1) != Some(shadow.texels.len()) {
                return Err(BuildError);
            }
            aux = Some(Binding::Image(
                self.pixels(Texture::new(size, Format::R8), shadow.texels)?,
            ));
            table = shadow.offset;
        }
        let mut rects = [vibrant.shape, padded_rect, vibrant.clip]
            .into_iter()
            .flatten();
        let area = if let Some(mut reach) = rects.next() {
            for rect in rects {
                let Some(common) = intersection(reach, rect) else {
                    return Ok(());
                };
                reach = common;
            }
            let Some(area) = self.frame.pixel_box(reach, vibrant.scale, 1, true) else {
                return Ok(());
            };
            area
        } else {
            self.frame.whole()
        };
        if vibrant.glow && !vibrant.direct {
            let off = self.texture(Texture::new(area.size, Format::Rgba8));
            let params = control_parameters(self.frame, &params, None, Some(area), table);
            let bindings =
                self.controls(Binding::Frame, [0.0; SCENE_WORDS], &[], params, aux, None)?;
            self.draw(
                Shader::Controls,
                Entry::Vibrant,
                bindings,
                Target::Texture(off, 0),
                Blend::Replace,
                None,
            );
            self.composite(off, area, 1.0, true)?;
        } else {
            let params = control_parameters(self.frame, &params, None, None, table);
            let bindings =
                self.controls(Binding::Frame, [0.0; SCENE_WORDS], &[], params, aux, None)?;
            self.draw(
                Shader::Controls,
                Entry::Vibrant,
                bindings,
                Target::Frame,
                Blend::Replace,
                Some(area),
            );
        }
        Ok(())
    }
}

fn pyramid_step(
    shader: Shader,
    entry: Entry,
    source: Binding,
    target: Target,
    size: [u32; 2],
    values: &[f32],
) -> Step {
    Step::compute(
        shader,
        entry,
        vec![
            source,
            Binding::Target,
            uniform::<16>(values),
            Binding::LinearSampler,
        ],
        target,
        size,
    )
}

fn bordered_size([width, height]: [u32; 2]) -> BuildResult<[u32; 2]> {
    Ok([
        width.checked_add(2).ok_or(BuildError)?,
        height.checked_add(2).ok_or(BuildError)?,
    ])
}

fn border(index: usize, size: [u32; 2]) -> BuildResult<Step> {
    Ok(Step::compute(
        Shader::Sdf,
        Entry::Border,
        vec![uniform::<16>(&[]), Binding::Target, Binding::Texture(index)],
        Target::Image,
        bordered_size(size)?,
    ))
}

fn pixel_count(size: [u32; 2], channels: usize) -> Option<usize> {
    if size.contains(&0) {
        return None;
    }
    (size[0] as usize)
        .checked_mul(size[1] as usize)?
        .checked_mul(channels)
}

pub fn pad_mask(mask: &Mask<'_>) -> BuildResult<([u32; 2], Vec<u8>, [f64; 4])> {
    if mask.size.iter().any(|side| *side >= MAX_SIDE)
        || pixel_count(mask.size, 1) != Some(mask.coverage.len())
    {
        return Err(BuildError);
    }
    let size = bordered_size(mask.size)?;
    let width = mask.size[0] as usize;
    let stride = size[0] as usize;
    let mut bytes = vec![0; pixel_count(size, 1).ok_or(BuildError)?];
    for (row, source) in mask.coverage.chunks_exact(width).enumerate() {
        let start = (row + 1) * stride + 1;
        bytes[start..start + width].copy_from_slice(source);
    }
    let [left, top, right, bottom] = rect_edges(mask.rect);
    let [w, h] = [right - left, bottom - top];
    let tw = w / f64::from(mask.size[0]);
    let th = h / f64::from(mask.size[1]);
    Ok((
        size,
        bytes,
        [left - tw, top - th, w + 2.0 * tw, h + 2.0 * th],
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn uniform_preserves_float_bits() {
        let nan = f32::from_bits(0xffc1_2345);
        let values = [1.0, -0.0, f32::INFINITY, f32::NEG_INFINITY, nan, 2.5];
        let expected = [1.0, -0.0, 1e30, -1e30, nan, 2.5, 0.0, 0.0];
        assert_eq!(
            padded::<8>(&values).map(f32::to_bits),
            expected.map(f32::to_bits)
        );
        assert_eq!(
            padded::<2>(&values).map(f32::to_bits),
            [1.0_f32, -0.0].map(f32::to_bits)
        );
        let frame = Frame {
            origin: [-20, 4],
            size: [100, 60],
        };
        let aux = PixelBox {
            origin: [8, 6],
            size: [4, 5],
        };
        let values = control_parameters(
            frame,
            &[f32::INFINITY; CONTROL_WORDS],
            Some(aux),
            None,
            [1.0, -1.0],
        );
        assert_eq!(&values[..76], &[1e30; 76]);
        assert_eq!(&values[76..], &[-20.0, 4.0, 8.0, 6.0, 0.0, 0.0, 1.0, -1.0]);
    }

    #[test]
    fn crop_and_boxes_use_frame_coordinates_and_even_floor() {
        let frame = Frame {
            origin: [20, 10],
            size: [100, 60],
        };
        assert_eq!(
            frame.pixel_box([24.25, 20.5, 7.0, 8.0], 1.0, 1, true),
            Some(PixelBox {
                origin: [2, 8],
                size: [11, 12]
            }),
        );
        assert_eq!(
            frame.cropped(Frame {
                origin: [23, 8],
                size: [7, 9]
            }),
            Some(PixelBox {
                origin: [2, 0],
                size: [8, 7]
            }),
        );
        assert!(
            frame
                .pixel_box([f64::NAN, 0.0, 7.0, 9.0], 1.0, 1, true)
                .is_none()
        );
        assert!(
            frame
                .cropped(Frame {
                    origin: [200, 80],
                    size: [6, 6]
                })
                .is_none()
        );
    }

    #[test]
    fn path_coordinates_and_mask_border_are_local() {
        let path = [
            PathStep::Move([11.0, 22.0]),
            PathStep::Cubic([12.0, 23.0], [13.0, 24.0], [14.0, 25.0]),
            PathStep::Close,
        ];
        assert_eq!(
            local_steps(&path, [10.0, 20.0, 5.0, 7.0]),
            [
                PathStep::Move([1.0, 5.0]),
                PathStep::Cubic([2.0, 4.0], [3.0, 3.0], [4.0, 2.0]),
                PathStep::Close
            ],
        );
        let mask = Mask {
            coverage: &[1, 2, 3, 4, 5, 6],
            size: [3, 2],
            rect: [4.0, 6.0, 12.0, 8.0],
        };
        let (size, bytes, rect) = pad_mask(&mask).unwrap();
        assert_eq!(size, [5, 4]);
        assert_eq!(rect, [0.0, 2.0, 20.0, 16.0]);
        assert_eq!(
            bytes,
            [0, 0, 0, 0, 0, 0, 1, 2, 3, 0, 0, 4, 5, 6, 0, 0, 0, 0, 0, 0]
        );
        assert_eq!(
            field_rect([4.0, 6.0, 12.0, 8.0], [3.0, 5.0], [3, 2]),
            Some([3.0, 7.0, 20.0, 16.0])
        );
    }

    #[test]
    fn empty_program_and_missing_flood_coverage_are_rejected() {
        let frame = Frame::window([32, 32]);
        assert!(Builder::new(frame, 1, &[0]).finish().is_none());
        let pyramid = Pyramid {
            capture_size: [32, 32],
            capture_origin: [0; 2],
            capture_pixel: 1.0,
            capture_half: false,
            downsample_capture: false,
            y_up: false,
            source_offset: [0; 2],
            edge_mode: 0,
            levels: None,
        };
        let shape = Shape::Path(PathField {
            rect: [2.0, 3.0, 12.0, 13.0],
            scale: 1.0,
            distances: [16.0, -6.0],
            plan: PathPlan {
                images: &[FieldImage::Distance, FieldImage::Seeds],
                passes: &[FieldPass::Edges(FieldImage::Seeds)],
                coverage: None,
            },
        });
        let glass = Glass {
            crop: frame,
            root_size: frame.size,
            canvas_origin: [0.0; 2],
            enabled: true,
            has_elements: true,
            has_content: false,
            pyramid: &pyramid,
            uniforms: &[],
            lit_uniforms: None,
            shape,
            lit_field: None,
            tint: None,
            fill: None,
            foreground: None,
            rim: None,
            rim_with_opacity: None,
            opacity: None,
            parts: Parts::WHOLE,
            press: &[],
        };
        let mut builder = Builder::new(frame, 1, &[0]);
        assert_eq!(builder.glass(&glass, |_| Ok(())), Err(BuildError));
        assert!(builder.finish().is_none());
    }

    #[test]
    fn images_deduplicate_and_invalid_mip_fails_finish() {
        let mut builder = Builder::new(Frame::window([24; 2]), 1, &[0]);
        let image_texture = Texture::new([1; 2], Format::R8);
        assert_eq!(builder.pixels(image_texture, &[12]), Ok(0));
        assert_eq!(builder.pixels(image_texture, &[12]), Ok(0));
        assert_eq!(builder.pixels(image_texture, &[13]), Ok(1));
        let index = builder.texture(Texture::new([16; 2], Format::Rgba8));
        builder.draw(
            Shader::Body,
            Entry::Glass,
            vec![Binding::Mip(index, 2)],
            Target::Frame,
            Blend::SourceOver,
            Some(PixelBox {
                origin: [0; 2],
                size: [16; 2],
            }),
        );
        assert!(builder.finish().is_none());
    }
}
