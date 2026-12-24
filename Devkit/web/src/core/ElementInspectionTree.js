import { NodeKind } from './Document.js';
import { LoomRuntime } from './Runtime.js';
import { ElementInspectionHost, inspectionJSONText, inspectionJSONSize, inspectionPrefix } from './ElementInspection.js';

export class ElementInspectionQuery {
    constructor(limit, details = false, element = null, question = null, tokens = 8000, analysis = false) {
        this.limit = limit;
        this.details = details;
        this.element = element;
        this.question = question;
        this.tokens = tokens;
        this.analysis = analysis;
    }

    static get everything() { return EVERYTHING; }

    get budget() { return this.analysis ? 8 << 20 : Math.min(64000, Math.max(256, this.tokens)) * 3; }

    clone() { return new ElementInspectionQuery(this.limit, this.details, this.element, this.question, this.tokens, this.analysis); }
}

const EVERYTHING = new ElementInspectionQuery(5001, true, null, null, 64000, true);

export class ElementInspectionLimits {
    static coordinate(value) {
        return Number.isFinite(value) ? Math.trunc(Math.max(-1_000_000, Math.min(1_000_000, value))) : 0;
    }

    static isSecure(element) {
        const s = element.style;
        return s.secure || s.secretField.length !== 0 || s.secretText.length !== 0;
    }

    static markTruncated(rows, limit) {
        if (!(rows.length === limit && limit > 1)) return;
        rows.pop();
        rows[limit - 2].more = true;
    }
}

export class ElementInspectionWalk {
    constructor(host, query, redactor, remaining, rows = [], found = false) {
        this.host = host;
        this.query = query;
        this.redactor = redactor;
        this.rows = rows;
        this.remaining = remaining;
        this.found = found;
    }

    get isFull() { return this.rows.length >= this.query.limit || this.remaining <= 0; }

    visit(e, depth, path, inside) {
        if (!(!this.isFull && (this.query.details || !e.style.hidden))) return;
        const selected = inside || (!this.found && (this.query.element === e.style.id || this.query.element === path));
        if (selected) this.found = true;
        const shown = selected && !e.kind.isTransparent;
        if (shown) {
            if (!(this.add(e, depth, path) && this.query.question === null)) return;
        }
        const children = e.children;
        for (let index = 0; index < children.length; index++) {
            const child = children[index];
            if (!e.hostsChosenAlternative(child)) continue;
            if ((this.found && !selected) || this.isFull) break;
            this.visit(child, shown ? depth + 1 : depth, this.query.details ? path + `.${index}` : '', selected);
        }
    }

    add(e, depth, path) {
        const frame = this.host.drawnFrameInRoot(e);
        const item = this.summary(e, depth, frame);
        if (this.query.details) {
            this.host.inspect(e, frame, path, this.query.question, item);
            if (typeof item.text === 'string') item.text = inspectionPrefix(item.text, 256);
            const data = inspectionJSONText(item);
            if (data === null) return false;
            this.remaining -= inspectionJSONSize(data) + 1;
            if (this.remaining < 0) {
                if (this.rows.length !== 0) this.rows[this.rows.length - 1].more = true;
                return false;
            }
        }
        this.rows.push(item);
        return true;
    }

    summary(e, depth, frame) {
        const place = [frame.minX, frame.minY, frame.width, frame.height].map(ElementInspectionLimits.coordinate);
        const item = { kind: e.kind.name, depth, frame: place };
        if (ElementInspectionLimits.isSecure(e)) {
            item.secure = true;
            if (e.style.text.length !== 0) item.text = LoomRuntime.redacted;
        } else {
            if (e.style.text.length !== 0) item.text = this.redactor.text(e.style.text);
            if (e.style.binding != null || e.kind === NodeKind.toggle) item.value = e.style.value;
        }
        if (e.style.id.length !== 0) item.id = e.style.id;
        if (this.host.isInteractive(e)) item.tappable = true;
        return item;
    }
}

const ElementInspectionTreeMethods = {
    inspectionTree(query) {
        const walk = new ElementInspectionWalk(this, query, this.runtime.redactor(), query.budget);
        walk.visit(this.runtime.root, 0, '@0', query.element === null);
        return walk.rows;
    },

    inspectionOfEverything() {
        const rows = this.inspectionTree(ElementInspectionQuery.everything);
        ElementInspectionLimits.markTruncated(rows, ElementInspectionQuery.everything.limit);
        return rows;
    },
};

export function install() {
    Object.assign(ElementInspectionHost, ElementInspectionTreeMethods);
}
