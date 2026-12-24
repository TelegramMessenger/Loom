const MAX_LOTTIE_JSON_BYTES = 4 << 20;
const SIMD_PROBE = new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 1, 5, 1, 96, 0, 1, 123, 3, 2, 1, 0, 10, 10, 1, 8, 0, 65, 0, 253, 15, 253, 98, 11]);

let module = null;
let exports = null;
let nextHandle = 1;
const animations = new Map();

async function load() {
    if (module === null) {
        const name = WebAssembly.validate(SIMD_PROBE) ? 'tlottie.wasm' : 'tlottie.nosimd.wasm';
        const response = await fetch(new URL(`../vendor/tlottie/${name}`, import.meta.url));
        module = await WebAssembly.compile(await response.arrayBuffer());
    }
    if (exports === null) {
        exports = (await WebAssembly.instantiate(module, {})).exports;
        for (const animation of animations.values()) animation.instance = 0;
    }
    return exports;
}

async function unzipped(bytes) {
    if (!(bytes[0] === 0x1f && bytes[1] === 0x8b)) return bytes;
    const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
    const reader = stream.getReader();
    const parts = [];
    let total = 0;
    for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        total += value.length;
        if (total > MAX_LOTTIE_JSON_BYTES) {
            reader.cancel();
            throw new Error('the animation is too large');
        }
        parts.push(value);
    }
    const json = new Uint8Array(total);
    let offset = 0;
    for (const part of parts) {
        json.set(part, offset);
        offset += part.length;
    }
    return json;
}

function parse(api, json) {
    const pointer = api.tlottie_alloc(json.length);
    if (!pointer) throw new Error('out of memory');
    new Uint8Array(api.memory.buffer, pointer, json.length).set(json);
    const instance = api.tlottie_new(pointer, json.length);
    api.tlottie_free(pointer, json.length);
    if (!instance) throw new Error('not a supported animation');
    return instance;
}

async function live(animation) {
    const api = await load();
    if (!animation.instance) animation.instance = parse(api, animation.json);
    return api;
}

async function open(bytes) {
    const json = await unzipped(bytes);
    if (json.length === 0 || json.length > MAX_LOTTIE_JSON_BYTES) throw new Error('the animation is too large');
    const animation = { json, instance: 0 };
    const api = await live(animation);
    const handle = nextHandle++;
    animations.set(handle, animation);
    const instance = animation.instance;
    return {
        handle,
        width: api.tlottie_width(instance),
        height: api.tlottie_height(instance),
        rate: api.tlottie_frame_rate(instance),
        count: api.tlottie_frame_count(instance),
    };
}

async function draw(animation, index, width, height) {
    const api = await live(animation);
    const pointer = api.tlottie_render(animation.instance, index, width, height, 1);
    if (!pointer) throw new Error('the frame did not render');
    const pixels = new Uint8ClampedArray(api.memory.buffer, pointer, width * height * 4).slice();
    return createImageBitmap(new ImageData(pixels, width, height), { premultiplyAlpha: 'premultiply' });
}

async function render(handle, index, width, height) {
    const animation = animations.get(handle);
    if (animation === undefined) throw new Error('closed');
    try {
        return await draw(animation, index, width, height);
    } catch (error) {
        if (!(error instanceof WebAssembly.RuntimeError)) throw error;
        exports = null;
        return draw(animation, index, width, height);
    }
}

function close(handle) {
    const animation = animations.get(handle);
    if (animation === undefined) return;
    animations.delete(handle);
    if (animation.instance && exports !== null) exports.tlottie_drop(animation.instance);
}

self.onmessage = async ({ data }) => {
    const { id, op } = data;
    if (op === 'close') {
        close(data.handle);
        return;
    }
    try {
        if (op === 'open') {
            self.postMessage({ id, ...(await open(data.bytes)) });
        } else if (op === 'render') {
            const bitmap = await render(data.handle, data.index, data.width, data.height);
            self.postMessage({ id, bitmap }, [bitmap]);
        }
    } catch (error) {
        self.postMessage({ id, error: String(error?.message ?? error) });
    }
};
