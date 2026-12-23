import '../compiler/index.js';
import { LoomCompiler } from '../compiler/Codegen.js';
import { LoomScreenBuild } from '../compiler/ScreenBuild.js';
import { LoomSVG } from '../compiler/SVG.js';
import { LoomCompilerResources } from '../compiler/LoomCompilerResources.js';
import { FS } from './host.js';
import { Images } from './Images.js';

const bytes = (path) => FS.exists(path) && !FS.list(path) ? FS.data(path) : null;
const text = (path) => FS.exists(path) && !FS.list(path) ? FS.text(path) : null;
const names = (path) => FS.list(path)?.map(p => p.slice(p.lastIndexOf('/') + 1)) ?? null;

let configured = false;
export function configureCompiler(docs) {
    LoomScreenBuild.reader = bytes;
    LoomScreenBuild.lister = names;
    LoomCompilerResources.reader = (relative) => text(FS.join(docs, relative.replace(/^Docs\//, '')));
    LoomCompilerResources.lister = (folder) => names(FS.join(docs, folder.replace(/^Docs\/?/, '')));
    Images.compileSVG = (svg) => LoomSVG.compile(svg).vector;
    configured = true;
}

export function compileScreen(source, prelude, file, libraries = prelude.libraries) {
    if (!configured) throw new Error('configureCompiler was not called');
    const folder = FS.deletingLastPathComponent(file);
    return LoomCompiler.compile(source, prelude.text === '' ? null : prelude.text, libraries, undefined,
        LoomSVG.fileResolver(folder, text), LoomScreenBuild.moduleFiles(folder), file);
}
