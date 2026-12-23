import { utf8Count, characters, compareStrings, parseInt64, prefix, idiv } from '../core/swift.js';
import { PropKey } from '../core/Document.js';
import { LoomDocs } from './Docs.js';
import { LoomDocText, LoomDocIndex } from './DocIndex.js';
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
function isNewline(ch) {
    const c = ch.codePointAt(0);
    return (c >= 0x0a && c <= 0x0d) || c === 0x85 || c === 0x2028 || c === 0x2029;
}
function trimWS(s) { return s.replace(/^[\t\p{Zs}]+|[\t\p{Zs}]+$/gu, ''); }
function trimWSNL(s) { return s.replace(/^[\t\n\v\f\r\u0085\u2028\u2029\p{Zs}]+|[\t\n\v\f\r\u0085\u2028\u2029\p{Zs}]+$/gu, ''); }
function splitChars(s, isSeparator) {
    const out = [];
    let current = '';
    for (const ch of chars(s)) {
        if (isSeparator(ch)) {
            if (current.length > 0) out.push(current);
            current = '';
        } else {
            current += ch;
        }
    }
    if (current.length > 0) out.push(current);
    return out;
}
function isWhitespace(ch) { return /\p{White_Space}/u.test(String.fromCodePoint(ch.codePointAt(0))); }
function queryWords(text) { return splitChars(text, ch => isWhitespace(ch) && ch !== '\r'); }
function caseInsensitiveEqual(a, b) { return a === b || a.toLowerCase() === b.toLowerCase() || a.toUpperCase() === b.toUpperCase(); }
function arraysEqual(a, b) {
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
    return true;
}

const REFERENCE_PAGES = Object.freeze(['state', 'language', 'layout', 'lists', 'overlays', 'input', 'accessibility', 'controls', 'views', 'text', 'theme', 'surface', 'animation', 'stdlib']);
const SYMBOL_PAGES = Object.freeze([...REFERENCE_PAGES, 'specialised', 'screens', 'physics', 'scene3d', 'glyphs3d', 'emitters3d', 'game', 'audio', 'shaders', 'metrics', 'effect-metrics', 'hosting', 'hosting-surfaces', 'hosting-editor', 'hosting-windows']);
const SECONDARY_PAGES = new Set(['recipes', 'screen-recipes', 'agents', 'shaders', 'specialised', 'physics', 'scene3d', 'glyphs3d', 'emitters3d', 'game', 'audio']);

class Section {
    constructor(topic, level, heading, names, lines) {
        this.topic = topic;
        this.level = level;
        this.heading = heading;
        this.names = names;
        this.lines = lines;
    }

    get text() { return trimWSNL([`${'#'.repeat(this.level)} ${this.heading}`, '', ...this.lines].join('\n')); }

    clone() { return new Section(this.topic, this.level, this.heading, this.names.slice(), this.lines.slice()); }

    equals(o) {
        return o instanceof Section && o.topic === this.topic && o.level === this.level && o.heading === this.heading
            && arraysEqual(o.names, this.names) && arraysEqual(o.lines, this.lines);
    }
}

