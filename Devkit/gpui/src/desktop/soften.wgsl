struct Params {
    area: vec4f,
    look: vec4f,
}

@group(0) @binding(0) var source: texture_2d<f32>;
@group(0) @binding(1) var<uniform> P: Params;
@group(0) @binding(2) var linear_sampler: sampler;
@group(0) @binding(3) var kept: texture_2d<f32>;

@vertex fn soften_vert(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(f32(i & 1u) * 4.0 - 1.0, 1.0 - f32(i >> 1u) * 4.0, 0.0, 1.0);
}

@fragment fn soften_shrink(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let step = P.look.y;
    let taps = max(1, i32(step * 0.5 + 0.5));
    let part = step / f32(taps);
    let end = P.area.xy + P.area.zw;
    let start = P.area.xy + (pos.xy - 1.5) * step;
    let size = vec2f(textureDimensions(source));
    var sum = vec4f(0.0);
    for (var y = 0; y < taps; y++) {
        for (var x = 0; x < taps; x++) {
            let at = start + (vec2f(f32(x), f32(y)) + 0.5) * part;
            if (all(at >= P.area.xy) && all(at < end)) {
                sum += textureSampleLevel(source, linear_sampler, clamp(at, P.area.xy + 0.5, end - 0.5) / size, 0.0);
            }
        }
    }
    return sum / f32(taps * taps);
}

fn bell(i: i32, sigma: f32) -> f32 {
    return exp(-f32(i * i) / (2.0 * sigma * sigma));
}

@fragment fn soften_blur(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let sigma = P.look.x / P.look.y;
    let size = vec2i(textureDimensions(source));
    let at = vec2i(pos.xy);
    let along = vec2i(P.look.zw);
    let reach = i32(ceil(sigma * 3.0));
    var sum = vec4f(0.0);
    var total = 0.0;
    for (var i = -reach; i <= reach; i++) {
        let weight = bell(i, sigma);
        let place = at + along * i;
        if (all(place >= vec2i(0)) && all(place < size)) {
            sum += textureLoad(source, place, 0) * weight;
        }
        total += weight;
    }
    return sum / total;
}

fn over(top: vec4f, pos: vec4f) -> vec4f {
    return top + textureLoad(kept, vec2i(pos.xy - P.area.xy), 0) * (1.0 - top.a);
}

@fragment fn soften_frag(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let at = (pos.xy - P.area.xy) / P.look.y + 1.0;
    return over(textureSampleLevel(source, linear_sampler, at / vec2f(textureDimensions(source)), 0.0), pos);
}

@fragment fn soften_across(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let low = vec2i(P.area.xy);
    let at = low + vec2i(pos.xy);
    let reach = i32(ceil(P.look.x * 3.0));
    var sum = vec4f(0.0);
    var total = 0.0;
    for (var i = -reach; i <= reach; i++) {
        let weight = bell(i, P.look.x);
        let x = at.x + i;
        if (x >= low.x && x < low.x + i32(P.area.z)) {
            sum += textureLoad(source, vec2i(x, at.y), 0) * weight;
        }
        total += weight;
    }
    return sum / total;
}

@fragment fn soften_down(@builtin(position) pos: vec4f) -> @location(0) vec4f {
    let at = pos.xy - P.area.xy;
    let reach = i32(ceil(P.look.x * 3.0));
    var sum = vec4f(0.0);
    var total = 0.0;
    for (var i = -reach; i <= reach; i++) {
        let weight = bell(i, P.look.x);
        let y = at.y + f32(i);
        if (y > 0.0 && y < P.area.w) {
            sum += textureSampleLevel(source, linear_sampler, vec2f(at.x, y) / P.area.zw, 0.0) * weight;
        }
        total += weight;
    }
    return over(sum / total, pos);
}
