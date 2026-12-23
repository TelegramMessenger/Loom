#[cfg(target_os = "android")]
use ndk::native_window::NativeWindow;
#[cfg(target_os = "android")]
use raw_window_handle::{
    DisplayHandle, HandleError, HasDisplayHandle, HasWindowHandle, WindowHandle,
};
use std::{ops::Range, time::Instant};
use wgpu::*;

pub const SIDE: usize = 1024;
pub const MAX_FADE_LAYERS: usize = 32;
pub type InstanceData = [[f32; 4]; 8];

pub struct Frame<'a> {
    pub size: [u32; 2],
    pub items: &'a [InstanceData],
    pub masks: &'a [u8],
    pub fades: &'a [FadeLayer],
    pub fade_count: usize,
}

pub struct FadeLayer {
    pub target: usize,
    pub items: Range<usize>,
    pub bounds: [u32; 4],
    pub opacity: f32,
    pub children: Vec<FadeLayer>,
}

#[cfg(target_os = "android")]
pub struct DrawTiming {
    pub submit_at: Instant,
    pub present_at: Instant,
}

#[cfg(target_os = "android")]
struct Window(NativeWindow);

#[cfg(target_os = "android")]
impl HasDisplayHandle for Window {
    fn display_handle(&self) -> Result<DisplayHandle<'_>, HandleError> {
        Ok(DisplayHandle::android())
    }
}

#[cfg(target_os = "android")]
impl HasWindowHandle for Window {
    fn window_handle(&self) -> Result<WindowHandle<'_>, HandleError> {
        self.0.window_handle()
    }
}

#[cfg(target_os = "android")]
pub struct Gpu {
    surface: Surface<'static>,
    config: SurfaceConfiguration,
    renderer: Renderer,
}

#[cfg(target_os = "android")]
impl Gpu {
    pub async fn new(win: NativeWindow) -> Result<Self, Box<dyn std::error::Error>> {
        let (w, h) = (win.width() as u32, win.height() as u32);
        let instance = Instance::default();
        let surface = instance.create_surface(Window(win))?;
        let adapter = instance
            .request_adapter(&RequestAdapterOptions {
                compatible_surface: Some(&surface),
                ..Default::default()
            })
            .await?;
        log::info!("adapter {:?}", adapter.get_info());
        let (device, queue) = adapter
            .request_device(&DeviceDescriptor {
                required_limits: Limits::downlevel_defaults().using_resolution(adapter.limits()),
                ..Default::default()
            })
            .await?;
        let mut config = surface
            .get_default_config(&adapter, w, h)
            .ok_or("no surface format")?;
        let caps = surface.get_capabilities(&adapter);
        config.format = caps
            .formats
            .into_iter()
            .find(|f| matches!(f, TextureFormat::Rgba8Unorm | TextureFormat::Bgra8Unorm))
            .ok_or("no unorm surface")?;
        config.present_mode = if caps.present_modes.contains(&PresentMode::Mailbox) {
            PresentMode::Mailbox
        } else {
            PresentMode::Fifo
        };
        surface.configure(&device, &config);
        let renderer = Renderer::new(device, queue, config.format);
        Ok(Self {
            surface,
            config,
            renderer,
        })
    }

    pub fn draw(&mut self, frame: Frame<'_>) -> Option<DrawTiming> {
        if [self.config.width, self.config.height] != frame.size {
            [self.config.width, self.config.height] = frame.size;
            self.surface.configure(&self.renderer.device, &self.config);
        }
        let surface_frame = match self.surface.get_current_texture() {
            CurrentSurfaceTexture::Success(f) | CurrentSurfaceTexture::Suboptimal(f) => f,
            e => {
                log::warn!("surface {e:?}");
                self.surface.configure(&self.renderer.device, &self.config);
                return None;
            }
        };
        let view = surface_frame.texture.create_view(&Default::default());
        let submit_at = self.renderer.draw_to_view(&view, frame);
        self.renderer.queue.present(surface_frame);
        Some(DrawTiming {
            submit_at,
            present_at: Instant::now(),
        })
    }
}

struct FadeTarget {
    size: [u32; 2],
    view: TextureView,
    source: BindGroup,
}

pub struct Renderer {
    device: Device,
    queue: Queue,
    format: TextureFormat,
    texture_layout: BindGroupLayout,
    transforms: Buffer,
    transform_group: BindGroup,
    transform_stride: u32,
    root_transform: [u32; 2],
    paint: RenderPipeline,
    composite: RenderPipeline,
    atlas: Texture,
    atlas_group: BindGroup,
    vertices: Buffer,
    vertex_capacity: usize,
    layers: Vec<FadeTarget>,
}

