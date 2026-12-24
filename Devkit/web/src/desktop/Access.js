import { CGRect } from '../core/geometry.js';
import { K } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { LoomAccessibilityReader, LoomAccessibilityRole } from '../core/AccessibilityReader.js';
import { ChartAccessibility } from '../core/ChartAccessibility.js';
import { LoomSegmentOption } from '../core/SegmentOptions.js';
import { LoomSegmentSelection } from '../core/SegmentSelection.js';
import { LoomSpokenContent } from '../core/SpokenContent.js';
import { LoomSpokenHeadings } from '../core/SpokenHeadings.js';
import { LoomStepOption } from '../core/StepSliderGeometry.js';
import { characters } from '../core/swift.js';
import { Field } from './Field.js';
import { H, u32, f32, boolResult } from './host.js';
import { SwipeOption } from './RowSwipes.js';
import { Screen } from './Screen.js';

const elementIds = new WeakMap();
let nextElementId = 1;
function elementId(e) {
    let id = elementIds.get(e);
    if (id === undefined) {
        id = nextElementId++;
        elementIds.set(e, id);
    }
    return id;
}

const NSNotFound = Number.MAX_SAFE_INTEGER;

class Role {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    toString() { return this.name; }

    static fromRaw(n) { return Role.allCases[n] ?? null; }

    static init$_(x) {
        if (x instanceof LoomAccessibilityRole) {
            switch (x) {
                case LoomAccessibilityRole.button: return Role.button;
                case LoomAccessibilityRole.checkBox: return Role.checkBox;
                case LoomAccessibilityRole.radioButton: return Role.radioButton;
                case LoomAccessibilityRole.staticText: return Role.text;
                case LoomAccessibilityRole.link: return Role.link;
                case LoomAccessibilityRole.image: return Role.image;
                case LoomAccessibilityRole.slider: return Role.slider;
                case LoomAccessibilityRole.levelIndicator: return Role.meter;
                case LoomAccessibilityRole.progressIndicator: return Role.progress;
                case LoomAccessibilityRole.group: return Role.group;
                case LoomAccessibilityRole.row: return Role.row;
                case LoomAccessibilityRole.menuItem: return Role.menuItem;
                case LoomAccessibilityRole.tabGroup: return Role.tabGroup;
                case LoomAccessibilityRole.textField: return Role.field;
                case LoomAccessibilityRole.radioGroup: return Role.radioGroup;
            }
            return Role.group;
        }
        switch (x) {
            case LoomSpokenContent.State.checkBox: return Role.checkBox;
            case LoomSpokenContent.State.radioButton: return Role.radioButton;
            case LoomSpokenContent.State.toggle: return Role.toggle;
        }
        return Role.group;
    }

    static init$named(name) {
        const state = LoomSpokenContent.State.init$role(name);
        if (state != null) return Role.init$_(state);
        const role = LoomAccessibilityRole.init$named(name);
        return role != null ? Role.init$_(role) : null;
    }

    get holdsState() { return this === Role.checkBox || this === Role.radioButton || this === Role.toggle; }
}
Role.allCases = Object.freeze(['group', 'button', 'checkBox', 'radioButton', 'text', 'link', 'image', 'slider', 'progress', 'meter', 'field', 'area',
    'search', 'secret', 'radioGroup', 'row', 'menuItem', 'tabGroup', 'tab', 'toggle'].map((name, i) => (Role[name] = new Role(name, i))));

class Action {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    toString() { return this.name; }
    static fromRaw(n) { return Action.allCases[n] ?? null; }
}
Action.allCases = Object.freeze(['press', 'menu', 'increment', 'decrement', 'focus', 'edit', 'reveal', 'named'].map((name, i) => (Action[name] = new Action(name, i))));

const Allowed = Object.freeze({ press: 1 << 5, menu: 1 << 6, adjust: 1 << 7, focus: 1 << 9, edit: 1 << 11, reveal: 1 << 12 });

