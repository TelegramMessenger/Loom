import { Int, compareStrings, eq } from './swift.js';
import { LoomLibrary, LoomLibraries, LoomFunction, LoomAccess } from './Library.js';

class Choices {
    constructor(values, detail) {
        this.values = values;
        this.detail = detail;
    }
    clone() { return new Choices(this.values.slice(), this.detail); }
    equals(o) { return o instanceof Choices && eq(this.values, o.values) && this.detail === o.detail; }
}

class RecordShape {
    constructor(equals = [], contains = [], shape) {
        this.equalsNames = equals.map(s => s.toLowerCase());
        this.contains = contains.map(s => s.toLowerCase());
        this.shape = shape;
    }
    clone() {
        const r = Object.create(RecordShape.prototype);
        r.equalsNames = this.equalsNames.slice();
        r.contains = this.contains.slice();
        r.shape = this.shape;
        return r;
    }
    equals(o) { return o instanceof RecordShape && eq(this.equalsNames, o.equalsNames) && eq(this.contains, o.contains) && this.shape === o.shape; }

    matches(lowercasedType) {
        return this.equalsNames.includes(lowercasedType) || this.contains.some(s => lowercasedType.includes(s));
    }
}

export class LoomCompletionHints {
    constructor(libraryOrder = LoomCompletionHints.engine.libraryOrder.slice(), stringChoices = new Map(), recordShapes = []) {
        this.libraryOrder = libraryOrder;
        this.stringChoices = stringChoices;
        this.recordShapes = recordShapes;
    }

    clone() {
        const h = Object.create(LoomCompletionHints.prototype);
        h.libraryOrder = this.libraryOrder.slice();
        h.stringChoices = new Map([...this.stringChoices].map(([k, v]) => [k, v.clone()]));
        h.recordShapes = this.recordShapes.map(r => r.clone());
        return h;
    }

    equals(o) {
        return o instanceof LoomCompletionHints && eq(this.libraryOrder, o.libraryOrder) && eq(this.stringChoices, o.stringChoices) && eq(this.recordShapes, o.recordShapes);
    }

    static get engine() {
        return engineHints ??= new LoomCompletionHints(['format', 'text', 'time', 'motion', 'p2d', 'g3d', 'audio'], new Map(), []);
    }

    get libraryRanks() {
        const ranks = new Map();
        this.libraryOrder.forEach((name, index) => { if (!ranks.has(name)) ranks.set(name, index); });
        return ranks;
    }

    static recordShape(returnType, shapes) {
        if (returnType === null || returnType === undefined || shapes.length === 0) return null;
        const lower = returnType.toLowerCase();
        return shapes.find(s => s.matches(lower))?.shape ?? null;
    }
}
let engineHints = null;
LoomCompletionHints.Choices = Choices;
LoomCompletionHints.RecordShape = RecordShape;

export class LoomSectionIcon {
    constructor(match, symbol) {
        this.match = match.toLowerCase();
        this.symbol = symbol;
    }
    clone() { const s = Object.create(LoomSectionIcon.prototype); s.match = this.match; s.symbol = this.symbol; return s; }
    equals(o) { return o instanceof LoomSectionIcon && this.match === o.match && this.symbol === o.symbol; }
}

function pathComponents(path) {
    const parts = path.split('/').filter(p => p.length > 0);
    return path.startsWith('/') ? ['/', ...parts] : parts;
}
function deletingLastPathComponent(path) {
    const trimmed = path.length > 1 ? path.replace(/\/+$/, '') : path;
    const i = trimmed.lastIndexOf('/');
    if (i < 0) return '.';
    return i === 0 ? '/' : trimmed.slice(0, i);
}
function appendingPathComponent(path, component) {
    return path.endsWith('/') ? path + component : `${path}/${component}`;
}

export class LoomHostTooling {
    constructor(sourceDirectories = ['packages'], localizationDirectory = null, stringsPath = null, themeOverridePath = null,
        hostSourceDirectories = [], assistantTooltip = LoomHostTooling.engine.assistantTooltip, galleryMessages = LoomHostTooling.engine.galleryMessages,
        repositoryMarker = null, themeDirectory = null, fuzzCorpusDirectory = null, cliGuidePaths = LoomHostTooling.engine.cliGuidePaths.slice(),
        docSearchPaths = [], exampleScreenID = LoomHostTooling.engine.exampleScreenID, browserSectionIcons = [], completion = LoomCompletionHints.engine) {
        this.sourceDirectories = sourceDirectories;
        this.localizationDirectory = localizationDirectory;
        this.stringsPath = stringsPath;
        this.themeOverridePath = themeOverridePath;
        this.hostSourceDirectories = hostSourceDirectories;
        this.assistantTooltip = assistantTooltip;
        this.galleryMessages = galleryMessages;
        this.repositoryMarker = repositoryMarker;
        this.themeDirectory = themeDirectory;
        this.fuzzCorpusDirectory = fuzzCorpusDirectory;
        this.cliGuidePaths = cliGuidePaths;
        this.docSearchPaths = docSearchPaths;
        this.exampleScreenID = exampleScreenID;
        this.browserSectionIcons = browserSectionIcons;
        this.completion = completion;
    }

