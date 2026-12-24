import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { K, Value } from '../core/Value.js';
import { Align, ColorRef, FontSpec } from '../core/Style.js';
import { LoomFunction } from '../core/Library.js';
import { ModalContainerLayout } from '../core/ModalContainerLayout.js';
import { Access } from './Access.js';
import { Radii } from './Canvas.js';
import { H } from './host.js';
import { HostMenu } from './HostMenu.js';
import { Screen } from './Screen.js';
import { Ink } from './Theme.js';
import { Span, Typesetter } from './Typesetter.js';

export const HostPanel = Object.freeze({ protocol: 'HostPanel' });

class Wording {
    constructor(title, text, ok, cancel, destructive) {
        this.title = title;
        this.text = text;
        this.ok = ok;
        this.cancel = cancel;
        this.destructive = destructive;
    }

    static init$_$appName(args, appName) {
        if (!(args.length > 1)) return null;
        const word = (index, usual) => (args.length > index && args[index].text.length !== 0 ? args[index].text : usual);
        return new Wording(args[0].k === K.null ? appName : args[0].text, args[1].text, word(2, 'OK'), word(4, 'Cancel'), args.length > 3 && args[3].isTruthy);
    }
}

class Button {
    constructor(confirms, title, frame) {
        this.confirms = confirms;
        this.title = title;
        this.frame = frame;
    }
}

export class ConfirmDialog {
    static Wording = Wording;
    static Button = Button;

    static width = 280.0;
    static margin = 16.0;
    static inset = 20.0;
    static gap = 8.0;
    static row = 32.0;
    static corner = 12.0;

    constructor(wording, opener, size, type, done) {
        this.layout = new ModalContainerLayout(CGRect.zero, false, 0);
        this.texts = [];
        this.buttons = [];
        this.size = CGSize.zero;
        this.hovered = null;
        this.pressed = null;
        [this.wording, this.opener, this.typesetter, this.rightToLeft, this.done] = [wording, opener, type, opener.rightToLeft, done];
        this.fit(size);
    }

    get staysInBackground() { return true; }
    get frame() { return this.layout.container; }

    fit(size) {
        this.size = size;
        const type = this.typesetter, wording = this.wording, inset = ConfirmDialog.inset, gap = ConfirmDialog.gap, row = ConfirmDialog.row;
        const palette = type.palette, width = Math.max(inset * 3, Math.min(ConfirmDialog.width, size.width - ConfirmDialog.margin * 2)), inner = width - inset * 2;
        const block = (text, font, ink, width, lines) => type.block$_(new Typesetter.Key([new Span(text, palette.face(font), undefined, ink)], undefined, width, lines));
        const token = (name, fallback) => palette.ink$_$_(ColorRef.token(name), fallback);
        const strong = new FontSpec(null, null, 'semibold'), label = wording.destructive ? new Ink(1, 1, 1) : token('filledButtonText', 'accentText');
        const ok = block(wording.ok, strong, label, inner - gap * 2, 1);
        const cancel = block(wording.cancel, strong, token('text', 'text'), inner - gap * 2, 1);
        const half = (inner - gap) / 2, stacked = Math.max(ok.size.width, cancel.size.width) > half - gap * 2;
        const footer = stacked ? row * 2 + gap : row;
        this.texts = wording.title.length === 0 ? [] : [block(wording.title, new FontSpec(null, 15, 'semibold'), token('text', 'text'), inner, 2)];
        const room = size.height - ConfirmDialog.margin * 2 - inset * 3 - footer - (this.texts.length === 0 ? 0 : this.texts[0].size.height) - gap;
        if (wording.text.length !== 0) {
            const text = lines => block(wording.text, new FontSpec(), token('text', 'text'), inner, lines);
            const whole = text(0);
            this.texts.push(whole.size.height > room && whole.lines > 1 ? text(Math.max(1, Math.trunc(room / whole.height))) : whole);
        }
        const heights = this.texts.map(t => t.size.height), body = heights.reduce((a, b) => a + b, 0) + gap * Math.max(0, this.texts.length - 1);
        const height = Math.min(inset * 2 + body + (this.texts.length === 0 ? 0 : inset) + footer, Math.max(inset * 2 + footer, size.height - ConfirmDialog.margin * 2));
        this.layout = new ModalContainerLayout(ModalContainerLayout.centered(new CGSize(width, height), size), false, footer + inset);
        const frame = this.frame;
        const left = frame.minX + inset, top = frame.minY + this.layout.footer.minY;
        if (stacked) {
            this.buttons = [new Button(true, ok, new CGRect(left, top, inner, row)), new Button(false, cancel, new CGRect(left, top + row + gap, inner, row))];
        } else {
            const first = new CGRect(left, top, half, row), last = first.offsetBy(half + gap, 0);
            this.buttons = [new Button(true, ok, this.rightToLeft ? first : last), new Button(false, cancel, this.rightToLeft ? last : first)];
        }
    }

    button(p) { return this.buttons.find(b => b.frame.contains(p))?.confirms ?? null; }

    move(p) { this.hovered = this.button(p); }

    press$_(x) { return x instanceof CGPoint ? this.pressPoint(x) : this.pressKey(x); }
    press(x) { return this.press$_(x); }

    pressPoint(p) {
        this.pressed = this.button(p);
        return true;
    }

