// GPU-only compositing. Isolated groups render into private Metal textures and
// are composited with a custom pass, and gradients are evaluated per pixel, so
// animation frames never wait on the GPU, read pixels back or upload bitmaps.
use super::*;
use gpui::CustomPass;
use objc2::{rc::Retained, runtime::ProtocolObject};
use objc2_metal::MTLTexture;

pub(in crate::v2) type GpuTexture = Retained<ProtocolObject<dyn MTLTexture>>;

const SOURCE: &str = r#"
#include <metal_stdlib>
using namespace metal;

struct LoomOut {
    float4 position [[position]];
    float2 uv;
    float2 local;
};

static float loom_rrect(float2 p, float4 r, float4 radii) {
    float2 h = r.zw * 0.5;
    float2 q = p - (r.xy + h);
    float rad = q.x < 0. ? (q.y < 0. ? radii.x : radii.w) : (q.y < 0. ? radii.y : radii.z);
    float2 d = abs(q) - h + rad;
    float dist = length(max(d, 0.)) + min(max(d.x, d.y), 0.) - rad;
    return saturate(0.5 - dist);
}

// Six vertices of [ndc.x, ndc.y, u, v, device.x, device.y].
vertex LoomOut loom_layer_vertex(uint id [[vertex_id]], constant float *v [[buffer(5)]]) {
    constant float *p = v + id * 6;
    LoomOut o;
    o.position = float4(p[0], p[1], 0., 1.);
    o.uv = float2(p[2], p[3]);
    o.local = float2(p[4], p[5]);
    return o;
}

// u: opacity, mask, rounded, clip x y w h, radii tl tr br bl, mask uv offset.
fragment float4 loom_layer_fragment(LoomOut in [[stage_in]], constant float *u [[buffer(4)]],
        texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], sampler s [[sampler(0)]]) {
    float4 c = a.sample(s, in.uv) * u[0];
    if (u[1] > 0.5) {
        c *= b.sample(s, in.uv + float2(u[11], u[12])).a;
    }
    if (u[2] > 0.5) {
        c *= loom_rrect(in.local, float4(u[3], u[4], u[5], u[6]), float4(u[7], u[8], u[9], u[10]));
    }
    return c;
}

vertex LoomOut loom_gradient_vertex(uint id [[vertex_id]], constant float *u [[buffer(4)]]) {
    float2 corner = float2((id == 1 || id == 4 || id == 5) ? 1. : 0., (id == 2 || id == 3 || id == 5) ? 1. : 0.);
    LoomOut o;
    o.position = float4(corner.x * 2. - 1., 1. - corner.y * 2., 0., 1.);
    o.uv = corner;
    o.local = corner * float2(u[2], u[3]);
    return o;
}

// u: kind, alpha, w, h, start x y, end x y, radii tl tr br bl, count,
// then count stops of [location, r, g, b, a] with straight alpha.
fragment float4 loom_gradient_fragment(LoomOut in [[stage_in]], constant float *u [[buffer(4)]]) {
    float2 p = in.uv - float2(u[4], u[5]);
    float2 d = float2(u[6] - u[4], u[7] - u[5]);
    int kind = int(u[0]);
    float t = 0.;
    if (kind == 4) {
        float len = dot(d, d);
        t = len > 0. ? dot(p, d) / len : 0.;
    } else if (kind == 64) {
        t = (d.x != 0. && d.y != 0.) ? length(p / d) : 0.;
    } else {
        const float tau = 6.28318530717958647692;
        float a = atan2(p.y, p.x) - atan2(d.y, d.x);
        t = (a - tau * floor(a / tau)) / tau;
    }
    int n = int(u[12]);
    constant float *stops = u + 13;
    int upper = 0;
    while (upper < n && stops[upper * 5] <= t) {
        upper++;
    }
    int lo = max(upper - 1, 0);
    int hi = min(upper, n - 1);
    constant float *a = stops + lo * 5;
    constant float *b = stops + hi * 5;
    float f = b[0] > a[0] ? (t - a[0]) / (b[0] - a[0]) : 0.;
    float4 c = mix(float4(a[1], a[2], a[3], a[4]), float4(b[1], b[2], b[3], b[4]), f);
    float cover = loom_rrect(in.local, float4(0., 0., u[2], u[3]), float4(u[8], u[9], u[10], u[11]));
    return float4(c.rgb * c.a, c.a) * (u[1] * cover);
}
"#;

/// GPUI hashes a custom pass's source on every draw to find its pipeline, so
/// passes use a copy without comments and indentation.
static SHADERS: std::sync::LazyLock<&'static str> = std::sync::LazyLock::new(|| {
    let mut out = String::new();
    for line in SOURCE.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with("//") {
            continue;
        }
        out.push_str(line);
        out.push('\n');
    }
    out.leak()
});

