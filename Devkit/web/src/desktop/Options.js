import { CGPoint, CGSize } from '../core/geometry.js';
import { parseDouble, parseInt64 } from '../core/swift.js';
import { GlassBackend } from './Glass.js';
import { FS } from './host.js';

export class Failure extends Error {
    constructor(description) {
        super(description);
        this.description = description;
    }
    toString() { return this.description; }
}

const Step = {
    click: (_0, _1) => ({ $: 'click', _0, _1 }),
    tap: _0 => ({ $: 'tap', _0 }),
    select: (_0, _1, clicks) => ({ $: 'select', _0, _1, clicks }),
    menu: (_0, _1) => ({ $: 'menu', _0, _1 }),
    hover: (_0, _1) => ({ $: 'hover', _0, _1 }),
    scroll: (_0, _1, _2, _3) => ({ $: 'scroll', _0, _1, _2, _3 }),
    swipe: (_0, _1, _2) => ({ $: 'swipe', _0, _1, _2 }),
    pinch: (_0, _1, _2) => ({ $: 'pinch', _0, _1, _2 }),
    type: _0 => ({ $: 'type', _0 }),
    key: _0 => ({ $: 'key', _0 }),
    preedit: (_0, _1, _2) => ({ $: 'preedit', _0, _1, _2 }),
    commit: _0 => ({ $: 'commit', _0 }),
    files: (_0, _1, _2, released) => ({ $: 'files', _0, _1, _2, released }),
    mouse: (_0, _1, _2) => ({ $: 'mouse', _0, _1, _2 }),
    wait: _0 => ({ $: 'wait', _0 }),
    handle: (_0, _1) => ({ $: 'handle', _0, _1 }),
    fill: (_0, _1) => ({ $: 'fill', _0, _1 }),
    scrollFirst: _0 => ({ $: 'scrollFirst', _0 }),
};

class HelpRequested extends Error {
    constructor() { super('HelpRequested()'); }
}

function decodeDefaults(json, file) {
    const bad = () => new Failure(`${file}: The data couldn’t be read because it isn’t in the correct format.`);
    if (json === null || typeof json !== 'object' || Array.isArray(json)) throw bad();
    const out = new Map();
    for (const [key, entry] of Object.entries(json)) {
        if (entry === null || typeof entry !== 'object' || Array.isArray(entry)) throw bad();
        const d = {};
        for (const name of ['title', 'mock', 'scenario', 'theme', 'background']) {
            const v = entry[name];
            if (v != null && typeof v !== 'string') throw bad();
            d[name] = v ?? null;
        }
        for (const name of ['width', 'height']) {
            const v = entry[name];
            if (v != null && typeof v !== 'number') throw bad();
            d[name] = v ?? null;
        }
        out.set(key, d);
    }
    return out;
}

export class Options {
    static Step = Step;
    static HelpRequested = HelpRequested;

    static testUsage = '';

    static usage = `usage: LoomDesktop [screen.loom] [--mock file.json] [--prelude prelude.loom] [--scenario name] [--theme file.json[:name]]
                   [--icons folder|set.lvt] [--strings file.strings] [--media file.json] [--size WxH] [--scale n] [--verbose] [--fixture]
                   [--shot out.png] [--element id] [--tree out.json] [--click x,y] [--tap id] [--menu x,y] [--hover x,y] [--scroll x,y,dx,dy] [--type text] [--key name]
                   [--preedit text[@start,end]] [--commit text] [--drag x,y,path[,path]] [--drop x,y,path[,path]]
                   [--select x,y,x,y,clicks] [--swipe x,y,dx] [--pinch x,y,scale] [--wait seconds] [--glass gpui|flat]
                   [--mouse-down x,y] [--mouse-drag x,y] [--mouse-up x,y]
                   [--bench scenario --json out.json] [--frames 240]` + Options.testUsage;

    static start() { return null; }

    static defaults(file) {
        if (!FS.exists(file)) return new Map();
        return decodeDefaults(FS.json(file), file);
    }

    resolvedTheme(mockTheme, systemIsDark = false) {
        return this.explicitThemeName ?? (mockTheme === 'dark' ? 'Night' : this.screenThemeName ?? (mockTheme == null && systemIsDark ? 'Night' : 'Day'));
    }

    get followsSystem() { return this.shot === null && this.bench === null; }

