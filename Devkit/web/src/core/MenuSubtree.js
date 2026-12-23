import { CGSize } from './geometry.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function force(x) { return typeof x === 'function' ? x() : x; }

export class LoomMenuSizing {
    constructor(natural, minWidth, maxHeight, screenHeight, entries) {
        let limit = smin(maxHeight, screenHeight - 200);
        for (const entry of entries) {
            const cap = entry.menuHeightLimit;
            if (cap === null || cap === undefined || !(cap > 0)) continue;
            limit = smin(limit, cap);
        }
        this.scrolls = natural.height > limit;
        this.size = new CGSize(smax(minWidth, natural.width), smin(natural.height, limit));
    }
}

class SubmenuFocus {
    constructor(name) { this.name = name; Object.freeze(this); }
    toString() { return this.name; }
    static pointer = new SubmenuFocus('pointer');
    static keyboard = new SubmenuFocus('keyboard');
}

const Activation = Object.freeze({
    ignore: Object.freeze({ $: 'ignore' }),
    pick: Object.freeze({ $: 'pick' }),
    submenu: focus => ({ $: 'submenu', _0: focus }),
    equals: (a, b) => a.$ === b.$ && a._0 === b._0,
});

class SubmenuLoad {
    constructor(row, entry, keyboardRevision) {
        this.row = row;
        this.title = entry.title;
        this.source = entry.source;
        this.keyboardRevision = keyboardRevision;
    }

    accept(submenu, entries, loading) {
        if (loading.value !== this) return false;
        loading.value = null;
        return submenu.length > 0 && this.row >= 0 && this.row < entries.length && entries[this.row].opensSubmenu(this.title, this.source);
    }

    focus(keyboardRevision, hovered, selected) {
        if (this.keyboardRevision === keyboardRevision && force(hovered) === this.row) return SubmenuFocus.pointer;
        return force(selected) === this.row ? SubmenuFocus.keyboard : null;
    }
}

class Update {
    constructor(dismissFrom = null, gainedSelected = null, gainedHovered = null, clearSelection = false, clearHover = false) {
        this.dismissFrom = dismissFrom;
        this.gainedSelected = gainedSelected;
        this.gainedHovered = gainedHovered;
        this.clearSelection = clearSelection;
        this.clearHover = clearHover;
    }
    clone() { return Object.assign(Object.create(Update.prototype), this); }
}

const Arm = Object.freeze({
    cancel: Object.freeze({ $: 'cancel' }),
    schedule: row => ({ $: 'schedule', _0: row }),
});

class PointerMove {
    constructor(highlighted = null, clearsSelection = false, leavesSubmenu = false, opening = null) {
        this.highlighted = highlighted;
        this.clearsSelection = clearsSelection;
        this.leavesSubmenu = leavesSubmenu;
        this.opening = opening;
    }
    clone() { return Object.assign(Object.create(PointerMove.prototype), this); }
    equals(o) {
        return o instanceof PointerMove && this.highlighted === o.highlighted && this.clearsSelection === o.clearsSelection
            && this.leavesSubmenu === o.leavesSubmenu && this.opening === o.opening;
    }
}

export class LoomMenuSubtree {
    static openDelay = 0.157;
    static closeDelay = 0.1;

    static SubmenuFocus = SubmenuFocus;
    static Activation = Activation;
    static SubmenuLoad = SubmenuLoad;
    static Update = Update;
    static Arm = Arm;
    static PointerMove = PointerMove;

    static activation(entry, byMouse) {
        if (!(entry.selectable && entry.enabled)) return Activation.ignore;
        if (entry.hasSubmenu && !(byMouse && entry.picksWithSubmenu)) {
            return Activation.submenu(byMouse ? SubmenuFocus.pointer : SubmenuFocus.keyboard);
        }
        return Activation.pick;
    }

    static replaceSubmenu(list, source, entries) {
        let found = false;
        for (let index = 0; index < list.length; index++) {
            if (list[index].source === source) {
                const entry = list[index].clone();
                entry.submenu = entries;
                list[index] = entry;
                found = true;
            } else if (list[index].submenu.length > 0) {
                const entry = list[index].clone();
                if (LoomMenuSubtree.replaceSubmenu(entry.submenu, source, entries)) {
                    list[index] = entry;
                    found = true;
                }
            }
        }
        return found;
    }

    static update(entries, previous, index, childRow, selected, hovered) {
        if (entries.length === 0 && index > 0) return new Update(index);
        const plan = new Update();
        if (childRow !== null) {
            const row = childRow;
            if (row >= entries.length || !entries[row].opensSubmenu(previous[row].title, previous[row].source)) {
                plan.dismissFrom = index + 1;
            }
        }
        const gained = row => {
            if (!(row !== null && row < entries.length && entries[row].hasSubmenu && entries[row].enabled)) return null;
            return row < previous.length && previous[row].hasSubmenu ? null : row;
        };
        plan.gainedSelected = gained(selected);
        plan.gainedHovered = gained(hovered);
        if (selected !== null) plan.clearSelection = selected >= entries.length || !entries[selected].selectable;
        if (hovered !== null) plan.clearHover = hovered >= entries.length;
        return plan;
    }

    static path(levels, row) {
        const path = [row];
        const list = Array.from(levels);
        for (let i = list.length - 1; i >= 0; i--) {
            const parent = list[i];
            if (parent === null || parent === undefined) break;
            path.push(parent);
        }
        return path.reverse();
    }

    static arm(row, current, entries, handlesHover) {
        if (current === row) return null;
        if (!(row !== null && handlesHover && row >= 0 && row < entries.length && entries[row].hovers && entries[row].selectable && entries[row].enabled)) return Arm.cancel;
        return Arm.schedule(row);
    }

    static dismiss(index, count, parentSelection, parentRow) {
        if (!(index > 0 && index < count)) return null;
        const row = force(parentRow);
        if (row === null) return false;
        return force(parentSelection) === row;
    }

    static pointerRows(rects, entries, point, includingHighlight) {
        let hovered = null;
        let highlighted = null;
        for (let index = 0; index < entries.length; index++) {
            if (!entries[index].selectable) continue;
            const rect = rects(index);
            if (rect === null) continue;
            if (hovered === null && rect.contains(point)) hovered = index;
            if (includingHighlight && highlighted === null && rect.insetBy(5, 1).contains(point)) {
                highlighted = index;
            }
            if (hovered !== null && (!includingHighlight || highlighted !== null)) break;
        }
        return { hovered, highlighted };
    }

    static pointerMove(rows, entries, selected, childRow) {
        const highlighted = rows.highlighted === null ? null : (entries[rows.highlighted].enabled ? rows.highlighted : null);
        const move = new PointerMove(highlighted, false, childRow !== null && childRow !== rows.hovered);
        const hovered = rows.hovered;
        if (hovered === null || hovered === childRow) return move;
        move.clearsSelection = selected !== null;
        if (entries[hovered].hasSubmenu && entries[hovered].enabled) move.opening = hovered;
        return move;
    }
}
