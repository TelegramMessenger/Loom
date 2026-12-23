import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { demux } from '../web/media/containers.js';
import { MediaImages, sniff, playbackTick, frameIndex } from '../web/media/images.js';
import { oggPackets, isOggOpus } from '../web/media/audio.js';

const demo = name => new Uint8Array(readFileSync(new URL(`media/media/${name}`, import.meta.url)));
const LOOM = new URL('../../media/fixtures/', import.meta.url);
const loom = name => (existsSync(new URL(name, LOOM)) ? new Uint8Array(readFileSync(new URL(name, LOOM))) : null);

test('WebM: VP9 with its alpha stream, frame times from the clusters', () => {
    const track = demux(demo('sticker.webm'));
    assert.equal(track.codec, 'vp09.00.10.08');
    assert.deepEqual([track.width, track.height, track.alpha], [256, 256, true]);
    assert.equal(track.samples.length, 60);
    assert.ok(track.samples[0].key && track.samples.every(s => s.alpha?.length > 0));
    assert.equal(track.samples[1].pts, 33000);
    assert.equal(track.defaultDuration, 33000);
    const fixture = loom('sample.webm');
    if (fixture) assert.deepEqual(demux(fixture).samples.map(s => s.pts), [0, 200000, 400000, 600000, 800000]);
});

test('MP4: H.264 with B-frames, presentation times past the edit list', () => {
    const track = demux(demo('video.mp4'));
    assert.match(track.codec, /^avc1\.4d/);
    assert.ok(track.description?.length > 0);
    assert.deepEqual([track.width, track.height, track.samples.length], [480, 270, 120]);
    const times = track.samples.map(s => s.pts).sort((a, b) => a - b);
    assert.equal(times[0], 0);
    assert.equal(times[1], 33333);
    assert.ok(track.samples.some((s, i) => i > 0 && s.pts < track.samples[i - 1].pts), 'decode order differs from presentation order');
    const fixture = loom('sample.mp4');
    if (fixture) assert.deepEqual(demux(fixture).samples.map(s => s.pts).sort((a, b) => a - b), [0, 200000, 400000, 600000, 800000]);
});

test('formats come from the first bytes, else the name', () => {
    assert.equal(sniff(demo('plane.tgs')).kind, 'sticker');
    assert.equal(sniff(demo('sticker.webm')).type, 'video/webm');
    assert.equal(sniff(demo('video.mp4')).type, 'video/mp4');
    assert.equal(sniff(demo('animation.gif')).type, 'image/gif');
    assert.equal(sniff(demo('photo.jpg'), 'photo.png').type, 'image/jpeg');
    assert.equal(sniff(new Uint8Array(16), 'x.webp').type, 'image/webp');
    assert.equal(sniff(new Uint8Array(16), 'x.bin'), null);
});

test('frame timing follows GPUI playback_tick', () => {
    const down = x => {
        const view = new DataView(new ArrayBuffer(8));
        view.setFloat64(0, x);
        view.setBigUint64(0, view.getBigUint64(0) - 1n);
        return view.getFloat64(0);
    };
    for (const start of [0, 1, 2, 60]) {
        for (let tick = 1; tick < 60; tick++) {
            const time = start + tick * (1 / 60);
            assert.equal(playbackTick(down(time), 1), tick - 1);
            assert.equal(playbackTick(time, 1), tick);
        }
    }
    assert.equal(playbackTick(down(4.5), 0.9), 53);
    assert.equal(playbackTick(4.5, 0.9), 0);
    assert.equal(playbackTick(1, 0), 0);
    for (const time of [-1, 0, NaN, Infinity, -Infinity]) assert.equal(playbackTick(time, 1), 0);
    const starts = [0, 200000, 400000, 600000, 800000];
    assert.equal(frameIndex(starts, playbackTick(0.39, 1) / 60), 1);
    assert.equal(frameIndex(starts, playbackTick(0.41, 1) / 60), 2);
    assert.equal(frameIndex(starts, playbackTick(1.95, 1) / 60), 4);
});

test('Ogg Opus packets and the last granule position', () => {
    const voice = demo('voice.ogg');
    assert.ok(isOggOpus(voice));
    const packets = oggPackets(voice);
    assert.equal(new TextDecoder().decode(packets[0].subarray(0, 8)), 'OpusHead');
    assert.equal(new TextDecoder().decode(packets[1].subarray(0, 8)), 'OpusTags');
    const preSkip = packets[0][10] | (packets[0][11] << 8);
    assert.equal((packets.granule - preSkip) / 48000, 3);
});

test('pictures a host pushes keep their id and read back as BGRA (GPUI hosted.rs)', () => {
    const images = new MediaImages({ read: () => null }, () => {});
    const id = images.create();
    assert.deepEqual([images.state(id), images.width(id), images.frameCount(id)], [1, 0, 1]);
    assert.ok(images.push(id, 1, 2, new Uint8Array([1, 2, 3, 255, 4, 5, 6, 255])));
    assert.deepEqual([images.width(id), images.height(id)], [1, 2]);
    const out = new Uint8Array(8);
    assert.ok(images.read(id, out));
    assert.deepEqual([...out], [3, 2, 1, 255, 6, 5, 4, 255]);
    assert.ok(!images.push(id, 0, 1, new Uint8Array(0)));
    assert.ok(!images.push(id, 2, 1, new Uint8Array(4)));
    assert.ok(!images.push(id, 2049, 1, new Uint8Array(2049 * 4)));
    assert.ok(!images.push(id + 1, 1, 1, new Uint8Array(4)));
    const second = images.create();
    images.close(id);
    images.close(id);
    assert.ok(!images.push(id, 1, 1, new Uint8Array(4)));
    assert.equal(images.create(), id);
    assert.equal(images.create(), second + 1);
    const made = images.from(new Uint8Array([9, 8, 7, 255]), 1);
    assert.deepEqual([images.state(made), images.width(made), images.height(made), images.frameCount(made)], [1, 1, 1, 0]);
    assert.equal(images.from(new Uint8Array(3), 1), 0);
});

test('a missing file fails; ids follow the opening order', async () => {
    const images = new MediaImages({ read: () => null }, () => {});
    const warn = console.warn;
    console.warn = () => {};
    try {
        assert.equal(images.open('/a.png'), 1);
        assert.equal(images.open('/b.png'), 2);
        assert.equal(images.open('/a.png'), 1);
        assert.equal(images.state(1), 0);
        await new Promise(resolve => setTimeout(resolve, 10));
        assert.equal(images.state(1), 2);
        assert.equal(images.frameCount(1), 0);
    } finally {
        console.warn = warn;
    }
});
