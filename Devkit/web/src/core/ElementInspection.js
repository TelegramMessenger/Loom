import { NodeKind } from './Document.js';
import { ColorRef, Insets } from './Style.js';
import { LoomJSON } from './DataParsing.js';
import { characters, doubleText, format, rounded, utf8, utf8Count } from './swift.js';

function setOptional(dict, key, value) {
    if (value === null || value === undefined) delete dict[key];
    else dict[key] = value;
}

function jsonEscape(s) {
    let out = '"';
    for (const ch of s) {
        const c = ch.codePointAt(0);
        switch (ch) {
            case '"': out += '\\"'; break;
            case '\\': out += '\\\\'; break;
            case '/': out += '\\/'; break;
            case '\n': out += '\\n'; break;
            case '\r': out += '\\r'; break;
            case '\t': out += '\\t'; break;
            case '\b': out += '\\b'; break;
            case '\f': out += '\\f'; break;
            default:
                out += c < 0x20 ? '\\u' + c.toString(16).padStart(4, '0') : ch;
        }
    }
    return out + '"';
}

function jsonNumber(n) {
    if (!Number.isFinite(n)) return null;
    if (Number.isSafeInteger(n)) return String(n);
    let s = doubleText(n);
    if (s.endsWith('.0')) s = s.slice(0, -2);
    return s;
}

function jsonWrite(x) {
    if (x === null || x === undefined) return 'null';
    switch (typeof x) {
        case 'boolean': return x ? 'true' : 'false';
        case 'number': return jsonNumber(x);
        case 'string': return jsonEscape(x);
    }
    if (Array.isArray(x)) {
        const parts = [];
        for (const item of x) {
            const s = jsonWrite(item);
            if (s === null) return null;
            parts.push(s);
        }
        return '[' + parts.join(',') + ']';
    }
    const parts = [];
    for (const [key, value] of Object.entries(x)) {
        const s = jsonWrite(value);
        if (s === null) return null;
        parts.push(jsonEscape(key) + ':' + s);
    }
    return '{' + parts.join(',') + '}';
}

export function inspectionJSONText(object) { return jsonWrite(object); }
export function inspectionJSONSize(text) { return utf8Count(text); }

export function inspectionValues(rows) {
    const out = [];
    for (const row of rows) {
        const fields = { ...row };
        const frame = row.frame;
        if (Array.isArray(frame) && frame.every(n => Number.isInteger(n))) {
            const keys = ['x', 'y', 'width', 'height'];
            for (let i = 0; i < Math.min(keys.length, frame.length); i++) fields[keys[i]] = frame[i];
        }
        const text = jsonWrite(fields);
        if (text === null) continue;
        const value = LoomJSON.decodeUTF8(utf8(text), 192000, 4096, 12);
        if (value !== null) out.push(value);
    }
    return out;
}

function describeColor(ref, nested) {
    const prefix = nested ? 'LoomCore.ColorRef.' : '';
    switch (ref.$) {
        case 'token': return `${prefix}token(${JSON.stringify(ref._0)})`;
        case 'rgba': return `${prefix}rgba(${ref._0 >>> 0})`;
        case 'themed': return `${prefix}themed(${describeColor(ref._0, true)}, ${describeColor(ref._1, true)})`;
        case 'alpha': case 'shade': case 'fixed':
            return `${prefix}${ref.$}(${describeColor(ref._0, true)}, ${doubleText(ref._1)})`;
        case 'mix': case 'mixColors': case 'mixHSB':
            return `${prefix}${ref.$}(${describeColor(ref._0, true)}, ${describeColor(ref._1, true)}, ${doubleText(ref._2)})`;
    }
    return String(ref);
}

function insets(i) { return [i.top, i.leading, i.bottom, i.trailing]; }

function axis(fixed, maximum) {
    if (fixed !== null && fixed !== undefined) return Number.isFinite(fixed) ? `fixed ${doubleText(fixed)}` : 'fill';
    if (maximum !== null && maximum !== undefined) return Number.isFinite(maximum) ? `max ${doubleText(maximum)}` : 'fill';
    return 'content';
}

function nodeName(node) { return node.style.id.length === 0 ? `${node.kind.name}@${node.node}` : node.style.id; }

const NO_INSETS = new Insets();

