import { compareStrings, utf8, utf8Count, dropLast, doubleText } from '../core/swift.js';
import { Document } from '../core/Document.js';
import { DecodeLimits } from '../core/Binary.js';
import { LoomScreenHeader } from '../core/ScreenHeader.js';
import { LoomPreludeBundle } from '../core/PreludeBundle.js';
import { LoomModuleSource } from '../core/ModuleSource.js';
import { LoomBuiltinModules } from './BuiltinModules.js';
import { ModuleParseCache } from './Modules.js';
import { CompileError } from './Syntax.js';
import { LoomCompiler } from './Codegen.js';
import { LoomSVG } from './SVG.js';
import { LoomShaderBuild } from './ShaderBuild.js';

function standardize(path) {
    const absolute = path.startsWith('/');
    const parts = [];
    for (const part of path.split('/')) {
        if (part === '' || part === '.') continue;
        if (part === '..') {
            if (parts.length > 0 && parts[parts.length - 1] !== '..') parts.pop();
            else if (!absolute) parts.push('..');
            continue;
        }
        parts.push(part);
    }
    if (absolute) return '/' + parts.join('/');
    return parts.length === 0 ? '.' : parts.join('/');
}

function pathComponents(path) {
    const parts = path.split('/').filter(p => p !== '');
    return path.startsWith('/') ? ['/', ...parts] : parts;
}

function lastPathComponent(path) {
    const parts = pathComponents(path);
    return parts.length === 0 ? '' : parts[parts.length - 1];
}

function deletingLastPathComponent(path) {
    const parts = pathComponents(path);
    if (parts.length <= 1) return path.startsWith('/') ? '/' : '.';
    const rest = parts.slice(0, -1);
    if (rest[0] === '/') return '/' + rest.slice(1).join('/');
    return rest.join('/');
}

function appendingPathComponent(base, name) {
    if (base.endsWith('/')) return base + name;
    return base + '/' + name;
}

function deletingPathExtension(name) {
    const dot = name.lastIndexOf('.');
    return dot > 0 ? name.slice(0, dot) : name;
}

function pathExtension(path) {
    const name = lastPathComponent(path);
    const dot = name.lastIndexOf('.');
    return dot > 0 ? name.slice(dot + 1) : '';
}

const strictUTF8 = new TextDecoder('utf-8', { fatal: true });

function readBytes(path) {
    const reader = LoomScreenBuild.reader;
    if (typeof reader !== 'function') return null;
    const data = reader(path);
    if (data == null) return null;
    if (typeof data === 'string') return utf8(data);
    return data instanceof Uint8Array ? data : new Uint8Array(data);
}

function readText(path) {
    const reader = LoomScreenBuild.reader;
    if (typeof reader !== 'function') return null;
    const data = reader(path);
    if (data == null) return null;
    if (typeof data === 'string') return data;
    return decodeUTF8(data instanceof Uint8Array ? data : new Uint8Array(data));
}

function decodeUTF8(bytes) {
    try {
        return strictUTF8.decode(bytes);
    } catch {
        return null;
    }
}

function readTextOrThrow(path) {
    const bytes = readBytes(path);
    if (bytes === null) throw new Error(`The file “${lastPathComponent(path)}” couldn’t be opened because there is no such file.`);
    const text = decodeUTF8(bytes);
    if (text === null) throw new Error(`The file “${lastPathComponent(path)}” couldn’t be opened using text encoding Unicode (UTF-8).`);
    return text;
}

function write(path, data) {
    const writer = LoomScreenBuild.writer;
    if (typeof writer !== 'function') throw new Error(`You don’t have permission to save the file “${lastPathComponent(path)}”.`);
    writer(path, data);
}

function tryRemove(path) {
    try {
        const writer = LoomScreenBuild.writer;
        if (typeof writer === 'function') writer(path, null);
    } catch {
    }
}

