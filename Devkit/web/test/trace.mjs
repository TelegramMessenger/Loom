import { writeSync } from 'node:fs';
import { existsSync, readFileSync } from 'node:fs';
import { basename } from 'node:path';

const [engine = 'js', screen = 'demo/home.loom', ...steps] = process.argv.slice(2);
const out = [];
const round = v => {
    if (typeof v === 'number') return Number.isFinite(v) ? Math.round(v * 1000) / 1000 : String(v);
    if (typeof v === 'bigint') return BigInt.asUintN(64, v).toString();
    if (v === null || typeof v !== 'object') return v;
    if ('hi' in v && 'lo' in v && Object.keys(v).length === 2) return (BigInt(v.hi >>> 0) * 4294967296n + BigInt(v.lo >>> 0)).toString();
    if (ArrayBuffer.isView(v) || Array.isArray(v)) {
        const items = Array.from(v);
        if (items.length <= 16) return items.map(round);
        let h = 0x811c9dc5;
        for (const x of items) h = Math.imul(h ^ (typeof x === 'number' ? Math.round(x * 1000) : JSON.stringify(round(x)).length), 0x01000193);
        return `[${items.length} items #${(h >>> 0).toString(16)}]`;
    }
    return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, round(x)]));
};

class Context2D {
    constructor() {
        this.font = '';
        return new Proxy(this, { get: (t, k) => (k in t ? t[k] : (k === 'canvas' ? {} : () => {})), set: (t, k, v) => { t[k] = v; return true; } });
    }
    measureText(text) {
        const size = parseFloat(this.font.match(/(\d+(?:\.\d+)?)px/)?.[1] ?? 13);
        return { width: [...text].length * size * 0.55, fontBoundingBoxAscent: size * 0.95, fontBoundingBoxDescent: size * 0.25 };
    }
    createLinearGradient() { return { addColorStop() {} }; }
    createRadialGradient() { return { addColorStop() {} }; }
    createConicGradient() { return { addColorStop() {} }; }
}
globalThis.OffscreenCanvas = class { constructor(w, h) { this.width = w; this.height = h; } getContext() { return new Context2D(); } };
globalThis.Path2D = class { moveTo() {} lineTo() {} bezierCurveTo() {} quadraticCurveTo() {} arc() {} rect() {} roundRect() {} closePath() {} addPath() {} };
globalThis.requestAnimationFrame = () => {};
globalThis.window = { devicePixelRatio: 2, addEventListener() {}, open() {} };
globalThis.document = { title: '', activeElement: null };
globalThis.fetch = async url => ({ ok: true, arrayBuffer: async () => readFileSync(new URL('../web/' + url, import.meta.url)).buffer });

const { LoomHost, loadBundle } = await import('../web/host.js');
const root = await loadBundle('build/app.bin');
const canvas = { width: 0, height: 0, style: {}, getContext: () => new Context2D(), getBoundingClientRect: () => ({ left: 0, top: 0, width: 420, height: 700 }) };
const host = new LoomHost({ canvas, root, onTitle: t => out.push(`title ${t}`), onLog: (l, t) => out.push(`log${l} ${t}`) });
host.listen = () => {};
host.redraw = () => {};
host.wake = () => {};
host.pumpTimer = null;

const api = host.api();
for (const [name, f] of Object.entries(api)) {
    if (name === 'loom_host_redraw' || name === 'loom_host_wake' || f.inline) continue;
    api[name] = (...args) => {
        const result = f(...args);
        if (process.env.STACK && `${name}(${args.join(',')})`.includes(process.env.STACK)) out.push('stack ' + new Error().stack.split('\n').slice(2, 30).map(l => l.trim().replace(/\(.*\/src\//, '(')).join(' | '));
        out.push(`${name}(${args.map(a => JSON.stringify(round(a))).join(',')})${result === undefined ? '' : ' -> ' + JSON.stringify(round(result))}`);
        return result;
    };
}

let opened = `/app/${screen}`;
if (existsSync(screen) && !screen.startsWith('fixtures/') && !screen.startsWith('demo/')) {
    opened = `/app/local/${basename(screen)}`;
    root.put(opened, new Uint8Array(readFileSync(screen)));
}

for (const pair of (process.env.TRACE_PUT ?? '').split(',').filter(Boolean)) {
    const [to, from] = pair.split('=');
    root.put(to, new Uint8Array(readFileSync(from)));
}

let native = null;
if (engine === 'native') {
    const { startNative } = await import('./native.mjs');
    native = startNative({ host, api, root });
    host.exports = native.exports;
} else {
    const { LoomEngine } = await import('../src/engine.js');
    host.exports = new LoomEngine(api, root, () => host.input);
}
host.pump = () => { try { host.exports.loom_web_pump(); } catch (e) { out.push(`pump error ${e?.stack ?? e}`); } };

let time = 1;
host.stage(native ? native.app + opened.slice('/app'.length) : opened);
out.push(`open -> ${host.call('loom_web_open')}`);
const frame = () => {
    out.push(`--- frame t=${time.toFixed(3)}`);
    host.frame(time * 1000);
    time += 1 / 60;
};
host.frame = function (timestamp) {
    this.render(420, 700, 2, timestamp / 1000);
};
frame();
for (const step of steps) {
    const [kind, rest = ''] = step.split(/:(.*)/s);
    const n = rest.split(',').map(Number);
    out.push(`=== ${step}`);
    switch (kind) {
        case 'frame': break;
        case 'click': host.call('loom_web_mouse', 1, n[0], n[1], 0, 1, 0); host.call('loom_web_mouse', 2, n[0], n[1], 0, 1, 0); break;
        case 'move': host.call('loom_web_mouse', 0, n[0], n[1], 0, 0, 0); break;
        case 'scroll': host.call('loom_web_scroll', n[0], n[1], n[2], n[3], 1); break;
        case 'key': host.call('loom_web_key', ['enter', 'backspace', 'delete', 'left', 'right', 'up', 'down', 'home', 'end', 'tab', 'escape'].indexOf(rest.toLowerCase()), 0); break;
        case 'type': host.stage(rest); host.call('loom_web_type'); break;
        case 'wait': time += n[0]; break;
        default: throw new Error(`unknown step ${step}`);
    }
    frame();
}
writeSync(1, out.join('\n') + '\n');
process.exit(0);
