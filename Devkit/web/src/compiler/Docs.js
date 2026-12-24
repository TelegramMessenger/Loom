import { compareStrings } from '../core/swift.js';
import { PropKey } from '../core/Document.js';
import { Builtin } from '../core/Expr.js';
import { LoomHostProfile } from '../core/HostProfile.js';
import { LoomCompilerResources } from './LoomCompilerResources.js';
import { LoomSyntax } from './SyntaxAPI.js';

const INDEX = Object.freeze(['start', 'state', 'language', 'layout', 'lists', 'overlays', 'input', 'accessibility', 'controls', 'views', 'text', 'theme', 'skins', 'surface', 'animation', 'testing', 'troubleshooting', 'stdlib', 'recipes', 'screens', 'agents', 'metrics', 'effect-metrics', 'hosting', 'hosting-surfaces', 'hosting-editor', 'hosting-windows', 'specialised', 'shaders', 'physics', 'scene3d', 'glyphs3d', 'emitters3d', 'game', 'audio']);
const GENERATED_TOPICS = Object.freeze(['prelude', 'reference', 'libraries']);

let pagesCache = null;

function trimWSNL(s) { return s.replace(/^[\t\n\v\f\r\u0085\u2028\u2029\p{Zs}]+|[\t\n\v\f\r\u0085\u2028\u2029\p{Zs}]+$/gu, ''); }

class HostVocabulary {
    constructor(colors = [], fonts = [], images = [], capabilities = []) {
        this.colors = colors;
        this.fonts = fonts;
        this.images = images;
        this.capabilities = capabilities;
    }
    clone() { return new HostVocabulary(this.colors.slice(), this.fonts.slice(), this.images.slice(), this.capabilities.slice()); }
}

export class LoomDocs {
    static get index() { return INDEX; }
    static get generatedTopics() { return GENERATED_TOPICS; }
    static get HostVocabulary() { return HostVocabulary; }

    static get pages() {
        if (pagesCache !== null) return pagesCache;
        const files = new Set();
        const listed = LoomCompilerResources.list('Docs') ?? [];
        if (listed.length === 0) return [];
        for (const entry of listed) {
            const name = entry.split('/').pop();
            if (name.endsWith('.md') && name.length > 3) files.add(name.slice(0, -3));
        }
        const rest = [...files].filter(f => !INDEX.includes(f)).sort(compareStrings);
        pagesCache = Object.freeze([...INDEX.filter(t => files.has(t)), ...rest]);
        return pagesCache;
    }

    static get topics() { return [...LoomDocs.pages, ...GENERATED_TOPICS, ...LoomDocs.hostTopics]; }

    static get hostTopics() {
        const pages = LoomDocs.pages;
        return LoomHostProfile.current.docTopics.filter(t => !pages.includes(t) && !GENERATED_TOPICS.includes(t));
    }

    static hostPage(topic) {
        if (!LoomDocs.hostTopics.includes(topic)) return null;
        return LoomHostProfile.current.doc(topic);
    }

    static text(topic, prelude = LoomHostProfile.current.prelude, components = null, host = new HostVocabulary(), libraries = () => LoomHostProfile.current.libraries()) {
        if (topic === 'reference') return LoomDocs.reference(prelude, components, host);
        if (topic === 'libraries') return LoomDocs.librariesReference(libraries());
        if (topic === 'prelude') return LoomHostProfile.current.preludeDocs;
        return LoomDocs.page(topic) ?? LoomDocs.hostPage(topic);
    }

    static page(topic) {
        if (!LoomDocs.pages.includes(topic)) return null;
        return LoomCompilerResources.read(`Docs/${topic}.md`);
    }

