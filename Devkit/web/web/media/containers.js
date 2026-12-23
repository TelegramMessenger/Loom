const EBML = 0x1a45dfa3, SEGMENT = 0x18538067, INFO = 0x1549a966, TIMESCALE = 0x2ad7b1, TRACKS = 0x1654ae6b, TRACK = 0xae;
const TRACK_NUMBER = 0xd7, TRACK_TYPE = 0x83, CODEC_ID = 0x86, CODEC_PRIVATE = 0x63a2, DEFAULT_DURATION = 0x23e383;
const VIDEO = 0xe0, PIXEL_WIDTH = 0xb0, PIXEL_HEIGHT = 0xba, DISPLAY_WIDTH = 0x54b0, DISPLAY_HEIGHT = 0x54ba, DISPLAY_UNIT = 0x54b2, ALPHA_MODE = 0x53c0;
const CLUSTER = 0x1f43b675, TIMECODE = 0xe7, SIMPLE_BLOCK = 0xa3, BLOCK_GROUP = 0xa0, BLOCK = 0xa1, BLOCK_DURATION = 0x9b, REFERENCE_BLOCK = 0xfb;
const BLOCK_ADDITIONS = 0x75a1, BLOCK_MORE = 0xa6, BLOCK_ADD_ID = 0xee, BLOCK_ADDITIONAL = 0xa5;
const TOP = new Set([CLUSTER, 0x1c53bb6b, 0x1254c367, 0x1941a469, 0x114d9b74, INFO, TRACKS, 0x1043a770]);

function vint(bytes, at, keepMarker) {
    const first = bytes[at];
    if (first === undefined || first === 0) return null;
    let length = 1;
    while (!(first & (0x80 >> (length - 1)))) length++;
    if (at + length > bytes.length) return null;
    let value = keepMarker ? first : first & (0xff >> length);
    let unknown = value === (0xff >> length);
    for (let i = 1; i < length; i++) {
        value = value * 256 + bytes[at + i];
        if (bytes[at + i] !== 0xff) unknown = false;
    }
    return { value, length, unknown: !keepMarker && unknown };
}

function* elements(bytes, start, end, stop = null) {
    let at = start;
    while (at < end) {
        const id = vint(bytes, at, true);
        if (!id) return;
        const size = vint(bytes, at + id.length, false);
        if (!size) return;
        if (stop && stop.has(id.value)) return;
        const body = at + id.length + size.length;
        const finish = size.unknown ? end : Math.min(end, body + size.value);
        yield { id: id.value, body, end: finish, unknown: size.unknown };
        if (size.unknown) return;
        at = finish;
    }
}

function uint(bytes, e) {
    let value = 0;
    for (let i = e.body; i < e.end; i++) value = value * 256 + bytes[i];
    return value;
}

function webmTrack(bytes, entry) {
    const track = { number: 0, type: 0, codecId: '', private: null, defaultDuration: 0, width: 0, height: 0, displayWidth: 0, displayHeight: 0, displayUnit: 0, alphaMode: 0 };
    for (const e of elements(bytes, entry.body, entry.end)) {
        switch (e.id) {
            case TRACK_NUMBER: track.number = uint(bytes, e); break;
            case TRACK_TYPE: track.type = uint(bytes, e); break;
            case CODEC_ID: track.codecId = new TextDecoder().decode(bytes.subarray(e.body, e.end)).replace(/\0+$/, ''); break;
            case CODEC_PRIVATE: track.private = bytes.slice(e.body, e.end); break;
            case DEFAULT_DURATION: track.defaultDuration = uint(bytes, e); break;
            case VIDEO:
                for (const v of elements(bytes, e.body, e.end)) {
                    if (v.id === PIXEL_WIDTH) track.width = uint(bytes, v);
                    else if (v.id === PIXEL_HEIGHT) track.height = uint(bytes, v);
                    else if (v.id === DISPLAY_WIDTH) track.displayWidth = uint(bytes, v);
                    else if (v.id === DISPLAY_HEIGHT) track.displayHeight = uint(bytes, v);
                    else if (v.id === DISPLAY_UNIT) track.displayUnit = uint(bytes, v);
                    else if (v.id === ALPHA_MODE) track.alphaMode = uint(bytes, v);
                }
                break;
        }
    }
    return track;
}

