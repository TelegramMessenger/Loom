import { utf8, utf8Count, fromUTF8, characters, compareStrings, sortBy, format, idiv } from '../core/swift.js';
import { LoomDocs } from './Docs.js';

const ASCII_ONLY = /^[\x00-\x7f]*$/;
function chars(s) { return ASCII_ONLY.test(s) && !s.includes('\r\n') ? Array.from(s) : characters(s); }
function firstScalar(ch) { return String.fromCodePoint(ch.codePointAt(0)); }
function isLetter(ch) {
    const c = ch.codePointAt(0);
    if (c < 0x80) return (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
    return /\p{Alphabetic}/u.test(firstScalar(ch));
}
function isNumber(ch) {
    const c = ch.codePointAt(0);
    if (c < 0x80) return c >= 48 && c <= 57;
    return /\p{N}/u.test(firstScalar(ch));
}
function isWhitespace(ch) { return /\p{White_Space}/u.test(firstScalar(ch)); }
function trimWS(s) { return s.replace(/^[\t\p{Zs}]+|[\t\p{Zs}]+$/gu, ''); }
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
function bytesEqual(a, b) {
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
    return true;
}
function startsWithBytes(a, prefix) {
    if (prefix.length > a.length) return false;
    for (let i = 0; i < prefix.length; i++) if (a[i] !== prefix[i]) return false;
    return true;
}
function firstCharacter(s) {
    if (s.length === 0) return null;
    const c0 = s.charCodeAt(0);
    if (c0 < 0x80 && c0 !== 13 && (s.length === 1 || s.charCodeAt(1) < 0x300)) return s[0];
    return characters(s)[0];
}
function isAllASCII(s) { return ASCII_ONLY.test(s); }

export class LoomDocSection {
    constructor(id, title, kind, names = '', keywords = '', text, prior = 1) {
        this.id = id;
        this.title = title;
        this.kind = kind;
        this.names = names;
        this.keywords = keywords;
        this.text = text;
        this.prior = prior;
    }

    clone() { return new LoomDocSection(this.id, this.title, this.kind, this.names, this.keywords, this.text, this.prior); }

    equals(o) {
        return o instanceof LoomDocSection && o.id === this.id && o.title === this.title && o.kind === this.kind && o.names === this.names
            && o.keywords === this.keywords && o.text === this.text && o.prior === this.prior;
    }
}

class QueryTerm {
    constructor(text, weight, phrase) {
        this.text = text;
        this.weight = weight;
        this.phrase = phrase;
    }
    clone() { return new QueryTerm(this.text, this.weight, this.phrase); }
    equals(o) { return o instanceof QueryTerm && o.text === this.text && o.weight === this.weight && o.phrase === this.phrase; }
}

const STOP_WORDS = new Set([
    'a', 'an', 'the', 'of', 'to', 'in', 'on', 'for', 'with', 'my', 'me', 'it', 'its', 'this', 'that', 'these', 'those',
    'and', 'or', 'is', 'are', 'be', 'was', 'please', 'can', 'could', 'would', 'should', 'from', 'by', 'at', 'about', 'into',
    'what', 'who', 'how', 'when', 'where', 'which', 'why', 'let', 'just', 'also', 'there', 'them', 'their', 'any', 'so',
    'do', 'does', 'here', 'you', 'your', 'i', 'we', 'our', 'want', 'need', 'use', 'using', 'way', 'if', 'as', 'than', 'then',
    'show', 'make', 'give', 'has', 'have', 'had', 'some', 'someone'
]);

const RELATED = new Map(Object.entries({
    latest: ['recent'], last: ['recent'], newest: ['recent'],
    picture: ['image', 'photo'], pic: ['image', 'photo'], icon: ['image'], avatar: ['image', 'photo'],
    statistic: ['stats'], analytic: ['stats', 'analytics'],
    admin: ['member'], moderator: ['member'],
    online: ['presence'], offline: ['presence'],
    ping: ['notify'], alert: ['notify'], notice: ['notify'], notification: ['notify'],
    texted: ['message'], wrote: ['message'], write: ['message'],
    tldr: ['summarize'], digest: ['summarize'], recap: ['summarize'],
    darker: ['dark', 'night', 'theme'], dark: ['night', 'theme'],
    delete: ['remove'], silence: ['mute'], quiet: ['mute'],
    remind: ['schedule'], reminder: ['schedule'], daily: ['every'], hourly: ['every'], morning: ['every'],
    beside: ['side'], dock: ['side'], today: ['day'], yesterday: ['day'],
    across: ['everywhere'], global: ['everywhere'], smart: ['ranked'], relevant: ['ranked'], most: ['top'],
    size: ['frame', 'width', 'height'], colour: ['color'], color: ['colour'], grey: ['gray'], gray: ['grey'],
    plugin: ['addon'], addon: ['plugin'], header: ['title'], button: ['action'], more: ['page', 'earlier'],
    first: ['fps', 'pointer'], mouse: ['pointer'], cursor: ['pointer'], memory: ['budget', 'limit'],
    animate: ['animation', 'transition'], row: ['list', 'cell'], spacing: ['padding', 'gap'],
    notify: ['notification'], unread: ['unseen'], unseen: ['unread'], fetch: ['get', 'network'],
    website: ['network', 'url', 'http'], web: ['network', 'http'], persist: ['store'], remember: ['store'],
    popup: ['modal', 'sheet'], dialog: ['modal', 'confirmation', 'sheet'], toast: ['notice'], shortcut: ['key']
}));

const TRIM_SYMBOLS = /^[`'"()[\]{}:;?!]+|[`'"()[\]{}:;?!]+$/gu;

export class LoomDocText {
    static get stopWords() { return STOP_WORDS; }
    static get related() { return RELATED; }
    static get QueryTerm() { return QueryTerm; }

    static words(text) {
        return LoomDocText.tokens$_(text).map(t => t.stem);
    }

    static tokens$_(text) {
        return LoomDocText.tokens$_$stemming(text, LoomDocText.stem);
    }

    static tokens$_$stemming(text, stemming) {
        const out = [];
        let current = [];
        let chain = [];
        let parts = 0;
        let previousLower = false;
        const emit = bytes => {
            if (bytes.length < 2) return;
            const word = fromUTF8(Uint8Array.from(bytes));
            out.push({ raw: word, stem: stemming(word) });
        };
        const close = separator => {
            if (current.length === 0) {
                chain = [];
                parts = 0;
                return;
            }
            emit(current);
            if (parts > 0) {
                chain.push(...current);
                parts += 1;
                emit(chain);
            } else {
                chain = current.slice();
                parts = 1;
            }
            if (separator !== 45) {
                chain = [];
                parts = 0;
            }
            current = [];
        };
        for (const byte of utf8(text)) {
            const upper = byte >= 65 && byte <= 90;
            const lower = byte >= 97 && byte <= 122;
            const digit = byte >= 48 && byte <= 57;
            if (upper || lower || digit || byte >= 0x80) {
                if (upper && previousLower) {
                    emit(current);
                    current = [];
                    chain = [];
                    parts = 0;
                }
                current.push(upper ? byte + 32 : byte);
                previousLower = lower || digit;
            } else {
                close(byte);
                previousLower = false;
            }
        }
        close(0);
        return out;
    }

    static stem(word) {
        if (!(utf8Count(word) > 3 && isAllASCII(word))) return word;
        let result = word;
        if (result.length > 4 && result.endsWith('ies')) {
            result = result.slice(0, -3) + 'y';
        } else if (result.length > 5 && result.endsWith('ing')) {
            result = result.slice(0, -3);
        } else if (result.length > 5 && result.endsWith('ed')) {
            result = result.slice(0, -2);
        } else if (result.length > 4 && ['ches', 'shes', 'sses', 'xes'].some(s => result.endsWith(s))) {
            result = result.slice(0, -2);
        } else if (result.length > 3 && result.endsWith('s') && !result.endsWith('ss') && !result.endsWith('us')) {
            result = result.slice(0, -1);
        }
        if (result.length > 3) {
            const last = result[result.length - 1];
            if (result[result.length - 2] === last && !'aeiouls'.includes(last)) result = result.slice(0, -1);
        }
        return result;
    }

    static queryTerms(query) {
        const terms = [];
        const add = (text, weight, phrase) => {
            const index = terms.findIndex(t => t.text === text);
            if (index >= 0) {
                if (terms[index].weight < weight) terms[index] = new QueryTerm(text, weight, phrase);
                return;
            }
            terms.push(new QueryTerm(text, weight, phrase));
        };
        const synonyms = [];
        for (const token of splitChars(query, ch => !(isLetter(ch) || isNumber(ch)))) {
            const lowered = token.toLowerCase();
            const loweredChars = chars(lowered);
            if (!(loweredChars.length >= 2 && !isNumber(loweredChars[0]))) continue;
            for (const word of LoomDocText.tokens$_(token)) {
                if (STOP_WORDS.has(word.stem) || STOP_WORDS.has(lowered)) {
                    add(word.stem, 0.2, false);
                } else {
                    add(word.stem, 1, true);
                    synonyms.push(...(RELATED.get(word.raw) ?? RELATED.get(word.stem) ?? []));
                }
            }
        }
        for (const word of synonyms) add(LoomDocText.stem(word), 0.6, false);
        return terms;
    }

    static symbols(query) {
        const out = [];
        for (const piece of splitChars(query, ch => ch === ' ' || ch === ',' || ch === '\n')) {
            let name = piece.replace(TRIM_SYMBOLS, '');
            while (name.endsWith('.')) name = name.slice(0, -1).replace(TRIM_SYMBOLS, '');
            if (name.startsWith('.')) name = name.slice(1);
            const paren = name.indexOf('(');
            if (paren >= 0) name = name.slice(0, paren);
            if (chars(name).length >= 2) out.push(name.toLowerCase());
        }
        return out;
    }

    static withinTypoLimit(a, b, limit) {
        const search = (fromA, fromB, remaining) => {
            if (!(Math.abs((a.length - fromA) - (b.length - fromB)) <= remaining)) return false;
            let i = fromA, j = fromB;
            while (i < a.length && j < b.length && a[i] === b[j]) {
                i += 1;
                j += 1;
            }
            if (i === a.length || j === b.length) return true;
            if (!(remaining > 0)) return false;
            return search(i + 1, j + 1, remaining - 1)
                || search(i + 1, j, remaining - 1)
                || search(i, j + 1, remaining - 1);
        };
        return search(0, 0, limit);
    }

    static markdownLines(text) {
        const lines = text.split('\n');
        for (let i = 0; i < lines.length - 1; i++) {
            const line = lines[i];
            if (line.endsWith('\r')) lines[i] = line.slice(0, -1);
        }
        return lines;
    }

    static excerpt(text, terms, width = 180) {
        let best = '';
        let bestScore = -1;
        let fence = false;
        for (const line of LoomDocText.markdownLines(text)) {
            if (line.startsWith('```')) { fence = !fence; continue; }
            const trimmed = trimWS(line);
            if (!(trimmed.length !== 0 && !trimmed.startsWith('#') && !trimmed.startsWith('|---'))) continue;
            let found = 0;
            for (const word of new Set(LoomDocText.words(trimmed))) if (terms.has(word)) found += 1;
            found = found * 2 - (fence ? 1 : 0);
            if (found > bestScore) {
                bestScore = found;
                best = trimmed;
            }
        }
        const bestChars = chars(best);
        if (!(bestChars.length > width)) return best;
        const lowered = best.toLowerCase();
        let anchor = 0;
        for (const term of [...terms].sort(compareStrings)) {
            const at = lowered.indexOf(term);
            if (at >= 0) {
                anchor = chars(lowered.slice(0, at)).length;
                break;
            }
        }
        const start = Math.max(0, Math.min(anchor - idiv(width, 3), bestChars.length - width));
        return (start > 0 ? '…' : '') + bestChars.slice(start, start + width).join('') + '…';
    }
}

class Hit {
    constructor(section, score, parts, matched) {
        this.section = section;
        this.score = score;
        this.parts = parts;
        this.matched = matched;
    }
}

const INFLECTIONS = new Set(['', 's', 'es', 'ing', 'ings', 'ed', 'er', 'ers', 'ion', 'ions']);

function linesOf(text) { return text.split(/\r\n|\n/); }

export class LoomDocIndex {
    static get Hit() { return Hit; }

    constructor(input) {
        const unique = [];
        const positions = new Map();
        for (const section of input) {
            if (positions.has(section.id)) continue;
            positions.set(section.id, unique.length);
            unique.push(section);
        }
        const bodies = [];
        const lengths = [];
        const heads = [];
        const symbols = [];
        const fields = [];
        const forms = new Map();
        const stems = new Map();
        const cachedStem = word => {
            const length = utf8Count(word);
            if (!(length > 3 && isAllASCII(word))) return word;
            const cached = stems.get(word);
            if (cached !== undefined) return cached;
            const result = LoomDocText.stem(word);
            if (stems.size < 4096 && length <= 64) stems.set(word, result);
            return result;
        };
        const words = text => LoomDocText.tokens$_$stemming(text, cachedStem).map(t => t.stem);
        for (const section of unique) {
            const counts = new Map();
            const tokens = LoomDocText.tokens$_$stemming(section.text, cachedStem);
            for (const token of tokens) {
                counts.set(token.stem, (counts.get(token.stem) ?? 0) + 1);
                if (utf8Count(token.raw) >= 5 && token.raw !== token.stem) forms.set(token.raw, token.stem);
            }
            bodies.push(counts);
            lengths.push(Math.max(8, tokens.length));
            const names = words(section.names + ' ' + section.id);
            const title = words(section.title);
            heads.push([...names, '', ...title]);
            fields.push({ names: new Set(names), title: new Set(title), keywords: new Set(words(section.keywords)) });
            const exact = new Set(LoomDocText.symbols(section.names));
            exact.add(section.id.toLowerCase());
            const leaves = section.id.split('/').filter(s => s.length > 0);
            if (leaves.length > 0) exact.add(leaves[leaves.length - 1].toLowerCase());
            symbols.push(exact);
        }
        const average = lengths.reduce((a, b) => a + b, 0) / Math.max(1, lengths.length);
        const postings = new Map();
        for (let index = 0; index < unique.length; index++) {
            const norm = 1.2 * (0.25 + 0.75 * lengths[index] / Math.max(1, average));
            const terms = new Set(bodies[index].keys());
            for (const t of fields[index].names) terms.add(t);
            for (const t of fields[index].title) terms.add(t);
            for (const t of fields[index].keywords) terms.add(t);
            for (const term of terms) {
                const tf = bodies[index].get(term) ?? 0;
                let weight = tf * 2.2 / (tf + norm);
                if (fields[index].names.has(term)) weight += 2.4;
                if (fields[index].title.has(term)) weight += 1.6;
                if (fields[index].keywords.has(term)) weight += 1.3;
                let list = postings.get(term);
                if (list === undefined) postings.set(term, list = []);
                list.push({ section: index, weight: Math.fround(weight) });
            }
        }
        const total = unique.length;
        const inverse = new Map();
        const vocabulary = new Map();
        for (const [term, list] of postings) {
            const count = list.length;
            inverse.set(term, Math.log(1 + (total - count + 0.5) / (count + 0.5)));
            const first = firstCharacter(term);
            if (first !== null) {
                let bucket = vocabulary.get(first);
                if (bucket === undefined) vocabulary.set(first, bucket = []);
                bucket.push(utf8(term));
            }
        }
        this.sections = unique;
        this.positions = positions;
        this.postings = postings;
        this.inverse = inverse;
        const surface = new Map();
        for (const [raw, stem] of forms) {
            if (!postings.has(stem)) continue;
            const first = firstCharacter(raw);
            if (first !== null) {
                let bucket = surface.get(first);
                if (bucket === undefined) surface.set(first, bucket = []);
                bucket.push([utf8(raw), stem]);
            }
        }
        this.vocabulary = vocabulary;
        this.surface = surface;
        this.heads = heads;
        this.symbols = symbols;
    }

    section(id) {
        const position = this.positions.get(id);
        if (position !== undefined) return this.sections[position];
        const lowered = id.toLowerCase();
        for (const [key, value] of this.positions) {
            if (key.toLowerCase() === lowered) return this.sections[value];
        }
        return null;
    }

    expansions(term) {
        const out = [];
        if (this.postings.has(term)) out.push([term, 1]);
        const first = firstCharacter(term);
        const candidates = first === null ? undefined : this.vocabulary.get(first);
        if (candidates === undefined) return out;
        const bytes = utf8(term);
        const typoLimit = bytes.length >= 8 ? 2 : 1;
        const typos = [];
        for (const candidate of candidates) {
            if (bytesEqual(candidate, bytes)) continue;
            if (bytes.length >= 4 && candidate.length > bytes.length && startsWithBytes(candidate, bytes)) {
                out.push([fromUTF8(candidate), candidate.length - bytes.length <= 3 ? 0.85 : 0.55]);
            } else if (candidate.length >= 4 && bytes.length > candidate.length && bytes.length - candidate.length <= 3 && startsWithBytes(bytes, candidate)) {
                out.push([fromUTF8(candidate), 0.7]);
            } else if (out.length < 3 && bytes.length >= 5 && Math.abs(candidate.length - bytes.length) <= typoLimit
                && LoomDocText.withinTypoLimit(bytes, candidate, typoLimit)) {
                typos.push(fromUTF8(candidate));
                typos.sort(compareStrings);
                if (typos.length > 3) typos.pop();
            }
        }
        for (const typo of typos) if (out.length < 3) out.push([typo, 0.6]);
        const forms = this.surface.get(first);
        if (!this.postings.has(term) && bytes.length >= 5 && forms !== undefined) {
            const seen = new Set(out.map(o => o[0]));
            for (const [raw, stem] of forms) {
                if (!(Math.abs(raw.length - bytes.length) <= typoLimit && !seen.has(stem))) continue;
                if (LoomDocText.withinTypoLimit(bytes, raw, typoLimit)) {
                    out.push([stem, 0.6]);
                    seen.add(stem);
                }
            }
        }
        if (out.length > 24) {
            sortBy(out, (a, b) => (a[1] === b[1] ? compareStrings(a[0], b[0]) < 0 : a[1] > b[1]));
            out.length = 24;
        }
        return out;
    }

    static get inflections() { return INFLECTIONS; }

    static isInflection(word, term) {
        return word.startsWith(term) && INFLECTIONS.has(word.slice(term.length));
    }

    rank(query, kinds = null, limit = 10) {
        const terms = LoomDocText.queryTerms(query);
        const wanted = new Set(LoomDocText.symbols(query));
        const expandedTerms = terms.map(t => this.expansions(t.text));
        const emptyRow = new Array(terms.length).fill(0);
        const parts = new Map();
        terms.forEach((term, termIndex) => {
            const exact = this.inverse.get(term.text);
            for (const [word, closeness] of expandedTerms[termIndex]) {
                const list = this.postings.get(word);
                if (list === undefined) continue;
                const rarity = this.inverse.get(word) ?? 1;
                const factor = closeness * term.weight * (LoomDocIndex.isInflection(word, term.text) ? rarity : Math.min(rarity, exact ?? rarity));
                for (const posting of list) {
                    const index = posting.section;
                    if (kinds !== null && !kinds.has(this.sections[index].kind)) continue;
                    const value = factor * posting.weight;
                    let row = parts.get(index);
                    if (value > (row === undefined ? emptyRow : row)[termIndex]) {
                        if (row === undefined) parts.set(index, row = emptyRow.slice());
                        row[termIndex] = value;
                    }
                }
            }
        });
        const phraseCount = Math.max(1, terms.filter(t => t.phrase).length);
        const scores = [];
        for (const [index, row] of parts) {
            const sum = row.reduce((a, b) => a + b, 0);
            if (!(sum > 0)) continue;
            let covered = 0;
            terms.forEach((term, termIndex) => { if (term.phrase && row[termIndex] > 0) covered += 1; });
            let score = sum * (0.35 + 0.65 * covered / phraseCount);
            score += this.phraseBonus(index, terms, row);
            let disjoint = true;
            for (const symbol of this.symbols[index]) if (wanted.has(symbol)) { disjoint = false; break; }
            if (!disjoint) score = score * 1.6 + 4;
            scores.push({ index, score: score * this.sections[index].prior });
        }
        sortBy(scores, (a, b) => (a.score === b.score ? compareStrings(this.sections[a.index].id, this.sections[b.index].id) < 0 : a.score > b.score));
        const selected = scores.slice(0, Math.max(0, limit));
        if (selected.length === 0) return [];
        const selectedIndices = new Set(selected.map(s => s.index));
        const termsWithPostings = new Set();
        for (const list of expandedTerms) for (const [word] of list) termsWithPostings.add(word);
        const matched = new Map();
        const mark = (index, word) => {
            let set = matched.get(index);
            if (set === undefined) matched.set(index, set = new Set());
            set.add(word);
        };
        for (const word of termsWithPostings) {
            const list = this.postings.get(word);
            if (list === undefined) continue;
            if (selectedIndices.size < idiv(list.length, 8)) {
                for (const index of selectedIndices) if (LoomDocIndex.containsPosting(list, index)) mark(index, word);
            } else {
                for (const posting of list) if (selectedIndices.has(posting.section)) mark(posting.section, word);
            }
        }
        const out = [];
        for (const candidate of selected) {
            const row = parts.get(candidate.index);
            if (row === undefined) continue;
            out.push(new Hit(this.sections[candidate.index], candidate.score, row, matched.get(candidate.index) ?? new Set()));
        }
        return out;
    }

    static containsPosting(list, section) {
        let low = 0;
        let high = list.length;
        while (low < high) {
            const mid = low + idiv(high - low, 2);
            const candidate = list[mid].section;
            if (candidate === section) return true;
            if (candidate < section) low = mid + 1; else high = mid;
        }
        return false;
    }

    phraseBonus(index, terms, row) {
        const used = [];
        for (let i = 0; i < terms.length; i++) if (terms[i].phrase && row[i] > 0) used.push(i);
        if (!(used.length >= 2)) return 0;
        const head = this.heads[index];
        if (!(head.length >= 2)) return 0;
        let bonus = 0;
        for (let u = 0; u + 1 < used.length; u++) {
            const first = used[u], second = used[u + 1];
            const a = terms[first].text;
            const b = terms[second].text;
            for (let h = 0; h + 1 < head.length; h++) {
                const x = head[h], y = head[h + 1];
                if ((x.startsWith(a) && y.startsWith(b)) || (x.startsWith(b) && y.startsWith(a))) {
                    bonus += 0.5 * (row[first] + row[second]);
                    break;
                }
            }
        }
        return bonus;
    }

    static size(bytes) {
        return bytes < 1024 ? `${bytes} B` : format('%.1f KB', bytes / 1024);
    }

    search(query, kinds = null, budget = 6000, maxHits = 8, read) {
        const hits = this.rank(query, kinds, maxHits);
        if (hits.length === 0) return null;
        const best = hits[0];
        const strong = hits.filter(h => h.score >= best.score * 0.2);
        const lines = [`${strong.length} section${strong.length === 1 ? '' : 's'} for "${query}", best first. Read one with ${read('<id>')}; a long one continues with part 2, 3, …`, ''];
        strong.forEach((hit, offset) => {
            const bytes = utf8Count(hit.section.text);
            lines.push(`${offset + 1}. ${hit.section.id} · ${hit.section.title} · ${LoomDocIndex.size(bytes)}`);
            const excerpt = LoomDocText.excerpt(hit.section.text, hit.matched);
            if (excerpt.length !== 0) lines.push('   ' + excerpt);
        });
        let out = lines.join('\n');
        let shown = 0;
        for (const hit of strong.slice(0, 2)) {
            const remaining = budget - utf8Count(out) - 80;
            const text = hit.section.text;
            if (utf8Count(text) <= remaining) {
                out += `\n\n--- ${hit.section.id}\n` + text;
                shown += 1;
            } else if (shown === 0 && remaining > 1200) {
                out += `\n\n--- ${hit.section.id} (first part)\n` + LoomDocIndex.clip(text, remaining) + `\n… continues: ${read(hit.section.id)}`;
                shown += 1;
            }
        }
        return out;
    }

    static lines(text) { return linesOf(text); }

    static clip(text, limit) {
        if (!(utf8Count(text) > limit)) return text;
        let used = 0;
        const lines = [];
        for (const line of linesOf(text)) {
            used += utf8Count(line) + 1;
            if (used > limit) break;
            lines.push(line);
        }
        return lines.join('\n');
    }

    static pagePrefix(line, bytes) {
        const all = chars(line);
        let remaining = bytes;
        let count = 0;
        while (count < all.length) {
            remaining -= utf8Count(all[count]);
            if (!(remaining >= 0)) break;
            count += 1;
        }
        if (count === 0) return all.length > 0 ? all[0] : '';
        let end = count;
        for (let i = count - 1; i >= 0; i--) {
            if (isWhitespace(all[i])) { end = i + 1; break; }
        }
        const piece = all.slice(0, end).join('');
        if (line.slice(piece.length).startsWith('```') && end - 1 > 0) {
            return all.slice(0, end - 1).join('');
        }
        return piece;
    }

    static pages(text, limit) {
        if (!(limit > 0)) return [''];
        const pages = [];
        let current = [];
        let used = 0;
        let fence = false;
        let opener = null;
        const closingSize = utf8Count('\n```');
        const finishPage = () => {
            if (opener !== null) current.push('```');
            pages.push(current.join('\n'));
            current = opener !== null ? [opener] : [];
            used = opener !== null ? utf8Count(opener) + 1 : 0;
        };
        for (const line of linesOf(text)) {
            const lineBytes = utf8Count(line);
            const marker = line.startsWith('```');
            const repeatOpener = marker && !fence && lineBytes <= idiv(limit, 2) && lineBytes + 1 + closingSize < limit;
            const needsClosing = marker ? repeatOpener : opener !== null;
            let closingBytes = needsClosing ? closingSize : 0;
            const hasContent = current.length > (opener === null ? 0 : 1);
            if (hasContent && used + lineBytes + closingBytes > limit) finishPage();
            let rest = line;
            while (utf8Count(rest) > limit - used - closingBytes) {
                const available = limit - used - closingBytes;
                const piece = LoomDocIndex.pagePrefix(rest, available);
                if (utf8Count(piece) > available && opener !== null) {
                    opener = null;
                    closingBytes = 0;
                    finishPage();
                    continue;
                }
                if (!(piece.length < rest.length)) break;
                current.push(piece);
                finishPage();
                rest = rest.slice(piece.length);
            }
            current.push(rest);
            used += utf8Count(rest) + 1;
            if (marker) {
                fence = !fence;
                opener = repeatOpener ? line : null;
            }
        }
        if (current.length !== 0) pages.push(current.join('\n'));
        return pages.length === 0 ? [''] : pages;
    }

    read(id, part = 1, limit = 8000, read) {
        const section = this.section(id);
        if (section === null) return null;
        return LoomDocIndex.page(section.text, section.id, section.title, part, limit, read);
    }

    static page(text, id, title, part, limit, read) {
        const all = LoomDocIndex.pages(text, Math.max(1000, limit - 300));
        const index = Math.min(Math.max(1, part), all.length);
        let header = `${id} · ${title}`;
        if (all.length > 1) header += ` · part ${index} of ${all.length}`;
        let out = header + '\n\n' + all[index - 1];
        if (index < all.length) out += `\n\n… next: ${read(id, index + 1)}`;
        return out;
    }

    static contents(markdown, title, part, limit, read) {
        if (!(utf8Count(markdown) > limit)) return markdown;
        const toc = [];
        let fence = false;
        for (const line of linesOf(markdown)) {
            if (line.startsWith('```')) fence = !fence;
            if (fence) continue;
            const level = LoomDocs.headingLevel(line);
            if (level === null || !(level >= 2 && level <= 3)) continue;
            toc.push('  '.repeat(level - 2) + '- ' + line.slice(level + 1));
        }
        let tocText = toc.join('\n');
        if (utf8Count(tocText) > idiv(limit, 4)) tocText = LoomDocIndex.clip(tocText, idiv(limit, 4)) + '\n  …';
        const all = LoomDocIndex.pages(markdown, Math.max(1000, limit - utf8Count(tocText) - 400));
        const index = Math.min(Math.max(1, part), all.length);
        let out = `${title}: part ${index} of ${all.length} (${LoomDocIndex.size(utf8Count(markdown))} in all)`;
        if (tocText.length !== 0) out += '\n\nContents:\n' + tocText;
        out += '\n\n' + all[index - 1];
        if (index < all.length) out += `\n\n… next part: ${read(index + 1)}`;
        return out;
    }
}