    static librariesReference(libraries) {
        let out = '# Loom libraries (generated from the host\'s libraries)\n\n';
        out += 'Use a library with `import <name>` at the top of the file, then call `name.function(…)`: pure functions in expressions, actions in action blocks.\n\n';
        out += 'Access: `public` works in every document, including untrusted ones such as third-party widgets; `user` needs a user or app document; `app` only screens the host ships at app trust. A document whose trust is lower than a function\'s access does not compile, does not load, and the call does nothing at run time. `sensitive` after the access marks a function that signs in or out, changes sign-in protection, ends sessions, deletes the account, reveals secrets or moves money: a user\'s change to a screen can\'t call it, even when the screen runs at app trust.\n\n';
        const sorted = [...libraries.libraries.values()].sort((a, b) => compareStrings(a.name, b.name));
        for (const library of sorted) {
            out += `## ${library.name}\n\n${library.summary}\n\n| Function | Kind | Access | What it does |\n|---|---|---|---|\n`;
            for (const f of library.functions) {
                const kindName = functionKindName(f.kind);
                const access = f.sensitive === null ? f.access.name : f.access.name + ', sensitive';
                out += `| \`${f.signature}\` | ${kindName} | ${access} | ${f.summary} |\n`;
            }
            out += '\n';
        }
        return out;
    }

    static reference(prelude, components, host) {
        let out = '# Loom reference (generated from the running engine)\n\n';
        out += '## Views\n\n' + LoomSyntax.views.join(', ') + '\n\n';
        const properties = PropKey.allCases.filter(k => !k.isInternal).map(k => k.name).sort(compareStrings);
        out += '## Properties (use as `.name(value)` or `name:`)\n\n' + properties.join(', ') + '\n\n';
        const aliases = [...PropKey.aliases].map(([key, value]) => `${key} → ${value.name}`).sort(compareStrings);
        out += 'Aliases: ' + aliases.join(', ') + '\n\n';
        out += 'Shorthand modifiers: bold(), fillWidth(), fillHeight(), grow(), border(), shadow(), animation(), padding(h:v:top:bottom:leading:trailing:), margin(h:v:top:bottom:leading:trailing:), lineHeight(n)/lineHeight(points:), cornerRadius(topLeading:topTrailing:bottomLeading:bottomTrailing:), border(color, top:bottom:leading:trailing:), border(color, width, dash:), frame(width:height:min…:max…:), offset(x:y:), font(size:weight:)\n\n';
        out += '## Functions\n\n' + Builtin.allCases.filter(b => !b.isInternal).map(b => b.name).join(', ') + ' (aliases: len, string, tr, sorted, reversed, where)\n\nWith a lambda (`x => e`, `(x, i) => e`): ' + LoomSyntax.lambdaFunctions.join(', ') + '\n\n';
        out += '## Keywords\n\n' + [...LoomSyntax.keywords].sort(compareStrings).join(', ') + '\n\n';
        for (const [title, source] of [['Prelude components', prelude], ['User components', components]]) {
            if (source == null || source.length === 0) continue;
            out += `## ${title}\n\n`;
            for (const c of LoomSyntax.components(source)) {
                out += `- \`${c.name}(${c.parameters.join(', ')})\`\n`;
            }
            out += '\n```\n' + trimWSNL(source) + '\n```\n\n';
        }
        if (host.colors.length !== 0) out += '## Theme colour tokens\n\n' + host.colors.slice().sort(compareStrings).join(', ') + '\n\n';
        if (host.fonts.length !== 0) out += '## Font styles\n\n' + host.fonts.slice().sort(compareStrings).join(', ') + '\n\n';
        if (host.images.length !== 0) out += '## Images\n\n' + host.images.slice().sort(compareStrings).join(', ') + '\n\nAny other name is drawn as an SF Symbol.\n\n';
        if (host.capabilities.length !== 0) out += '## Host capabilities\n\n' + host.capabilities.slice().sort(compareStrings).join(', ') + '\n\n';
        return out;
    }
}

function functionKindName(kind) {
    switch (kind.name) {
        case 'pure': return 'value';
        case 'action': return 'action';
        case 'source': return 'source';
        case 'async': return 'async';
    }
    return kind.name;
}