    static #make(assistantTooltip, galleryMessages, cliGuidePaths, exampleScreenID) {
        const t = Object.create(LoomHostTooling.prototype);
        t.sourceDirectories = ['packages'];
        t.localizationDirectory = null;
        t.stringsPath = null;
        t.themeOverridePath = null;
        t.hostSourceDirectories = [];
        t.assistantTooltip = assistantTooltip;
        t.galleryMessages = galleryMessages;
        t.repositoryMarker = null;
        t.themeDirectory = null;
        t.fuzzCorpusDirectory = null;
        t.cliGuidePaths = cliGuidePaths;
        t.docSearchPaths = [];
        t.exampleScreenID = exampleScreenID;
        t.browserSectionIcons = [];
        t.completion = LoomCompletionHints.engine;
        return t;
    }

    static get engine() {
        return engineTooling ??= LoomHostTooling.#make(
            'Ask the AI Assistant with Loom context (⌘K)',
            new LoomLibrary('inbox', 'Messages the host supplies to the Message Finder demo.', null, null, [
                new LoomFunction('messages.recent', ['count'], [], 1, LoomFunction.Kind.source, LoomAccess.user, null, null, null, null, 'Recent text messages.'),
                new LoomFunction('messages.search', ['location', 'query', 'limit'], [], 1, LoomFunction.Kind.async, LoomAccess.user, null, null, null, null, 'Search messages.'),
            ]),
            ['docs/tools/cli.md'],
            'app.settings',
        );
    }

    clone() {
        const t = Object.create(LoomHostTooling.prototype);
        Object.assign(t, this);
        t.sourceDirectories = this.sourceDirectories.slice();
        t.hostSourceDirectories = this.hostSourceDirectories.slice();
        t.cliGuidePaths = this.cliGuidePaths.slice();
        t.docSearchPaths = this.docSearchPaths.slice();
        t.browserSectionIcons = this.browserSectionIcons.map(i => i.clone());
        t.completion = this.completion.clone();
        return t;
    }

    static fileExists = null;

    repositoryRoot(directory, levels = Int.max) {
        if (this.repositoryMarker === null) return null;
        const exists = LoomHostTooling.fileExists;
        let url = directory;
        let remaining = levels;
        while (remaining > 0) {
            if (exists !== null && exists(appendingPathComponent(url, this.repositoryMarker))) return url;
            if (!(pathComponents(url).length > 1)) return null;
            url = deletingLastPathComponent(url);
            remaining -= 1;
        }
        return null;
    }
}
let engineTooling = null;

export class LoomHostProfile {
    constructor(name, prelude, preludeDocs = () => null, docs = new Map(), libraries, tooling = LoomHostTooling.engine, iconTable = null) {
        this.referencePrelude = null;
        this.previewContracts = new Map();
        this.previewSkins = new Map();
        this.contractNames = new Set();
        this.skinImplementations = new Map();
        this.name = name;
        this.tooling = tooling;
        this.iconTable = iconTable;
        this.loadPrelude = prelude;
        this.loadPreludeDocs = preludeDocs;
        this.docs = docs;
        this.makeLibraries = libraries;
    }

    clone() {
        const p = Object.create(LoomHostProfile.prototype);
        Object.assign(p, this);
        p.previewContracts = new Map(this.previewContracts);
        p.previewSkins = new Map(this.previewSkins);
        p.contractNames = new Set(this.contractNames);
        p.skinImplementations = new Map(this.skinImplementations);
        p.tooling = this.tooling.clone();
        p.docs = new Map(this.docs);
        return p;
    }

    get prelude() { return this.loadPrelude() ?? null; }
    get preludeDocs() { return this.loadPreludeDocs() ?? null; }
    get docTopics() { return [...this.docs.keys()].sort(compareStrings); }
    doc(topic) { const f = this.docs.get(topic); return f === undefined ? null : (f() ?? null); }
    libraries() { return this.makeLibraries(); }

    with(tooling) {
        const result = this.clone();
        result.tooling = tooling;
        return result;
    }

    static get engine() {
        return engineProfile ??= new LoomHostProfile('Loom', () => null, undefined, undefined, () => LoomLibraries.standard.merged(new LoomLibraries()));
    }

    static get current() { return installed ??= LoomHostProfile.engine; }
    static set current(newValue) { installed = newValue; }
}
let engineProfile = null;
let installed = null;
