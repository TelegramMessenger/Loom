export class LoomCompilerResources {
    static reader = null;
    static lister = null;

    static read(relativePath) {
        const reader = LoomCompilerResources.reader;
        if (typeof reader !== 'function') return null;
        const text = reader(relativePath);
        return typeof text === 'string' ? text : null;
    }

    static list(folder) {
        const lister = LoomCompilerResources.lister;
        if (typeof lister !== 'function') return [];
        const names = lister(folder);
        return Array.isArray(names) ? names.slice() : [];
    }
}
