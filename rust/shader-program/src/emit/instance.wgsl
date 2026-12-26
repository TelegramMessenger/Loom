@fragment fn loom_fragment(@builtin(position) loom_frag: vec4<f32>, @location(0) uv: vec2<f32>, @location(1) cellUV: vec2<f32>, @location(2) @interpolate(flat) misc: vec4<f32>, @location(3) @interpolate(flat) args: vec4<f32>, @location(4) @interpolate(flat) cellRect: vec4<f32>, @location(5) @interpolate(flat) cellBox: vec4<f32>) -> @location(0) vec4<f32> {
    loom_instance = LoomInstance(uv, cellUV, misc.x, misc.y, misc.z, args, cellRect, cellBox);
    let loom_position = (loom_frag.xy - u.origin) / u.scale;
