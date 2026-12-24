import { LoomHostModules } from '../core/HostModules.js';
import { LoomModuleSource } from '../core/ModuleSource.js';
import { LoomCompilerResources } from './LoomCompilerResources.js';
import { CompileError, FileAST } from './Syntax.js';

class Entry {
    constructor(text, parsed = null) {
        this.text = text;
        this.parsed = parsed;
    }
}

const cache = new Map();

export class LoomBuiltinModules {
    static names = ['loom:vec3', 'loom:vec2', 'loom:flight', 'loom:wind', 'loom:chase', 'loom:steer', 'loom:weather'];

    static get hostNames() { return LoomHostModules.names; }

    static get hostSource() { return LoomHostModules.source; }

    static isBuiltin(path) {
        return path.startsWith('loom:') || LoomHostModules.text(path) !== null;
    }

    static text(path) {
        const host = LoomHostModules.text(path);
        if (host !== null) {
            if (cache.get(path)?.text !== host) cache.set(path, new Entry(host));
            return host;
        }
        if (!LoomBuiltinModules.names.includes(path)) return null;
        const cached = cache.get(path);
        if (cached !== undefined) return cached.text;
        const name = path.slice('loom:'.length);
        const t = LoomCompilerResources.read(`Docs/modules/${name}.loom`);
        if (t === null) return null;
        cache.set(path, new Entry(t));
        return t;
    }

    static source(path) {
        const t = LoomBuiltinModules.text(path);
        return t === null ? null : new LoomModuleSource(path, t);
    }

    static parsed(builtin) {
        const entry = cache.get(builtin.id);
        if (entry !== undefined && entry.parsed !== null) return entry.parsed;
        const file = FileAST.parseModule(builtin.text);
        const current = cache.get(builtin.id);
        if (current !== undefined) current.parsed = file;
        return file;
    }

    static noFiles = (_path, _importer) => {
        throw new CompileError('module imports other than loom: modules require a resolver', 1, 1);
    };
}
