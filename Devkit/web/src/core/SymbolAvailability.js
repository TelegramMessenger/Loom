import { utf8Count } from './swift.js';

export class LoomSymbolAvailability {
    static longestName = 128;

    static system = null;

    static isAvailable$_(name) {
        return LoomSymbolAvailability.system?.isAvailable(name) ?? false;
    }

    static isAvailable$_$host(name, host) {
        if (!(name.length !== 0 && utf8Count(name) <= LoomSymbolAvailability.longestName)) return false;
        return host?.drawsSymbol(name) ?? LoomSymbolAvailability.isAvailable$_(name);
    }

    static isAvailable(name, host) {
        return arguments.length >= 2 ? LoomSymbolAvailability.isAvailable$_$host(name, host) : LoomSymbolAvailability.isAvailable$_(name);
    }
}

export class LoomSymbolCache {
    constructor(lookup) {
        this.known = new Map();
        this.lookup = lookup;
    }

    isAvailable(name) {
        if (!(name.length !== 0 && utf8Count(name) <= LoomSymbolAvailability.longestName)) return false;
        const cached = this.known.get(name);
        if (cached !== undefined) return cached;
        const found = this.lookup(name);
        if (this.known.size >= 256) this.known.clear();
        this.known.set(name, found);
        return found;
    }
}