function block(bytes, start, end, number) {
    const track = vint(bytes, start, false);
    if (!track || start + track.length + 3 > end) return undefined;
    if (track.value !== number) return null;
    const at = start + track.length;
    const relative = (bytes[at] << 24 >> 16) | bytes[at + 1];
    const flags = bytes[at + 2];
    if (flags & 0x06) return undefined;
    return { relative, key: (flags & 0x80) !== 0, data: bytes.slice(at + 3, end) };
}

export function webm(bytes) {
    let first = null;
    for (const e of elements(bytes, 0, bytes.length)) {
        first = e;
        break;
    }
    if (!first || first.id !== EBML) return null;
    let scale = 1000000, track = null;
    const samples = [];
    const segment = [...elements(bytes, first.end, bytes.length)].find(e => e.id === SEGMENT);
    if (!segment) return null;
    let at = segment.body;
    while (at < segment.end) {
        const [e] = elements(bytes, at, segment.end);
        if (!e) break;
        let next = e.end;
        if (e.id === INFO) {
            for (const i of elements(bytes, e.body, e.end)) if (i.id === TIMESCALE) scale = uint(bytes, i);
        } else if (e.id === TRACKS) {
            for (const t of elements(bytes, e.body, e.end)) {
                if (t.id !== TRACK || track) continue;
                const found = webmTrack(bytes, t);
                if (found.type === 1) track = found;
            }
        } else if (e.id === CLUSTER) {
            if (!track) return null;
            let base = 0;
            next = e.end;
            for (const c of elements(bytes, e.body, e.end, e.unknown ? TOP : null)) {
                next = c.end;
                if (c.id === TIMECODE) base = uint(bytes, c);
                else if (c.id === SIMPLE_BLOCK) {
                    const b = block(bytes, c.body, c.end, track.number);
                    if (b === undefined) return null;
                    if (b) samples.push({ time: base + b.relative, key: b.key, data: b.data, alpha: null, duration: 0 });
                } else if (c.id === BLOCK_GROUP) {
                    let b = null, alpha = null, duration = 0, referenced = false;
                    for (const g of elements(bytes, c.body, c.end)) {
                        if (g.id === BLOCK) b = block(bytes, g.body, g.end, track.number);
                        else if (g.id === BLOCK_DURATION) duration = uint(bytes, g);
                        else if (g.id === REFERENCE_BLOCK) referenced = true;
                        else if (g.id === BLOCK_ADDITIONS) {
                            for (const more of elements(bytes, g.body, g.end)) {
                                if (more.id !== BLOCK_MORE) continue;
                                let id = 1, data = null;
                                for (const m of elements(bytes, more.body, more.end)) {
                                    if (m.id === BLOCK_ADD_ID) id = uint(bytes, m);
                                    else if (m.id === BLOCK_ADDITIONAL) data = bytes.slice(m.body, m.end);
                                }
                                if (id === 1 && data) alpha = data;
                            }
                        }
                    }
                    if (b === undefined) return null;
                    if (b) samples.push({ time: base + b.relative, key: !referenced, data: b.data, alpha, duration });
                }
            }
            if (!e.unknown) next = e.end;
        }
        if (next <= at) break;
        at = next;
    }
    if (!track || samples.length === 0) return null;
    const micro = scale / 1000;
    for (const s of samples) {
        s.pts = Math.round(s.time * micro);
        s.duration = Math.round(s.duration * micro);
    }
    const codec = track.codecId === 'V_VP9' ? vp9Codec(samples.find(s => s.key)?.data) : track.codecId === 'V_VP8' ? 'vp8' : null;
    if (!codec) return null;
    const display = track.displayUnit === 0 && track.displayWidth > 0 && track.displayHeight > 0;
    return {
        codec,
        width: display ? track.displayWidth : track.width,
        height: display ? track.displayHeight : track.height,
        codedWidth: track.width,
        codedHeight: track.height,
        alpha: track.alphaMode === 1 && samples.some(s => s.alpha),
        defaultDuration: Math.round(Math.round(track.defaultDuration / scale) * micro),
        samples: samples.map(({ pts, key, data, alpha, duration }) => ({ pts, key, data, alpha, duration })),
    };
}

