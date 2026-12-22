use ndk::native_window::NativeWindow;
use raw_window_handle::{
    DisplayHandle, HandleError, HasDisplayHandle, HasWindowHandle, WindowHandle,
};
use std::time::Instant;
use wgpu::*;

pub struct DrawTiming {
    pub submit_at: Instant,
    pub present_at: Instant,
}

struct Window(NativeWindow);

impl HasDisplayHandle for Window {
    fn display_handle(&self) -> Result<DisplayHandle<'_>, HandleError> {
        Ok(DisplayHandle::android())
    }
}
impl HasWindowHandle for Window {
    fn window_handle(&self) -> Result<WindowHandle<'_>, HandleError> {
        self.0.window_handle()
    }
}

pub const SIDE: usize = 1024;
pub type InstanceData = [[f32; 4]; 8];

pub struct Gpu {
    surface: Surface<'static>,
    device: Device,
    queue: Queue,
    pipeline: RenderPipeline,
    atlas: Texture,
    group: BindGroup,
    config: SurfaceConfiguration,
    vertices: Buffer,
    vertex_capacity: usize,
}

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
        let shader = device.create_shader_module(include_wgsl!("paint.wgsl"));
        let attributes = vertex_attr_array![
            0 => Float32x4, 1 => Float32x4, 2 => Float32x4, 3 => Float32x4,
            4 => Float32x4, 5 => Float32x4, 6 => Float32x4, 7 => Float32x4
        ];
        let pipeline = device.create_render_pipeline(&RenderPipelineDescriptor {
            label: None,
            layout: None,
            vertex: VertexState {
                module: &shader,
                entry_point: None,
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
                module: &shader,
                entry_point: None,
                compilation_options: Default::default(),
                targets: &[Some(ColorTargetState {
                    format: config.format,
                    blend: Some(BlendState::ALPHA_BLENDING),
                    write_mask: ColorWrites::ALL,
                })],
            }),
            multiview_mask: None,
            cache: None,
        });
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
        let group = device.create_bind_group(&BindGroupDescriptor {
            label: None,
            layout: &pipeline.get_bind_group_layout(0),
            entries: &[BindGroupEntry {
                binding: 0,
                resource: BindingResource::TextureView(&atlas.create_view(&Default::default())),
            }],
        });
        let vertex_capacity = 256;
        let vertices = device.create_buffer(&BufferDescriptor {
            label: None,
            size: (vertex_capacity * size_of::<InstanceData>()) as u64,
            usage: BufferUsages::VERTEX | BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        Ok(Self {
            surface,
            device,
            queue,
            pipeline,
            atlas,
            group,
            config,
            vertices,
            vertex_capacity,
        })
    }
    pub fn draw(&mut self, size: [u32; 2], items: &[InstanceData], masks: &[u8]) -> Option<DrawTiming> {
        if [self.config.width, self.config.height] != size {
            [self.config.width, self.config.height] = size;
            self.surface.configure(&self.device, &self.config);
        }
        let frame = match self.surface.get_current_texture() {
            CurrentSurfaceTexture::Success(f) | CurrentSurfaceTexture::Suboptimal(f) => f,
            e => {
                log::warn!("surface {e:?}");
                self.surface.configure(&self.device, &self.config);
                return None;
            }
        };
        if !masks.is_empty() {
            self.queue.write_texture(
                self.atlas.as_image_copy(),
                masks,
                TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(SIDE as u32),
                    rows_per_image: None,
                },
                Extent3d {
                    width: SIDE as u32,
                    height: (masks.len() / SIDE) as u32,
                    depth_or_array_layers: 1,
                },
            );
        }
        if items.len() > self.vertex_capacity {
            self.vertex_capacity = items.len().next_power_of_two();
            self.vertices = self.device.create_buffer(&BufferDescriptor {
                label: None,
                size: (self.vertex_capacity * size_of::<InstanceData>()) as u64,
                usage: BufferUsages::VERTEX | BufferUsages::COPY_DST,
                mapped_at_creation: false,
            });
        }
        if !items.is_empty() {
            self.queue.write_buffer(&self.vertices, 0, bytemuck::cast_slice(items));
        }
        let view = frame.texture.create_view(&Default::default());
        let mut encoder = self.device.create_command_encoder(&Default::default());
        {
            let mut pass = encoder.begin_render_pass(&RenderPassDescriptor {
                color_attachments: &[Some(RenderPassColorAttachment {
                    view: &view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: Operations {
                        load: LoadOp::Clear(Color::WHITE),
                        store: StoreOp::Store,
                    },
                })],
                ..Default::default()
            });
            pass.set_pipeline(&self.pipeline);
            pass.set_bind_group(0, &self.group, &[]);
            pass.set_vertex_buffer(0, self.vertices.slice(..));
            pass.draw(0..4, 0..items.len() as u32);
        }
        self.queue.submit([encoder.finish()]);
        let submit_at = Instant::now();
        self.queue.present(frame);
        let present_at = Instant::now();
        Some(DrawTiming {
            submit_at,
            present_at,
        })
    }
}