    constructor(argumentsList) {
        this.screen = null;
        this.tests = null;
        this.filter = null;
        this.mock = null;
        this.prelude = null;
        this.scenario = null;
        this.theme = null;
        this.screenThemeName = null;
        this.explicitThemeName = null;
        this.icons = null;
        this.strings = null;
        this.media = null;
        this.size = null;
        this.scale = 2.0;
        this.shot = null;
        this.element = null;
        this.tree = null;
        this.steps = [];
        this.verbose = false;
        this.isFixture = false;
        this.bench = null;
        this.glass = null;
        this.report = null;
        this.frames = 240;
        this.background = null;
        this.title = null;

        let screen = null;
        const rest = argumentsList.slice();
        const numbers = (text, count, name) => {
            const parts = text.split(/[,x]/);
            const invalid = new Failure(`${name} needs ${count} numbers`);
            if (parts.length !== count) throw invalid;
            return parts.map(part => {
                const value = parseDouble(part);
                if (value === null || !Number.isFinite(value)) throw invalid;
                return value;
            });
        };
        while (rest.length > 0) {
            const argument = rest.shift();
            if (!argument.startsWith('--')) {
                if (screen !== null) throw new Failure('one screen only\n' + Options.usage);
                screen = argument;
                continue;
            }
            if (argument === '--help') throw new HelpRequested();
            if (argument === '--verbose') {
                this.verbose = true;
                continue;
            }
            if (argument === '--fixture') {
                this.isFixture = true;
                continue;
            }
            if (rest.length === 0) throw new Failure(`${argument} needs a value\n` + Options.usage);
            const value = rest.shift();
            switch (argument) {
                case '--mock': this.mock = FS.absolute(value); break;
                case '--prelude': this.prelude = FS.absolute(value); break;
                case '--scenario': this.scenario = value; break;
                case '--theme': {
                    const mark = value.toLowerCase().indexOf('.json:');
                    if (mark >= 0) {
                        this.theme = FS.absolute(value.slice(0, mark + 5));
                        this.explicitThemeName = value.slice(mark + 6);
                    } else if (value.toLowerCase().endsWith('.json')) {
                        this.theme = FS.absolute(value);
                    } else {
                        this.explicitThemeName = value;
                    }
                    break;
                }
                case '--icons': this.icons = FS.absolute(value); break;
                case '--strings': this.strings = FS.absolute(value); break;
                case '--media': this.media = FS.absolute(value); break;
                case '--size': {
                    const v = numbers(value, 2, argument);
                    this.size = new CGSize(v[0], v[1]);
                    break;
                }
                case '--scale': this.scale = numbers(value, 1, argument)[0]; break;
                case '--shot': this.shot = value; break;
                case '--element': this.element = value; break;
                case '--tree': this.tree = FS.absolute(value); break;
                case '--click': { const v = numbers(value, 2, argument); this.steps.push(Step.click(v[0], v[1])); break; }
                case '--tap': this.steps.push(Step.tap(value)); break;
                case '--select': {
                    const v = numbers(value, 5, argument);
                    this.steps.push(Step.select(new CGPoint(v[0], v[1]), new CGPoint(v[2], v[3]), Math.trunc(Math.max(1, Math.min(3, v[4])))));
                    break;
                }
                case '--menu': { const v = numbers(value, 2, argument); this.steps.push(Step.menu(v[0], v[1])); break; }
                case '--hover': { const v = numbers(value, 2, argument); this.steps.push(Step.hover(v[0], v[1])); break; }
                case '--scroll': { const v = numbers(value, 4, argument); this.steps.push(Step.scroll(v[0], v[1], v[2], v[3])); break; }
                case '--swipe': { const v = numbers(value, 3, argument); this.steps.push(Step.swipe(v[0], v[1], v[2])); break; }
                case '--pinch': { const v = numbers(value, 3, argument); this.steps.push(Step.pinch(v[0], v[1], v[2])); break; }
                case '--type': this.steps.push(Step.type(value)); break;
                case '--key': this.steps.push(Step.key(value)); break;
                case '--commit': this.steps.push(Step.commit(value)); break;
                case '--preedit': this.steps.push(Options.preedit(value)); break;
                case '--drag': case '--drop': {
                    const parts = value.split(',');
                    const paths = parts.slice(2);
                    if (paths.length === 0 || paths.includes('')) throw new Failure(`${argument} needs x,y,path`);
                    if (!paths.every(p => !p.includes('\n'))) throw new Failure(`${argument} paths cannot contain newlines`);
                    const v = numbers(parts[0] + ',' + parts[1], 2, argument);
                    this.steps.push(Step.files(v[0], v[1], paths, argument === '--drop'));
                    break;
                }
                case '--bench': this.bench = value; break;
                case '--glass': {
                    const chosen = GlassBackend.fromRaw(value);
                    if (chosen === null) throw new Failure('--glass needs gpui or flat');
                    this.glass = chosen;
                    break;
                }
                case '--mouse-down': case '--mouse-drag': case '--mouse-up': {
                    const v = numbers(value, 2, argument);
                    this.steps.push(Step.mouse(argument === '--mouse-down' ? 1 : argument === '--mouse-drag' ? 3 : 2, v[0], v[1]));
                    break;
                }
                case '--json': this.report = FS.absolute(value); break;
                case '--frames': {
                    const count = parseInt64(value);
                    if (count === null || !(count > 0)) throw new Failure('--frames needs a positive integer');
                    this.frames = count;
                    break;
                }
                case '--wait': this.steps.push(Step.wait(numbers(value, 1, argument)[0])); break;
                default: throw new Failure(`unknown option ${argument}\n` + Options.usage);
            }
        }
        if (this.element !== null && this.shot === null) throw new Failure('--element needs --shot');
        if (this.tree !== null && this.shot === null) throw new Failure('--tree needs --shot');
        this.home = screen === null && this.bench === null;
        if (screen !== null) {
            this.screen = FS.absolute(screen);
        } else if (this.bench !== null) {
            this.screen = null;
            return;
        } else {
            this.screen = Options.start();
        }
        const file = this.screen;
        if (file === null) throw new Failure(Options.usage);
        const folder = FS.deletingLastPathComponent(file);
        const find = name => {
            let at = folder;
            for (let i = 0; i < 4; i++) {
                for (const candidate of [FS.join(at, name), FS.join(at, 'assets/' + name)]) if (FS.exists(candidate)) return candidate;
                at = FS.deletingLastPathComponent(at);
            }
            return null;
        };
        const beside = FS.appendingPathExtension(FS.deletingPathExtension(file), 'mock.json');
        const shared = FS.join(folder, 'desktop.json');
        const own = Options.defaults(shared).get(FS.lastPathComponent(FS.deletingPathExtension(file)));
        if (own !== undefined) {
            this.title = own.title;
            if (this.mock === null) {
                if (own.mock !== null && this.scenario === null) this.mock = FS.join(folder, own.mock);
                this.scenario = this.scenario ?? own.scenario;
            }
            this.background = own.background;
            if (this.theme === null && this.explicitThemeName === null && own.theme !== null) this.screenThemeName = own.theme;
            if (this.size === null && own.width !== null && own.height !== null) this.size = new CGSize(own.width, own.height);
        }
        for (const candidate of [beside, FS.appendingPathExtension(FS.deletingPathExtension(file), 'mock.loom')]) {
            if (this.mock === null && FS.exists(candidate)) this.mock = candidate;
        }
        this.prelude = this.prelude ?? find('prelude/prelude.loom') ?? find('prelude.loom');
        this.theme = this.theme ?? find('theme/themes.json');
        this.icons = this.icons ?? find('icons') ?? find('icons.lvt');
        this.strings = this.strings ?? find('Localizable.strings');
        this.media = this.media ?? find('media/media.json');
    }