class Node {
    constructor(element, screen, part = 0, role, frame = CGRect.zero, label = '', value = '', help = '', enabled = true, focused = false,
        on = null, selected = null, range = null, allowed = 0, names = [], link = null, panel = null, act = null) {
        this.element = element;
        this.screen = screen;
        this.part = part;
        this.role = role;
        this.frame = frame;
        this.label = label;
        this.value = value;
        this.help = help;
        this.enabled = enabled;
        this.focused = focused;
        this.on = on;
        this.selected = selected;
        this.range = range;
        this.allowed = allowed;
        this.names = names;
        this.link = link;
        this.panel = panel;
        this.act = act;
    }

    clone() {
        return new Node(this.element, this.screen, this.part, this.role, this.frame, this.label, this.value, this.help, this.enabled, this.focused,
            this.on, this.selected, this.range, this.allowed, this.names.slice(), this.link, this.panel, this.act);
    }

    get id() { return elementId(this.panel ?? this.element); }

    waiting(loading) {
        const node = this.clone();
        if (this.on === null && this.range === null && this.element.isInteractive && !Field.takes(this.element) && !this.value.endsWith(loading)) {
            node.value += this.value.length === 0 ? loading : ', ' + loading;
        }
        node.enabled = false;
        node.allowed = 0;
        node.names = [];
        return node;
    }

    send() {
        let flags = this.allowed;
        if (!this.enabled) flags |= 1;
        if (this.on !== null) flags |= this.on ? 6 : 2;
        if (this.selected !== null) flags |= this.selected ? 24 : 8;
        if (this.range !== null) flags |= 1 << 8;
        if (this.focused) flags |= 1 << 10;
        const f = this.frame;
        H.loom_access_node(this.id, u32(this.part), {
            x: f32(f.minX), y: f32(f.minY), w: f32(f.width), h: f32(f.height), role: u32(this.role.rawValue), flags: u32(flags),
            value: this.range?.value ?? 0, low: this.range?.low ?? 0, high: this.range?.high ?? 0,
        }, Node.clean(this.label), Node.clean(this.value), Node.clean(this.help));
        for (const name of this.names) H.loom_access_action(Node.clean(name));
    }

    static clean(text) { return text.includes('\0') ? text.replaceAll('\0', '') : text; }
}

class Parsed {
    constructor() {
        this.element = null;
        this.text = null;
    }
}

export class Access {
    static Role = Role;
    static Action = Action;
    static Allowed = Allowed;
    static Node = Node;

    constructor(screen, type, field, timeEntry, texts, strings, place, embedded) {
        this.screen = screen;
        this.type = type;
        this.field = field;
        this.timeEntry = timeEntry;
        this.texts = texts;
        this.strings = strings;
        this.place = place;
        this.embedded = embedded;
        this.parsed = new Parsed();
    }

    nodes(root) {
        const found = [];
        this.visit(root, found);
        this.prefix(found);
        return found;
    }

    visit(e, found) {
        const s = e.style;
        if (s.hidden || s.accessibilityRole === 'none' || s.accessibilityRole === 'sensitive') return;
        const start = found.length;
        try {
            const inner = this.embedded(e);
            if (inner != null) {
                found.push(...inner.accessNodes());
                return;
            }
            if (e.kind === NodeKind.segments) {
                found.push(...this.segments(e));
                return;
            }
            if (e.kind === NodeKind.timePicker) {
                found.push(...this.timeFields(e));
                return;
            }
            if (e.kind === NodeKind.tokenField) found.push(...this.tokens(e));
            const role = this.shownRole(e);
            if (role !== null) {
                const node = this.describe(e, role);
                const text = this.styledText(e);
                node.frame = e.kind === NodeKind.tokenField ? this.shown(this.type.tokens$_(e).input, e) : this.place(e).bounds(new CGRect(0, 0, e.frame.size.width, e.frame.size.height));
                node.selected = s.accessibilitySelected ?? null;
                node.focused = this.field?.element === e;
                node.allowed |= this.allowed(e);
                node.names = [...this.screen.rowMoves(e).map(m => m.name), ...Access.names(e).map(n => n.name), ...Access.swipes(e).map(o => o.title), ...this.screen.chartSteps(e).map(c => c.name)];
                node.link = e.singleLink(() => text);
                if (node.link !== null && !s.disabled) node.allowed |= Allowed.press;
                found.push(node);
                if (node.link === null && text != null && text.links.length !== 0) found.push(...this.links(e));
                if (!Access.exposesChildren(e)) return;
            }
            if (e.isPager) {
                const pages = e.layoutChildren;
                if (pages.length !== 0) this.visit(pages[e.selectedPage], found);
                return;
            }
            for (const c of e.children) if (e.hostsChosenAlternative(c)) this.visit(c, found);
        } finally {
            if (s.busy) {
                const loading = this.strings.get('VoiceOver.Common.Loading') ?? 'Loading';
                for (let i = start; i < found.length; i++) found[i] = found[i].waiting(loading);
            }
        }
    }

