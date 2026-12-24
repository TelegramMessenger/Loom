import './core/index.js';
import { CGPoint, CGSize } from './core/geometry.js';
import { Range } from './core/swift.js';
import { Value } from './core/Value.js';
import { drain } from './core/dispatch.js';
import { H, FS, describe } from './desktop/host.js';
import { installAll as installDesktop } from './desktop/index.js';
import { DemoScreens } from './desktop/DemoScreens.js';
import { Options } from './desktop/Options.js';
import { Screen } from './desktop/Screen.js';
import { configureCompiler } from './desktop/Compile.js';
import { Log } from './desktop/Theme.js';

export class LoomEngine {
    constructor(api, root, input, args = []) {
        Object.assign(H, api);
        FS.root = root;
        installDesktop();
        this.staged = input;
        this.args = args;
        this._screen = null;
        this.home = null;
        this.back = null;
        this.host = null;
        this.base = '/app';
        configureCompiler(FS.join(this.base, 'compiler-docs'));
    }

    get screen() { return this._screen; }
    set screen(value) {
        this._screen = value;
        if (value !== null) H.loom_web_title(value.title);
    }

    input() {
        const bytes = this.staged();
        if (!(bytes?.length > 0)) return '';
        return new TextDecoder('utf-8').decode(bytes);
    }

    open(args) {
        const options = new Options(args);
        Log.verbose = options.verbose;
        const made = Screen.init$_$state$host$fixture(options);
        this.host?.(made);
        return made;
    }

    start(args) {
        if (args.find(a => !a.startsWith('--')) !== undefined) return this.open(args);
        const screens = DemoScreens.list(this.base);
        const made = Screen.init$_$state$host$fixture(new Options([FS.join(this.base, 'demo/home.loom'), ...args]), new Map([['screens', DemoScreens.value(screens)]]));
        made.emitted = (name, args) => {
            const index = args[0]?.asInt ?? null;
            if (!(name === 'open' && index !== null && index >= 0 && index < screens.length)) return false;
            try {
                this.screen = this.open([screens[index].file]);
            } catch (error) {
                Log.warn(describe(error));
                this.home?.show(new Map([['problem', Value.string(describe(error))]]));
            }
            H.loom_host_redraw();
            return true;
        };
        this.home = made;
        this.back = () => {
            const home = this.home;
            if (home === null || this.screen === home) return false;
            this.screen = home;
            H.loom_host_redraw();
            return true;
        };
        return made;
    }

    loom_web_start() {
        try {
            this.screen = this.start(this.args.slice());
            H.loom_host_redraw();
            return 1;
        } catch (error) {
            Log.warn(describe(error));
            H.loom_web_log(2, describe(error));
            return 0;
        }
    }

    loom_web_open() {
        const args = this.input().split('\n').filter(s => s.length > 0);
        try {
            this.screen = this.open(args);
            H.loom_host_redraw();
            return 1;
        } catch (error) {
            H.loom_web_log(2, describe(error));
            return 0;
        }
    }

    loom_web_frame(width, height, scale, time) {
        this.screen?.frame$_$scale$time$on(new CGSize(Math.fround(width), Math.fround(height)), Math.fround(scale), time);
    }

    loom_web_mouse(kind, x, y, button, clicks, modifiers) {
        const screen = this.screen;
        if (screen === null) return;
        const p = new CGPoint(Math.fround(x), Math.fround(y));
        button >>>= 0;
        modifiers >>>= 0;
        switch (kind >>> 0) {
            case 0: screen.move(p, button === 1); break;
            case 1: screen.down(p, button, clicks >>> 0, modifiers); break;
            case 2: screen.up(p, button, clicks >>> 0, modifiers); break;
            default: screen.exit();
        }
    }

    loom_web_scroll(x, y, dx, dy, precise) {
        this.screen?.scroll(new CGPoint(Math.fround(x), Math.fround(y)), Math.fround(dx), Math.fround(dy), precise !== 0);
    }

    loom_web_lift() { return this.screen?.lift() === true ? 1 : 0; }

    loom_web_glide(x, y, dx, dy) {
        return this.screen?.glide(new CGPoint(Math.fround(x), Math.fround(y)), Math.fround(dx), Math.fround(dy)) === true ? 1 : 0;
    }

    loom_web_key(code, modifiers) {
        code >>>= 0;
        if (!(code < Screen.keys.length)) return;
        const name = Screen.keys[code];
        if (name === 'escape' && this.screen?.editing !== true && this.back?.() === true) return;
        this.screen?.key(name, modifiers >>> 0);
    }

    loom_web_back() { return this.back?.() === true ? 1 : 0; }

    loom_web_editing() { return this.screen?.editing === true ? 1 : 0; }

    loom_web_edit(kind, session, start, end, from, to) {
        const span = (a, b) => {
            a >>>= 0;
            b >>>= 0;
            return a === 0xffffffff || b < a ? null : new Range(a, b);
        };
        this.screen?.edit(kind >>> 0, session >>> 0, span(start, end), this.input(), span(from, to));
    }

    loom_web_type() {
        this.screen?.type(this.input());
    }

    loom_web_files(kind, x, y) {
        const p = new CGPoint(Math.fround(x), Math.fround(y));
        switch (kind >>> 0) {
            case 0: {
                const paths = this.input().split('\n').filter(s => s.length > 0);
                if (paths.length > 0 && this.screen !== null) this.screen.files = paths;
                this.screen?.dragFiles(p);
                break;
            }
            case 1: this.screen?.dropFiles(p); break;
            default: this.screen?.dragFiles(null);
        }
    }

    loom_web_pump() { return drain(100000); }
}