    sibling(name) {
        if (this.screen === null || !Options.isScreenName(name)) return null;
        const file = FS.join(FS.deletingLastPathComponent(this.screen), name + '.loom');
        if (!FS.exists(file)) return null;
        const next = new Options([file]);
        [next.prelude, next.theme, next.explicitThemeName] = [this.prelude, this.theme, this.explicitThemeName];
        [next.icons, next.strings, next.media] = [this.icons, this.strings, this.media];
        return next;
    }

    static isScreenName(name) {
        return /^[A-Za-z0-9._-]{1,96}$/.test(name) && !name.includes('..') && !name.startsWith('.') && name !== 'components' && !name.endsWith('.default');
    }

    static preedit(value) {
        const mark = value.lastIndexOf('@');
        if (mark < 0) return Step.preedit(value, 0xffffffff, 0xffffffff);
        const offsets = value.slice(mark + 1).split(',');
        const start = offsets.length === 2 ? parseDouble(offsets[0]) : null, end = offsets.length === 2 ? parseDouble(offsets[1]) : null;
        if (start === null || end === null || !Number.isFinite(start) || !Number.isFinite(end)) return Step.preedit(value, 0xffffffff, 0xffffffff);
        const lower = Math.trunc(Math.max(0, Math.min(1_048_576, start)));
        const upper = Math.trunc(Math.max(0, Math.min(1_048_576, end)));
        return Step.preedit(value.slice(0, mark), lower, upper);
    }
}