    static exposesChildren(e) {
        const name = e.style.accessibilityRole;
        return LoomAccessibilityRole.exposesChildren(name) || LoomAccessibilityRole.init$named(name) === LoomAccessibilityRole.tabGroup;
    }

    static names(e) {
        if (e.style.onAccessibilityAction == null || e.style.disabled) return [];
        const names = e.style.accessibilityActions;
        const out = [];
        (names.length === 0 ? [e.style.accessibilityAction] : names).forEach((name, index) => { if (name.length !== 0) out.push({ index, name }); });
        return out;
    }

    static swipes(e) {
        const row = e.style.disabled ? null : Access.swipeRow(e);
        if (row === null) return [];
        const named = Access.names(e).map(n => n.name);
        return SwipeOption.all(row).filter(o => o.title.length !== 0 && !named.includes(o.title));
    }

    static swipeRow(e) {
        for (let at = e; at != null; at = at.parent) if (at.style.onReveal != null) return at;
        return null;
    }

    allowed(e) {
        const s = e.style;
        let allowed = Allowed.reveal;
        if (Screen.opensMenu(e)) allowed |= Allowed.menu;
        if (Field.takes(e)) return s.disabled ? allowed : allowed | (Field.secret(e) ? Allowed.focus : Allowed.focus | Allowed.edit);
        const charts = e.kind === NodeKind.chart || e.kind === NodeKind.chartPreview || e.kind === NodeKind.chartLegend;
        if (s.onAccessibilityPress != null ? !s.disabled : Screen.interactive(e) && e.kind !== NodeKind.slider && (!charts || s.onTap != null)) allowed |= Allowed.press;
        const slides = (e.kind === NodeKind.slider || e.kind === NodeKind.stepSlider) && e.isInteractive;
        if (!s.disabled && (slides || s.onAccessibilityAdjust != null)) allowed |= Allowed.adjust;
        if (!s.disabled && slides) allowed |= Allowed.edit;
        return allowed;
    }

    shownRole(e) {
        const s = e.style;
        const named = Role.init$named(s.accessibilityRole);
        if (named !== null) return named;
        switch (e.kind) {
            case NodeKind.text: {
                const role = this.role$of(e);
                if (role == null || !(role === LoomAccessibilityRole.button || role === LoomAccessibilityRole.slider || this.text(e).length !== 0)) return null;
                return role === LoomAccessibilityRole.group ? Role.text : Role.init$_(role);
            }
            case NodeKind.toggle: return Role.toggle;
            case NodeKind.image:
                if (s.checkmark.length === 0 && s.onTap != null) return Role.button;
                break;
            case NodeKind.textField: return Field.secret(e) ? Role.secret : Field.multiline(e) ? Role.area : Role.field;
            case NodeKind.searchField: return Role.search;
            case NodeKind.tokenField: case NodeKind.codeField: return Field.secret(e) ? Role.secret : Role.field;
            case NodeKind.keyEntry: return Role.field;
        }
        const role = this.role$of(e);
        return role == null ? null : Role.init$_(role);
    }

    static explicit(e) { return e.style.accessibilityValue.k === K.null ? '' : e.style.accessibilityValue.text; }