export const ElementInspectionHost = {
    inspect(e, frame, path, question, item) {
        const s = e.style.snapshot;
        const q = question?.toLowerCase() ?? '';
        const color = q.includes('color') || q.includes('colour');
        const text = q.includes('truncat') || q.includes('clip');
        const position = q.includes('here') || q.includes('position') || q.includes('size');
        const all = !color && !text && !position;
        const runtime = this.runtime;
        const bounds = this.bounds;
        item.path = path;
        const symbols = runtime.document.symbols;
        if (symbols != null) {
            setOptional(item, 'source', symbols.nodeSites.get(e.node)?.description ?? null);
            const components = [];
            let index = symbols.nodeCalls.get(e.node) ?? -1;
            while (index >= 0 && index < symbols.calls.length && components.length < 12) {
                const call = symbols.calls[index];
                components.push(call.name + (call.site != null ? '@' + call.site.description : ''));
                index = call.parent;
            }
            if (components.length !== 0) item.components = components;
        }
        let visible = frame.intersection(bounds);
        const clipped = [];
        if (!bounds.contains(frame)) clipped.push('viewport');
        let hidden = s.hidden || s.opacity <= 0;
        let parent = e.parent;
        const containers = [];
        while (parent != null) {
            const p = parent;
            const ps = p.style.snapshot;
            hidden = hidden || ps.hidden || ps.opacity <= 0;
            if (ps.clip || p.kind === NodeKind.scroll || p.kind === NodeKind.list) {
                const clip = this.drawnFrameInRoot(p);
                if (!clip.contains(frame)) clipped.push(nodeName(p));
                visible = visible.intersection(clip);
            }
            if (!p.kind.isTransparent && containers.length < (position || text ? 8 : 1)) {
                const container = { parent: nodeName(p), kind: p.kind.name, size: [p.frame.width, p.frame.height] };
                if (ps.spacing != null) container.spacing = ps.spacing;
                if (!ps.align.isNull) setOptional(container, 'align', ps.align.asString);
                if (!ps.padding.equals(NO_INSETS)) container.padding = insets(ps.padding);
                if (ps.width != null || ps.height != null) container.frame = [axis(ps.width, ps.maxWidth), axis(ps.height, ps.maxHeight)];
                containers.push(container);
            }
            parent = p.parent;
        }
        if (!bounds.intersects(frame)) item.offscreen = true;
        item.visible = !hidden && !visible.isEmpty;
        if (clipped.length !== 0) item.clippedBy = clipped;
        if (s.accessibilityRole.length !== 0) item.role = s.accessibilityRole;
        if (s.accessibilityLabel.length !== 0 && item.secure === undefined) item.label = runtime.redactor().text(s.accessibilityLabel);
        if (s.accessibilitySelected != null) item.selected = s.accessibilitySelected;
        if (all) {
            if (s.disabled) item.disabled = true;
            if (e === this.activeElement) item.focused = true;
            if (e === this.pressed) item.pressed = true;
            if (e === this.hovered) item.hovered = true;
            if (s.onHover != null) item.hoverable = true;
        }
        if (!color) {
            const layout = { width: axis(s.width, s.maxWidth), height: axis(s.height, s.maxHeight) };
            if (s.grow > 0) layout.grow = s.grow;
            if (!s.padding.equals(NO_INSETS)) layout.padding = insets(s.padding);
            if (s.spacing != null) layout.spacing = s.spacing;
            if (!s.align.isNull) setOptional(layout, 'align', s.align.asString);
            if (!s.alignSelf.isNull) setOptional(layout, 'alignSelf', s.alignSelf.asString);
            if (containers.length !== 0) layout.containers = containers;
            item.layout = layout;
        }
        const style = {};
        const ink = (key, ref) => {
            if (ref == null) return;
            const rgb = this.inspectionColor(ref);
            if (rgb == null) return;
            style[key] = '#' + rgb.map(c => format('%02X', rounded(Math.min(1, Math.max(0, c)) * 255))).join('');
            style[key + 'From'] = describeColor(ref, false);
        };
        if (all || color) {
            ink('foreground', s.foreground ?? (e.kind === NodeKind.text ? ColorRef.token('text') : null));
            ink('background', s.background);
            ink('tint', s.tint);
            ink('borderColor', s.borderColor);
            if (s.borderWidth !== 0) style.borderWidth = s.borderWidth;
            if (s.opacity !== 1) style.opacity = s.opacity;
            if (s.cornerRadius !== 0) style.cornerRadius = s.cornerRadius;
        }
        if (!color && e.kind === NodeKind.text && item.secure === undefined && s.text.length !== 0) {
            const available = Math.max(0, e.frame.width - s.padding.horizontal);
            const metrics = this.inspectionText(s, s.lineLimit > 0 ? Math.max(1, available) : null);
            style.font = metrics.font;
            style.fontFrom = s.font.style ?? (s.fontSet ? '.font' : 'default');
            const full = metrics.fullWidth;
            if (full != null) {
                const truncated = s.lineLimit > 0 && (metrics.lines > s.lineLimit || (s.lineLimit === 1 && full > available + 0.5));
                item.measurement = { fullWidth: full, availableWidth: available, lines: s.lineLimit, truncated };
            }
        }
        if (question != null && question.length !== 0) {
            const measurement = item.measurement;
            if (text && measurement != null && typeof measurement === 'object' && measurement.truncated === true) {
                item.why = 'Text exceeds the available width at the configured line limit.';
            } else if (text) {
                item.why = clipped.length === 0 ? 'No clipping or truncation detected.' : 'Clipped by ' + clipped.join(', ');
            } else if (color) {
                item.why = ['foreground', 'background', 'tint', 'borderColor']
                    .filter(key => typeof style[key + 'From'] === 'string')
                    .map(key => key + ' from ' + style[key + 'From'])
                    .join(', ');
            } else if (position) {
                const first = containers.length !== 0 && typeof containers[0].parent === 'string' ? containers[0].parent : 'viewport';
                item.why = `${axis(s.width, s.maxWidth)} × ${axis(s.height, s.maxHeight)} in ` + first;
            }
        }
        if (Object.keys(style).length !== 0) item.style = style;
    },
};

export function inspectionPrefix(text, n) {
    const c = characters(text);
    return c.length <= n ? text : c.slice(0, n).join('');
}
