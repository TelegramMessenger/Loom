import { compareStrings, characters, scalars, idiv } from '../core/swift.js';
import { K } from '../core/Value.js';
import { PropKey, NodeKind } from '../core/Document.js';
import { ColorRef } from '../core/Style.js';
import { Codegen, LoomCompiler } from './Codegen.js';

export class LoomThemeVocabulary {
    constructor(colors, fonts) {
        this.colors = new Set(colors);
        this.fonts = new Set(fonts);
    }
    clone() { return new LoomThemeVocabulary(this.colors, this.fonts); }
}

class ThemeLintSite {
    constructor(module, offset, name) {
        this.module = module;
        this.offset = offset;
        this.name = name;
    }
    get key() { return `${this.module}\u0000${this.offset}\u0000${this.name}`; }
    equals(o) { return o instanceof ThemeLintSite && o.module === this.module && o.offset === this.offset && o.name === this.name; }
}

const TEXT_TRANSITIONS = new Set(['textMorph', 'stream', 'push', 'pushUp', 'pushDown', 'pushNumeric']);
let themeColorKeysCache = null;

function characterCount(s) { return /^[\x00-\x7f]*$/.test(s) && !s.includes('\r\n') ? s.length : characters(s).length; }

function importedFile(codegen, scope) {
    if (scope.module === 0) return null;
    const sources = codegen.modules?.sources;
    if (sources == null) return null;
    return sources.get(scope.module) ?? null;
}

const staticMembers = {
    ThemeLintSite,
    textTransitions: TEXT_TRANSITIONS,

    themeLeaves(e) {
        switch (e.$) {
            case 'enumCase': return [e._0];
            case 'literal': return e._0.k === K.string ? [e._0.v] : [];
            case 'ternary': return [...Codegen.themeLeaves(e._1), ...Codegen.themeLeaves(e._2)];
            case 'binary': return e._0.name === 'coalesce' ? [...Codegen.themeLeaves(e._1), ...Codegen.themeLeaves(e._2)] : [];
            case 'call': return e._0 === 'color' ? e._1.flatMap(Codegen.themeLeaves) : [];
            default: return [];
        }
    },

    tokens(ref) {
        switch (ref.$) {
            case 'token': return [ref._0];
            case 'rgba': return [];
            case 'themed': return [...Codegen.tokens(ref._0), ...Codegen.tokens(ref._1)];
            case 'alpha': case 'fixed': case 'shade': return Codegen.tokens(ref._0);
            case 'mix': case 'mixColors': case 'mixHSB': return [...Codegen.tokens(ref._0), ...Codegen.tokens(ref._1)];
        }
        return [];
    },

    shadeBase(token) {
        return ColorRef.shadedToken(token)?.base ?? token;
    },

    knownNames(name, known, kind) {
        const lowered = name.toLowerCase();
        const limit = Math.max(2, idiv(characterCount(lowered), 3));
        const scored = [];
        for (const candidate of known) {
            const distance = Codegen.editDistance(lowered, candidate.toLowerCase());
            if (distance <= limit) scored.push({ candidate, distance });
        }
        scored.sort((a, b) => (a.distance !== b.distance ? a.distance - b.distance : compareStrings(a.candidate, b.candidate)));
        const near = scored.slice(0, 3).map(s => '.' + s.candidate);
        if (near.length !== 0) return ` (did you mean ${near.join(', ')}?)`;
        return `; the theme's ${kind}: ` + [...known].sort(compareStrings).join(', ');
    },

    editDistance(a, b) {
        const x = scalars(a), y = scalars(b);
        if (x.length === 0) return y.length;
        if (y.length === 0) return x.length;
        let previous = Array.from({ length: y.length + 1 }, (_, i) => i);
        let current = previous.slice();
        for (let i = 1; i <= x.length; i++) {
            current[0] = i;
            for (let j = 1; j <= y.length; j++) {
                current[j] = Math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] === y[j - 1] ? 0 : 1));
            }
            const swap = previous;
            previous = current;
            current = swap;
        }
        return previous[y.length];
    },

    literalColorToken(m) {
        const first = m.args[0];
        if (!(m.args.length === 1 && first.value.$ === 'expr')) return null;
        const e = first.value._0;
        switch (e.$) {
            case 'enumCase': return e._0;
            case 'literal': return e._0.k === K.string ? e._0.v : null;
            default: return null;
        }
    },
};

