import { CGPoint, CGRect } from '../core/geometry.js';
import { Align, ColorRef, FontSpec } from '../core/Style.js';
import { LoomMenuEntry } from '../core/MenuNavigation.js';
import { LoomMenuKeyboard, LoomMenuKeyPress } from '../core/MenuKeyboard.js';
import { LoomMenuBubble } from '../core/MenuMotion.js';
import { Access } from './Access.js';
import { Affine } from './Affine.js';
import { HostMenu } from './HostMenu.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { PressFades } from './PressFades.js';
import { Ink } from './Theme.js';

class Command {
    constructor(name) { this.name = name; Object.freeze(this); }
    toString() { return this.name; }

    get title() {
        switch (this) {
            case Command.undo: return 'Undo';
            case Command.redo: return 'Redo';
            case Command.cut: return 'Cut';
            case Command.copy: return 'Copy';
            case Command.paste: return 'Paste';
            case Command.delete: return 'Delete';
            case Command.selectAll: return 'Select All';
            case Command.copyLink: return 'Copy Link';
        }
        return '';
    }

    get opensGroup() { return this === Command.cut || this === Command.selectAll; }

    static undo = new Command('undo');
    static redo = new Command('redo');
    static cut = new Command('cut');
    static copy = new Command('copy');
    static paste = new Command('paste');
    static delete = new Command('delete');
    static selectAll = new Command('selectAll');
    static copyLink = new Command('copyLink');

    static editing = Object.freeze([Command.undo, Command.redo, Command.cut, Command.copy, Command.paste, Command.delete, Command.selectAll]);
}

export class EditMenu {
    static Command = Command;

    static width = 160.0;
    static row = 26.0;
    static inset = 5.0;
    static gap = 9.0;
    static corner = 8.0;

    constructor(p, commands = Command.editing, enabled, size) {
        if (p === undefined) return;
        this.panel = new HostMenu.Panel();
        this.enabled = enabled;
        let y = EditMenu.inset;
        const places = commands.map(command => {
            if (command.opensGroup) y += EditMenu.gap;
            const at = y;
            y += EditMenu.row;
            return [command, at];
        });
        const height = y + EditMenu.inset;
        const fit = (at, length, limit) => Math.max(0, at + length <= limit ? at : at - length >= 0 ? at - length : limit - length);
        const origin = new CGPoint(fit(p.x, EditMenu.width, size.width), fit(p.y, height, size.height));
        this.frame = new CGRect(origin.x, origin.y, EditMenu.width, height);
        this.anchor = new CGPoint(Math.min(Math.max(p.x, this.frame.minX), this.frame.maxX), Math.min(Math.max(p.y, this.frame.minY), this.frame.maxY));
        this.rows = places.map(([command, at]) => ({ command, frame: new CGRect(origin.x + EditMenu.inset, origin.y + at, EditMenu.width - EditMenu.inset * 2, EditMenu.row) }));
        this.selected = null;
        this.pressedInside = false;
        this.opened = null;
        this.closed = null;
        this.keyboard = new LoomMenuKeyboard(true);
        this.copied = null;
    }

    static init$at$copying$link$in(p, text, link, size) {
        const command = link ? Command.copyLink : Command.copy;
        const menu = new EditMenu(p, [command], new Set([command]), size);
        menu.copied = text;
        return menu;
    }

    static init$at$commands$enabled$in(p, commands = Command.editing, enabled, size) { return new EditMenu(p, commands, enabled, size); }

    clone() {
        const m = new EditMenu();
        Object.assign(m, this);
        m.enabled = new Set(this.enabled);
        m.keyboard = this.keyboard.clone();
        return m;
    }

    command(p) { return this.rows.find(r => r.frame.contains(p) && this.enabled.has(r.command))?.command ?? null; }

    get entries() { return this.rows.map(r => new LoomMenuEntry(r.command.title, this.enabled.has(r.command))); }
    get selectedRow() {
        const index = this.rows.findIndex(r => r.command === this.selected);
        return index < 0 ? null : index;
    }