const members = {
    sections(topic, markdown = null) {
        const source = markdown ?? LoomDocs.page(topic);
        if (source == null) return [];
        const out = [];
        let fence = false;
        for (const line of LoomDocText.markdownLines(source)) {
            if (line.startsWith('```')) fence = !fence;
            if (!fence) {
                const level = LoomDocs.headingLevel(line);
                if (level !== null && level >= 2) {
                    const heading = trimWS(line.slice(level + 1));
                    out.push(new Section(topic, level, heading, LoomDocs.headingNames(heading), []));
                    continue;
                }
            }
            if (out.length !== 0) out[out.length - 1].lines.push(line);
        }
        return out;
    },

    headingNames(heading) {
        const out = [];
        for (const part of heading.split(', ')) {
            const name = part.replace(/^[ `.]+|[ `.]+$/gu, '');
            const all = chars(name);
            let n = 0;
            while (n < all.length && (isLetter(all[n]) || isNumber(all[n]) || all[n] === '_' || all[n] === '.')) n += 1;
            const ident = all.slice(0, n).join('');
            const rest = all.slice(n).join('');
            if (!(ident.length !== 0 && (rest.length === 0 || rest.startsWith(' (')))) continue;
            out.push(ident);
        }
        return out;
    },

    bounded(topic, text, part = 1) {
        return LoomDocIndex.contents(text, topic, part, LoomDocs.topicLimit, n => `\`loom docs ${topic} ${n}\``);
    },

    lookup$_$limit(query, limit = 4000) {
        return LoomDocs.lookup$_$limit$generatedTopic(query, limit, topic => LoomDocs.text(topic));
    },

    lookup$_$limit$generatedTopic(query, limit = 4000, generatedTopic) {
        const words = queryWords(query);
        if (words.length === 0) return null;
        const first = words[0];
        if (words.length === 1) {
            const text = LoomDocs.page(first) ?? LoomDocs.hostPage(first);
            if (text != null) return text;
        }
        if (first === 'search' && words.length > 1) {
            const text = words.slice(1).join(' ');
            return LoomDocs.rankedSearch(text) ?? LoomDocs.noMatches$_(text);
        }
        if (first === 'grep' && words.length > 1) {
            const text = words.slice(1).join(' ');
            return grep(text, limit, 40, true);
        }
        const part = words.length === 2 ? parseInt64(words[1]) : null;
        if (words.length === 1 || part !== null) {
            if (part !== null) {
                const text = LoomDocs.generatedTopics.includes(first) ? generatedTopic(first) : LoomDocs.page(first) ?? LoomDocs.hostPage(first);
                if (text != null) return LoomDocs.bounded(first, text, part);
            }
            if (first.includes('/') || first.includes('.')) {
                const text = LoomDocs.read(first, part ?? 1);
                if (text != null) return text;
            }
        }
        if (LoomDocs.pages.includes(first) && words.length > 1) return LoomDocs.section(first, words.slice(1).join(' '), null, limit);
        if (words.length > 1) {
            const markdown = LoomDocs.hostPage(first);
            if (markdown != null) return LoomDocs.section(first, words.slice(1).join(' '), markdown, limit);
        }
        return LoomDocs.symbol(trimWS(query), limit);
    },

    symbol(raw, limit = 4000) {
        let name = raw;
        if (name.startsWith('.')) name = name.slice(1);
        const paren = name.indexOf('(');
        if (paren >= 0) name = name.slice(0, paren);
        if (name.length === 0) return null;
        const all = LoomDocs.pages.filter(p => SYMBOL_PAGES.includes(p)).flatMap(p => LoomDocs.sections(p)).filter(s => s.level === 3);
        let found = all.filter(s => s.names.includes(name));
        if (found.length === 0) found = all.filter(s => s.names.some(n => caseInsensitiveEqual(n, name)));
        if (found.length === 0) {
            const key = PropKey.aliases.get(name);
            if (key !== undefined) found = all.filter(s => s.names.includes(key.name));
        }
        if (found.length === 0) {
            const row = LoomDocs.unavailable(name);
            if (row !== null) return row;
        }
        const catalogEntries = () => [...LoomDocCatalog.stdlibEntries, ...LoomDocCatalog.keywordEntries, ...LoomDocCatalog.timerEntries];
        if (found.length === 0 && !catalogEntries().some(e => e.name === name)) {
            const defined = LoomDocs.definitions(name);
            if (defined.length !== 0) return LoomDocs.clip(defined.join('\n\n'), limit);
        }
        if (found.length === 0) {
            found = all.filter(section => {
                const head = prefix(section.lines.join(' '), 400);
                return head.includes(`\`${name}\``) || head.includes(`\`${name}(`) || head.includes(`\`.${name}(`);
            });
        }
        if (found.length === 0) {
            const catalog = catalogEntries().filter(e => e.name === name).map(entry =>
                [`\`${entry.signature}\``, entry.summary, entry.example === null ? null : `Example: \`${entry.example}\``].filter(x => x !== null).join('\n\n'));
            const entries = [...catalog, ...DocsStdlib.lines(name)];
            return entries.length === 0 ? null : LoomDocs.clip(entries.join('\n\n'), limit);
        }
        return LoomDocs.clip(found.map(s => `${s.topic} topic\n\n${s.text}`).join('\n\n'), limit);
    },

    words(text) {
        return splitChars(text.toLowerCase(), ch => !(isLetter(ch) || isNumber(ch)));
    },

    definitions(term, maxHits = 4) {
        const lowered = term.toLowerCase();
        const isWord = lowered.length !== 0 && chars(lowered).every(ch => isLetter(ch) || isNumber(ch));
        const forms = isWord ? new Set([lowered, lowered.endsWith('s') ? dropLastCharacter(lowered) : lowered + 's']) : new Set();
        const required = isWord && lowered.endsWith('s') ? dropLastCharacter(lowered) : lowered;
        const filterASCII = utf8Count(required) > 1 && ASCII_ONLY.test(term);
        const code = [`\`${term}(`, `\`${term}\``, `\`${term} `, `\`.${term}(`, `\`.${term}\``];
        const hasCode = text => code.some(c => text.includes(c));
        const hasForm = text => LoomDocs.words(text).some(w => forms.has(w));
        const termCount = chars(term).length;
        const hits = [];
        for (const topic of LoomDocs.pages) {
            const penalty = SECONDARY_PAGES.has(topic) ? 40 : 0;
            for (const section of LoomDocs.sections(topic)) {
                const place = `${topic} topic, ${section.heading}`;
                const bareHeading = section.heading.replaceAll('`', '').toLowerCase();
                if (bareHeading === lowered || (forms.size !== 0 && hasForm(section.heading))) {
                    hits.push({ score: 100 - penalty, order: hits.length, text: `${place}\n\n${LoomDocs.clip(section.text, 1500)}` });
                    continue;
                }
                let fence = false;
                let tableHeader = null;
                let best = null;
                for (const line of section.lines) {
                    if (line.startsWith('```')) fence = !fence;
                    if (fence) continue;
                    if (!line.startsWith('|')) {
                        tableHeader = null;
                    } else if (tableHeader === null) {
                        tableHeader = line;
                        continue;
                    }
                    if (filterASCII && ASCII_ONLY.test(line) && !line.toLowerCase().includes(required)) continue;
                    let score = 0;
                    let text = line;
                    const lead = trimWS(line).replace(/^[- ]+/, '');
                    if (tableHeader !== null) {
                        if (!line.startsWith('| ')) continue;
                        const first = (line.split('|').find(s => s.length > 0) ?? '').replace(/^ +/, '');
                        if (code.some(c => first.startsWith(c))) score = 85;
                        else if (hasCode(first)) score = 72;
                        else if (forms.size !== 0 && hasForm(first)) score = 70;
                        text = [tableHeader, '|---|---|', line].join('\n');
                    } else if (lead.startsWith('**') && lead.slice(2).includes('**')) {
                        const bold = lead.slice(2, 2 + lead.slice(2).indexOf('**'));
                        if (hasCode(bold)) score = 90;
                        else if (forms.size !== 0 && hasForm(bold)) score = 85;
                        else if (hasCode(lead)) score = 78;
                    } else if (hasCode(prefix(lead, termCount + 2))) {
                        score = 75;
                    } else if (penalty === 0 && hasCode(lead)) {
                        score = 50;
                    }
                    score -= penalty;
                    if (score >= 50 && score > (best?.score ?? 0)) best = { score, text: trimWS(text) };
                }
                if (best !== null) hits.push({ score: best.score, order: hits.length, text: `${place}\n\n${best.text}` });
            }
        }
        hits.sort((a, b) => (a.score !== b.score ? b.score - a.score : a.order - b.order));
        return hits.slice(0, maxHits).map(h => h.text);
    },

    section(topic, query, markdown = null, limit = 4000) {
        const all = LoomDocs.sections(topic, markdown);
        const q = query.toLowerCase();
        let found = all.map((_, i) => i).filter(i => all[i].names.includes(query) || all[i].heading.toLowerCase() === q);
        if (found.length === 0) found = all.map((_, i) => i).filter(i => all[i].heading.toLowerCase().includes(q));
        if (found.length === 0) return null;
        let printedEnd = 0;
        const printed = [];
        for (const index of found) {
            if (!(index >= printedEnd)) continue;
            const deeper = [];
            let end = index + 1;
            for (; end < all.length && all[end].level > all[index].level; end++) deeper.push(all[end]);
            printedEnd = end;
            printed.push([all[index].text, ...deeper.map(d => d.text)].join('\n\n'));
        }
        return LoomDocs.clip(printed.join('\n\n'), limit);
    },

    unavailable(name) {
        return swiftUIRow(name, LoomDocs.swiftUIFormHeading, `\`${name}\` in Loom`) ?? swiftUIRow(name, LoomDocs.unavailableHeading, `Loom has no \`${name}\``);
    },

    terms(text) {
        return queryWords(text.toLowerCase());
    },

    search(text, limit = 4000, maxHits = 40) {
        return grep(text, limit, maxHits, false);
    },

    noMatches$_(text) {
        return noMatches(LoomDocs.terms(text), () => searchTopics());
    },

    headingLevel(line) {
        let hashes = 0;
        while (hashes < line.length && line[hashes] === '#') hashes += 1;
        if (!(hashes >= 1 && hashes <= 4 && line[hashes] === ' ')) return null;
        return hashes;
    },

    excerpt(line, needle, width = 150) {
        const trimmed = trimWS(line);
        const all = chars(trimmed);
        if (!(all.length > width)) return trimmed;
        const lowered = trimmed.toLowerCase();
        const r = lowered.indexOf(needle);
        if (r < 0) return trimmed;
        const at = chars(lowered.slice(0, r)).length;
        const start = Math.max(0, Math.min(at - idiv(width, 3), all.length - width));
        const end = start + Math.min(width, all.length - start);
        return (start > 0 ? '…' : '') + all.slice(start, end).join('') + (end < all.length ? '…' : '');
    },

    clip(text, limit) {
        if (!(limit > 0)) return '';
        if (!(utf8Count(text) > limit)) return text;
        const notice = `\n\n… cut at ${limit} bytes; read the whole topic with \`loomc docs <topic>\``;
        const suffix = utf8Count(notice) < limit ? notice : '';
        let remaining = limit - utf8Count(suffix);
        const all = chars(text);
        let count = 0;
        while (count < all.length) {
            remaining -= utf8Count(all[count]);
            if (!(remaining >= 0)) break;
            count += 1;
        }
        for (let i = count - 1; i >= 0; i--) {
            if (isNewline(all[i])) { count = i; break; }
        }
        return all.slice(0, count).join('') + suffix;
    },
};

