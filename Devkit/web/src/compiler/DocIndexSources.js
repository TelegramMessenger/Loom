import { utf8Count, characters, compareStrings } from '../core/swift.js';
import { LoomHostProfile } from '../core/HostProfile.js';
import { LoomDocs } from './Docs.js';
import { LoomDocSection, LoomDocText, LoomDocIndex } from './DocIndex.js';
import { LoomDocCatalog } from './DocCatalog.js';

const ASCII_ONLY = /^[\x00-\x7f]*$/;
function chars(s) { return ASCII_ONLY.test(s) && !s.includes('\r\n') ? Array.from(s) : characters(s); }
function isLetter(ch) {
    const c = ch.codePointAt(0);
    if (c < 0x80) return (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
    return /\p{Alphabetic}/u.test(String.fromCodePoint(c));
}
function isNumber(ch) {
    const c = ch.codePointAt(0);
    if (c < 0x80) return c >= 48 && c <= 57;
    return /\p{N}/u.test(String.fromCodePoint(c));
}
function trimWS(s) { return s.replace(/^[\t\p{Zs}]+|[\t\p{Zs}]+$/gu, ''); }
function trimWSNL(s) { return s.replace(/^[\t\n\v\f\r\u0085\u2028\u2029\p{Zs}]+|[\t\n\v\f\r\u0085\u2028\u2029\p{Zs}]+$/gu, ''); }

function functionKindName(kind) {
    switch (kind.name) {
        case 'pure': return 'value';
        case 'action': return 'action';
        case 'source': return 'source';
        case 'async': return 'async';
    }
    return kind.name;
}

let storedFunctionPrior = null;
let storedRoot = null;
let cachedIndex = null;
let repositoryFiles = null;

const members = {
    slug(text) {
        const all = chars(text.toLowerCase());
        let out = '';
        let dash = false;
        for (let offset = 0; offset < all.length; offset++) {
            const character = all[offset];
            const word = isLetter(character) || isNumber(character) || character === '_';
            const joined = character === '.' && offset + 1 < all.length && out.length !== 0 && !dash
                && (isLetter(all[offset + 1]) || isNumber(all[offset + 1]));
            if (word || joined) {
                if (dash && out.length !== 0) out += '-';
                out += character;
                dash = false;
            } else {
                dash = true;
            }
        }
        return out.length === 0 ? 'section' : out;
    },

    markdownSections(markdown, base, topic, kind, maxBytes = 4000, prior = 1) {
        const blocks = [{ heading: '', level: 1, parent: '', lines: [] }];
        let fence = false;
        let title = topic;
        let parent = '';
        for (const line of LoomDocText.markdownLines(markdown)) {
            if (line.startsWith('```')) fence = !fence;
            if (!fence) {
                const level = LoomDocs.headingLevel(line);
                if (level !== null) {
                    const heading = trimWS(line.slice(level + 1));
                    if (level === 1) {
                        title = heading;
                        blocks[0].lines.push(line);
                        continue;
                    }
                    if (level <= 3) {
                        if (level === 2) parent = heading;
                        blocks.push({ heading, level, parent: level === 2 ? '' : parent, lines: [line] });
                        continue;
                    }
                }
            }
            blocks[blocks.length - 1].lines.push(line);
        }
        const out = [];
        const used = new Set();
        for (const block of blocks) {
            const text = trimWSNL(block.lines.join('\n'));
            if (!(chars(text).length > (block.heading.length === 0 ? 0 : chars(block.heading).length + 6))) continue;
            const name = block.heading.length === 0 ? base : base + '/' + LoomDocs.slug(block.heading.replaceAll('`', ''));
            let id = name;
            let count = 1;
            while (used.has(id)) {
                count += 1;
                id = `${name}-${count}`;
            }
            used.add(id);
            const heading = block.heading.length === 0 ? title : block.heading;
            const names = LoomDocs.headingNames(block.heading).join(' ');
            const label = block.parent.length === 0 ? `${topic} › ${heading}` : `${topic} › ${block.parent} › ${heading}`;
            const chunks = LoomDocs.chunked(text, maxBytes);
            chunks.forEach((chunk, offset) => {
                const chunkID = offset === 0 ? id : id + `#${offset + 1}`;
                const chunkTitle = offset === 0 ? label : label + ` (${offset + 1})`;
                out.push(new LoomDocSection(chunkID, chunkTitle, kind, names, block.parent, chunk, prior));
            });
        }
        return out;
    },

    chunked(text, maxBytes) {
        if (!(utf8Count(text) > maxBytes)) return [text];
        const chunks = [];
        let current = [];
        let used = 0;
        let fence = false;
        let paragraph = [];
        const flushParagraph = () => {
            const size = paragraph.reduce((n, line) => n + utf8Count(line) + 1, 0);
            if (used + size > maxBytes && current.length !== 0) {
                chunks.push(trimWSNL(current.join('\n')));
                current = [];
                used = 0;
            }
            current.push(...paragraph);
            used += size;
            paragraph = [];
        };
        for (const line of LoomDocText.markdownLines(text)) {
            if (line.startsWith('```')) fence = !fence;
            paragraph.push(line);
            if (!fence && trimWS(line).length === 0) flushParagraph();
        }
        flushParagraph();
        if (current.length !== 0) chunks.push(trimWSNL(current.join('\n')));
        return chunks.flatMap(chunk => (utf8Count(chunk) > maxBytes * 2 ? LoomDocIndex.pages(chunk, maxBytes) : [chunk]));
    },

    pageSections(topics = LoomDocs.pages) {
        const covered = LoomDocs.catalogNames;
        const out = [];
        for (const topic of topics) {
            const text = LoomDocs.page(topic);
            if (text == null) continue;
            const prior = LoomDocs.secondaryPages.has(topic) ? 0.85 : 1;
            for (const section of LoomDocs.markdownSections(text, topic, topic, 'language', 4000, prior)) {
                const names = section.names.split(' ').filter(s => s.length > 0);
                if (names.length !== 0 && names.every(n => covered.has(n) || covered.has('.' + n)) && !section.id.includes('#')) continue;
                out.push(section);
            }
        }
        return out;
    },

    entryText(entry, maxBytes = 4000) {
        let lines = [`\`${entry.signature}\``, '', entry.summary];
        if (entry.parameters.length !== 0) {
            lines.push('');
            for (const parameter of entry.parameters) {
                let line = `- ${parameter.name}`;
                if (parameter.type !== null) line += `: ${parameter.type}`;
                if (parameter.defaultValue !== null) line += ` = ${parameter.defaultValue}`;
                if (parameter.summary !== null) line += ` — ${parameter.summary}`;
                lines.push(line);
            }
        }
        if (entry.example !== null) lines = [...lines, '', `Example: \`${entry.example}\``];
        if (entry.permission !== null) lines = [...lines, '', `Permission: ${entry.permission}`];
        if (entry.detail !== entry.summary && entry.detail.length !== 0) lines = [...lines, '', entry.detail];
        return LoomDocIndex.clip(lines.join('\n'), maxBytes);
    },

    catalogSections() {
        const out = [];
        const groups = [
            ['view', LoomDocCatalog.viewEntries], ['modifier', LoomDocCatalog.modifierEntries], ['function', LoomDocCatalog.stdlibEntries],
            ['timer', LoomDocCatalog.timerEntries], ['keyword', LoomDocCatalog.keywordEntries], ['type', LoomDocCatalog.builtinTypeEntries]
        ];
        for (const [kind, entries] of groups) {
            for (const entry of entries) {
                const title = kind === 'modifier' ? `.${entry.name} modifier` : `${entry.name} ${kind}`;
                out.push(new LoomDocSection(`${kind}/${entry.name}`, title, kind, entry.name, entry.category, LoomDocs.entryText(entry)));
            }
        }
        return out;
    },

    librarySections(libraries, skip = new Set(), kind = 'library') {
        const out = [];
        const prior = LoomDocs.functionPrior;
        const sorted = [...libraries.libraries.values()].sort((a, b) => compareStrings(a.name, b.name));
        for (const library of sorted) {
            if (skip.has(library.name)) continue;
            const overview = [`# ${library.name} library`, '', library.summary, '', `Use with \`import ${library.name}\`.`, ''];
            for (const f of library.functions) overview.push(`- \`${f.signature}\` — ${f.summary}`);
            out.push(new LoomDocSection(`library/${library.name}`, `${library.name} library`, kind, library.name,
                library.summary, LoomDocIndex.clip(overview.join('\n'), 4000), 0.9));
            for (const f of library.functions) {
                const full = f.signature.startsWith(library.name + '.') ? f.signature : library.name + '.' + f.signature;
                const qualified = LoomDocs.qualifiedName(library.name, f.name);
                const kindName = functionKindName(f.kind);
                const text = [`\`${full}\``, '', f.summary, '', `Kind: ${kindName}. Access: ${f.access.name}. Library: ${library.name} (\`import ${library.name}\`).`];
                const permission = LoomDocCatalog.extractPermission(f);
                if (permission !== null) text.push(`Permission: ${permission}.`);
                const names = f.name === qualified ? qualified : `${qualified} ${f.name}`;
                out.push(new LoomDocSection(`library/${qualified}`, qualified, kind,
                    names, library.name + ' ' + LoomDocs.firstSentence(f.summary), text.join('\n'),
                    (prior === null ? null : prior(library.name, qualified)) ?? 1));
            }
        }
        return out;
    },

    firstSentence(text) {
        const end = text.indexOf('. ');
        return end < 0 ? text : text.slice(0, end);
    },

    qualifiedName(library, f) {
        return f.startsWith(library + '.') ? f : library + '.' + f;
    },

    engineSections(libraries = null, skipLibraries = new Set()) {
        let out = [...LoomDocs.catalogSections(), ...LoomDocs.pageSections()];
        if (libraries !== null) out = [...out, ...LoomDocs.librarySections(libraries, skipLibraries)];
        return out;
    },

    hostSections() {
        let out = [];
        const prelude = LoomHostProfile.current.preludeDocs;
        if (prelude != null) {
            out = [...out, ...LoomDocs.markdownSections(prelude, 'prelude', 'prelude', 'prelude')];
        }
        for (const topic of LoomDocs.hostTopics) {
            const text = LoomDocs.hostPage(topic);
            if (text == null) continue;
            out = [...out, ...LoomDocs.markdownSections(text, topic, topic, topic)];
        }
        return out;
    },

    repositorySections(root, paths) {
        const files = [];
        const fs = repositoryFiles;
        if (fs === null) return [];
        for (const path of paths) {
            const url = root + '/' + path;
            const directory = fs.isDirectory(url);
            if (directory === null || directory === undefined) continue;
            if (!directory) {
                files.push(path);
                continue;
            }
            const walker = fs.walk(url);
            if (walker == null) continue;
            for (const item of walker) {
                if (item.endsWith('.md')) files.push(path + '/' + item);
            }
        }
        let out = [];
        for (const file of files.slice().sort(compareStrings)) {
            const text = fs.read(root + '/' + file);
            if (text == null) continue;
            const id = file.endsWith('.md') ? file.slice(0, -3) : file;
            out = [...out, ...LoomDocs.markdownSections(text, id, id, 'repository', 4000, 0.7)];
        }
        return out;
    },

    rankedSearch(query, budget = 6000) {
        return LoomDocs.searchIndex.search(query, null, budget, 8, id => `\`loom docs ${id}\``);
    },

    read(id, part = 1, limit = 8000) {
        return LoomDocs.searchIndex.read(id, part, limit, (id, part) => `\`loom docs ${id} ${part}\``);
    },
};

export function install() {
    Object.assign(LoomDocs, members);
    Object.defineProperties(LoomDocs, {
        catalogNames: {
            configurable: true,
            get() {
                const names = new Set(LoomDocCatalog.languageViewDocs.keys());
                for (const key of LoomDocCatalog.languageModifierDocs.keys()) names.add(key);
                return names;
            },
        },
        functionPrior: {
            configurable: true,
            get() { return storedFunctionPrior; },
            set(value) { storedFunctionPrior = value; cachedIndex = null; },
        },
        repositoryRoot: {
            configurable: true,
            get() { return storedRoot; },
            set(value) { storedRoot = value; cachedIndex = null; },
        },
        repositoryFiles: {
            configurable: true,
            get() { return repositoryFiles; },
            set(value) { repositoryFiles = value; cachedIndex = null; },
        },
        searchIndex: {
            configurable: true,
            get() {
                const profile = LoomHostProfile.current;
                const root = storedRoot;
                const key = profile.name + '|' + (root ?? '') + '|' + profile.docTopics.join(',');
                if (cachedIndex !== null && cachedIndex.key === key) return cachedIndex.index;
                let sections = [...LoomDocs.engineSections(profile.libraries()), ...LoomDocs.hostSections()];
                if (root !== null) sections = [...sections, ...LoomDocs.repositorySections(root, profile.tooling.docSearchPaths)];
                const built = new LoomDocIndex(sections);
                cachedIndex = { key, index: built };
                return built;
            },
        },
    });
}