    press(key) {
        if (key === 'space') return LoomMenuKeyboard.Action.consume;
        const action = this.keyboard.press(LoomMenuKeyPress.init$key$modifiers$isRepeat(key), this.entries, this.selectedRow);
        if (action.$ === 'select') this.selected = action._0 == null ? null : this.rows[action._0].command;
        return action;
    }

    type(text, time) {
        const action = this.keyboard.type(text, time, this.entries, this.selectedRow);
        if (action.$ === 'search' && action._0 != null) this.selected = this.rows[action._0].command;
    }

    accessNodes(screen) {
        return this.rows.map((row, index) => new Access.Node(screen.runtime.root, screen, index, Access.Role.menuItem, screen.placement.bounds(row.frame), row.command.title,
            undefined, undefined, this.enabled.has(row.command), this.selected === row.command, undefined, undefined, undefined, Access.Allowed.press, undefined, undefined,
            this.panel, action => { if (action === Access.Action.press) screen.choose$_(row.command); }));
    }

    open(time) { this.opened = this.opened ?? time; }

    close(time) { this.closed = this.closed ?? time; }

    pose(time, still) {
        const opened = this.opened;
        if (opened === null || !(this.closed === null || !still)) return null;
        const bubble = still ? null : LoomMenuBubble.frame$at$fromScale$restingRadius$size(time - opened, undefined, EditMenu.corner, this.frame.size);
        const fade = this.closed !== null ? LoomMenuBubble.fadeOpacity(time - this.closed) : 1;
        if (fade == null) return null;
        return { scale: bubble?.scale ?? 1, opacity: (bubble?.opacity ?? 1) * fade, radius: bubble?.radius ?? EditMenu.corner, isMoving: bubble != null || this.closed !== null };
    }
}

export function install() {
    Object.assign(Painter.prototype, {
        editMenus(canvas) {
            this.closingMenu?.close(this.time);
            this.menu?.open(this.time);
            const still = this.reducesMotion || PressFades.areInstant;
            if (this.closingMenu != null && !this.paint$_$still$on(this.closingMenu, still, canvas)) this.closingMenu = null;
            if (this.menu != null) this.paint$_$still$on(this.menu, still, canvas);
        },

        paint$_$still$on(menu, still, canvasIn) {
            const pose = menu.pose(this.time, still);
            if (pose === null) return false;
            const canvas = canvasIn.clone();
            const x = menu.anchor.x, y = menu.anchor.y;
            canvas.t = Affine.translation(-x, -y).then(Affine.scale(pose.scale, pose.scale)).then(Affine.translation(x, y)).then(canvas.t);
            canvas.alpha *= pose.opacity;
            this.paint$_$radius$on(menu, pose.radius, canvas);
            if (pose.isMoving) this.again(1.0 / 60);
            return true;
        },

        paint$_$radius$on(menu, radius, canvas) {
            const palette = this.palette;
            const radii = Radii.init$_(radius), face = palette.face(new FontSpec());
            canvas.shadow$_$radius$dx$dy$blur$_(menu.frame, radius, 0, 4, 14, new Ink(0, 0, 0, 0.24));
            canvas.fill$_$_$_$gradient$border$borderInk$dash(menu.frame, radii, palette.ink$_$_(ColorRef.token('card'), 'card').opaque(1), undefined, 0.5, palette.ink$_$_(ColorRef.token('separator'), 'separator'));
            for (const { command, frame } of menu.rows) {
                if (command.opensGroup) {
                    canvas.fill$_$_(new CGRect(frame.minX + 5, frame.minY - EditMenu.gap / 2, frame.width - 10, 1), palette.ink$_$_(ColorRef.token('separator'), 'separator'));
                }
                const selected = menu.selected === command;
                if (selected) canvas.fill$_$_$_$gradient$border$borderInk$dash(frame, Radii.init$_(5), palette.ink$_$_(ColorRef.token('accent'), 'accent'));
                const ink = selected ? new Ink(1, 1, 1) : palette.ink$_$_(ColorRef.token('text'), 'text').faded(menu.enabled.has(command) ? 1 : 0.35);
                const title = this.type.line(command.title, face, ink);
                canvas.text(title, frame.minX + 10, frame.midY - title.size.height / 2, frame.width - 20, Align.start);
            }
        },
    });
}
