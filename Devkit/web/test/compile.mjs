import { readFileSync, existsSync, readdirSync, statSync, realpathSync } from 'node:fs';
import { join, resolve, dirname, basename } from 'node:path';
import '../src/core/index.js';
import '../src/compiler/index.js';
import { LoomCompiler } from '../src/compiler/Codegen.js';
import { CompileError } from '../src/compiler/Syntax.js';
import { LoomScreenBuild } from '../src/compiler/ScreenBuild.js';
import { LoomSVG } from '../src/compiler/SVG.js';
import { LoomCompilerResources } from '../src/compiler/LoomCompilerResources.js';
import { FS } from '../src/desktop/host.js';
import { Prelude } from '../src/desktop/Prelude.js';
import { installAll as installDesktop } from '../src/desktop/index.js';
installDesktop();

const root = resolve(new URL('..', import.meta.url).pathname);
const loom = resolve(root, '../..');
const args = process.argv.slice(2);
const verbose = args.includes('--verbose');
const filter = args.find(a => !a.startsWith('--')) ?? '';

const readText = (p) => { try { return statSync(p).isFile() ? readFileSync(p, 'utf8') : null; } catch { return null; } };
const readBytes = (p) => { try { return statSync(p).isFile() ? new Uint8Array(readFileSync(p)) : null; } catch { return null; } };
const listDir = (p) => { try { return readdirSync(p); } catch { return null; } };
LoomScreenBuild.reader = readBytes;
LoomScreenBuild.lister = listDir;
const docs = join(loom, 'Sources/LoomCompiler');
LoomCompilerResources.reader = (rel) => readText(join(docs, rel));
LoomCompilerResources.lister = (folder) => listDir(join(docs, folder));
Object.assign(FS, {
    exists: (p) => existsSync(p),
    data: (p) => new Uint8Array(readFileSync(p)),
    text: (p) => readFileSync(p, 'utf8'),
    json: (p) => JSON.parse(readFileSync(p, 'utf8')),
    list: (p) => listDir(p)?.map(n => join(p, n)) ?? null,
});

const preludeFile = join(loom, 'Devkit/desktop/assets/prelude/prelude.loom');
let fixturePrelude = null;
const prelude = (withPrelude) => withPrelude ? (fixturePrelude ??= Prelude.cached(preludeFile)) : Prelude.cached(null);

const jobs = [];
function walk(dir, out) {
    for (const name of readdirSync(dir).sort()) {
        const p = join(dir, name);
        if (name === '.build') continue;
        let st; try { st = statSync(p); } catch { continue; }
        if (st.isDirectory()) walk(p, out); else if (name.endsWith('.loom')) out.add(dir);
    }
}
const withFixtures = existsSync(preludeFile);
for (const top of ['Devkit/desktop/demo', 'Tests/Fixtures', ...(withFixtures ? ['Devkit/desktop/fixtures'] : [])]) {
    const dirs = new Set(); walk(join(loom, top), dirs);
    for (const d of dirs) jobs.push([d, join(root, 'build/ref', d.slice(loom.length + 1)), d.endsWith('Devkit/desktop/fixtures')]);
}

function onlyLastBit(a, b) {
    if (a.length !== b.length) return false;
    const va = new DataView(a.buffer, a.byteOffset), vb = new DataView(b.buffer, b.byteOffset);
    for (let i = 0; i < a.length; i++) {
        if (a[i] === b[i]) continue;
        let ok = false;
        for (let j = Math.max(0, i - 8); j < i && !ok; j++) {
            if (a[j] !== 0x04 || b[j] !== 0x04 || j + 9 > a.length) continue;
            const x = va.getFloat64(j + 1, true), y = vb.getFloat64(j + 1, true);
            if (Number.isFinite(x) && Number.isFinite(y) && Math.abs(x - y) <= 1e-12 * Math.max(Math.abs(x), Math.abs(y), 1e-3)) { ok = true; i = j + 8; }
        }
        if (!ok) return false;
    }
    return true;
}

function entries(text) {
    const out = [];
    for (const line of text.split('\n')) {
        if (/^(\/|\.\.?\/|LoomPack: )/.test(line) || out.length === 0) out.push(line); else out[out.length - 1] += '\n' + line;
    }
    return out.map(e => e.replace(/\n+$/, '')).filter(e => e.length > 0);
}

let lastBit = 0; const lastBitFiles = [];
let documents = 0, same = 0, errorsSame = 0, errorsTotal = 0;
const problems = [];
const t0 = performance.now();
for (const [dir, refDir, withPrelude] of jobs) {
    const files = readdirSync(dir).filter(n => n.endsWith('.loom')).sort().map(n => join(dir, n));
    if (filter && !files.some(f => f.includes(filter))) continue;
    const p = prelude(withPrelude);
    const got = [];
    for (const path of files) {
        const file = realpathSync(path);
        let source;
        try {
            source = readFileSync(file, 'utf8');
            const modules = LoomScreenBuild.moduleFiles(dirname(file));
            const doc = LoomCompiler.compile(source, p.text === '' ? null : p.text, p.libraries, undefined,
                LoomSVG.fileResolver(dirname(file), readText), modules, file);
            if (filter && !file.includes(filter)) continue;
            documents++;
            const ref = join(refDir, basename(file, '.loom') + '.loomb');
            const bytes = doc.encoded();
            if (!existsSync(ref)) { problems.push(`${file}: compiled, but Swift did not`); continue; }
            const expected = new Uint8Array(readFileSync(ref));
            let at = 0;
            while (at < bytes.length && at < expected.length && bytes[at] === expected[at]) at++;
            if (at === bytes.length && at === expected.length) same++;
            else if (onlyLastBit(bytes, expected)) { lastBit++; lastBitFiles.push(file); }
            else problems.push(`${file}: bytes differ at ${at} (js ${bytes.length}, swift ${expected.length})`);
        } catch (e) {
            if (e instanceof CompileError) got.push(`${e.file ?? file}:${e.line}:${e.column}: ${e.message}`);
            else { got.push(`LoomPack: ${e?.stack ?? e}`); break; }
        }
    }
    const errorsFile = join(refDir, 'errors.txt');
    const want = existsSync(errorsFile) ? entries(readFileSync(errorsFile, 'utf8')) : [];
    const keep = (e) => !filter || e.includes(filter);
    const wantSet = new Map();
    for (const e of want.filter(keep)) wantSet.set(e, (wantSet.get(e) ?? 0) + 1);
    errorsTotal += want.filter(keep).length;
    for (const e of got.filter(keep)) {
        const n = wantSet.get(e) ?? 0;
        if (n > 0) { wantSet.set(e, n - 1); errorsSame++; } else problems.push(`unexpected error: ${e}`);
    }
    for (const [e, n] of wantSet) for (let i = 0; i < n; i++) problems.push(`missing error: ${e}`);
}
for (const p of problems.slice(0, verbose ? problems.length : 40)) console.log(p);
if (!verbose && problems.length > 40) console.log(`... ${problems.length - 40} more`);
for (const f of lastBitFiles) console.log(`libm rounding only: ${f}`);
console.log(`documents: ${same}/${documents} identical, ${lastBit} differ only in folded sin/cos/pow rounding (< 1e-12); errors: ${errorsSame}/${errorsTotal} identical; ${((performance.now() - t0) / 1000).toFixed(1)}s`);
process.exit(problems.length ? 1 : 0);