function copyItem(from, to) {
    const bytes = readBytes(from);
    if (bytes !== null) {
        write(to, bytes);
        return;
    }
    const lister = LoomScreenBuild.lister;
    const names = typeof lister === 'function' ? lister(from) : null;
    if (!Array.isArray(names)) throw new Error(`The file “${lastPathComponent(from)}” couldn’t be opened because there is no such file.`);
    for (const name of names) copyItem(appendingPathComponent(from, name), appendingPathComponent(to, name));
}

function describe(error) {
    if (error instanceof CompileError) return `${error.line}:${error.column}: ${error.message}`;
    if (error !== null && typeof error === 'object' && typeof error.description === 'string') return error.description;
    if (error instanceof Error) return error.message;
    return String(error);
}

function localizedDescription(error) {
    if (error instanceof Error) return error.message;
    return describe(error);
}

function preludeFamilyNames(prelude, texts) {
    const families = typeof prelude.families$referencing === 'function' ? prelude.families$referencing(texts) : prelude.families(texts);
    return families.map(f => f.name);
}

class ScreenBuildFailure extends Error {
    constructor(description) {
        super(description);
        this.name = 'LoomScreenBuild.Failure';
        this._description = description;
    }
    get description() { return this._description; }
    toString() { return this._description; }
}

class ScreenBuildInput {
    constructor(path, text) {
        this.path = path;
        this.size = text == null ? -1 : utf8Count(text);
        this.hash = text == null ? '' : LoomScreenBuild.digest(text);
    }

    static init$from(json) {
        if (json === null || typeof json !== 'object' || typeof json.path !== 'string' || typeof json.hash !== 'string'
            || typeof json.size !== 'number' || !Number.isSafeInteger(json.size)) {
            throw new TypeError('LoomScreenBuild.Input: malformed');
        }
        const input = new ScreenBuildInput(json.path, null);
        input.size = json.size;
        input.hash = json.hash;
        return input;
    }

    toJSON() { return { path: this.path, size: this.size, hash: this.hash }; }

    equals(o) { return o instanceof ScreenBuildInput && o.path === this.path && o.size === this.size && o.hash === this.hash; }

    clone() {
        const input = new ScreenBuildInput(this.path, null);
        input.size = this.size;
        input.hash = this.hash;
        return input;
    }
}

class ScreenBuildCompiled {
    constructor(binary, inputs, preludeFamilies = [], header = null) {
        this.binary = binary;
        this.inputs = inputs;
        this.preludeFamilies = preludeFamilies;
        this.header = header;
    }
}

class ScreenBuildFolderResult {
    constructor() {
        this.ok = true;
        this.compiled = [];
        this.sources = 0;
        this.screens = [];
    }
}

