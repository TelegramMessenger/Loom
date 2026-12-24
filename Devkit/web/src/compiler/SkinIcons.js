import { utf8Count, characters, compareStrings, ClosedRange } from '../core/swift.js';
import { VectorLimits } from '../core/Vector.js';
import { LoomVectorTable, LoomVectorTableEntry } from '../core/VectorTable.js';
import { LoomSVG } from './SVG.js';

export class LoomSkinIconsLimits {
    constructor(count, sourceBytes, side = new ClosedRange(1, 128), vector = VectorLimits.skinIcon) {
        this.count = count;
        this.sourceBytes = sourceBytes;
        this.side = side;
        this.vector = vector;
    }

    clone() { return new LoomSkinIconsLimits(this.count, this.sourceBytes, new ClosedRange(this.side.lowerBound, this.side.upperBound), this.vector.clone()); }

    equals(o) {
        return o instanceof LoomSkinIconsLimits && this.count === o.count && this.sourceBytes === o.sourceBytes && this.side.equals(o.side) && this.vector.equals(o.vector);
    }
}

export class LoomSkinIconsLayer {
    constructor(id, official, icons) {
        this.id = id;
        this.official = official;
        this.icons = icons instanceof Map ? icons : new Map(Object.entries(icons));
    }

    clone() { return new LoomSkinIconsLayer(this.id, this.official, new Map(this.icons)); }
}

export class LoomSkinIconsResult {
    constructor(table, names, failures) {
        this.table = table;
        this.names = names;
        this.failures = failures;
    }
}

export class LoomSkinIconsFailure extends Error {
    constructor(description) {
        super(description);
        this.name = 'Failure';
        this.description = description;
    }
    toString() { return this.description; }
}

function describe(error) {
    if (error !== null && typeof error === 'object' && typeof error.description === 'string') return error.description;
    return String(error);
}

export class LoomSkinIcons {
    static Limits = LoomSkinIconsLimits;
    static Layer = LoomSkinIconsLayer;
    static Result = LoomSkinIconsResult;
    static Failure = LoomSkinIconsFailure;

    static get imported() { return new LoomSkinIconsLimits(64, 512 << 10); }
    static get official() { return new LoomSkinIconsLimits(LoomVectorTable.maxIconSetEntries, 1536 << 10); }
    static failurePrefix = 'icon.';

    static compile(layers) {
        const vectors = new Map();
        const failures = new Map();
        for (const layer of layers) {
            const limits = layer.official ? LoomSkinIcons.official : LoomSkinIcons.imported;
            if (!(layer.icons.size <= limits.count)) {
                throw new LoomSkinIconsFailure(`Use at most ${limits.count} icons in ${characters(layer.id).slice(0, 64).join('')}.`);
            }
            let total = 0;
            for (const source of layer.icons.values()) total += utf8Count(source);
            if (!(total <= limits.sourceBytes)) {
                throw new LoomSkinIconsFailure(`Keep the icons of ${characters(layer.id).slice(0, 64).join('')} under ${limits.sourceBytes >> 10} KiB of SVG.`);
            }
            for (const name of layer.icons.keys()) {
                if (!LoomVectorTable.isValidName(name)) {
                    throw new LoomSkinIconsFailure(`Rename icon ${characters(name).slice(0, 64).join('')} to an app icon name: letters, digits, _, - and . only.`);
                }
            }
            const sorted = [...layer.icons.entries()].sort((a, b) => compareStrings(a[0], b[0]));
            for (const [name, source] of sorted) {
                try {
                    vectors.set(name, LoomSkinIcons.vector(source, limits));
                    failures.delete(LoomSkinIcons.failurePrefix + name);
                } catch (error) {
                    failures.set(LoomSkinIcons.failurePrefix + name, characters(describe(error)).slice(0, 512).join(''));
                }
            }
        }
        if (vectors.size === 0) return new LoomSkinIconsResult(null, [], failures);
        if (!(vectors.size <= LoomVectorTable.maxIconSetEntries)) throw new LoomSkinIconsFailure(`Use at most ${LoomVectorTable.maxIconSetEntries} icons in the skin and its parents together.`);
        const table = LoomVectorTable.encode([...vectors].map(([name, vector]) => new LoomVectorTableEntry(name, vector)));
        if (!(table.length <= LoomVectorTable.maxIconSetBytes)) throw new LoomSkinIconsFailure(`Simplify the icons: their vectors exceed ${LoomVectorTable.maxIconSetBytes >> 20} MiB.`);
        return new LoomSkinIconsResult(table, [...vectors.keys()].sort(compareStrings), failures);
    }

    static vector(source, limits = LoomSkinIcons.imported) {
        if (source.includes('\0')) throw new LoomSkinIconsFailure('Remove binary data from the SVG.');
        if (!(utf8Count(source) <= limits.vector.maxSourceBytes)) {
            throw new LoomSkinIconsFailure(`Keep each icon under ${limits.vector.maxSourceBytes >> 10} KiB of SVG.`);
        }
        const vector = LoomSVG.compile(source, limits.vector).vector;
        if (!(limits.side.contains(vector.content.width) && limits.side.contains(vector.content.height))) {
            throw new LoomSkinIconsFailure(`Give the icon a width and height of ${Math.trunc(limits.side.lowerBound)} to ${Math.trunc(limits.side.upperBound)} points.`);
        }
        return vector;
    }
}
