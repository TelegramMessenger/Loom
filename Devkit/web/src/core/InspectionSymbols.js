import { utf8, fromUTF8, Int32 } from './swift.js';
import { LoomDebugSymbols, LoomSourceSite, LoomSymbol } from './Profiler.js';

const marker = [255, 255, 255, 255];
const maximumBytes = 2 << 20;

function encodeIntKeyed(map, encodeValue) {
    const out = [];
    for (const [k, v] of map) out.push(k, encodeValue(v));
    return out;
}

function encodeSite(site) {
    const out = {};
    if (site.file !== null && site.file !== undefined) out.file = site.file;
    out.line = site.line;
    out.column = site.column;
    return out;
}

function encodeSymbol(symbol) {
    const out = { name: symbol.name, kind: symbol.kind?.rawValue ?? String(symbol.kind) };
    if (symbol.site !== null && symbol.site !== undefined) out.site = encodeSite(symbol.site);
    out.parent = symbol.parent;
    return out;
}

const isInt = x => Number.isSafeInteger(x);
const isInt32 = x => Number.isInteger(x) && x >= Int32.min && x <= Int32.max;

function fail() { throw new TypeError('LoomDebugSymbols: bad locations'); }

function decodeIntKeyed(json, decodeValue) {
    const out = new Map();
    if (Array.isArray(json)) {
        if (json.length % 2 !== 0) fail();
        for (let i = 0; i < json.length; i += 2) {
            if (!isInt32(json[i])) fail();
            out.set(json[i], decodeValue(json[i + 1]));
        }
        return out;
    }
    if (json === null || typeof json !== 'object') fail();
    for (const [k, v] of Object.entries(json)) {
        const n = Number(k);
        if (!/^-?\d+$/.test(k) || !isInt32(n)) fail();
        out.set(n, decodeValue(v));
    }
    return out;
}

function decodeSite(json) {
    if (json === null || typeof json !== 'object' || Array.isArray(json)) fail();
    const file = json.file ?? null;
    if (file !== null && typeof file !== 'string') fail();
    if (!isInt(json.line) || !isInt(json.column)) fail();
    return new LoomSourceSite(file, json.line, json.column);
}

function decodeSymbol(json) {
    if (json === null || typeof json !== 'object' || Array.isArray(json)) fail();
    if (typeof json.name !== 'string' || typeof json.kind !== 'string' || !isInt32(json.parent)) fail();
    const kind = LoomSymbol.Kind.fromRaw(json.kind);
    if (kind === null || kind === undefined) fail();
    const site = json.site === undefined || json.site === null ? null : decodeSite(json.site);
    return new LoomSymbol(json.name, kind, site, json.parent);
}

function attaching(map) {
    if (!(this.nodeSites.size <= 20000 && this.calls.length <= 20000)) return map;
    let bytes;
    try {
        bytes = utf8(JSON.stringify({
            sites: encodeIntKeyed(this.nodeSites, encodeSite),
            calls: this.calls.map(encodeSymbol),
            parents: encodeIntKeyed(this.nodeCalls, v => v),
        }).replace(/\//g, '\\/'));
    } catch {
        return map;
    }
    if (!(bytes.length <= maximumBytes)) return map;
    const result = new Uint8Array(8 + bytes.length + map.length);
    result.set(marker, 0);
    for (let i = 0; i < 4; i++) result[4 + i] = (bytes.length >>> (i * 8)) & 0xff;
    result.set(bytes, 8);
    result.set(map, 8 + bytes.length);
    return result;
}

function split(data, nodes) {
    if (!(data.length >= 4 && data[0] === 255 && data[1] === 255 && data[2] === 255 && data[3] === 255)) return { symbols: null, map: data };
    if (!(data.length >= 8)) return null;
    const length = (data[4] | (data[5] << 8) | (data[6] << 16)) + data[7] * 0x1000000;
    if (!(length <= maximumBytes && length <= data.length - 8)) return null;
    let locations;
    try {
        const json = JSON.parse(fromUTF8(data.subarray(8, 8 + length)));
        if (json === null || typeof json !== 'object' || Array.isArray(json)) fail();
        if (!Array.isArray(json.calls)) fail();
        locations = {
            sites: decodeIntKeyed(json.sites, decodeSite),
            calls: json.calls.map(decodeSymbol),
            parents: decodeIntKeyed(json.parents, v => { if (!isInt32(v)) fail(); return v; }),
        };
    } catch {
        return null;
    }
    if (!(locations.calls.length <= 20000 && locations.sites.size <= Math.min(20000, nodes))) return null;
    for (const k of locations.sites.keys()) if (!(k >= 0 && k < nodes)) return null;
    for (const [k, v] of locations.parents) if (!(k >= 0 && k < nodes && v >= 0 && v < locations.calls.length)) return null;
    for (let i = 0; i < locations.calls.length; i++) {
        const parent = locations.calls[i].parent;
        if (!(parent >= -1 && parent < i)) return null;
    }
    const symbols = new LoomDebugSymbols();
    symbols.nodeSites = locations.sites;
    symbols.calls = locations.calls;
    symbols.nodeCalls = locations.parents;
    return { symbols, map: data.subarray(8 + length) };
}

export function install() {
    Object.assign(LoomDebugSymbols.prototype, { attaching });
    LoomDebugSymbols.split = split;
}
