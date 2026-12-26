use std::cmp::max;

pub const MAGIC: u32 = 0x4c47_4c31;
pub const MAX_SIDE: u32 = 16_384;
const MAX_TEXTURES: usize = 64;
const MAX_IMAGES: usize = 64;
const MAX_STEPS: usize = 256;
const MAX_BYTES: usize = 64 << 20;
const GROUP_SIDE: u32 = 8;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum Shader {
    Body = 1,
    Overlay,
    Controls,
    Pyramid8,
    Pyramid16,
    Sdf,
    Opacity,
    Flood,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum Entry {
    Glass = 1,
    Tint,
    Rim,
    Vibrant,
    Group,
    Over,
    Clip,
    Displace,
    Foreground,
    Capture,
    CopyBase,
    CopyBlur,
    Downsample,
    Path,
    Blur,
    Gradients,
    Rounded,
    Clear,
    Union,
    Border,
    Keep,
    Mix,
    FloodInit,
    FloodJump,
    FloodField,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum Format {
    Rgba8,
    Rgba16,
    R32,
    R8,
}

impl Shader {
    pub const ALL: [Self; 8] = [
        Self::Body,
        Self::Overlay,
        Self::Controls,
        Self::Pyramid8,
        Self::Pyramid16,
        Self::Sdf,
        Self::Opacity,
        Self::Flood,
    ];
}

impl Entry {
    pub const ALL: [Self; 25] = [
        Self::Glass,
        Self::Tint,
        Self::Rim,
        Self::Vibrant,
        Self::Group,
        Self::Over,
        Self::Clip,
        Self::Displace,
        Self::Foreground,
        Self::Capture,
        Self::CopyBase,
        Self::CopyBlur,
        Self::Downsample,
        Self::Path,
        Self::Blur,
        Self::Gradients,
        Self::Rounded,
        Self::Clear,
        Self::Union,
        Self::Border,
        Self::Keep,
        Self::Mix,
        Self::FloodInit,
        Self::FloodJump,
        Self::FloodField,
    ];

    pub const fn name(self) -> &'static str {
        match self {
            Self::Glass => "glass_frag",
            Self::Tint => "tint_frag",
            Self::Rim => "rim_frag",
            Self::Vibrant => "vibrant_frag",
            Self::Group => "group_frag",
            Self::Over => "over_frag",
            Self::Clip => "clip_frag",
            Self::Displace => "displace_frag",
            Self::Foreground => "foreground_frag",
            Self::Capture => "lg_capture",
            Self::CopyBase => "lg_copy_base",
            Self::CopyBlur => "lg_copy_blur",
            Self::Downsample => "lg_downsample",
            Self::Path => "path_cs",
            Self::Blur => "blur_cs",
            Self::Gradients => "gradients_cs",
            Self::Rounded => "rounded_cs",
            Self::Clear => "clear_cs",
            Self::Union => "union_cs",
            Self::Border => "border_cs",
            Self::Keep => "keep_frag",
            Self::Mix => "mix_frag",
            Self::FloodInit => "flood_init_cs",
            Self::FloodJump => "flood_jump_cs",
            Self::FloodField => "flood_field_cs",
        }
    }
}

impl Format {
    pub const ALL: [Self; 4] = [Self::Rgba8, Self::Rgba16, Self::R32, Self::R8];

    pub const fn bytes_per_texel(self) -> usize {
        match self {
            Self::Rgba8 | Self::R32 => 4,
            Self::Rgba16 => 8,
            Self::R8 => 1,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Texture {
    pub size: [u32; 2],
    pub format: Format,
    pub mips: u32,
}

impl Texture {
    pub fn new(size: [u32; 2], format: Format) -> Self {
        Self {
            size,
            format,
            mips: 1,
        }
    }

    pub fn is_usable(self) -> bool {
        self.size.iter().all(|side| (1..=MAX_SIDE).contains(side))
            && (1..=15).contains(&self.mips)
            && max(self.size[0], self.size[1]) >> (self.mips - 1) > 0
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Target {
    Frame,
    Texture(usize, u32),
    Image,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Binding {
    Frame,
    Texture(usize),
    Mip(usize, u32),
    Image(usize),
    LinearSampler,
    Uniform(Vec<f32>),
    Storage(Vec<f32>),
    Target,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum Blend {
    Replace,
    SourceOver,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Action {
    Compute([u32; 2]),
    Draw {
        blend: Blend,
        first: u32,
        count: u32,
        area: Option<[f32; 4]>,
    },
}

#[derive(Clone, Debug, PartialEq)]
pub struct Step {
    pub shader: Shader,
    pub entry: Entry,
    pub target: Target,
    pub action: Action,
    pub bindings: Vec<Binding>,
}

impl Step {
    pub fn compute(
        shader: Shader,
        entry: Entry,
        bindings: Vec<Binding>,
        target: Target,
        size: [u32; 2],
    ) -> Self {
        Self {
            shader,
            entry,
            target,
            action: Action::Compute(size.map(|side| side.div_ceil(GROUP_SIDE))),
            bindings,
        }
    }

    pub fn is_valid(&self, textures: &[Texture], images: usize, in_image: bool) -> bool {
        let level = |index: usize, mip: u32| {
            textures
                .get(index)
                .is_some_and(|texture| mip < texture.mips)
        };
        let target_valid = match self.target {
            Target::Frame => !in_image && matches!(self.action, Action::Draw { area: Some(_), .. }),
            Target::Texture(index, mip) => {
                level(index, mip) && textures[index].format != Format::R8
            }
            Target::Image => in_image,
        };
        let action_valid = match self.action {
            Action::Compute(size) => size.iter().all(|side| (1..=MAX_SIDE).contains(side)),
            Action::Draw {
                first, count, area, ..
            } => {
                first <= 1024
                    && (1..=1024).contains(&count)
                    && area.is_none_or(|area| {
                        area.iter()
                            .all(|value| (0.0..=MAX_SIDE as f32).contains(value))
                    })
            }
        };
        target_valid
            && action_valid
            && self.bindings.len() <= 16
            && self.bindings.iter().all(|binding| match binding {
                Binding::Frame => !in_image,
                Binding::Texture(index) => *index < textures.len(),
                Binding::Mip(index, mip) => level(*index, *mip),
                Binding::Image(index) => *index < images,
                Binding::LinearSampler | Binding::Target => true,
                Binding::Uniform(values) | Binding::Storage(values) => {
                    (1..=1 << 16).contains(&values.len())
                }
            })
    }

    pub fn byte_count(&self) -> usize {
        let header = match self.action {
            Action::Compute(_) => 36_usize,
            Action::Draw { .. } => 60,
        };
        self.bindings.iter().fold(header, |size, binding| {
            size.saturating_add(match binding {
                Binding::Frame | Binding::LinearSampler | Binding::Target => 4,
                Binding::Texture(_) | Binding::Image(_) => 8,
                Binding::Mip(..) => 12,
                Binding::Uniform(values) | Binding::Storage(values) => {
                    values.len().saturating_mul(4).saturating_add(8)
                }
            })
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum ImageContent {
    Pixels(Vec<u8>),
    Steps {
        textures: Vec<Texture>,
        steps: Vec<Step>,
    },
}

#[derive(Clone, Debug, PartialEq)]
pub struct Image {
    pub id: u64,
    pub texture: Texture,
    pub content: ImageContent,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Program {
    pub bounds: [f32; 4],
    pub textures: Vec<Texture>,
    pub images: Vec<Image>,
    pub steps: Vec<Step>,
}

fn step_bytes(steps: &[Step]) -> usize {
    steps
        .iter()
        .fold(0_usize, |size, step| size.saturating_add(step.byte_count()))
}

impl Program {
    pub fn is_valid(&self) -> bool {
        if !self
            .bounds
            .iter()
            .all(|value| value.is_finite() && value.abs() <= 1e6)
            || self.images.len() > MAX_IMAGES
            || !valid_steps(&self.textures, &self.steps, self.images.len(), false)
        {
            return false;
        }
        self.images.iter().enumerate().all(|(index, image)| {
            if !image.texture.is_usable() || image.texture.mips != 1 {
                return false;
            }
            match &image.content {
                ImageContent::Pixels(bytes) => {
                    let [width, height] = image.texture.size.map(|value| value as usize);
                    bytes.len() == width * height * image.texture.format.bytes_per_texel()
                }
                ImageContent::Steps { textures, steps } => {
                    valid_steps(textures, steps, index, true)
                }
            }
        }) && self.byte_count() <= MAX_BYTES
    }

    pub fn byte_count(&self) -> usize {
        let initial = 32_usize.saturating_add(self.textures.len().saturating_mul(16));
        let total = self.images.iter().fold(initial, |size, image| {
            let content = match &image.content {
                ImageContent::Pixels(pixels) => {
                    pixels.len().div_ceil(4).saturating_mul(4).saturating_add(4)
                }
                ImageContent::Steps { textures, steps } => textures
                    .len()
                    .saturating_mul(16)
                    .saturating_add(8)
                    .saturating_add(step_bytes(steps)),
            };
            size.saturating_add(28).saturating_add(content)
        });
        total.saturating_add(step_bytes(&self.steps))
    }

    pub fn encoded(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let mut writer = Writer(Vec::with_capacity(self.byte_count()));
        writer.word(MAGIC);
        writer.values(&self.bounds);
        for count in [self.textures.len(), self.images.len(), self.steps.len()] {
            writer.word(count as u32);
        }
        for texture in &self.textures {
            writer.texture(*texture);
        }
        for image in &self.images {
            writer.0.extend(image.id.to_le_bytes());
            writer.texture(image.texture);
            match &image.content {
                ImageContent::Pixels(bytes) => {
                    writer.words([0, bytes.len() as u32]);
                    writer.0.extend_from_slice(bytes);
                    writer.0.resize(writer.0.len().next_multiple_of(4), 0);
                }
                ImageContent::Steps { textures, steps } => {
                    writer.words([1, textures.len() as u32]);
                    for texture in textures {
                        writer.texture(*texture);
                    }
                    writer.word(steps.len() as u32);
                    for step in steps {
                        writer.step(step, None)?;
                    }
                }
            }
        }
        for step in &self.steps {
            writer.step(step, None)?;
        }
        Some(writer.0)
    }
}

fn valid_steps(textures: &[Texture], steps: &[Step], images: usize, in_image: bool) -> bool {
    textures.len() <= MAX_TEXTURES
        && steps.len() <= MAX_STEPS
        && textures.iter().all(|texture| texture.is_usable())
        && steps
            .iter()
            .all(|step| step.is_valid(textures, images, in_image))
}

#[derive(Default)]
pub(crate) struct Writer(pub(crate) Vec<u8>);

impl Writer {
    pub(crate) fn word(&mut self, value: u32) {
        self.0.extend_from_slice(&value.to_le_bytes());
    }

    fn words<const N: usize>(&mut self, values: [u32; N]) {
        for value in values {
            self.word(value);
        }
    }

    fn values(&mut self, values: &[f32]) {
        for value in values {
            self.word(value.to_bits());
        }
    }

    pub(crate) fn texture(&mut self, texture: Texture) {
        self.words([
            texture.size[0],
            texture.size[1],
            texture.format as u32,
            texture.mips,
        ]);
    }

    pub(crate) fn step(
        &mut self,
        step: &Step,
        names: Option<&dyn Fn(usize) -> Option<u64>>,
    ) -> Option<()> {
        self.words([
            u32::from(matches!(step.action, Action::Draw { .. })),
            step.shader as u32,
            step.entry as u32,
        ]);
        self.words(match step.target {
            Target::Frame => [0, 0, 0],
            Target::Texture(index, mip) => [1, index as u32, mip],
            Target::Image => [2, 0, 0],
        });
        match step.action {
            Action::Compute(size) => self.words(size),
            Action::Draw {
                blend,
                first,
                count,
                area,
            } => {
                self.words([blend as u32, first, count, u32::from(area.is_some())]);
                self.values(&area.unwrap_or([0.0; 4]));
            }
        }
        self.word(step.bindings.len() as u32);
        for binding in &step.bindings {
            match binding {
                Binding::Frame => self.word(0),
                Binding::Texture(index) => self.words([1, *index as u32]),
                Binding::Mip(index, mip) => self.words([2, *index as u32, *mip]),
                Binding::Image(index) => {
                    self.word(3);
                    if let Some(names) = names {
                        self.0.extend(names(*index)?.to_le_bytes());
                    } else {
                        self.word(*index as u32);
                    }
                }
                Binding::LinearSampler => self.word(4),
                Binding::Uniform(values) | Binding::Storage(values) => {
                    self.words([
                        if matches!(binding, Binding::Uniform(_)) {
                            5
                        } else {
                            6
                        },
                        values.len() as u32,
                    ]);
                    self.values(values);
                }
                Binding::Target => self.word(7),
            }
        }
        Some(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const EMPTY: Program = Program {
        bounds: [0.0; 4],
        textures: vec![],
        images: vec![],
        steps: vec![],
    };
    const PIXEL: Texture = Texture {
        size: [3, 1],
        format: Format::R8,
        mips: 1,
    };

    #[test]
    fn сериализация_сохраняет_биты_float_и_порядок_полей() {
        let payload = [
            1.0,
            -0.0,
            f32::INFINITY,
            f32::NEG_INFINITY,
            f32::from_bits(0x7fc0_1234),
        ];
        let bindings = [
            Binding::Uniform(payload.to_vec()),
            Binding::Storage(payload.to_vec()),
            Binding::Image(0),
        ];
        let step = Step {
            shader: Shader::Body,
            entry: Entry::Glass,
            target: Target::Frame,
            action: Action::Draw {
                blend: Blend::Replace,
                first: 0,
                count: 3,
                area: None,
            },
            bindings: bindings.into(),
        };
        let mut writer = Writer::default();
        writer
            .step(&step, Some(&|_| Some(0x0102_0304_0506_0708)))
            .expect("идентификатор изображения");
        let words = writer
            .0
            .as_chunks::<4>()
            .0
            .iter()
            .map(|word| u32::from_le_bytes(*word))
            .collect::<Vec<_>>();
        assert_eq!(&words[..15], &[1, 1, 1, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 3]);
        let float_bits = payload.map(f32::to_bits);
        assert_eq!(&words[15..17], &[5, 5]);
        assert_eq!(&words[17..22], &float_bits);
        assert_eq!(&words[22..24], &[6, 5]);
        assert_eq!(&words[24..29], &float_bits);
        assert_eq!(&words[29..], &[3, 0x0506_0708, 0x0102_0304]);
        assert_eq!(writer.0.len(), step.byte_count() + 4);
    }

    #[test]
    fn записывает_вложенное_изображение_после_дополнения_пикселей() {
        let inner_bindings = [Binding::Image(0)];
        let inner = Step {
            shader: Shader::Sdf,
            entry: Entry::Path,
            target: Target::Image,
            action: Action::Compute([3, 1]),
            bindings: inner_bindings.into(),
        };
        let images = [
            Image {
                id: 0x1234_5678_90ab_cdef,
                texture: PIXEL,
                content: ImageContent::Pixels(vec![7, 8, 9]),
            },
            Image {
                id: 2,
                texture: PIXEL,
                content: ImageContent::Steps {
                    textures: vec![],
                    steps: vec![inner],
                },
            },
        ];
        let mut program = Program {
            images: images.into(),
            ..EMPTY
        };
        let encoded = program.encoded().unwrap();
        assert_eq!(&encoded[..4], &MAGIC.to_le_bytes());
        assert_eq!(&encoded[32..40], &program.images[0].id.to_le_bytes());
        assert_eq!(&encoded[64..68], &[7, 8, 9, 0]);
        assert_eq!(&encoded[68..76], &program.images[1].id.to_le_bytes());
        assert_eq!(&encoded[encoded.len() - 8..], &[3, 0, 0, 0, 0, 0, 0, 0]);
        assert_eq!(encoded.len(), program.byte_count());

        let ImageContent::Steps { steps, .. } = &mut program.images[1].content else {
            panic!("ожидалось вложенное изображение");
        };
        steps[0].bindings = vec![Binding::Image(1)];
        assert!(!program.is_valid());
    }

    #[test]
    fn проверяет_границы_ресурсов_и_значений() {
        let texture = Texture {
            size: [MAX_SIDE, 1],
            format: Format::R32,
            mips: 15,
        };
        assert!(texture.is_usable());
        assert!(
            !Texture {
                mips: 16,
                ..texture
            }
            .is_usable()
        );
        assert!(
            !Texture {
                size: [MAX_SIDE + 1, 1],
                ..texture
            }
            .is_usable()
        );
        assert!(
            !Texture {
                size: [8192, 1],
                ..texture
            }
            .is_usable()
        );
        assert!(
            !Program {
                bounds: [f32::NAN; 4],
                ..EMPTY
            }
            .is_valid()
        );
        assert!(
            !Program {
                bounds: [1_000_000.0_f32.next_up(); 4],
                ..EMPTY
            }
            .is_valid()
        );
        assert!(
            Program {
                bounds: [-1e6, 1e6, 0.0, -0.0],
                ..EMPTY
            }
            .is_valid()
        );

        let binding = Binding::Mip(0, 14);
        let step = Step {
            shader: Shader::Body,
            entry: Entry::Glass,
            target: Target::Frame,
            action: Action::Draw {
                blend: Blend::SourceOver,
                first: 1024,
                count: 1024,
                area: Some([MAX_SIDE as f32; 4]),
            },
            bindings: vec![binding.clone()],
        };
        assert!(step.is_valid(&[texture], 0, false));
        assert!(!step.is_valid(&[texture], 0, true));
        assert!(
            !Step {
                bindings: vec![binding; 17],
                ..step.clone()
            }
            .is_valid(&[texture], 0, false)
        );
        assert!(
            !Step {
                target: Target::Texture(0, 0),
                ..step.clone()
            }
            .is_valid(&[PIXEL], 0, false)
        );
        let no_area = Action::Draw {
            blend: Blend::Replace,
            first: 0,
            count: 3,
            area: None,
        };
        assert!(
            !Step {
                action: no_area,
                ..step.clone()
            }
            .is_valid(&[texture], 0, false)
        );
    }

    #[test]
    fn принимает_ровно_шестьдесят_четыре_мебибайта() {
        let texture = Texture {
            size: [1, 1],
            format: Format::R32,
            mips: 1,
        };
        let data = vec![0.0; 65_536];
        let large = vec![Binding::Storage(data); 16];
        let step = Step {
            shader: Shader::Body,
            entry: Entry::Blur,
            target: Target::Texture(0, 0),
            action: Action::Compute([1, 1]),
            bindings: large,
        };
        let mut program = Program {
            textures: vec![texture],
            steps: vec![step; 16],
            ..EMPTY
        };
        program.steps[15].bindings[15] = Binding::Storage(vec![0.0; 64_868]);
        assert_eq!(program.byte_count(), MAX_BYTES);
        assert!(program.is_valid());

        program.steps[15].bindings[15] = Binding::Storage(vec![0.0; 64_869]);
        assert_eq!(program.byte_count(), MAX_BYTES + 4);
        assert!(program.encoded().is_none());
    }
}