impl Renderer {
    pub fn new(device: Device, queue: Queue, format: TextureFormat) -> Self {
        let texture_layout = device.create_bind_group_layout(&BindGroupLayoutDescriptor {
            label: None,
            entries: &[BindGroupLayoutEntry {
                binding: 0,
                visibility: ShaderStages::FRAGMENT,
                ty: BindingType::Texture {
                    sample_type: TextureSampleType::Float { filterable: false },
                    view_dimension: TextureViewDimension::D2,
                    multisampled: false,
                },
                count: None,
            }],
        });
        let transform_layout = device.create_bind_group_layout(&BindGroupLayoutDescriptor {
            label: None,
            entries: &[BindGroupLayoutEntry {
                binding: 0,
                visibility: ShaderStages::VERTEX_FRAGMENT,
                ty: BindingType::Buffer {
                    ty: BufferBindingType::Uniform,
                    has_dynamic_offset: true,
                    min_binding_size: BufferSize::new(16),
                },
                count: None,
            }],
        });
        let transform_stride = device.limits().min_uniform_buffer_offset_alignment.max(16);
        let transforms = device.create_buffer(&BufferDescriptor {
            label: None,
            size: u64::from(transform_stride) * (MAX_FADE_LAYERS as u64 + 1),
            usage: BufferUsages::UNIFORM | BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let transform_group = device.create_bind_group(&BindGroupDescriptor {
            label: None,
            layout: &transform_layout,
            entries: &[BindGroupEntry {
                binding: 0,
                resource: BindingResource::Buffer(BufferBinding {
                    buffer: &transforms,
                    offset: 0,
                    size: BufferSize::new(16),
                }),
            }],
        });
        let layout = device.create_pipeline_layout(&PipelineLayoutDescriptor {
            label: None,
            bind_group_layouts: &[Some(&texture_layout), Some(&transform_layout)],
            immediate_size: 0,
        });
        let shader = device.create_shader_module(include_wgsl!("paint.wgsl"));
        let paint = Self::pipeline(&device, &shader, &layout, format, false);
        let composite = Self::pipeline(&device, &shader, &layout, format, true);
        let atlas = device.create_texture(&TextureDescriptor {
            label: None,
            size: Extent3d {
                width: SIDE as u32,
                height: SIDE as u32,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: TextureDimension::D2,
            format: TextureFormat::R8Unorm,
            usage: TextureUsages::TEXTURE_BINDING | TextureUsages::COPY_DST,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        let atlas_group = Self::bind_texture(
            &device,
            &texture_layout,
            &atlas.create_view(&Default::default()),
        );
        let vertex_capacity = 256;
        let vertices = Self::vertex_buffer(&device, vertex_capacity);
        Self {
            device,
            queue,
            format,
            texture_layout,
            transforms,
            transform_group,
            transform_stride,
            root_transform: [0; 2],
            paint,
            composite,
            atlas,
            atlas_group,
            vertices,
            vertex_capacity,
            layers: Vec::new(),
        }
    }

    fn pipeline(
        device: &Device,
        shader: &ShaderModule,
        layout: &PipelineLayout,
        format: TextureFormat,
        composite: bool,
    ) -> RenderPipeline {
        let attributes = vertex_attr_array![
            0 => Float32x4, 1 => Float32x4, 2 => Float32x4, 3 => Float32x4,
            4 => Float32x4, 5 => Float32x4, 6 => Float32x4, 7 => Float32x4
        ];
        let (entry, blend) = if composite {
            ("composite", BlendState::PREMULTIPLIED_ALPHA_BLENDING)
        } else {
            ("fragment", BlendState::ALPHA_BLENDING)
        };
        device.create_render_pipeline(&RenderPipelineDescriptor {
            label: None,
            layout: Some(layout),
            vertex: VertexState {
                module: shader,
                entry_point: Some("vertex"),
                compilation_options: Default::default(),
                buffers: &[Some(VertexBufferLayout {
                    array_stride: size_of::<InstanceData>() as u64,
                    step_mode: VertexStepMode::Instance,
                    attributes: &attributes,
                })],
            },
            primitive: PrimitiveState {
                topology: PrimitiveTopology::TriangleStrip,
                ..Default::default()
            },
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(FragmentState {
                module: shader,
                entry_point: Some(entry),
                compilation_options: Default::default(),
                targets: &[Some(ColorTargetState {
                    format,
                    blend: Some(blend),
                    write_mask: ColorWrites::ALL,
                })],
            }),
            multiview_mask: None,
            cache: None,
        })
    }

    fn bind_texture(device: &Device, layout: &BindGroupLayout, view: &TextureView) -> BindGroup {
        device.create_bind_group(&BindGroupDescriptor {
            label: None,
            layout,
            entries: &[BindGroupEntry {
                binding: 0,
                resource: BindingResource::TextureView(view),
            }],
        })
    }

    fn vertex_buffer(device: &Device, capacity: usize) -> Buffer {
        device.create_buffer(&BufferDescriptor {
            label: None,
            size: (capacity * size_of::<InstanceData>()) as u64,
            usage: BufferUsages::VERTEX | BufferUsages::COPY_DST,
            mapped_at_creation: false,
        })
    }

    fn layer_target(&mut self, index: usize, size: [u32; 2]) {
        if self
            .layers
            .get(index)
            .is_some_and(|target| target.size == size)
        {
            return;
        }
        let texture = self.device.create_texture(&TextureDescriptor {
            label: None,
            size: Extent3d {
                width: size[0],
                height: size[1],
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: TextureDimension::D2,
            format: self.format,
            usage: TextureUsages::RENDER_ATTACHMENT | TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        let view = texture.create_view(&Default::default());
        let source = Self::bind_texture(&self.device, &self.texture_layout, &view);
        let target = FadeTarget { size, view, source };
        if index == self.layers.len() {
            self.layers.push(target);
        } else {
            self.layers[index] = target;
        }
    }

    fn write_transform(&self, index: usize, bounds: [u32; 4]) {
        let offset = index as u64 * u64::from(self.transform_stride);
        self.queue.write_buffer(
            &self.transforms,
            offset,
            bytemuck::bytes_of(&bounds.map(|value| value as f32)),
        );
    }

    fn prepare_layers(&mut self, layers: &[FadeLayer], paint_count: usize) {
        for layer in layers {
            self.prepare_layers(&layer.children, paint_count);
            let [x, y, w, h] = layer.bounds;
            self.layer_target(layer.target, [w, h]);
            self.write_transform(layer.target + 1, layer.bounds);
            let mut item: InstanceData = Default::default();
            item[0] = [x as f32, y as f32, w as f32, h as f32];
            item[2][3] = layer.opacity;
            self.queue.write_buffer(
                &self.vertices,
                ((paint_count + layer.target) * size_of::<InstanceData>()) as u64,
                bytemuck::bytes_of(&item),
            );
        }
    }

    fn render_target(
        &self,
        encoder: &mut CommandEncoder,
        view: &TextureView,
        layer: Option<&FadeLayer>,
        frame: &Frame<'_>,
    ) {
        let (items, children, transform, clear) = match layer {
            Some(layer) => (
                layer.items.clone(),
                layer.children.as_slice(),
                layer.target + 1,
                Color::TRANSPARENT,
            ),
            None => (0..frame.items.len(), frame.fades, 0, Color::WHITE),
        };
        for child in children {
            self.render_target(encoder, &self.layers[child.target].view, Some(child), frame);
        }
        let mut pass = encoder.begin_render_pass(&RenderPassDescriptor {
            color_attachments: &[Some(RenderPassColorAttachment {
                view,
                depth_slice: None,
                resolve_target: None,
                ops: Operations {
                    load: LoadOp::Clear(clear),
                    store: StoreOp::Store,
                },
            })],
            ..Default::default()
        });
        pass.set_bind_group(
            1,
            &self.transform_group,
            &[transform as u32 * self.transform_stride],
        );
        pass.set_vertex_buffer(0, self.vertices.slice(..));
        let mut start = items.start;
        for child in children {
            self.paint_range(&mut pass, start..child.items.start);
            pass.set_pipeline(&self.composite);
            pass.set_bind_group(0, &self.layers[child.target].source, &[]);
            let instance = (frame.items.len() + child.target) as u32;
            pass.draw(0..4, instance..instance + 1);
            start = child.items.end;
        }
        self.paint_range(&mut pass, start..items.end);
    }

    fn paint_range(&self, pass: &mut RenderPass<'_>, items: Range<usize>) {
        if !items.is_empty() {
            pass.set_pipeline(&self.paint);
            pass.set_bind_group(0, &self.atlas_group, &[]);
            pass.draw(0..4, items.start as u32..items.end as u32);
        }
    }

    pub fn draw_to_view(&mut self, view: &TextureView, frame: Frame<'_>) -> Instant {
        if self.root_transform != frame.size {
            self.write_transform(0, [0, 0, frame.size[0], frame.size[1]]);
            self.root_transform = frame.size;
        }
        if !frame.masks.is_empty() {
            self.queue.write_texture(
                self.atlas.as_image_copy(),
                frame.masks,
                TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(SIDE as u32),
                    rows_per_image: None,
                },
                Extent3d {
                    width: SIDE as u32,
                    height: (frame.masks.len() / SIDE) as u32,
                    depth_or_array_layers: 1,
                },
            );
        }
        let instances = frame.items.len() + frame.fade_count;
        if instances > self.vertex_capacity {
            self.vertex_capacity = instances.next_power_of_two();
            self.vertices = Self::vertex_buffer(&self.device, self.vertex_capacity);
        }
        if !frame.items.is_empty() {
            self.queue
                .write_buffer(&self.vertices, 0, bytemuck::cast_slice(frame.items));
        }
        self.prepare_layers(frame.fades, frame.items.len());
        self.layers.truncate(frame.fade_count);
        let mut encoder = self.device.create_command_encoder(&Default::default());
        self.render_target(&mut encoder, view, None, &frame);
        self.queue.submit([encoder.finish()]);
        Instant::now()
    }
}