    describe(e, role) {
        const s = e.style;
        const node = new Node(e, this.screen, undefined, role, undefined, s.accessibilityLabel, Access.explicit(e), s.accessibilityHelp, !s.disabled);
        switch (e.kind) {
            case NodeKind.text:
                if (s.accessibilityRole === 'staticTextValue') {
                    if (node.value.length === 0) node.value = this.text(e);
                } else if (node.label.length === 0) {
                    node.label = this.text(e);
                }
                if (role.holdsState && s.accessibilityValue.k !== K.null) {
                    node.on = s.accessibilityValue.isTruthy;
                    node.value = '';
                }
                break;
            case NodeKind.toggle:
                if (node.label.length === 0) node.label = e.children.length !== 0 ? this.text(e.children[0]) : '';
                node.on = this.screen.painter.toggleChoice(e) ?? (s.value !== 0);
                break;
            case NodeKind.slider: case NodeKind.progress: {
                const low = e.kind === NodeKind.slider ? s.minValue : 0, high = e.kind === NodeKind.slider ? s.maxValue : 1;
                node.range = { value: s.value, low, high };
                break;
            }
            case NodeKind.stepSlider: {
                const options = LoomStepOption.read(s.steps), index = this.screen.shownStep(e);
                node.range = { value: index, low: 0, high: Math.max(0, s.stepCount - 1) };
                if (node.label.length === 0) node.label = [options[0], options[options.length - 1]].filter(o => o != null).map(o => o.label).join(' \u2013 ');
                if (node.value.length === 0 && index >= 0 && index < options.length) node.value = options[index].label;
                break;
            }
            case NodeKind.textField: case NodeKind.searchField: case NodeKind.tokenField: case NodeKind.codeField:
                if (node.label.length === 0) node.label = s.placeholder;
                if (!Field.secret(e)) node.value = this.field?.element === e ? (this.field?.edit.text ?? '') : this.texts.text(e);
                break;
            case NodeKind.keyEntry:
                if (node.value.length !== 0) node.help = node.value;
                node.value = s.text;
                break;
            case NodeKind.chart: case NodeKind.chartPreview: case NodeKind.chartLegend: {
                const chart = ChartAccessibility.init$_(e);
                if (node.label.length === 0) node.label = chart.label;
                if (node.value.length === 0) node.value = chart.value;
                break;
            }
            case NodeKind.image:
                if (s.checkmark.length !== 0) {
                    node.on = s.value !== 0;
                    break;
                }
                this.gather(e, node);
                break;
            default:
                this.gather(e, node);
        }
        if (node.role === Role.text && node.value.length !== 0) {
            node.label = node.label.length === 0 || node.label === node.value ? node.value : `${node.label}, ${node.value}`;
            node.value = '';
        }
        return node;
    }

    gather(e, node) {
        const content = Access.exposesChildren(e) ? new LoomSpokenContent()
            : LoomSpokenContent.init$of$readsSensitive$text(e, () => false, x => this.text(x));
        const state = content.state;
        if (Role.init$named(e.style.accessibilityRole) === null && state != null) node.role = Role.init$_(state.kind);
        const named = content.named(node.label);
        node.label = named.label;
        const details = named.details.slice();
        while (details.length !== 0 && characters(details[details.length - 1]).every(c => LoomSpokenContent.isChevron(c))) details.pop();
        const rest = LoomSpokenContent.trimmed(details.join(', '));
        if (node.role.holdsState) {
            node.on = content.isOn(e.style.accessibilityValue);
            node.value = e.style.accessibilityValue.asString ?? rest;
        } else if (node.value.length === 0) {
            node.value = rest;
        }
        node.label = LoomSpokenContent.trimmed(node.label);
        if (node.help.length === 0) node.help = content.help;
    }