/// The largest stop count that fits the custom pass uniform limit.
pub(super) const MAX_GPU_STOPS: usize = (1023 - 13) / 5;

fn ndc(bounds: Rect, x: f32, y: f32) -> [f32; 2] {
    [
        (x - bounds.left().0) / bounds.size.width.0 * 2. - 1.,
        1. - (y - bounds.top().0) / bounds.size.height.0 * 2.,
    ]
}

#[derive(Clone, Copy)]
pub(super) struct Layer {
    /// Device positions of the texture's top-left, top-right, bottom-right
    /// and bottom-left corners.
    pub corners: [[f32; 2]; 4],
    pub bounds: Rect,
    /// Texture coordinates of the corners' rectangle, and the offset of the
    /// mask from the content when both share a texture.
    pub uv: [f32; 4],
    pub mask_offset: [f32; 2],
    pub opacity: f32,
    pub rounded: Option<(Rect, Radii)>,
}

pub(super) fn layer(
    renderer: &mut MetalRenderer,
    scene: &mut Scene,
    content_mask: ContentMask<Px>,
    layer: Layer,
    content: &GpuTexture,
    mask: Option<&GpuTexture>,
) -> Result<()> {
    let mut vertices = [0f32; 36];
    let [u0, v0, u1, v1] = layer.uv;
    let uv = [[u0, v0], [u1, v0], [u1, v1], [u0, v1]];
    for (n, corner) in [0, 1, 3, 1, 2, 3].into_iter().enumerate() {
        let [x, y] = layer.corners[corner];
        let [nx, ny] = ndc(layer.bounds, x, y);
        vertices[n * 6..n * 6 + 6].copy_from_slice(&[nx, ny, uv[corner][0], uv[corner][1], x, y]);
    }
    let mut uniforms = [0f32; 13];
    uniforms[11..].copy_from_slice(&layer.mask_offset);
    uniforms[0] = layer.opacity;
    uniforms[1] = mask.is_some() as u32 as f32;
    if let Some((clip, r)) = layer.rounded {
        uniforms[2..11].copy_from_slice(&[
            1.,
            clip.left().0,
            clip.top().0,
            clip.size.width.0,
            clip.size.height.0,
            r.top_left.0,
            r.top_right.0,
            r.bottom_right.0,
            r.bottom_left.0,
        ]);
    }
    renderer.paint_inputs(
        scene,
        CustomPass {
            bounds: layer.bounds,
            content_mask,
            source: *SHADERS,
            vertex: "loom_layer_vertex",
            fragment: "loom_layer_fragment",
            uniforms: &uniforms,
            vertices: &vertices,
            vertex_count: 6,
        },
        [Some(content.clone()), Some(mask.unwrap_or(content).clone())],
    )
}

/// Paints opcode 4, 64 or 65 with a per-pixel shader. Returns false when the
/// gradient has more stops than fit in the uniforms.
pub(super) fn gradient(
    renderer: &mut MetalRenderer,
    scene: &mut Scene,
    state: State,
    op: u32,
    p: &[u8],
    uniforms: &mut Vec<f32>,
) -> Result<bool> {
    let count = word(p, 48) as usize;
    if count > MAX_GPU_STOPS {
        return Ok(false);
    }
    let (bounds, radii) = state.shape(p);
    if bounds.is_empty() || !bounds.intersects(&state.clip) || state.alpha <= 0. {
        return Ok(true);
    }
    uniforms.clear();
    uniforms.extend([
        op as f32,
        state.alpha,
        bounds.size.width.0,
        bounds.size.height.0,
    ]);
    uniforms.extend(floats::<4>(p, 32));
    uniforms.extend([
        radii.top_left.0,
        radii.top_right.0,
        radii.bottom_right.0,
        radii.bottom_left.0,
        count as f32,
    ]);
    for stop in p[52..].as_chunks::<8>().0 {
        let [r, g, b, a] = word(stop, 4).to_be_bytes();
        uniforms.extend([
            scalar(stop, 0),
            r as f32 / 255.,
            g as f32 / 255.,
            b as f32 / 255.,
            a as f32 / 255.,
        ]);
    }
    renderer.paint_inputs(
        scene,
        CustomPass {
            bounds,
            content_mask: state.mask(),
            source: *SHADERS,
            vertex: "loom_gradient_vertex",
            fragment: "loom_gradient_fragment",
            uniforms,
            vertices: &[],
            vertex_count: 6,
        },
        [None, None],
    )?;
    Ok(true)
}