function vp9Codec(frame) {
    if (!frame || frame.length < 1 || (frame[0] >> 6) !== 2) return 'vp09.00.10.08';
    const profile = ((frame[0] >> 5) & 1) | (((frame[0] >> 4) & 1) << 1);
    return `vp09.0${profile}.10.${profile >= 2 ? '10' : '08'}`;
}

function* boxes(view, start, end) {
    let at = start;
    while (at + 8 <= end) {
        let size = view.getUint32(at);
        const type = String.fromCharCode(view.getUint8(at + 4), view.getUint8(at + 5), view.getUint8(at + 6), view.getUint8(at + 7));
        let body = at + 8;
        if (size === 1) {
            if (at + 16 > end) return;
            size = Number(view.getBigUint64(at + 8));
            body = at + 16;
        } else if (size === 0) size = end - at;
        if (size < body - at || at + size > end) return;
        yield { type, body, end: at + size };
        at += size;
    }
}

const child = (view, box, type) => {
    for (const b of boxes(view, box.body, box.end)) if (b.type === type) return b;
    return null;
};
const path = (view, box, ...types) => types.reduce((b, type) => (b ? child(view, b, type) : null), box);

function hex(n) { return n.toString(16).padStart(2, '0'); }

export function mp4(bytes) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const top = [...boxes(view, 0, bytes.length)];
    if (top[0]?.type !== 'ftyp') return null;
    const moov = top.find(b => b.type === 'moov');
    if (!moov || child(view, moov, 'mvex')) return null;
    for (const trak of boxes(view, moov.body, moov.end)) {
        if (trak.type !== 'trak') continue;
        const hdlr = path(view, trak, 'mdia', 'hdlr');
        if (!hdlr || String.fromCharCode(...bytes.subarray(hdlr.body + 8, hdlr.body + 12)) !== 'vide') continue;
        return mp4Track(bytes, view, trak);
    }
    return null;
}

export function mp4HasSound(bytes) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const moov = [...boxes(view, 0, bytes.length)].find(b => b.type === 'moov');
    if (!moov) return false;
    for (const trak of boxes(view, moov.body, moov.end)) {
        const hdlr = trak.type === 'trak' ? path(view, trak, 'mdia', 'hdlr') : null;
        if (hdlr && String.fromCharCode(...bytes.subarray(hdlr.body + 8, hdlr.body + 12)) === 'soun') return true;
    }
    return false;
}

