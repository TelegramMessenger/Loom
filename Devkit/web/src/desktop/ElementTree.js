import { CGRect } from '../core/geometry.js';
import { ElementInspectionHost } from '../core/ElementInspection.js';
import { doubleText, utf8 } from '../core/swift.js';
import { Screen } from './Screen.js';
import { Ink } from './Theme.js';
import { Span, Typesetter } from './Typesetter.js';

export class ScreenInspection {
    constructor(screen) {
        this.screen = screen;
        this.bounds = new CGRect(0, 0, screen.size.width, screen.size.height);
    }

    get runtime() { return this.screen.runtime; }
    get activeElement() { return this.screen.painter.field?.element ?? this.screen.focused ?? null; }
    get pressed() { return this.screen.painter.pressed; }
    get hovered() { return this.screen.painter.hovered; }

    drawnFrameInRoot(element) {
        return this.screen.window(element).bounds(new CGRect(0, 0, element.frame.size.width, element.frame.size.height));
    }

    isInteractive(element) { return Screen.interactive(element); }

    inspectionColor(ref) {
        const ink = this.screen.type.palette.ink$_(ref);
        return ink == null ? null : [ink.r, ink.g, ink.b, ink.a];
    }

    inspectionText(style, width) {
        const face = this.screen.type.palette.face(style.font), span = new Span(style.text, face, undefined, new Ink(0, 0, 0));
        const block = w => this.screen.type.block$_(new Typesetter.Key([span], undefined, w));
        return { font: `${face.family} ${doubleText(face.size)}`, fullWidth: block(Infinity).size.width, lines: width == null ? 0 : block(width).lines };
    }
}

function prettyJSON(x, indent) {
    if (x === null || x === undefined) return 'null';
    switch (typeof x) {
        case 'boolean': return x ? 'true' : 'false';
        case 'number': {
            if (!Number.isFinite(x)) throw new Error('Invalid number value (infinite or NaN) in JSON write');
            if (Number.isInteger(x)) return String(x);
            return doubleText(x);
        }
        case 'string': return quote(x);
    }
    const inner = indent + '  ';
    if (Array.isArray(x)) {
        if (x.length === 0) return '[]';
        return '[\n' + x.map(item => inner + prettyJSON(item, inner)).join(',\n') + '\n' + indent + ']';
    }
    const entries = (x instanceof Map ? [...x] : Object.entries(x)).sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
    if (entries.length === 0) return '{}';
    return '{\n' + entries.map(([key, value]) => inner + quote(key) + ' : ' + prettyJSON(value, inner)).join(',\n') + '\n' + indent + '}';
}

function quote(s) {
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
            default: out += c < 0x20 ? '\\u' + c.toString(16).padStart(4, '0') : ch;
        }
    }
    return out + '"';
}

export function install() {
    Object.assign(Screen.prototype, {
        elementTree() {
            Object.assign(ScreenInspection.prototype, ElementInspectionHost);
            const rows = new ScreenInspection(this).inspectionOfEverything();
            return utf8(prettyJSON(rows, ''));
        },
    });
}
