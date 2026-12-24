import { spawn, execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, openSync, readSync, realpathSync, rmSync, writeFileSync, writeSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseHost } from '../scripts/native-host.mjs';

const ENTRIES = {
    loom_web_start: [[], 'i32'], loom_web_open: [[], 'i32'], loom_web_back: [[], 'i32'], loom_web_editing: [[], 'i32'], loom_web_lift: [[], 'i32'], loom_web_glide: [['f32', 'f32', 'f32', 'f32'], 'i32'],
    loom_web_frame: [['f32', 'f32', 'f32', 'f64']], loom_web_mouse: [['i32', 'f32', 'f32', 'i32', 'i32', 'i32']],
    loom_web_scroll: [['f32', 'f32', 'f32', 'f32', 'i32']], loom_web_key: [['i32', 'i32']], loom_web_edit: [['i32', 'i32', 'i32', 'i32', 'i32', 'i32']],
    loom_web_type: [[]], loom_web_files: [['i32', 'f32', 'f32']], loom_web_pump: [[], 'f64'],
};
const SIZES = { bool: 1, uint8_t: 1, int32_t: 4, uint32_t: 4, float: 4, double: 8, uint64_t: 8, int64_t: 8, size_t: 8 };
const ARRAYS = { uint8_t: Uint8Array, int32_t: Int32Array, uint32_t: Uint32Array, float: Float32Array, double: Float64Array };

const u64 = k => (BigInt.asUintN(64, k) <= BigInt(Number.MAX_SAFE_INTEGER) ? Number(BigInt.asUintN(64, k)) : BigInt.asUintN(64, k).toString());
const int32 = v => { try { return Number(v) | 0; } catch { return 0; } };

function extract(dir, path, out) {
    for (const [name, node] of dir.entries) {
        const target = join(out, name);
        if (node.entries) {
            mkdirSync(target, { recursive: true });
            extract(node, `${path}/${name}`, target);
        } else if (typeof node.bytes === 'function') writeFileSync(target, node.bytes());
    }
}