function dropLastCharacter(s) { const all = chars(s); return all.slice(0, -1).join(''); }

function swiftUIRow(name, heading, title) {
    const section = LoomDocs.sections('start').find(s => s.heading === heading);
    if (section === undefined) return null;
    const rows = section.lines.filter(l => l.startsWith('| '));
    if (rows.length === 0) return null;
    const header = rows[0];
    const matched = rows.slice(1).filter(row => {
        const first = row.split('|').find(s => s.length > 0) ?? '';
        return first.includes(`\`${name}\``) || first.includes(`\`${name}(`);
    });
    if (matched.length === 0) return null;
    return [`start topic, ${heading}: ${title}`, '', header, '|---|---|', ...matched].join('\n');
}

function searchTopics() {
    const host = [];
    for (const topic of LoomDocs.hostTopics) {
        const page = LoomDocs.hostPage(topic);
        if (page != null) host.push({ topic, text: page });
    }
    return [...LoomDocs.pages.map(p => ({ topic: p, text: LoomDocs.page(p) ?? '' })), { topic: 'libraries', text: LoomDocs.text('libraries') ?? '' }, ...host];
}

function grep(text, limit, maxHits, explainMiss) {
    const words = LoomDocs.terms(text);
    if (words.length === 0) return null;
    const needle = words[0];
    const hits = [];
    let total = 0;
    const topics = searchTopics();
    for (const { topic, text: body } of topics) {
        let heading = '';
        let fence = false;
        for (const line of LoomDocText.markdownLines(body)) {
            if (line.startsWith('```')) fence = !fence;
            if (!fence) {
                const level = LoomDocs.headingLevel(line);
                if (level !== null) heading = line.slice(level + 1);
            }
            const lowered = line.toLowerCase();
            if (!words.every(w => lowered.includes(w))) continue;
            total += 1;
            if (!(hits.length < maxHits)) continue;
            hits.push(`${topic} › ${heading}: ${LoomDocs.excerpt(line, needle)}`);
        }
    }
    if (total === 0 && words.length > 1) {
        for (const { topic, text: body } of topics) {
            for (const section of LoomDocs.sections(topic, body)) {
                const lowered = section.text.toLowerCase();
                if (!words.every(w => lowered.includes(w))) continue;
                total += 1;
                if (!(hits.length < maxHits)) continue;
                hits.push(`${topic} › ${section.heading}: every word is in this section, not on one line; read it with \`loomc docs ${topic} ${section.heading}\``);
            }
        }
    }
    if (!(total > 0)) return explainMiss ? noMatches(words, () => topics) : null;
    if (total > hits.length) hits.push(`… ${total - hits.length} more; add a word or read a topic`);
    return LoomDocs.clip(hits.join('\n'), limit);
}

