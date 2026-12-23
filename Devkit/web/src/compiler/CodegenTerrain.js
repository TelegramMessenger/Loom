import { K } from '../core/Value.js';
import { ClosedRange, rounded } from '../core/swift.js';
import { LoomTerrainLimits } from '../core/TerrainLimits.js';
import { ExprAST } from './Syntax.js';
import { Codegen } from './Codegen.js';

const terrainLabels = ['size', 'cell', 'height', 'style', 'step', 'colors', 'steep'];

function number(v, range, integer = false) {
    const d = v?.asDouble ?? null;
    if (d === null || !Number.isFinite(d) || !range.contains(d)) return false;
    return !integer || d === rounded(d);
}

const codegenTerrain = {
    terrainArguments(args, scope, outerLoc) {
        const cap = LoomTerrainLimits.cells(this.trust);
        const fields = [];
        let size = null;
        let gridSize = null;
        for (const arg of args) {
            const loc = arg.loc ?? outerLoc;
            const k = arg.label;
            if (!(k != null && arg.value.$ === 'expr' && terrainLabels.includes(k) && !fields.some(f => f[0] === k))) {
                throw this.error('Terrain takes size:, cell:, height:, style:, step:, colors: and steep: once each', loc);
            }
            const e = arg.value._0;
            fields.push([k, e]);
            if (k === 'height') {
                let params;
                if (e.$ === 'record') {
                    params = e._0;
                } else {
                    const value = (this.constant$_$_(e, scope) ?? null);
                    if (value === null) continue;
                    if (value.k !== K.record) throw this.error('Terrain height takes .noise(...), .flat(h) or .grid(rows)', loc);
                    params = [...value.v].map(([key, v]) => [key, ExprAST.literal(v)]);
                }
                const kindEntry = params.find(p => p[0] === 'case');
                if (kindEntry === undefined) throw this.error('Terrain height needs a source', loc);
                const kindValue = (this.constant$_$_(kindEntry[1], scope) ?? null);
                if (kindValue === null) continue;
                const kind = kindValue.asString ?? '';
                const labels = kind === 'noise' ? ['seed', 'amplitude', 'scale', 'octaves'] : ['_0'];
                if (!(['noise', 'flat', 'grid'].includes(kind)
                    && new Set(params.map(p => p[0])).size === params.length
                    && params.every(p => p[0] === 'case' || labels.includes(p[0]))
                    && (kind === 'noise' || params.length === 2))) {
                    throw this.error('Terrain height takes .noise(seed:, amplitude:, scale:, octaves:), .flat(h) or .grid(rows)', loc);
                }
                for (const [label, expr] of params) {
                    if (label === 'case') continue;
                    const v = (this.constant$_$_(expr, scope) ?? null);
                    if (v === null) {
                        if (kind === 'grid' && expr.$ === 'list') {
                            const rows = expr._0;
                            if (!(rows.length >= 2 && rows.length <= cap + 1)) throw this.error('Terrain grid exceeds its row limit', loc);
                            let columns = null;
                            for (const row of rows) {
                                if (row.$ !== 'list') continue;
                                const cells = row._0;
                                if (!(cells.length >= 2 && cells.length <= cap + 1 && (columns === null || columns === cells.length))) {
                                    throw this.error('Terrain grid needs rectangular rows within its column limit', loc);
                                }
                                columns = cells.length;
                                for (const cell of cells) {
                                    const h = (this.constant$_$_(cell, scope) ?? null);
                                    if (h !== null && !number(h, LoomTerrainLimits.elevation)) throw this.error('Terrain grid height is out of range', loc);
                                }
                            }
                            if (columns !== null) gridSize = [columns - 1, rows.length - 1];
                        }
                        continue;
                    }
                    let valid;
                    if (label === 'seed') {
                        valid = number(v, new ClosedRange(-2147483648, 2147483647), true);
                    } else if (label === 'amplitude') {
                        valid = number(v, LoomTerrainLimits.amplitude);
                    } else if (label === 'scale') {
                        valid = number(v, LoomTerrainLimits.wavelength);
                    } else if (label === 'octaves') {
                        valid = number(v, new ClosedRange(1, LoomTerrainLimits.octaves.upperBound), true);
                    } else if (label === '_0' && kind === 'grid') {
                        const rows = v.asList;
                        const columns = rows?.[0]?.asList?.length ?? null;
                        if (!(rows !== null && columns !== null
                            && rows.length >= 2 && rows.length <= cap + 1 && columns >= 2 && columns <= cap + 1
                            && rows.every(row => {
                                const values = row.asList;
                                if (values === null || values.length !== columns) return false;
                                return values.every(x => number(x, LoomTerrainLimits.elevation));
                            }))) {
                            throw this.error(`Terrain grid needs rectangular rows of finite heights with 2…${cap + 1} samples per side`, loc);
                        }
                        gridSize = [columns - 1, rows.length - 1];
                        valid = true;
                    } else {
                        valid = number(v, LoomTerrainLimits.elevation);
                    }
                    if (!valid) throw this.error(`Terrain ${kind} argument ${label} is out of range`, loc);
                }
                continue;
            }
            const v = (this.constant$_$_(e, scope) ?? null);
            if (v === null) {
                if (e.$ === 'list') {
                    const items = e._0;
                    if (k === 'colors') {
                        if (!(items.length <= LoomTerrainLimits.stops)) throw this.error('Terrain takes at most 16 colour stops', loc);
                        for (const item of items) {
                            if (item.$ !== 'list') continue;
                            const pair = item._0;
                            if (pair.length !== 2) throw this.error('Terrain color stops are [height, hex color] pairs', loc);
                            const h = (this.constant$_$_(pair[0], scope) ?? null);
                            if (h !== null && !number(h, LoomTerrainLimits.elevation)) throw this.error('Terrain color stop height is out of range', loc);
                            const c = (this.constant$_$_(pair[1], scope) ?? null);
                            if (c !== null && Codegen.hexColor(c) === null) throw this.error('Terrain color stop needs a hex color', loc);
                        }
                    }
                    if (k === 'size') {
                        if (items.length !== 2) throw this.error('Terrain size is [xCells, zCells]', loc);
                        for (const item of items) {
                            const d = (this.constant$_$_(item, scope) ?? null);
                            if (d !== null && !number(d, new ClosedRange(1, cap), true)) {
                                throw this.error('Terrain size exceeds the cell limit', loc);
                            }
                        }
                    }
                }
                continue;
            }
            switch (k) {
                case 'size': {
                    const dims = v.asList;
                    if (!(dims !== null && dims.length === 2 && dims.every(d => number(d, new ClosedRange(1, cap), true)))) {
                        throw this.error(`Terrain size is [xCells, zCells], each 1…${cap} at ${this.trust.name} trust`, loc);
                    }
                    size = dims.map(d => d.asInt).filter(i => i !== null);
                    break;
                }
                case 'cell': case 'step':
                    if (!number(v, LoomTerrainLimits.spacing)) throw this.error(`Terrain ${k} must be 0.01…100`, loc);
                    break;
                case 'style':
                    if (!['smooth', 'blocks'].includes(v.asString ?? '')) throw this.error('Terrain style is .smooth or .blocks', loc);
                    break;
                case 'colors': {
                    const stops = v.asList;
                    if (!(stops !== null && stops.length <= LoomTerrainLimits.stops && stops.every(stop => {
                        const pair = stop.asList;
                        if (pair === null || pair.length !== 2) return false;
                        return number(pair[0], LoomTerrainLimits.elevation) && Codegen.hexColor(pair[1]) !== null;
                    }))) throw this.error('Terrain colors takes up to 16 [height, hex color] pairs', loc);
                    break;
                }
                case 'steep':
                    if (Codegen.hexColor(v) === null) throw this.error('Terrain steep takes a hex color', loc);
                    break;
                default: break;
            }
        }
        if (size !== null && gridSize !== null && !(size.length === gridSize.length && size.every((x, i) => x === gridSize[i]))) {
            throw this.error('Terrain grid needs one more sample than cells on each axis', outerLoc);
        }
        return ExprAST.record(fields);
    },
};

export function install() {
    Object.assign(Codegen.prototype, codegenTerrain);
}