export function startNative({ host, api, root, binary = fileURLToPath(new URL('../web/build/' + (process.env.NATIVE ?? 'LoomTraceNative'), import.meta.url)) }) {
    if (!existsSync(binary)) throw new Error(`${binary} is missing: run scripts/build-native.sh`);
    const { functions, hash } = parseHost();
    const temp = realpathSync(mkdtempSync(join(tmpdir(), 'loom-trace-')));
    const app = join(temp, 'app');
    mkdirSync(app);
    extract(root.walk('/app'), '/app', app);
    const toNative = join(temp, 'in'), fromNative = join(temp, 'out');
    execFileSync('mkfifo', [toNative, fromNative]);
    const writeFd = openSync(toNative, 'r+');
    const child = spawn(binary, [], { env: { ...process.env, LOOM_TRACE_IN: toNative, LOOM_TRACE_OUT: fromNative, LOOM_WEB_BASE: app }, stdio: ['ignore', 'inherit', 'inherit'] });
    process.on('exit', () => {
        try { child.kill('SIGKILL'); } catch {}
        rmSync(temp, { recursive: true, force: true });
    });
    const readFd = openSync(fromNative, 'r');

    const unmap = text => (text.includes(temp) ? text.split(`${app}`).join('/app').split(temp).join('/tmp') : text);
    const decoder = new TextDecoder();
    const sinks = [null, line(t => host.onLog(0, unmap(t))), line(t => host.onLog(1, unmap(t)))];

    const head = Buffer.alloc(4);
    const readExact = (buffer, length) => {
        for (let at = 0; at < length;) {
            const n = readSync(readFd, buffer, at, length - at, null);
            if (n === 0) throw new Error('LoomTraceNative exited');
            at += n;
        }
    };
    const receive = () => {
        readExact(head, 4);
        const length = head.readUInt32LE(0);
        const body = Buffer.alloc(length);
        readExact(body, length);
        return new Reader(body, unmap, decoder);
    };

    const send = writer => {
        const body = writer.finish();
        const frame = Buffer.alloc(4 + body.length);
        frame.writeUInt32LE(body.length, 0);
        body.copy(frame, 4);
        for (let at = 0; at < frame.length;) at += writeSync(writeFd, frame, at, frame.length - at);
    };

    const serveCall = message => {
        const f = functions[message.u32()];
        if (!f) throw new Error('LoomTraceNative called an unknown function: rebuild it (scripts/build-native.sh)');
        const reply = new Writer('R');
        if (f.name === 'loom_web_input_length') {
            reply.u32(host.input.length);
        } else if (f.name === 'loom_web_input_copy') {
            const length = message.u32();
            const bytes = new Uint8Array(length);
            bytes.set(host.input.subarray(0, length));
            reply.bytes(bytes);
        } else {
            const args = f.params.map(p => message.param(p.type));
            let result;
            const fn = api[f.name];
            if (fn) {
                try {
                    result = fn(...args);
                } catch (error) {
                    host.onLog(2, `${f.name}: ${error?.stack ?? error}`);
                }
            } else result = 0;
            reply.result(f.result, result);
            f.params.forEach((p, i) => {
                if (p.type.kind === 'buffer' && p.type.mutable) {
                    const data = args[i][p.type.data];
                    const size = SIZES[p.type.element.c] * args[i][p.type.length];
                    reply.bytes(new Uint8Array(data.buffer, data.byteOffset, size));
                }
            });
        }
        send(reply);
    };

    const serve = until => {
        for (;;) {
            const message = receive();
            if (message.kind === until) return message;
            if (message.kind === 'C') serveCall(message);
            else if (message.kind === 'O') { const stream = message.u8(); sinks[stream]?.(message.rest()); }
            else throw new Error(`LoomTraceNative sent an unexpected '${message.kind}'`);
        }
    };

    const hello = serve('H');
    const theirs = hello.string();
    if (theirs !== hash) throw new Error(`LoomTraceNative was built from other headers (${theirs}, now ${hash}): run scripts/build-native.sh`);

    const entry = name => (...args) => {
        const [types, returns] = ENTRIES[name] ?? [args.map(() => 'f64')];
        const call = new Writer('E');
        call.string(name);
        call.u32(types.length);
        types.forEach((t, i) => call.f64(t === 'i32' ? int32(args[i]) : t === 'f32' ? Math.fround(Number(args[i])) : Number(args[i])));
        send(call);
        const done = serve('X');
        const has = done.u8(), value = done.f64();
        return has && returns ? value : undefined;
    };
    const exports = new Proxy({}, { get: (_, name) => (typeof name === 'string' && name.startsWith('loom_web_') ? entry(name) : undefined) });
    return { exports, app };
}

class Reader {
    constructor(body, unmap, decoder) {
        this.body = body;
        this.view = new DataView(body.buffer, body.byteOffset, body.length);
        this.kind = String.fromCharCode(body[0]);
        this.at = 1;
        this.unmap = unmap;
        this.decoder = decoder;
    }
    u8() { return this.view.getUint8(this.at++); }
    u32() { const v = this.view.getUint32(this.at, true); this.at += 4; return v; }
    f64() { const v = this.view.getFloat64(this.at, true); this.at += 8; return v; }
    take(n) { const bytes = this.body.subarray(this.at, this.at + n); this.at += n; return bytes; }
    rest() { return this.take(this.body.length - this.at); }
    string() { return this.unmap(this.decoder.decode(this.take(this.u32()))); }

    scalar(c, field) {
        const v = this.view, at = this.at;
        this.at += SIZES[c];
        switch (c) {
            case 'float': return v.getFloat32(at, true);
            case 'double': return v.getFloat64(at, true);
            case 'uint32_t': return field ? v.getUint32(at, true) : v.getInt32(at, true);
            case 'int32_t': return v.getInt32(at, true);
            case 'bool': return field ? v.getUint8(at) !== 0 : v.getUint8(at);
            case 'uint8_t': return v.getUint8(at);
            case 'uint64_t': case 'int64_t': return field ? v.getBigUint64(at, true) : u64(v.getBigUint64(at, true));
            case 'size_t': return Number(v.getBigUint64(at, true));
        }
        throw new Error(`unknown scalar ${c}`);
    }