function mp4Track(bytes, view, trak) {
    const mdhd = path(view, trak, 'mdia', 'mdhd'), tkhd = child(view, trak, 'tkhd');
    const stbl = path(view, trak, 'mdia', 'minf', 'stbl');
    if (!mdhd || !stbl) return null;
    const timescale = view.getUint8(mdhd.body) === 1 ? view.getUint32(mdhd.body + 20) : view.getUint32(mdhd.body + 12);
    if (!(timescale > 0)) return null;
    let shift = 0;
    const elst = path(view, trak, 'edts', 'elst');
    if (elst && view.getUint32(elst.body + 4) > 0) {
        const v1 = view.getUint8(elst.body) === 1;
        const mediaTime = v1 ? Number(view.getBigInt64(elst.body + 16)) : view.getInt32(elst.body + 12);
        if (mediaTime > 0) shift = mediaTime;
    }
    const stsd = child(view, stbl, 'stsd');
    if (!stsd) return null;
    const [entry] = boxes(view, stsd.body + 8, stsd.end);
    if (!entry) return null;
    const codedWidth = view.getUint16(entry.body + 24), codedHeight = view.getUint16(entry.body + 26);
    let codec = null, description;
    const config = { body: entry.body + 78, end: entry.end };
    if (entry.type === 'avc1' || entry.type === 'avc3') {
        const avcC = child(view, config, 'avcC');
        if (!avcC) return null;
        description = bytes.slice(avcC.body, avcC.end);
        codec = `avc1.${hex(description[1])}${hex(description[2])}${hex(description[3])}`;
    } else if (entry.type === 'vp09') {
        const vpcC = child(view, config, 'vpcC');
        if (!vpcC) return null;
        const at = vpcC.body + 4;
        codec = `vp09.${String(bytes[at]).padStart(2, '0')}.${String(bytes[at + 1]).padStart(2, '0')}.${String(bytes[at + 2] >> 4).padStart(2, '0')}`;
    } else return null;

    const stts = child(view, stbl, 'stts'), stsz = child(view, stbl, 'stsz'), stsc = child(view, stbl, 'stsc');
    const stco = child(view, stbl, 'stco') ?? child(view, stbl, 'co64'), ctts = child(view, stbl, 'ctts'), stss = child(view, stbl, 'stss');
    if (!stts || !stsz || !stsc || !stco) return null;
    const count = view.getUint32(stsz.body + 8), fixed = view.getUint32(stsz.body + 4);
    if (count === 0 || count > 100000) return null;
    const sizes = [];
    for (let i = 0; i < count; i++) sizes.push(fixed || view.getUint32(stsz.body + 12 + 4 * i));
    const offsets = [];
    const wide = stco.type === 'co64', chunks = view.getUint32(stco.body + 4);
    for (let i = 0; i < chunks; i++) offsets.push(wide ? Number(view.getBigUint64(stco.body + 8 + 8 * i)) : view.getUint32(stco.body + 8 + 4 * i));
    const runs = [];
    for (let i = 0, n = view.getUint32(stsc.body + 4); i < n; i++) runs.push([view.getUint32(stsc.body + 8 + 12 * i), view.getUint32(stsc.body + 12 + 12 * i)]);
    const deltas = [];
    for (let i = 0, n = view.getUint32(stts.body + 4); i < n && deltas.length < count; i++) {
        const repeat = view.getUint32(stts.body + 8 + 8 * i), delta = view.getUint32(stts.body + 12 + 8 * i);
        for (let k = 0; k < repeat && deltas.length < count; k++) deltas.push(delta);
    }
    const shifts = [];
    if (ctts) {
        const signed = view.getUint8(ctts.body) === 1;
        for (let i = 0, n = view.getUint32(ctts.body + 4); i < n && shifts.length < count; i++) {
            const repeat = view.getUint32(ctts.body + 8 + 8 * i), offset = signed ? view.getInt32(ctts.body + 12 + 8 * i) : view.getUint32(ctts.body + 12 + 8 * i);
            for (let k = 0; k < repeat && shifts.length < count; k++) shifts.push(offset);
        }
    }
    const keys = stss ? new Set(Array.from({ length: view.getUint32(stss.body + 4) }, (_, i) => view.getUint32(stss.body + 8 + 4 * i) - 1)) : null;
    const samples = [];
    let sample = 0, dts = 0;
    for (let c = 0; c < offsets.length && sample < count; c++) {
        let perChunk = 0;
        for (const [firstChunk, n] of runs) if (firstChunk <= c + 1) perChunk = n;
        let at = offsets[c];
        for (let k = 0; k < perChunk && sample < count; k++, sample++) {
            const size = sizes[sample];
            if (at + size > bytes.length) return null;
            const time = dts + (shifts[sample] ?? 0) - shift;
            samples.push({ pts: Math.round(time * 1e6 / timescale), key: keys ? keys.has(sample) : true, data: bytes.slice(at, at + size), alpha: null, duration: Math.round((deltas[sample] ?? 0) * 1e6 / timescale) });
            dts += deltas[sample] ?? 0;
            at += size;
        }
    }
    if (samples.length === 0 || !samples[0].key) return null;
    const width = tkhd ? view.getUint32(tkhd.end - 8) / 65536 : 0, height = tkhd ? view.getUint32(tkhd.end - 4) / 65536 : 0;
    return {
        codec, description,
        width: Math.round(width) || codedWidth, height: Math.round(height) || codedHeight,
        codedWidth, codedHeight,
        alpha: false, defaultDuration: 0, samples,
    };
}

export function demux(bytes) {
    if (bytes[0] === 0x1a && bytes[1] === 0x45 && bytes[2] === 0xdf && bytes[3] === 0xa3) return webm(bytes);
    return mp4(bytes);
}