function encodeRecord(inputs, module, header) {
    const record = { inputs: inputs.map(i => i.toJSON()), module };
    if (header !== null) record.header = header.toJSON();
    return utf8(JSON.stringify(record).replace(/\//g, '\\/'));
}

function decodeRecord(bytes) {
    if (bytes === null) return null;
    try {
        const text = decodeUTF8(bytes);
        if (text === null) return null;
        const json = JSON.parse(text);
        if (json === null || typeof json !== 'object' || !Array.isArray(json.inputs) || typeof json.module !== 'boolean') return null;
        const inputs = json.inputs.map(i => ScreenBuildInput.init$from(i));
        const header = json.header === undefined || json.header === null ? null : LoomScreenHeader.init$from(json.header);
        return { inputs, module: json.module, header };
    } catch {
        return null;
    }
}

class InputValidator {
    constructor(prelude) {
        this.verifiedBytes = new Map();
        this.prelude = prelude;
    }

    matches(record) {
        for (let index = 0; index < record.inputs.length; index++) {
            const input = record.inputs[index];
            if (input.path.startsWith(LoomScreenBuild.preludeInputPrefix)) {
                const known = this.prelude.get(input.path);
                if (!(known !== undefined && known.equals(input))) return false;
                continue;
            }
            const text = readText(input.path);
            if (text === null) {
                if (!new ScreenBuildInput(input.path, null).equals(input)) return false;
                continue;
            }
            if (utf8Count(text) !== input.size) return false;
            const shareable = index > 0 && input.size >= 4 * 1024 && input.size <= 128 * 1024;
            if (shareable) {
                const previous = this.verifiedBytes.get(input.hash);
                if (previous !== undefined && previous === text) continue;
            }
            if (LoomScreenBuild.digest(text) !== input.hash) return false;
            if (shareable && this.verifiedBytes.size < 4) this.verifiedBytes.set(input.hash, text);
        }
        return true;
    }
}

export class LoomScreenBuild {
    static reader = null;
    static lister = null;
    static writer = null;

    static Failure = ScreenBuildFailure;
    static Input = ScreenBuildInput;
    static Compiled = ScreenBuildCompiled;
    static FolderResult = ScreenBuildFolderResult;

    static preludeInputPrefix = 'prelude:';

    static moduleRoot(folder) {
        let root = folder;
        while (lastPathComponent(root) !== 'Loom') {
            const parent = deletingLastPathComponent(root);
            if (!(parent.length !== 0 && pathComponents(parent).length < pathComponents(root).length)) return folder;
            root = parent;
        }
        return root;
    }

    static moduleFiles(rootPath) {
        const root = standardize(rootPath);
        const components = pathComponents(root);
        const contains = file => {
            const path = pathComponents(file);
            return path.length > components.length && components.every((c, i) => path[i] === c);
        };
        return (path, importer) => {
            let base;
            if (importer != null) {
                const source = standardize(importer);
                if (!contains(source)) throw new ScreenBuildFailure('module importer leaves the source directory');
                base = deletingLastPathComponent(source);
            } else {
                base = root;
            }
            const file = standardize(appendingPathComponent(base, path));
            if (!contains(file)) throw new ScreenBuildFailure('module path leaves the source directory');
            const bytes = readBytes(file);
            if (bytes === null) throw new Error(`The file “${lastPathComponent(file)}” couldn’t be opened because there is no such file.`);
            if (!(bytes.length <= 1_048_576)) throw new ScreenBuildFailure('module must be a regular file of at most 1 MiB');
            const text = decodeUTF8(bytes);
            if (text === null) throw new ScreenBuildFailure('module must be UTF-8 and at most 1 MiB');
            return new LoomModuleSource(file, text);
        };
    }

    static isCompiled(name) {
        return name.endsWith('.loom') && !name.endsWith('.test.loom') && !name.endsWith('.mock.loom');
    }

    static digest(text) {
        let hi = 0xcbf29ce4, lo = 0x84222325;
        const bytes = utf8(text);
        for (let i = 0; i < bytes.length; i++) {
            lo = (lo ^ bytes[i]) >>> 0;
            const low = lo * 0x1b3;
            const carry = Math.floor(low / 4294967296);
            hi = (Math.imul(hi, 0x1b3) + carry + (lo << 8)) >>> 0;
            lo = low >>> 0;
        }
        return hi === 0 ? lo.toString(16) : hi.toString(16) + lo.toString(16).padStart(8, '0');
    }

    static identity(tool, prelude) {
        const path = standardize(tool);
        const bytes = readBytes(path);
        const size = bytes === null ? -1 : bytes.length;
        const modified = 0;
        const modules = LoomBuiltinModules.hostSource;
        return `${path}:${size}:${doubleText(modified)}:${prelude != null ? LoomScreenBuild.digest(prelude) : '-'}` + (modules.length === 0 ? '' : ':' + LoomScreenBuild.digest(modules));
    }

    static compile$file$prelude$libraries(file, prelude, libraries) {
        return LoomScreenBuild.compile$file$prelude$libraries$moduleParseCache(file, prelude, libraries, null);
    }

    static compile$file$prelude$libraries$moduleParseCache(file, prelude, libraries, moduleParseCache) {
        let source;
        try {
            source = readTextOrThrow(file);
        } catch (error) {
            throw new ScreenBuildFailure(`${file}: error: ${localizedDescription(error)}`);
        }
        const input = standardize(file);
        const base = deletingLastPathComponent(input);
        const files = LoomScreenBuild.moduleFiles(LoomScreenBuild.moduleRoot(base));
        const svg = name => LoomSVG.isSafeResourceName(name) ? readText(appendingPathComponent(base, name)) : null;
        const inputs = [new ScreenBuildInput(input, source)];
        const texts = [source];
        const modules = (path, importer) => {
            const module = files(path, importer);
            inputs.push(new ScreenBuildInput(module.id, module.text));
            texts.push(module.text);
            return module;
        };
        const resources = name => {
            const text = svg(name);
            inputs.push(new ScreenBuildInput(appendingPathComponent(base, name), text));
            return text;
        };
        let document;
        try {
            document = LoomCompiler.compile$_$prelude$libraries$resources$modules$sourceID$moduleParseCache(source, prelude, libraries, resources, modules, input, moduleParseCache);
        } catch (error) {
            if (error instanceof CompileError && error.isViewlessModule) {
                return new ScreenBuildCompiled(null, inputs, preludeFamilyNames(prelude, texts));
            }
            if (error instanceof CompileError) {
                throw new ScreenBuildFailure(`${error.file ?? file}:${error.line}:${error.column}: error: ${error.message}`);
            }
            throw new ScreenBuildFailure(`${file}: error: ${describe(error)}`);
        }
        try {
            LoomShaderBuild.embedLibrary(document, file);
        } catch (error) {
            throw new ScreenBuildFailure(`${file}: error: ${describe(error)}`);
        }
        const data = document.encoded();
        try {
            Document.init$data$limits(data, DecodeLimits.bundled);
        } catch (error) {
            throw new ScreenBuildFailure(`${file}: error: does not decode with the bundled limits (maxDepth ${DecodeLimits.bundled.maxDepth}): ${describe(error)}`);
        }
        return new ScreenBuildCompiled(data, inputs, preludeFamilyNames(prelude, texts),
            LoomScreenHeader.init$id$meta(deletingPathExtension(lastPathComponent(file)), document.meta));
    }

    static binary(url, profile) {
        if (pathExtension(url) !== 'loomb') {
            const bytes = readBytes(url);
            if (bytes === null) throw new Error(`The file “${lastPathComponent(url)}” couldn’t be opened because there is no such file.`);
            return bytes;
        }
        const file = url.slice(0, url.length - 'loomb'.length) + 'loom';
        const prelude = new LoomCompiler.PreparedPrelude(profile.prelude ?? '');
        const binary = LoomScreenBuild.compile$file$prelude$libraries(file, prelude, profile.libraries()).binary;
        if (binary === null) throw new ScreenBuildFailure(`${file}: error: a module has no bytecode`);
        return binary;
    }

    static cacheInputs(inputs) {
        if (!(inputs.length > 2)) return inputs;
        const byPath = new Map();
        return inputs.filter(input => {
            const previous = byPath.get(input.path);
            byPath.set(input.path, input);
            return !(previous !== undefined && previous.equals(input));
        });
    }

    static preludeInputs(source) {
        const bundle = LoomPreludeBundle.init$_(source);
        if (bundle === null) return null;
        const prefix = LoomScreenBuild.preludeInputPrefix;
        const inputs = new Map([[prefix, new ScreenBuildInput(prefix, bundle.core)]]);
        for (const family of bundle.families) {
            inputs.set(prefix + family.name, new ScreenBuildInput(prefix + family.name, family.text));
        }
        return inputs;
    }

    static buildFolder$source$output$cache$identity$prelude$libraries$log(source, output, cache, identity, prelude, libraries, log) {
        if (typeof prelude !== 'string') {
            return LoomScreenBuild.buildFolder$source$output$cache$identity$prelude$preludeInputs$libraries$log(source, output, cache, identity, prelude, new Map(), libraries, log);
        }
        const text = prelude;
        const inputs = LoomScreenBuild.preludeInputs(text);
        if (inputs === null) {
            return LoomScreenBuild.buildFolder$source$output$cache$identity$prelude$libraries$log(source, output, cache, identity + ':' + LoomScreenBuild.digest(text),
                () => new LoomCompiler.PreparedPrelude(text), libraries, log);
        }
        return LoomScreenBuild.buildFolder$source$output$cache$identity$prelude$preludeInputs$libraries$log(source, output, cache, identity + ':families',
            () => new LoomCompiler.PreparedPrelude(text), inputs, libraries, log);
    }

    static buildFolder$source$output$cache$identity$prelude$preludeInputs$libraries$log(source, output, cache, identity, prelude, preludeInputs, libraries, log) {
        const result = new ScreenBuildFolderResult();
        const lister = LoomScreenBuild.lister;
        const listed = typeof lister === 'function' ? lister(source) : null;
        if (!Array.isArray(listed)) {
            log(`${source}: error: The folder “${lastPathComponent(source)}” doesn’t exist.`);
            result.ok = false;
            return result;
        }
        const names = listed.filter(n => !n.startsWith('.') && !n.endsWith('.loomb')).sort(compareStrings);
        const identityPath = appendingPathComponent(cache, 'identity');
        if (readText(identityPath) !== identity) tryRemove(cache);
        try {
            tryRemove(output);
            write(identityPath, utf8(identity));
            for (const name of names) copyItem(appendingPathComponent(source, name), appendingPathComponent(output, name));
        } catch (error) {
            log(`${output}: error: ${localizedDescription(error)}`);
            result.ok = false;
            return result;
        }
        let prepared = null;
        const moduleParseCache = new ModuleParseCache();
        const validator = new InputValidator(preludeInputs);
        for (const name of names) {
            if (!LoomScreenBuild.isCompiled(name)) continue;
            result.sources += 1;
            const id = dropLast(name, '.loom'.length);
            const file = appendingPathComponent(source, name);
            const recordPath = appendingPathComponent(cache, id + '.inputs');
            const binaryPath = appendingPathComponent(cache, id + '.loomb');
            const record = decodeRecord(readBytes(recordPath));
            if (record !== null && record.inputs.length > 0 && record.inputs[0].path === standardize(file) && validator.matches(record)) {
                if (record.module) continue;
                const binary = readBytes(binaryPath);
                if (binary !== null) {
                    try {
                        write(appendingPathComponent(output, id + '.loomb'), binary);
                        if (record.header !== null) result.screens.push(record.header);
                        continue;
                    } catch {
                    }
                }
            }
            try {
                if (prepared === null) {
                    const preparedPrelude = prelude();
                    prepared = { prelude: preparedPrelude, libraries: libraries() };
                }
                const compiled = LoomScreenBuild.compile$file$prelude$libraries$moduleParseCache(file, prepared.prelude, prepared.libraries, moduleParseCache);
                result.compiled.push(name);
                if (compiled.header !== null) result.screens.push(compiled.header);
                if (compiled.binary !== null) {
                    write(binaryPath, compiled.binary);
                    write(appendingPathComponent(output, id + '.loomb'), compiled.binary);
                } else {
                    tryRemove(binaryPath);
                }
                const used = preludeInputs.size === 0 ? [] : [''].concat(compiled.preludeFamilies);
                const recorded = LoomScreenBuild.cacheInputs(compiled.inputs).concat(
                    used.map(family => preludeInputs.get(LoomScreenBuild.preludeInputPrefix + family)).filter(input => input !== undefined));
                write(recordPath, encodeRecord(recorded, compiled.binary === null, compiled.header));
            } catch (error) {
                tryRemove(recordPath);
                log(describe(error));
                result.ok = false;
            }
        }
        try {
            write(appendingPathComponent(output, LoomScreenHeader.manifestName), LoomScreenHeader.manifest(result.screens));
        } catch (error) {
            log(`${output}: error: ${localizedDescription(error)}`);
            result.ok = false;
        }
        return result;
    }
}

