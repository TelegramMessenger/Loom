import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const ROOT = new URL('../', import.meta.url);
export const HEADERS = ['../desktop/Sources/CLoomHost/include/loom_host.h', 'Sources/CLoomHost/include/loom_web.h'].map(p => fileURLToPath(new URL(p, ROOT)));
const DEFINED = new Set(['__APPLE__']);
const SCALARS = { void: 0, bool: 1, uint8_t: 1, int32_t: 4, uint32_t: 4, float: 4, double: 8, uint64_t: 8, int64_t: 8, size_t: 8 };

function preprocess(text) {
    text = text.replace(/\/\*[\s\S]*?\*\//g, ' ').replace(/\/\/.*$/gm, '');
    const out = [];
    const stack = [];
    const active = () => stack.every(s => s.on);
    const evaluate = expr => {
        const js = expr.replace(/defined\s*\(\s*(\w+)\s*\)/g, (_, n) => (DEFINED.has(n) ? '1' : '0')).replace(/\b[A-Za-z_]\w*\b/g, n => (DEFINED.has(n) ? '1' : '0'));
        if (!/^[\s01()!&|]*$/.test(js)) throw new Error(`cannot evaluate #if ${expr}`);
        return !!Function(`return (${js});`)();
    };
    for (const line of text.split('\n')) {
        const d = line.match(/^\s*#\s*(\w+)\s*(.*)$/);
        if (!d) {
            if (active()) out.push(line);
            continue;
        }
        const [, directive, rest] = d;
        if (directive === 'ifndef') stack.push({ on: !DEFINED.has(rest.trim()), done: false });
        else if (directive === 'ifdef') stack.push({ on: DEFINED.has(rest.trim()), done: false });
        else if (directive === 'if') stack.push({ on: evaluate(rest), done: false });
        else if (directive === 'elif') { const top = stack.at(-1); top.done ||= top.on; top.on = !top.done && evaluate(rest); }
        else if (directive === 'else') { const top = stack.at(-1); top.done ||= top.on; top.on = !top.done; }
        else if (directive === 'endif') stack.pop();
    }
    return out.join('\n');
}

function split(text, sep) {
    const parts = [];
    let depth = 0, start = 0;
    for (let i = 0; i < text.length; i++) {
        const c = text[i];
        if (c === '(' || c === '{') depth++;
        else if (c === ')' || c === '}') depth--;
        else if (c === sep && depth === 0) { parts.push(text.slice(start, i)); start = i + 1; }
    }
    parts.push(text.slice(start));
    return parts.map(p => p.trim()).filter(Boolean);
}

function declarator(text) {
    const clean = text.replace(/_Nonnull|_Nullable/g, ' ').replace(/\s+/g, ' ').trim();
    const pointer = clean.includes('*');
    const constant = /\bconst\b/.test(clean);
    const words = clean.replace(/\*/g, ' ').replace(/\bconst\b/g, ' ').trim().split(/\s+/);
    return { base: words[0], pointer, constant, name: words[1] };
}

export function parseHost(paths = HEADERS) {
    const texts = paths.map(p => readFileSync(p, 'utf8'));
    const hash = createHash('sha256').update(texts.join('\0')).digest('hex').slice(0, 16);
    let code = texts.map(preprocess).join('\n');
    let stripped = '';
    for (let i = 0; i < code.length;) {
        const at = code.indexOf('static inline', i);
        if (at < 0) { stripped += code.slice(i); break; }
        stripped += code.slice(i, at);
        let j = code.indexOf('{', at), depth = 0;
        for (; j < code.length; j++) {
            if (code[j] === '{') depth++;
            else if (code[j] === '}' && --depth === 0) break;
        }
        i = j + 1;
    }
    code = stripped.replace(/enum\s*\{[^}]*\}\s*;/g, '');

    const structs = {};
    code = code.replace(/typedef\s+struct\s*\{([^}]*)\}\s*(\w+)\s*;/g, (_, body, name) => {
        const fields = [];
        for (const decl of body.split(';').map(s => s.trim()).filter(Boolean)) {
            const [first, ...more] = split(decl, ',');
            const head = declarator(first);
            fields.push({ name: head.name, ...head });
            for (const extra of more) fields.push({ ...head, name: extra.replace(/[*\s]|_Nonnull|_Nullable/g, '') });
        }
        structs[name] = fields;
        return '';
    });

    const type = (d, where) => {
        if (d.pointer && d.base === 'char' && d.constant) return { kind: 'string' };
        if (d.pointer) return { kind: 'pointer', base: d.base, constant: d.constant };
        if (d.base in SCALARS) return { kind: d.base === 'void' ? 'void' : 'scalar', c: d.base };
        const fields = structs[d.base];
        if (!fields) throw new Error(`${where}: unknown type ${d.base}`);
        if (fields.length === 2 && fields[0].pointer && fields[1].base === 'size_t') {
            return { kind: 'buffer', c: d.base, data: fields[0].name, length: fields[1].name, mutable: !fields[0].constant, element: type({ ...fields[0], pointer: false }, `${d.base}.${fields[0].name}`) };
        }
        return { kind: 'struct', c: d.base, fields: fields.map(f => ({ name: f.name, type: type(f, `${d.base}.${f.name}`) })) };
    };

    const functions = [];
    for (const statement of split(code, ';')) {
        const open = statement.indexOf('(');
        if (open < 0) continue;
        const head = declarator(statement.slice(0, open));
        const name = statement.slice(0, open).trim().split(/\s+/).pop().replace(/\*/g, '');
        const result = type({ ...head, name }, name);
        const inner = statement.slice(open + 1, statement.lastIndexOf(')')).trim();
        const params = inner === 'void' || inner === '' ? [] : split(inner, ',').map((p, i) => {
            const text = p.replace(/\s+/g, ' ');
            if (/\(\s*\*/.test(p)) return { name: p.match(/\(\s*\*\s*(?:_Nonnull\s*)?(\w+)/)?.[1] ?? `f${i}`, text, type: { kind: 'function' } };
            const d = declarator(p);
            return { name: d.name ?? `p${i}`, text, type: type(d, `${name}(${p})`) };
        });
        params.forEach((p, i) => {
            if (p.type.kind !== 'pointer') return;
            if (p.type.constant || p.type.base !== 'uint8_t' || params[i + 1]?.type.kind !== 'scalar') throw new Error(`${name}: unsupported pointer parameter ${p.name}`);
            p.type = { kind: 'out', length: i + 1 };
        });
        functions.push({ name, result, params });
    }
    return { functions, structs, hash };
}

const PUT = { bool: 'lt_put_bool', uint8_t: 'lt_put_u8', int32_t: 'lt_put_i32', uint32_t: 'lt_put_u32', float: 'lt_put_f32', double: 'lt_put_f64', uint64_t: 'lt_put_u64', int64_t: 'lt_put_i64', size_t: 'lt_put_u64' };
const GET = { bool: 'lt_get_bool', uint8_t: 'lt_get_u8', int32_t: 'lt_get_i32', uint32_t: 'lt_get_u32', float: 'lt_get_f32', double: 'lt_get_f64', uint64_t: 'lt_get_u64', int64_t: 'lt_get_i64', size_t: 'lt_get_u64' };

function put(type, expr, lines, indent) {
    switch (type.kind) {
        case 'scalar': lines.push(`${indent}${PUT[type.c]}(${expr});`); break;
        case 'string': lines.push(`${indent}lt_put_string(${expr});`); break;
        case 'struct': for (const f of type.fields) put(f.type, `${expr}.${f.name}`, lines, indent); break;
        case 'buffer': {
            const n = `${expr}.${type.length}`;
            lines.push(`${indent}lt_put_u64(${n});`);
            if (type.element.kind === 'scalar') lines.push(`${indent}lt_put_bytes(${expr}.${type.data}, (size_t)${n} * sizeof(${type.element.c}));`);
            else {
                lines.push(`${indent}for (size_t i = 0; i < (size_t)${n}; i++) {`);
                put(type.element, `${expr}.${type.data}[i]`, lines, indent + '    ');
                lines.push(`${indent}}`);
            }
            break;
        }
        case 'function': case 'out': break;
        default: throw new Error(`cannot send ${type.kind}`);
    }
}

function get(type, target, lines, indent) {
    switch (type.kind) {
        case 'scalar': lines.push(`${indent}${target} = ${GET[type.c]}();`); break;
        case 'struct': for (const f of type.fields) get(f.type, `${target}.${f.name}`, lines, indent); break;
        default: throw new Error(`cannot receive ${type.kind}`);
    }
}

const ctype = t => (t.kind === 'void' ? 'void' : t.c);

export function generate({ functions, hash }) {
    const lines = [
        '// Generated by scripts/native-host.mjs from loom_host.h and loom_web.h: do not edit.',
        '// Each function sends its call to test/native.mjs and blocks for the reply (see transport.c).',
        '#include "loom_host.h"',
        '#include "loom_web.h"',
        '#include "loom_trace.h"',
        '',
        `const char *const loom_trace_header_hash = "${hash}";`,
        '',
    ];
    functions.forEach((f, index) => {
        const signature = f.params.length === 0 ? 'void' : f.params.map(p => p.text).join(', ');
        lines.push(`${ctype(f.result)} ${f.name}(${signature}) {`);
        lines.push(`    lt_call(${index});`);
        for (const p of f.params) put(p.type, p.name, lines, '    ');
        lines.push('    lt_wait();');
        if (f.result.kind !== 'void') {
            lines.push(`    ${ctype(f.result)} result;`);
            get(f.result, 'result', lines, '    ');
        }
        for (const p of f.params) {
            if (p.type.kind === 'buffer' && p.type.mutable) lines.push(`    lt_get_bytes(${p.name}.${p.type.data}, (size_t)${p.name}.${p.type.length} * sizeof(*${p.name}.${p.type.data}));`);
            if (p.type.kind === 'out') lines.push(`    lt_get_bytes(${p.name}, (size_t)${f.params[p.type.length].name});`);
        }
        lines.push('    lt_done();');
        if (f.result.kind !== 'void') lines.push('    return result;');
        lines.push('}', '');
    });
    return lines.join('\n');
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
    const parsed = parseHost();
    const target = fileURLToPath(new URL('Sources/CLoomTraceHost/stubs.c', ROOT));
    writeFileSync(target, generate(parsed));
    console.log(`${target}: ${parsed.functions.length} functions, header ${parsed.hash}`);
}