const members = {
    reportLostInput(message, loc, scope) {
        if (!this.collectsWarnings) return;
        const file = importedFile(this, scope);
        if (!(loc.offset < LoomCompiler.preludeBase || file !== null)) return;
        const warning = this.error(message, loc);
        warning.file = file;
        warning.strict = true;
        if (this.warnings.some(w => w.message === message && w.line === warning.line && w.column === warning.column && (w.file ?? null) === file)) return;
        this.warnings.push(warning);
    },

    lintTheme(key, value, e, scope, loc) {
        if (!this.collectsWarnings) return;
        const isColor = Codegen.themeColorKeys.has(key);
        if (!(isColor || key === PropKey.font)) return;
        const file = importedFile(this, scope);
        if (!(loc.offset < LoomCompiler.preludeBase || file !== null)) return;
        const names = value.$ === 'constant' && value._0.k === K.string ? [value._0.v] : Codegen.themeLeaves(e);
        for (const name of names) {
            const site = new ThemeLintSite(scope.module, loc.offset, name).key;
            if (this.lintedTheme.size !== 0 && this.lintedTheme.has(site)) continue;
            const message = isColor ? this.colorProblem(name) : this.fontProblem(name);
            if (message === null) continue;
            this.lintedTheme.add(site);
            const warning = this.error(message, loc);
            warning.file = file;
            warning.strict = true;
            this.warnings.push(warning);
        }
    },

    colorProblem(text) {
        if (!(text.length !== 0 && text !== 'clear' && text !== 'none')) return null;
        const ref = ColorRef.init$string(text);
        if (ref === null) {
            return `malformed colour "${text}": write a theme token such as .accent, or #rgb, #rrggbb or #rrggbbaa`;
        }
        const theme = this.themeVocabulary;
        if (theme == null) return null;
        const unknown = Codegen.tokens(ref).find(t => t !== 'none' && t !== 'clear' && !theme.colors.has(Codegen.shadeBase(t)) && !this.definesToken(Codegen.shadeBase(t)));
        if (unknown === undefined) return null;
        return `unknown colour token .${unknown}` + Codegen.knownNames(Codegen.shadeBase(unknown), theme.colors, 'colour tokens');
    },

    definesToken(name) {
        const layers = [];
        for (const m of this.file.meta) {
            if (m.key === 'tokens') layers.push(m.value);
            if (m.key === 'tokensState' && m.value.$ === 'literal' && m.value._0.k === K.string) {
                const slot = m.value._0.v;
                for (const entry of this.file.state) if (entry[0] === slot) layers.push(entry[1]);
            }
        }
        return layers.some(layer => {
            switch (layer.$) {
                case 'record': return layer._0.some(field => field[0] === name);
                case 'literal': return layer._0.k === K.record && layer._0.v.get(name) !== null;
                default: return false;
            }
        });
    },

    fontProblem(text) {
        const theme = this.themeVocabulary;
        if (!(theme != null && text.length !== 0 && !theme.fonts.has(text))) return null;
        return `unknown font style .${text}` + Codegen.knownNames(text, theme.fonts, 'font styles') + '. For a size write .font(size: 15, weight: .semibold)';
    },

    lintTitledButtonInk(modifiers, loc, scope) {
        const file = importedFile(this, scope);
        if (!(loc.offset < LoomCompiler.preludeBase || file !== null)) return;
        const colorModifier = modifiers.findLast(m => PropKey.named(m.name) === PropKey.foreground) ?? null;
        const backgroundModifier = modifiers.findLast(m => PropKey.named(m.name) === PropKey.background) ?? null;
        const ink = colorModifier !== null ? Codegen.literalColorToken(colorModifier) : 'accentText';
        const fill = backgroundModifier !== null ? Codegen.literalColorToken(backgroundModifier) : 'accent';
        if (!(ink !== null && fill !== null && ink === fill && ink !== '' && ink !== 'clear')) return;
        const color = ink, background = fill;
        const at = colorModifier?.loc ?? loc;
        const advice = background === 'accent' ? ' A title-form Button is filled with .accent by default; a plain text button is .background(.clear).color(.accent).' : '';
        const warning = this.error(`Button("title") draws its title in .${color} on a .${background} fill, so the title is invisible.${advice}`, at);
        warning.file = file;
        this.warnings.push(warning);
    },

    lintTextTransition(modifiers, kind, view, titledButton, scope) {
        if (kind === NodeKind.text) return;
        const file = importedFile(this, scope);
        for (const m of modifiers) {
            if (m.name !== 'contentTransition') continue;
            const first = m.args[0];
            if (!((m.loc.offset < LoomCompiler.preludeBase || file !== null) && first !== undefined && first.value.$ === 'expr')) continue;
            const e = first.value._0;
            let name;
            if (e.$ === 'literal' && e._0.k === K.string) name = e._0.v;
            else if (e.$ === 'enumCase') name = e._0;
            else continue;
            if (!TEXT_TRANSITIONS.has(name)) continue;
            const message = titledButton
                ? `.contentTransition("${name}") on Button("title") does nothing: the title is a child Text and the modifier stays on the button. Write Button { Text(…).contentTransition("${name}") }.onTap { … }`
                : `.contentTransition("${name}") animates the string of a Text; on ${view} it only fades children that are swapped. Put it on the Text whose string changes`;
            const warning = this.error(message, m.loc);
            warning.file = file;
            this.warnings.push(warning);
        }
    },
};

export function install() {
    Object.assign(Codegen, staticMembers);
    Object.defineProperty(Codegen, 'themeColorKeys', {
        configurable: true,
        get() {
            themeColorKeysCache ??= new Set([PropKey.background, PropKey.foreground, PropKey.tint, PropKey.borderColor, PropKey.pressColor, PropKey.hoverColor,
                PropKey.ripple, PropKey.hoverTint, PropKey.pressTint, PropKey.offTint, PropKey.disabledTint, PropKey.caretColor]);
            return themeColorKeysCache;
        },
    });
    Object.assign(Codegen.prototype, members);
}