    segments(e) {
        const s = e.style, pose = this.place(e), frames = this.screen.segmentFrames(e), menu = s.onMenu == null ? 0 : Allowed.menu;
        const options = LoomSegmentOption.read(s.steps), picked = LoomSegmentSelection.exactIndex(s.value, options.length);
        const count = Math.min(options.length, frames.length), out = [];
        for (let index = 0; index < count; index++) {
            out.push(new Node(e, this.screen, index, Role.radioButton, pose.bounds(frames[index]), options[index].title, undefined, s.accessibilityHelp, !s.disabled,
                undefined, index === picked, undefined, undefined, s.disabled ? Allowed.reveal : Allowed.press | menu | Allowed.reveal));
        }
        if (s.accessibilityLabel.length === 0) return out;
        return [new Node(e, this.screen, options.length, Role.radioGroup, pose.bounds(new CGRect(0, 0, e.frame.size.width, e.frame.size.height)), s.accessibilityLabel,
            picked !== null && picked !== undefined ? options[picked].title : '', s.accessibilityHelp, !s.disabled, undefined, undefined, undefined, undefined, Allowed.reveal), ...out];
    }

    links(e) {
        const pose = this.place(e);
        return this.type.links(e).map((link, index) => new Node(e, this.screen, index + 1, Role.link, pose.bounds(link.frame), link.text, undefined, undefined,
            !e.style.disabled, undefined, undefined, undefined, undefined, e.style.disabled ? Allowed.reveal : Allowed.press | Allowed.reveal, undefined, link.target));
    }

    prefix(nodes) {
        const plain = [Role.text, Role.link, Role.group];
        const controls = [];
        nodes.forEach((n, i) => { if (!plain.includes(n.role) && n.part === 0) controls.push(i); });
        const headings = LoomSpokenHeadings.find(controls, i => nodes[i].role === Role.text, i => nodes[i].label, i => nodes[i].label);
        for (const { control, heading } of headings) nodes[control].label = `${heading}, ${nodes[control].label}`;
    }

    get hasAdjustables() { return true; }
    get readsSensitive() { return false; }
    pressAction(e) { return e.style.onAccessibilityPress ?? e.style.onTap ?? null; }
    isReadable(e) { return this.embedded(e) != null || this.shownRole(e) !== null; }
    offersTextActions(e) { return false; }
    secretText(e) { return null; }

    styledText(e) {
        if (!(e.kind === NodeKind.text && (e.style.markdown.length !== 0 || !e.style.spans.isNull))) return null;
        if (this.parsed.element !== e) {
            const rich = e.textRuns;
            const runs = rich.rich.runs;
            const links = rich.rich.links;
            const headers = [];
            for (const run of runs) {
                if (!run.opensHeader) continue;
                const link = run.quote?.link ?? null;
                if (link !== null) headers.push({ range: { location: NSNotFound, length: 0 }, target: link });
            }
            this.parsed.element = e;
            this.parsed.text = { string: rich.string, links: [...links, ...headers] };
        }
        return this.parsed.text;
    }
}

export function install() {
    for (const key of Reflect.ownKeys(LoomAccessibilityReader.prototype)) {
        if (key === 'constructor' || Object.prototype.hasOwnProperty.call(Access.prototype, key)) continue;
        Object.defineProperty(Access.prototype, key, Object.getOwnPropertyDescriptor(LoomAccessibilityReader.prototype, key));
    }

    Object.assign(Screen.prototype, {
        describe() {
            if (!boolResult(H.loom_access_active())) return;
            const nodes = this.accessNodes();
            const described = new Map();
            for (const node of nodes) {
                const key = `${node.id}:${node.part}`;
                if (!described.has(key)) described.set(key, node);
            }
            this.described = described;
            for (const node of nodes) node.send();
        },

        perform$_$part$action$value$text(id, part, action, value, text) {
            const kind = Action.fromRaw(action), node = this.described.get(`${id}:${part >>> 0}`) ?? null, owner = node?.screen ?? null;
            if (kind === null || node === null || owner === null) return;
            if (node.panel === null && (kind === Action.focus || kind === Action.edit || (kind === Action.press && Field.takes(node.element)))) {
                if (!owner.hasKeyboard()) return;
                this.release$except(owner);
            }
            owner.perform$_$_$value$text(node, kind, value, text);
        },
    });
}