    value(type, field) {
        switch (type.kind) {
            case 'scalar': return this.scalar(type.c, field);
            case 'string': return this.string();
            case 'struct': return Object.fromEntries(type.fields.map(f => [f.name, this.value(f.type, true)]));
            default: throw new Error(`cannot decode ${type.kind}`);
        }
    }

    param(type) {
        if (type.kind === 'function' || type.kind === 'out') return undefined;
        if (type.kind !== 'buffer') return this.value(type, false);
        const length = Number(this.view.getBigUint64(this.at, true));
        this.at += 8;
        const element = type.element;
        let data;
        if (element.kind === 'scalar' && ARRAYS[element.c]) {
            const bytes = this.take(length * SIZES[element.c]);
            const copy = new Uint8Array(bytes);
            data = new ARRAYS[element.c](copy.buffer, 0, length);
        } else {
            data = [];
            for (let i = 0; i < length; i++) data.push(this.value(element, true));
        }
        return { [type.data]: data, [type.length]: length };
    }
}

class Writer {
    constructor(kind) {
        this.buffer = Buffer.alloc(256);
        this.at = 0;
        this.u8(kind.charCodeAt(0));
    }
    reserve(n) {
        if (this.at + n <= this.buffer.length) return;
        const grown = Buffer.alloc(Math.max(this.buffer.length * 2, this.at + n));
        this.buffer.copy(grown, 0, 0, this.at);
        this.buffer = grown;
    }
    u8(v) { this.reserve(1); this.buffer.writeUInt8(v & 0xff, this.at); this.at += 1; }
    i32(v) { this.reserve(4); this.buffer.writeInt32LE(v | 0, this.at); this.at += 4; }
    u32(v) { this.reserve(4); this.buffer.writeUInt32LE(v >>> 0, this.at); this.at += 4; }
    f32(v) { this.reserve(4); this.buffer.writeFloatLE(v, this.at); this.at += 4; }
    f64(v) { this.reserve(8); this.buffer.writeDoubleLE(v, this.at); this.at += 8; }
    u64(v) { this.reserve(8); this.buffer.writeBigUInt64LE(BigInt.asUintN(64, v), this.at); this.at += 8; }
    bytes(b) { this.reserve(b.length); this.buffer.set(b, this.at); this.at += b.length; }
    string(s) { const b = Buffer.from(s, 'utf8'); this.u32(b.length); this.bytes(b); }
    finish() { return this.buffer.subarray(0, this.at); }

    result(type, v) {
        if (type.kind === 'void') return;
        if (type.kind === 'struct') {
            const value = v ?? {};
            for (const f of type.fields) this.field(f.type, value[f.name] ?? 0);
            return;
        }
        switch (type.c) {
            case 'float': return this.f32(Math.fround(Number(v)));
            case 'double': return this.f64(Number(v));
            case 'bool': return this.u8(int32(v) & 1);
            case 'uint8_t': return this.u8(int32(v));
            case 'int32_t': case 'uint32_t': return this.i32(int32(v));
            default: return this.u64(BigInt(v ?? 0));
        }
    }

    field(type, x) {
        if (type.kind === 'struct') {
            for (const f of type.fields) this.field(f.type, (x ?? {})[f.name] ?? 0);
            return;
        }
        switch (type.c) {
            case 'float': return this.f32(Number(x) || 0);
            case 'double': return this.f64(Number(x) || 0);
            case 'int32_t': return this.i32(Number(x) | 0);
            case 'uint32_t': return this.u32(Number(x) >>> 0);
            case 'bool': case 'uint8_t': return this.u8(x ? 1 : 0);
            default: return this.u64(BigInt(x ?? 0));
        }
    }
}

function line(sink) {
    const decoder = new TextDecoder();
    let pending = '';
    return chunk => {
        pending += decoder.decode(chunk, { stream: true });
        let at;
        while ((at = pending.indexOf('\n')) >= 0) {
            sink(pending.slice(0, at));
            pending = pending.slice(at + 1);
        }
    };
}
