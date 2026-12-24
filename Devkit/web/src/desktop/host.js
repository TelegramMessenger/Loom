export const H = {};

export const io = { stderr: text => console.error(text.endsWith('\n') ? text.slice(0, -1) : text) };

export function u32(x) { return x | 0; }
export function bool(b) { return b ? 1 : 0; }
export const f32 = Math.fround;
export function f32Result(x) { return Math.fround(Number(x) || 0); }
export function u32Result(x) { return Number(x) >>> 0; }
export function boolResult(x) { return Number(x) !== 0 && x !== false; }

export const FS = {
    root: null,
    cwd: '/',

    absolute(path) { return path.startsWith('/') ? path : FS.join(FS.cwd, path); },

    standardized(path) {
        const out = [];
        for (const part of path.split('/')) {
            if (part === '' || part === '.') continue;
            if (part === '..') out.pop();
            else out.push(part);
        }
        return '/' + out.join('/');
    },

    join(base, name) {
        if (base.endsWith('/')) return base + name;
        return base + '/' + name;
    },

    deletingLastPathComponent(path) {
        const trimmed = path.length > 1 && path.endsWith('/') ? path.slice(0, -1) : path;
        if (trimmed === '/') return '/..';
        const at = trimmed.lastIndexOf('/');
        const last = trimmed.slice(at + 1);
        if (last === '..') return trimmed + '/..';
        if (at <= 0) return at === 0 ? '/' : '.';
        return trimmed.slice(0, at);
    },

    lastPathComponent(path) {
        const trimmed = path.length > 1 && path.endsWith('/') ? path.slice(0, -1) : path;
        return trimmed.slice(trimmed.lastIndexOf('/') + 1);
    },

    pathExtension(path) {
        const name = FS.lastPathComponent(path);
        const dot = name.lastIndexOf('.');
        return dot > 0 && dot < name.length - 1 ? name.slice(dot + 1) : '';
    },

    deletingPathExtension(path) {
        const ext = FS.pathExtension(path);
        return ext === '' ? path : path.slice(0, path.length - ext.length - 1);
    },

    appendingPathExtension(path, ext) { return path + '.' + ext; },

    node(path) { return FS.root ? FS.root.walk(FS.standardized(path)) : null; },

    exists(path) { return FS.node(path) !== null; },

    data(path) {
        const bytes = FS.root ? FS.root.read(FS.standardized(path)) : null;
        if (bytes === null) throw new FileError(path);
        return bytes;
    },

    text(path) { return new TextDecoder().decode(FS.data(path)); },

    json(path) {
        const text = FS.text(path);
        try {
            return JSON.parse(text);
        } catch (error) {
            throw new FileError(path, `The data couldn’t be read because it isn’t in the correct format. (${error.message})`);
        }
    },

    list(path) {
        const node = FS.node(path);
        if (!node || !(node.entries instanceof Map)) return null;
        return [...node.entries.keys()].map(name => FS.join(FS.standardized(path), name));
    },
};

export class FileError extends Error {
    constructor(path, message) {
        super(message ?? `The file “${FS.lastPathComponent(path)}” couldn’t be opened because there is no such file.`);
        this.path = path;
    }
    get description() { return this.message; }
    toString() { return this.message; }
}

export function describe(error) {
    if (error == null) return '';
    if (typeof error.description === 'string') return error.description;
    if (error instanceof Error) return error.message;
    return String(error);
}