    release(p) {
        const choice = this.pressed;
        if (choice === null) return;
        this.pressed = null;
        if (this.button(p) === choice) this.finish(Value.bool(choice));
    }

    scroll(p, dy) {}

    type(text) {}

    pressKey(press) {
        switch (press.key) {
            case 'return':
                if (!press.isRepeat) this.finish(Value.bool(true));
                break;
            case 'escape': this.finish(null); break;
            default: break;
        }
    }

    finish(value) {
        const done = this.done;
        this.done = null;
        done?.(value?.isTruthy === true);
    }

    paint(painter, root, canvas) {
        const palette = this.typesetter.palette, text = palette.ink$_$_(ColorRef.token('text'), 'text'), radii = Radii.init$_(ConfirmDialog.corner);
        const frame = this.frame, inset = ConfirmDialog.inset;
        canvas.fill$_$_(new CGRect(0, 0, this.size.width, this.size.height), new Ink(0, 0, 0, palette.isDark ? 0.45 : 0.25));
        canvas.shadow$_$radius$dx$dy$blur$_(frame, radii.tl, 0, 3, 14, new Ink(0, 0, 0, 0.24));
        canvas.fill$_$_$_$gradient$border$borderInk$dash(frame, radii, palette.ink$_$_(ColorRef.token('card'), 'card').opaque(1), undefined, 0.5, palette.ink$_$_(ColorRef.token('separator'), 'separator'));
        const fill = this.wording.destructive ? palette.ink$_$_(ColorRef.token('red'), 'red') : palette.ink$_$_(ColorRef.token('filledButton'), 'accent');
        canvas.clipping(new CGRect(frame.minX, frame.minY, frame.width, this.layout.footer.minY), new Radii(), canvas => {
            let y = frame.minY + inset;
            for (const block of this.texts) {
                canvas.text(block, frame.minX + inset, y, frame.width - inset * 2, Align.center);
                y += block.size.height + ConfirmDialog.gap;
            }
        });
        for (const button of this.buttons) {
            const isPressed = this.pressed === button.confirms && this.hovered === button.confirms, lit = isPressed ? 0.2 : this.hovered === button.confirms ? 0.1 : 0;
            canvas.fill$_$_$_$gradient$border$borderInk$dash(button.frame, Radii.init$_(8), button.confirms ? fill.mixed(new Ink(0, 0, 0), lit) : text.faded(0.08 + lit / 2));
            canvas.text(button.title, button.frame.minX, button.frame.midY - button.title.height / 2, button.frame.width, Align.center);
        }
    }

    accessNodes(screen) {
        const Node = Access.Node, Role = Access.Role;
        const words = [this.wording.title, this.wording.text].filter(w => w.length !== 0).join(', ');
        const question = new Node(screen.runtime.root, screen, undefined, Role.text, this.frame, words, undefined, undefined, undefined, undefined,
            undefined, undefined, undefined, undefined, undefined, undefined, this);
        return [question, ...this.buttons.map(button => new Node(screen.runtime.root, screen, button.confirms ? 1 : 2, Role.button, button.frame,
            button.confirms ? this.wording.ok : this.wording.cancel, undefined, undefined, undefined, button.confirms, undefined, undefined, undefined,
            Access.Allowed.press, undefined, undefined, this, action => { if (action === Access.Action.press) this.finish(Value.bool(button.confirms)); }))];
    }
}

export function install() {
    Object.defineProperty(HostMenu.prototype, 'staysInBackground', { configurable: true, get() { return false; } });
    Object.assign(HostMenu.prototype, {
        fit(size) { this.finish(null); },
        paint(painter, root, canvas) { painter.paint$_$over$on(this, root, canvas); },
    });

    Object.defineProperty(Screen.prototype, 'confirmation', {
        configurable: true,
        get() { const panel = this.painter.hostMenu; return panel instanceof ConfirmDialog ? panel : null; },
    });
    Object.assign(Screen.prototype, {
        confirm(args, answered) {
            const top = this.top;
            const wording = Wording.init$_$appName(args, top.title);
            if (wording === null) return false;
            const dialog = new ConfirmDialog(wording, this, top.viewport, top.type, confirmed => {
                top.painter.hostMenu = null;
                H.loom_host_redraw();
                answered(confirmed);
            });
            top.present(dialog);
            return true;
        },

        present(panel) {
            this.makeWay();
            this.painter.hostMenu = panel;
            H.loom_host_redraw();
        },

        makeWay() {
            this.painter.hostMenu?.finish(null);
            this.settlePress();
            this.hideTooltips();
            this.closeEditMenus();
        },
    });

    Screen.implementConfirm = function (registry) {
        const Kind = LoomFunction.Kind;
        if (registry.function$_$kind('ui.confirm', Kind.action) !== null) {
            registry.implementAction('ui.confirm', (args, call) => {
                const event = args.length > 0 ? args[0].asString : null;
                if (event === null) return;
                if (call.origin instanceof Screen) call.origin.confirm(args.slice(1), confirmed => { if (confirmed) call.send(event, []); });
            });
        }
        if (registry.function$_$kind('ui.confirm', Kind.async) !== null) {
            registry.implementAsync('ui.confirm', (args, call) => {
                call.waiveTimeout();
                const screen = call.origin instanceof Screen ? call.origin : null;
                if (screen === null || !screen.confirm(args, confirmed => call.reply(Value.bool(confirmed)))) return call.reply(Value.bool(false));
            });
        }
    };
}
