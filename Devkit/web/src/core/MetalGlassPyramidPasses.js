import { Range, ClosedRange } from './swift.js';
import { MetalGlassPyramidPlan } from './MetalGlassModel.js';

const f32 = Math.fround;

const members = {
    levelSize(level) {
        const side = k => Math.max(1, Math.floor((this.noBaseMip ? Math.trunc(this.dst0[k] / 2) : this.dst0[k]) / 2 ** level));
        return { width: side(0), height: side(1) };
    },

    compressesCapture(options) {
        return (options.captureLossy || (options.compressionRule && this.captureLossyByRule)) && !this.captureHalf && this.yUp;
    },

    compressesLevels(options) {
        return options.pyramidLossy && (!options.compressionRule || this.pyramidLossyByRule);
    },

    captureParameters(rootPixels, originPixels) {
        const origin = this.capOriginCanvas;
        return [f32(origin[0]), f32(origin[1]), f32(this.capSize[0]), f32(this.capSize[1]), f32(this.cpx), this.downsampleCapture ? 1 : 0,
            f32(rootPixels[0]), f32(rootPixels[1]), this.yUp ? 1 : 0, f32(originPixels[0]), f32(originPixels[1])];
    },

    copyParameters(width, height, edgeMode) {
        return this.copyValues(width, height, edgeMode, v => v | 0);
    },

    downsampleParameters(width, height) {
        return [f32(width), f32(height), f32(1 / f32(width)), f32(1 / f32(height)), this.yUp ? 1 : 0];
    },

    copyValues(width, height, edgeMode, value) {
        const base = this.texCoordBase;
        return [value(base[0]), value(base[1]), value(this.capSize[0] - 1), value(this.capSize[1] - 1), value(width), value(height), value(edgeMode),
            value(this.yUp ? 1 : 0), value(this.capSize[1])];
    },
};

const getters = {
    blurredLevel() { return this.noBaseMip ? 0 : 1; },
    blurredSize() { return { width: Math.max(1, this.dst0[0] >> 1), height: Math.max(1, this.dst0[1] >> 1) }; },
    copiedLevels() { return new ClosedRange(0, Math.min(this.blurredLevel, this.mips - 1)); },
    downsampledLevels() { return new Range(this.blurredLevel + 1, Math.max(this.blurredLevel + 1, this.mips)); },
};

export function install() {
    Object.assign(MetalGlassPyramidPlan.prototype, members);
    for (const [name, get] of Object.entries(getters)) Object.defineProperty(MetalGlassPyramidPlan.prototype, name, { configurable: true, get });
}
