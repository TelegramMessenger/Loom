diagnostic(off, derivative_uniformity);

struct LoomSceneUniforms {
    camera: vec4<f32>,
    light: vec4<f32>,
    viewport: vec2<f32>,
    time: f32,
    scale: f32,
    args: array<vec4<f32>, 8>,
}

struct LoomSurface {
    world: vec3<f32>,
    normal: vec3<f32>,
    color: vec4<f32>,
    view: vec3<f32>,
    screen: vec2<f32>,
    local: vec3<f32>,
    localNormal: vec3<f32>,
    localView: vec3<f32>,
    model: mat3x3<f32>,
}

@group(0) @binding(0) var<uniform> u: LoomSceneUniforms;
@group(0) @binding(2) var loom_first: texture_2d<f32>;
@group(0) @binding(3) var loom_second: texture_2d<f32>;
@group(0) @binding(5) var loom_sampler0: sampler;
@group(0) @binding(6) var loom_sampler1: sampler;

var<private> loom_surface: LoomSurface;
