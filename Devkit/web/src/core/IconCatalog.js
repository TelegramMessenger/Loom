import { LoomVectorTable } from './VectorTable.js';
import { VectorLimits } from './Vector.js';

export class LoomIconCatalogFormatError extends Error {
    constructor(description) {
        super(description);
        this.description = description;
    }
    toString() { return this.description; }
}

export class LoomIconCatalog {
    static FormatError = LoomIconCatalogFormatError;
    static counter = 0;
    static readFile = null;

    constructor(table) {
        LoomIconCatalog.counter += 1;
        this.identity = LoomIconCatalog.counter;
        this.table = table;
    }

    static init$bytes(bytes) {
        return new LoomIconCatalog(LoomIconCatalog.read(bytes, m => new LoomIconCatalogFormatError(m)));
    }

    static init$file(path) {
        const limit = LoomVectorTable.maxIconSetBytes + 1;
        const read = LoomIconCatalog.readFile;
        if (read === null) throw new Error(`no file reader for ${path}`);
        const bytes = read(path, limit);
        return LoomIconCatalog.init$bytes(bytes.length > limit ? bytes.subarray(0, limit) : bytes);
    }

    static read(bytes, limitError) {
        if (bytes.length > LoomVectorTable.maxIconSetBytes) throw limitError(`icon set is larger than ${LoomVectorTable.maxIconSetBytes} bytes`);
        const table = new LoomVectorTable(bytes, VectorLimits.skinIcon);
        if (table.count > LoomVectorTable.maxIconSetEntries) throw limitError(`more than ${LoomVectorTable.maxIconSetEntries} icons`);
        return table;
    }

    get names() { return this.table.names; }

    contains(name) { return this.table.contains(name); }

    vector(name) { return this.table.vector(name); }
}
