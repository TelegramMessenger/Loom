
struct LoomPlaced {
    @builtin(position) position: vec4<f32>,
    @location(0) uv: vec2<f32>,
    @location(1) cellUV: vec2<f32>,
    @location(2) @interpolate(flat) misc: vec4<f32>,
    @location(3) @interpolate(flat) args: vec4<f32>,
    @location(4) @interpolate(flat) cellRect: vec4<f32>,
    @location(5) @interpolate(flat) cellBox: vec4<f32>,
}

@vertex fn loom_place(@builtin(vertex_index) vid: u32, @builtin(instance_index) iid: u32) -> LoomPlaced {
    loom_instance = LoomInstance(vec2<f32>(0.0), vec2<f32>(0.0), 1.0, 0.0, f32(iid), vec4<f32>(0.0), vec4<f32>(0.0, 0.0, 1.0, 1.0), vec4<f32>(0.0));
    let p = loom_place_body();
    let corner = vec2<f32>(f32(vid & 1u), f32(vid >> 1u));
    let side = select(0.0, p[0].z, p[3].x > 0.0 && p[0].z > 0.0);
    let local = (corner - vec2<f32>(0.5)) * side;
    let c = cos(p[0].w);
    let s = sin(p[0].w);
    let q = p[0].xy + vec2<f32>(local.x * c - local.y * s, local.x * s + local.y * c);
    let pixels = u.origin + q * u.scale;
    let clip = pixels / max(u.targetSize, vec2<f32>(1.0)) * vec2<f32>(2.0, -2.0) + vec2<f32>(-1.0, 1.0);
    return LoomPlaced(vec4<f32>(clip, 0.0, 1.0), corner, corner, vec4<f32>(clamp(p[3].x, 0.0, 1.0), p[3].y, f32(iid), 0.0), p[1], vec4<f32>(0.0, 0.0, 1.0, 1.0), p[2]);
}