function noMatches(words, sources) {
    const lines = [`No line or section of the docs mentions ${words.length === 1 ? '' : 'all of '}${words.join(', ')}.`];
    if (words.length > 1) {
        const counts = new Array(words.length).fill(0);
        for (const { text: body } of sources()) {
            for (const line of LoomDocText.markdownLines(body.toLowerCase())) {
                for (let i = 0; i < words.length; i++) if (line.includes(words[i])) counts[i] += 1;
            }
        }
        words.forEach((word, i) => {
            const count = counts[i];
            lines.push(`- ${word}: ${count === 0 ? 'no lines' : `${count} lines; \`loomc docs search ${word}\``}`);
        });
    }
    lines.push(`Try fewer or other words in English, a view or modifier name (\`loomc docs ScrollView\`), or a topic: ${LoomDocs.topics.join(', ')}.`);
    return lines.join('\n');
}

export class DocsStdlib {
    static lines(name, page = LoomDocs.page('stdlib')) {
        const text = page;
        if (text == null) return [];
        const pattern = `\`${name}(`;
        const alt = `\`${name}\``;
        return LoomDocText.markdownLines(text).filter(l => l.includes(pattern) || l.includes(alt)).map(l => 'stdlib topic: ' + trimWS(l));
    }
}

export function install() {
    Object.assign(LoomDocs, members);
    Object.assign(LoomDocs, {
        referencePages: REFERENCE_PAGES,
        symbolPages: SYMBOL_PAGES,
        Section,
        topicLimit: 12000,
        secondaryPages: SECONDARY_PAGES,
        unavailableHeading: 'What a document cannot see or do',
        swiftUIFormHeading: 'SwiftUI names with a Loom form',
        noMatches$_$in: noMatches,
    });
    Object.defineProperty(LoomDocs, 'languageReference', {
        configurable: true,
        get() { return REFERENCE_PAGES.map(p => LoomDocs.page(p)).filter(t => t != null).join('\n\n'); },
    });
    Object.defineProperty(LoomDocs, 'searchTopics', { configurable: true, get: searchTopics });
}
