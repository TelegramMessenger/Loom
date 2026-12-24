import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { K, Value } from '../core/Value.js';
import { Align, ColorRef, FontSpec } from '../core/Style.js';
import { LoomFunction } from '../core/Library.js';
import { LoomSpans } from '../core/Spans.js';
import { LoomMenuEntry, LoomMenuNavigation } from '../core/MenuNavigation.js';
import { LoomMenuKeyboard, LoomMenuKeyPress } from '../core/MenuKeyboard.js';
import { LoomMenuSubtree } from '../core/MenuSubtree.js';
import { characterCount, characters, prefix, rounded } from '../core/swift.js';
import { Access } from './Access.js';
import { Radii } from './Canvas.js';
import { GlassLook } from './Glass.js';
import { GlassMember } from './GlassRenderer.js';
import { H, u32, f32 } from './host.js';
import { Painter } from './Painter.js';
import { Screen } from './Screen.js';
import { Face, Ink, Log, Palette } from './Theme.js';
import { Span, Typesetter } from './Typesetter.js';

function span(text, face, ink) { return new Span(text, face, undefined, ink); }
function key(spans, width, limit) { return new Typesetter.Key(spans, undefined, width, limit); }

function field(fields, name) { return fields.get(name) ?? null; }

class Slider {
    constructor(min, max, value, mid, icon, iconOff, onChange) {
        this.min = min;
        this.max = max;
        this.value = value;
        this.mid = mid;
        this.icon = icon;
        this.iconOff = iconOff;
        this.onChange = onChange;
    }

    clone() { return new Slider(this.min, this.max, this.value, this.mid, this.icon, this.iconOff, this.onChange); }
    equals(o) {
        return o != null && this.min === o.min && this.max === o.max && this.value === o.value && this.mid === o.mid && this.icon === o.icon
            && this.iconOff === o.iconOff && this.onChange === o.onChange;
    }

    get isSpeed() { return this.icon === 'menu_speed'; }
    get middle() { return this.mid ?? (this.min + (this.max - this.min) / 2); }

    static parse(value) {
        if (value == null || value.k !== K.record) return null;
        const fields = value.fields;
        const low = field(fields, 'min')?.asFiniteDouble ?? 0, high = field(fields, 'max')?.asFiniteDouble ?? 1;
        if (!(high > low)) return null;
        const current = Math.min(high, Math.max(low, field(fields, 'value')?.asFiniteDouble ?? low));
        const midRaw = field(fields, 'mid')?.asFiniteDouble ?? null;
        const mid = midRaw === null ? null : Math.min(high, Math.max(low, midRaw));
        const icon = field(fields, 'icon')?.text ?? '';
        const off = field(fields, 'iconOff')?.text ?? field(fields, 'mutedIcon')?.text ?? '';
        const changeName = field(fields, 'onChange')?.asString ?? null;
        const onChange = changeName === null || changeName.length === 0 ? null : changeName;
        return new Slider(low, high, current, mid, icon, off.length === 0 ? icon : off, onChange);
    }

    snapped(raw) {
        let v = Math.min(this.max, Math.max(this.min, raw));
        const m = this.middle;
        if (Math.abs(v - m) < 0.08) v = m;
        if (v <= this.min + 0.08) v = this.min;
        if (v >= this.max - 0.08) v = this.max;
        return Math.min(this.max, Math.max(this.min, v));
    }

    fraction(v) { return (Math.min(this.max, Math.max(this.min, v)) - this.min) / (this.max - this.min); }

    spoken(v) { return this.isSpeed ? Slider.formatTenths(v, 'x') : Value.double(rounded(v * 100)).text + '%'; }

    static formatTenths(v, suffix) {
        const tenths = rounded(Math.max(-1e9, Math.min(1e9, v * 10))), sign = tenths < 0 ? '-' : '', mag = Math.abs(tenths);
        return `${sign}${Math.trunc(mag / 10)}.${mag % 10}${suffix}`;
    }
}

class TileKind {
    constructor(name) { this.name = name; Object.freeze(this); }
    toString() { return this.name; }
    static media = new TileKind('media');
    static image = new TileKind('image');
    static icon = new TileKind('icon');
}

class Tile {
    static Kind = TileKind;

    constructor(id, label, source, kind, size) {
        this.id = id;
        this.label = label;
        this.source = source;
        this.kind = kind;
        this.size = size;
    }

    clone() { return new Tile(this.id, this.label, this.source, this.kind, this.size); }
    equals(o) { return o != null && this.id.equals(o.id) && this.label === o.label && this.source === o.source && this.kind === o.kind && this.size === o.size; }

    get cell() { return this.size + 8; }
}

const AccessoryKind = Object.freeze({
    text: (text, color) => Object.freeze({ $: 'text', _0: text, _1: color }),
    spinner: (color, size) => Object.freeze({ $: 'spinner', _0: color, _1: size }),
});

class Accessory {
    static Kind = AccessoryKind;

    constructor(kind, gap) {
        this.kind = kind;
        this.gap = gap;
    }

    clone() { return new Accessory(this.kind, this.gap); }

    static parse(value) {
        if (value == null || value.k !== K.record) return null;
        const fields = value.fields;
        const gap = Math.max(0, field(fields, 'gap')?.asFiniteDouble ?? 0);
        const color = () => {
            const c = field(fields, 'color');
            return c === null ? null : ColorRef.init$_(c);
        };
        const text = field(fields, 'text')?.text ?? null;
        if (text !== null && text.length !== 0) return new Accessory(AccessoryKind.text(text, color()), gap);
        if (field(fields, 'spinner')?.isTruthy === true) {
            const positive = name => {
                const v = field(fields, name)?.asFiniteDouble ?? null;
                return v !== null && v > 0 ? v : null;
            };
            const w = positive('width') ?? 16;
            const h = positive('height') ?? w;
            return new Accessory(AccessoryKind.spinner(color(), new CGSize(w, h)), gap);
        }
        return null;
    }
}

class Placement {
    constructor(trailingAnchor, anchorX, anchorY) {
        this.trailingAnchor = trailingAnchor;
        this.anchorX = anchorX;
        this.anchorY = anchorY;
    }

    clone() { return new Placement(this.trailingAnchor, this.anchorX, this.anchorY); }
    equals(o) { return o != null && this.trailingAnchor === o.trailingAnchor && this.anchorX === o.anchorX && this.anchorY === o.anchorY; }

    static parse(fields) {
        const id = field(fields, 'trailingAnchor')?.asString ?? null;
        if (id === null || id.length === 0) return null;
        return new Placement(id, field(fields, 'anchorX')?.asFiniteDouble ?? 0, field(fields, 'anchorY')?.asFiniteDouble ?? 0);
    }
}

class Item {
    constructor(entry, id, detail, hasSubtitle, spans, checked, destructive, picks, full, wrap, accessory, slider, follow, sliderPreset, strip, children) {
        this.entry = entry;
        this.id = id;
        this.detail = detail;
        this.hasSubtitle = hasSubtitle;
        this.spans = spans;
        this.checked = checked;
        this.destructive = destructive;
        this.picks = picks;
        this.full = full;
        this.wrap = wrap;
        this.accessory = accessory;
        this.slider = slider;
        this.follow = follow;
        this.sliderPreset = sliderPreset;
        this.strip = strip;
        this.children = children;
    }

    static read(values) {
        const items = [];
        values.forEach((value, index) => {
            const all = value.fields ?? new Map([['title', value]]);
            const fields = new Map([...all].filter(([, v]) => v.k !== K.null));
            if (fields.has('media')) {
                Log.note('menu row with media is not drawn');
                return;
            }
            const flag = (name, missing = false) => field(fields, name)?.isTruthy ?? missing;
            const children = Item.read(field(fields, 'items')?.asList ?? []);
            if (flag('omitEmpty') && children.length === 0) return;
            const sliderValue = field(fields, 'slider');
            const slider = sliderValue === null ? null : Slider.parse(sliderValue);
            const strip = Item.readStrip(field(fields, 'strip'));
            if (fields.has('strip') && strip.length === 0) return;
            if (fields.has('slider') && slider === null) return;
            const rawSpans = field(fields, 'spans');
            let spansValue = null;
            if (rawSpans !== null) {
                if (rawSpans.k === K.list && rawSpans.v.length !== 0) spansValue = rawSpans;
                else if (rawSpans.k === K.spans && !rawSpans.v.isEmpty) spansValue = rawSpans;
            }
            const plainSpans = spansValue === null ? '' : LoomSpans.plainText(spansValue);
            const title = field(fields, 'title')?.text ?? plainSpans;
            const rawDetail = field(fields, 'detail')?.text ?? '';
            const rawSubtitle = field(fields, 'subtitle')?.text ?? '';
            const detail = rawDetail.length === 0 ? rawSubtitle : rawDetail;
            const hasSubtitle = rawDetail.length === 0 && rawSubtitle.length !== 0;
            const followName = field(fields, 'follow')?.asString ?? null;
            const follow = followName === null || followName.length === 0 ? null : followName;
            const header = flag('header');
            const inert = header || follow !== null || slider !== null || strip.length !== 0;
            const entry = new LoomMenuEntry(title, flag('enabled', true) && !header, flag('separator'), field(fields, 'key')?.text ?? '',
                children.map(c => c.entry), Value.int(items.length), flag('hover') && !inert && children.length === 0);
            entry.inert = inert;
            entry.picksWithSubmenu = children.length !== 0 && fields.has('id') && flag('picks', true);
            const accessoryValue = field(fields, 'accessory');
            items.push(new Item(entry, field(fields, 'id') ?? Value.int(index), detail, hasSubtitle, spansValue,
                flag('checked'), flag('destructive'), flag('picks', true), flag('full'),
                Math.max(0, field(fields, 'wrap')?.asFiniteDouble ?? 0), accessoryValue === null ? null : Accessory.parse(accessoryValue),
                slider, follow, field(fields, 'sliderPreset')?.asFiniteDouble ?? null, strip, children));
        });
        const out = [];
        for (const entry of LoomMenuEntry.purify(items.map(i => i.entry))) {
            const at = entry.data.asInt;
            if (at !== null) out.push(items[at]);
        }
        return out;
    }

    static readStrip(value) {
        const list = value?.asList ?? null;
        if (list === null) return [];
        const tiles = [];
        for (const entry of list) {
            if (entry.k !== K.record) continue;
            const fields = entry.fields;
            const id = field(fields, 'id') ?? Value.null;
            let kind, source;
            const media = field(fields, 'media')?.text ?? null, image = field(fields, 'image')?.text ?? null, icon = field(fields, 'icon')?.text ?? null;
            if (media !== null && media.length !== 0) [kind, source] = [TileKind.media, media];
            else if (image !== null && image.length !== 0) [kind, source] = [TileKind.image, image];
            else if (icon !== null && icon.length !== 0) [kind, source] = [TileKind.icon, icon];
            else [kind, source] = [TileKind.media, ''];
            if (!(id.k !== K.null || source.length !== 0)) continue;
            const sizeRaw = field(fields, 'size')?.asFiniteDouble ?? null;
            tiles.push(new Tile(id, field(fields, 'label')?.text ?? '', source, kind, sizeRaw !== null && sizeRaw > 0 ? sizeRaw : 26));
        }
        return tiles;
    }
}

class Row {
    constructor(item, y, height, title, richTitle, detail, key, accessoryText) {
        this.item = item;
        this.y = y;
        this.height = height;
        this.title = title;
        this.richTitle = richTitle;
        this.detail = detail;
        this.key = key;
        this.accessoryText = accessoryText;
    }
}

class Panel {}

class Level {
    constructor(rows, entries, height, parentRow, frame) {
        this.panel = new Panel();
        this.rows = rows;
        this.entries = entries;
        this.height = height;
        this.parentRow = parentRow;
        this.frame = frame;
        this.scroll = 0.0;
        this.selected = null;
        this.loadedMoreCount = null;
    }

    clone() {
        const l = Object.create(Level.prototype);
        Object.assign(l, this);
        l.frame = this.frame.clone();
        return l;
    }

    get overflow() { return Math.max(0, this.height - this.frame.height); }

    frame$of(row) { return new CGRect(this.frame.minX, this.frame.minY + (this.rows[row].y - this.scroll), this.frame.width, this.rows[row].height); }

    row(p) { return this.pointerRows(p, false).hovered; }

    pointerRows(p, includingHighlight) {
        if (!this.frame.contains(p)) return { hovered: null, highlighted: null };
        return LoomMenuSubtree.pointerRows(i => this.frame$of(i), this.entries, p, includingHighlight);
    }

    sliderRow(p) {
        if (!this.frame.contains(p)) return null;
        for (let index = 0; index < this.rows.length; index++) {
            const row = this.rows[index];
            if (!row.item.entry.enabled) continue;
            if (row.item.slider !== null && this.frame$of(index).contains(p)) return { row: index, slider: row.item.slider };
        }
        return null;
    }

    sliderTrack(row, slider, rightToLeft) {
        const place = this.frame$of(row);
        const leading = slider.isSpeed ? HostMenu.inset + HostMenu.side + 18 + 10 : HostMenu.inset + 11 + 18 + 9;
        const trailing = slider.isSpeed ? HostMenu.inset + HostMenu.side + 34 + 10 : HostMenu.inset + 2 + 9;
        const width = Math.max(1, place.width - leading - trailing);
        const x = rightToLeft ? place.maxX - leading - width : place.minX + leading;
        return new CGRect(x, place.minY, width, place.height);
    }

    stripTileRects(row, rightToLeft) {
        const tiles = this.rows[row].item.strip;
        if (tiles.length === 0) return [];
        const place = this.frame$of(row);
        let cursor = 6.0;
        return tiles.map(tile => {
            const side = tile.cell;
            const x = rightToLeft ? place.maxX - cursor - side : place.minX + cursor;
            const y = place.midY - side / 2;
            cursor += side + 2;
            return new CGRect(x, y, side, side);
        });
    }

    stripTile(p, rightToLeft) {
        if (!this.frame.contains(p)) return null;
        for (let index = 0; index < this.rows.length; index++) {
            if (this.rows[index].item.strip.length === 0) continue;
            if (!this.frame$of(index).contains(p)) continue;
            const rects = this.stripTileRects(index, rightToLeft);
            for (let tileIndex = 0; tileIndex < rects.length; tileIndex++) {
                if (rects[tileIndex].contains(p)) return { row: index, tile: tileIndex };
            }
        }
        return null;
    }

    reveal(row) {
        const shown = this.rows[row], page = this.frame.height;
        this.scroll = Math.max(0, Math.min(this.overflow, shown.y < this.scroll + HostMenu.inset ? shown.y - HostMenu.inset : Math.max(this.scroll, shown.y + shown.height + HostMenu.inset - page)));
    }
}

export class HostMenu {
    static Slider = Slider;
    static Tile = Tile;
    static Accessory = Accessory;
    static Placement = Placement;
    static Item = Item;
    static Row = Row;
    static Panel = Panel;
    static Level = Level;

    static inset = 5.0;
    static side = 9.0;
    static row = 28.0;
    static line = 9.0;
    static margin = 4.0;
    static corner = 12.0;
    static minWidth = 110.0;
    static maxHeight = 600.0;
    static hoverDelay = 0.5;
    static loadMoreThreshold = 200.0;

    constructor() {
        this.levels = [];
        this.opener = null;
        this.size = CGSize.zero;
        this.typesetter = null;
        this.clock = null;
        this.rightToLeft = false;
        this.origin = CGPoint.zero;
        this.pointer = null;
        this.pressedInside = false;
        this.opening = null;
        this.closing = null;
        this.hoverArmed = null;
        this.hoverTimer = null;
        this.hoveredStrip = null;
        this.hoveredSlider = null;
        this.activeSlider = null;
        this.sliderValues = new Map();
        this.latestSlide = null;
        this.keyboard = new LoomMenuKeyboard(true);
        this.done = null;
        this.onHover = null;
        this.onSlide = null;
        this.onMore = null;
    }

    static init$_$from$at$anchor$placement$in$type$clock$hover$slide$more$done(items, opener, p, anchor = null, placement = null, size, type, clock,
        hover = null, slide = null, more = null, done) {
        if (items.length === 0) return null;
        const m = new HostMenu();
        [m.opener, m.size, m.typesetter, m.clock, m.rightToLeft, m.origin] = [opener, size, type, clock, opener.rightToLeft, p];
        [m.onHover, m.onSlide, m.onMore, m.done] = [hover ?? null, slide ?? null, more ?? null, done];
        const level = m.measure(items, null);
        const width = level.frame.width, height = level.frame.height;
        const fit = (at, length, limit) => Math.max(HostMenu.margin, at + length <= limit - HostMenu.margin ? at : at - length >= HostMenu.margin ? at - length : limit - length - HostMenu.margin);
        let x, y;
        if (anchor != null && placement != null) {
            const rawX = m.rightToLeft ? anchor.maxX - placement.anchorX : anchor.minX + placement.anchorX - width;
            const rawY = anchor.minY + placement.anchorY;
            x = Math.max(HostMenu.margin, Math.min(size.width - width - HostMenu.margin, rawX));
            y = Math.max(HostMenu.margin, Math.min(size.height - height - HostMenu.margin, rawY));
        } else {
            x = m.rightToLeft && p.x - width >= HostMenu.margin ? p.x - width : fit(p.x, width, size.width);
            y = fit(p.y, height, size.height);
        }
        level.frame.origin = new CGPoint(x, y);
        m.levels = [level];
        return m;
    }

    sliderValue$for$slider(item, slider) { return this.sliderValues.get(item.id.key) ?? slider.value; }

    isChecked(item) {
        const preset = item.sliderPreset, live = this.latestSlide;
        if (preset !== null && live !== null) return rounded(live * 10) === rounded(preset * 10);
        return item.checked;
    }

    measure(items, parentRow) {
        const type = this.typesetter, size = this.size;
        const palette = type.palette, face = palette.face(new FontSpec()), limit = Math.max(60, size.width - HostMenu.margin * 2 - (HostMenu.inset + HostMenu.side) * 2);
        const mediumFace = palette.face(new FontSpec(null, null, 'medium'));
        const accessoryFace = new Face(Palette.system, 11, Palette.weight('medium'));
        const followFace = new Face(Palette.rounded, 13, Palette.weight('semibold'), true);
        const block = (text, ink, blockFace = face, width = Infinity, lines = 1) =>
            type.block$_(key([span(text, blockFace, ink)], Math.min(limit, width), lines));
        const token = (name, fallback) => palette.ink$_$_(ColorRef.token(name), fallback);
        let y = HostMenu.inset, width = HostMenu.minWidth;
        const rows = [];
        for (const item of items) {
            if (item.entry.separator) {
                rows.push(new Row(item, y, HostMenu.line, null, null, null, null, null));
                y += HostMenu.line;
                continue;
            }
            if (item.strip.length !== 0) {
                const stripW = 12 + item.strip.reduce((sum, t) => sum + t.cell, 0) + Math.max(0, item.strip.length - 1) * 2;
                const stripH = item.strip.reduce((most, t) => Math.max(most, t.cell), 0) + 2;
                width = Math.max(width, stripW);
                rows.push(new Row(item, y, stripH, null, null, null, null, null));
                y += stripH;
                continue;
            }
            if (item.slider !== null) {
                const minW = item.slider.isSpeed ? 212.0 : 218.0;
                width = Math.max(width, minW);
                rows.push(new Row(item, y, HostMenu.row, null, null, null, null, null));
                y += HostMenu.row;
                continue;
            }
            if (item.follow !== null) {
                const title = block(item.entry.title, token('text', 'text'), followFace);
                width = Math.max(width, Math.ceil(title.size.width) + 48);
                rows.push(new Row(item, y, 24, title, null, null, null, null));
                y += 24;
                continue;
            }
            const on = item.entry.enabled && !item.entry.inert, name = item.entry.title;
            const ink = !on ? token('secondary', 'secondary') : item.destructive ? token('red', 'red') : token('text', 'text');
            let title, richTitle;
            if (item.spans !== null) {
                const spanWidth = item.wrap > 0 ? Math.min(limit, item.wrap) : limit;
                const spanLines = item.wrap > 0 ? 0 : name.includes('\n') ? 2 : 1;
                const rich = type.richPlaced(item.spans, item.hasSubtitle ? new FontSpec(null, null, 'medium') : new FontSpec(), ink, spanWidth, spanLines);
                [title, richTitle] = [rich.block, rich];
            } else if (item.wrap > 0) {
                [title, richTitle] = [block(name, ink, item.hasSubtitle ? mediumFace : face, item.wrap, 0), null];
            } else {
                const shown = !item.full && characterCount(name) > 30 && !item.entry.inert ? prefix(name, 27) + '...' : name;
                [title, richTitle] = [block(shown, ink, item.hasSubtitle ? mediumFace : face), null];
            }
            const detail = item.detail.length === 0 ? null : block(item.detail, token('secondary', 'secondary'));
            const keyBlock = item.entry.key.length === 0 ? null : block(HostMenu.shortcut(item.entry.key), token('secondary', 'secondary'));
            let accessoryText = null, accessoryW;
            if (item.accessory !== null) {
                const accessory = item.accessory;
                switch (accessory.kind.$) {
                    case 'text': {
                        const acc = block(accessory.kind._0, palette.ink$_$_(accessory.kind._1, 'white'), accessoryFace);
                        accessoryText = acc;
                        accessoryW = Math.max(16.0, Math.ceil(acc.size.width) + 8) + accessory.gap + 8;
                        break;
                    }
                    case 'spinner':
                        accessoryW = accessory.kind._1.width + accessory.gap + 8;
                        break;
                }
            } else {
                accessoryW = 0;
            }
            const height = Math.max(HostMenu.row, title.size.height + (detail?.size.height ?? 0) + 10);
            const checkW = item.checked || item.sliderPreset !== null ? 23.0 : 0;
            const trailing = accessoryW + (keyBlock === null ? 0 : keyBlock.size.width + 20) + (item.children.length === 0 ? 0 : 23) + checkW;
            width = Math.max(width, (HostMenu.inset + HostMenu.side) * 2 + Math.ceil(Math.max(title.size.width, detail?.size.width ?? 0)) + trailing);
            rows.push(new Row(item, y, height, title, richTitle, detail, keyBlock, accessoryText));
            y += height;
        }
        const height = y + HostMenu.inset, page = Math.max(HostMenu.row, Math.min(HostMenu.maxHeight, size.height - HostMenu.margin * 2));
        return new Level(rows, items.map(i => i.entry), height, parentRow,
            new CGRect(0, 0, Math.min(width, size.width - HostMenu.margin * 2), Math.min(height, page)));
    }

    static shortcut(key) {
        const names = new Map([['⌘', 'Ctrl+'], ['⌃', 'Ctrl+'], ['⇧', 'Shift+'], ['⌥', 'Alt+'], ['↩', 'Enter'], ['⌤', 'Enter'], ['⌫', 'Backspace'], ['⌦', 'Delete']]);
        return characters(key).map(c => names.get(c) ?? c).join('');
    }

    present(index, row) {
        const parent = this.levels[index], size = this.size;
        if (!(row >= 0 && row < parent.rows.length && parent.entries[row].enabled && parent.rows[row].item.children.length !== 0)) return;
        if (index + 1 < this.levels.length) {
            if (this.levels[index + 1].parentRow === row) return;
            this.levels.splice(index + 1);
        }
        const level = this.measure(parent.rows[row].item.children, row);
        const item = parent.frame$of(row), width = level.frame.width, overlap = HostMenu.inset, margin = HostMenu.margin;
        const after = item.maxX - overlap, before = item.minX + overlap - width;
        const fitsAfter = after + width <= size.width - margin, fitsBefore = before >= margin;
        const x = this.rightToLeft ? (fitsBefore || !fitsAfter ? before : after) : (fitsAfter || !fitsBefore ? after : before);
        level.frame.origin = new CGPoint(Math.max(margin, Math.min(size.width - width - margin, x)),
            Math.max(margin, Math.min(size.height - level.frame.height - margin, item.minY - 8)));
        this.levels.push(level);
        this.levels[index].selected = row;
    }

    level(p) {
        for (let i = this.levels.length - 1; i >= 0; i--) if (this.levels[i].frame.contains(p)) return i;
        return null;
    }

    sliderValue$at$level$row$slider(p, index, row, slider) {
        const track = this.levels[index].sliderTrack(row, slider, this.rightToLeft);
        const rawFrac = (p.x - track.minX) / track.width;
        const frac = Math.min(1, Math.max(0, this.rightToLeft ? 1 - rawFrac : rawFrac));
        return slider.snapped(slider.min + frac * (slider.max - slider.min));
    }

    armHover(index, row) {
        if (index === (this.hoverArmed?.level ?? null) && row === (this.hoverArmed?.row ?? null)) return;
        this.hoverTimer?.();
        this.hoverTimer = null;
        this.hoverArmed = null;
        const onHover = this.onHover;
        if (onHover === null || index === null || row === null || !(index >= 0 && index < this.levels.length) || !(row >= 0 && row < this.levels[index].entries.length)) return;
        const entry = this.levels[index].entries[row];
        if (!(entry.hovers && entry.selectable && entry.enabled)) return;
        this.hoverArmed = { level: index, row };
        const id = this.levels[index].rows[row].item.id;
        this.hoverTimer = this.clock.schedule(HostMenu.hoverDelay, () => {
            if (!(this.hoverArmed?.level === index && this.hoverArmed?.row === row
                && index < this.levels.length && row < this.levels[index].rows.length
                && this.levels[index].rows[row].item.id.equals(id))) return;
            this.hoverTimer = null;
            onHover(id);
        });
    }

    move(p) {
        const active = this.activeSlider;
        if (active !== null && active.level < this.levels.length && active.row < this.levels[active.level].rows.length) {
            this.pointer = p;
            const v = this.sliderValue$at$level$row$slider(p, active.level, active.row, active.slider);
            if (v !== active.value) {
                const item = this.levels[active.level].rows[active.row].item;
                this.activeSlider = { level: active.level, row: active.row, id: active.id, slider: active.slider, value: v };
                this.sliderValues.set(active.id.key, v);
                this.latestSlide = v;
                this.onSlide?.(item, active.slider, v, false);
            }
            return;
        }
        if (this.pointer !== null && this.pointer.equals(p)) return;
        this.pointer = p;
        this.opening?.();
        this.opening = null;
        this.hoveredStrip = null;
        this.hoveredSlider = null;
        const index = this.level(p);
        if (index === null) {
            this.levels[this.levels.length - 1].selected = null;
            this.armHover(null, null);
            return;
        }
        const strip = this.levels[index].stripTile(p, this.rightToLeft);
        if (strip !== null) {
            this.hoveredStrip = { level: index, row: strip.row, tile: strip.tile };
            this.levels[index].selected = null;
            this.armHover(null, null);
            if (index + 1 < this.levels.length) this.close(this.levels[index + 1].panel);
            return;
        }
        const slid = this.levels[index].sliderRow(p);
        if (slid !== null) {
            this.hoveredSlider = { level: index, row: slid.row };
            this.levels[index].selected = null;
            this.armHover(null, null);
            if (index + 1 < this.levels.length) this.close(this.levels[index + 1].panel);
            return;
        }
        const child = index + 1 < this.levels.length ? this.levels[index + 1] : null;
        const rows = this.levels[index].pointerRows(p, true);
        const move = LoomMenuSubtree.pointerMove(rows, this.levels[index].entries, this.levels[index].selected, child?.parentRow ?? null);
        this.levels[index].selected = move.highlighted ?? ((child?.parentRow ?? null) === rows.hovered ? rows.hovered : null);
        this.armHover(index, move.highlighted ?? null);
        if (move.leavesSubmenu && child !== null) this.close(child.panel);
        const row = move.opening ?? null;
        if (row === null) return;
        this.opening = this.clock.schedule(LoomMenuSubtree.openDelay, () => {
            const pointer = this.pointer;
            if (pointer === null || this.level(pointer) !== index || this.levels[index].row(pointer) !== row) return;
            this.present(index, row);
        });
    }

    leave() {
        this.pointer = null;
        this.opening?.();
        this.opening = null;
        this.armHover(null, null);
        this.hoveredStrip = null;
        this.hoveredSlider = null;
        if (this.levels.length !== 0) this.levels[this.levels.length - 1].selected = null;
    }

    close(panel) {
        if (this.closing !== null && this.closing.panel === panel) return;
        this.closing?.cancel();
        this.closing = {
            panel,
            cancel: this.clock.schedule(LoomMenuSubtree.closeDelay, () => {
                this.closing = null;
                const pointer = this.pointer;
                const index = this.levels.findIndex(l => l.panel === panel);
                if (pointer === null || index <= 0 || !((this.level(pointer) ?? 0) < index) || this.levels[index - 1].row(pointer) === this.levels[index].parentRow) return;
                this.levels.splice(index);
            }),
        };
    }

    cancelTimers() {
        this.opening?.();
        this.closing?.cancel();
        this.hoverTimer?.();
        [this.opening, this.closing, this.hoverTimer, this.hoverArmed] = [null, null, null, null];
    }

    press$_(x) { return x instanceof CGPoint ? this.pressPoint(x) : this.pressKey(x); }
    press(x) { return this.press$_(x); }

    pressPoint(p) {
        const index = this.level(p);
        if (index === null) {
            this.pressedInside = false;
            this.finish(null);
            return false;
        }
        this.pressedInside = true;
        const hit = this.levels[index].sliderRow(p);
        if (hit !== null) {
            this.cancelTimers();
            const item = this.levels[index].rows[hit.row].item;
            const v = this.sliderValue$at$level$row$slider(p, index, hit.row, hit.slider);
            this.activeSlider = { level: index, row: hit.row, id: item.id, slider: hit.slider, value: v };
            this.sliderValues.set(item.id.key, v);
            this.latestSlide = v;
            this.onSlide?.(item, hit.slider, v, false);
            return true;
        }
        return true;
    }

    release(p) {
        const active = this.activeSlider;
        if (active !== null) {
            this.activeSlider = null;
            this.pressedInside = false;
            if (active.level < this.levels.length && active.row < this.levels[active.level].rows.length) {
                const item = this.levels[active.level].rows[active.row].item;
                const v = this.sliderValue$at$level$row$slider(p, active.level, active.row, active.slider);
                this.sliderValues.set(active.id.key, v);
                this.latestSlide = v;
                this.onSlide?.(item, active.slider, v, true);
            }
            return;
        }
        if (!(this.pressedInside || Math.hypot(p.x - this.origin.x, p.y - this.origin.y) > 4)) return;
        this.pressedInside = false;
        const index = this.level(p);
        if (index === null) return;
        const hit = this.levels[index].stripTile(p, this.rightToLeft);
        if (hit !== null) {
            const tile = this.levels[index].rows[hit.row].item.strip[hit.tile];
            if (tile.id.k !== K.null) this.finish(tile.id);
            return;
        }
        const row = this.levels[index].row(p);
        if (row === null) return;
        this.activate(index, row, true);
    }

    activate(index, row, byPointer) {
        const item = this.levels[index].rows[row].item;
        const activation = LoomMenuSubtree.activation(item.entry, byPointer);
        switch (activation.$) {
            case 'ignore': break;
            case 'pick': if (item.picks) this.finish(item.id); break;
            case 'submenu': {
                this.present(index, row);
                const opened = this.levels.length === 0 ? null : this.levels[this.levels.length - 1];
                if (activation._0 === LoomMenuSubtree.SubmenuFocus.keyboard && opened !== null && opened.parentRow === row) {
                    const action = this.action(LoomMenuKeyPress.init$key$modifiers$isRepeat('down'), opened);
                    if (action.$ === 'select') this.select(action._0);
                }
                break;
            }
        }
    }

    action(press, level) {
        return this.keyboard.press(press, level.entries, level.selected, null, level.parentRow, this.rightToLeft);
    }

    scroll(p, dy) {
        const index = this.level(p);
        if (index === null) return;
        this.armHover(null, null);
        const level = this.levels[index];
        level.scroll = Math.max(0, Math.min(level.overflow, level.scroll - dy));
        const row = level.row(p);
        level.selected = row !== null && level.entries[row].enabled ? row : null;
        this.scrolled(index);
    }

    scrolled(index) {
        if (index + 1 < this.levels.length) this.levels.splice(index + 1);
        const level = this.levels[index];
        const onMore = this.onMore;
        if (onMore !== null && level.overflow > 0 && level.overflow - level.scroll <= HostMenu.loadMoreThreshold && level.loadedMoreCount !== level.rows.length) {
            level.loadedMoreCount = level.rows.length;
            let target;
            if (index === 0) {
                target = Value.null;
            } else if (level.parentRow !== null && level.parentRow < this.levels[index - 1].rows.length) {
                target = this.levels[index - 1].rows[level.parentRow].item.id;
            } else {
                target = Value.null;
            }
            onMore(target);
        }
    }

    select(row) {
        const last = this.levels[this.levels.length - 1];
        last.selected = row;
        if (row !== null) last.reveal(row);
    }

    type(text) {
        this.cancelTimers();
        const level = this.levels.length === 0 ? null : this.levels[this.levels.length - 1];
        if (level === null) return;
        const action = this.keyboard.type(text, this.clock.now, level.entries, level.selected);
        if (action.$ !== 'search' || action._0 == null) return;
        this.select(action._0);
    }

    pressKey(press) {
        this.cancelTimers();
        const level = this.levels.length === 0 ? null : this.levels[this.levels.length - 1];
        if (level === null) return;
        const action = this.action(press, level);
        switch (action.$) {
            case 'select': this.select(action._0); break;
            case 'activate':
                this.select(action._0);
                this.activate(this.levels.length - 1, action._0, false);
                break;
            case 'back':
                this.levels.pop();
                this.select(action.to);
                break;
            case 'shortcut': {
                const row = LoomMenuNavigation.keyEquivalent(level.entries, action._0);
                if (row == null) return;
                this.select(row);
                this.activate(this.levels.length - 1, row, false);
                break;
            }
            case 'close': this.finish(null); break;
            default: break;
        }
    }

    update(itemsIn) {
        this.cancelTimers();
        this.pointer = null;
        if (itemsIn.length === 0) return this.finish(null);
        let items = itemsIn;
        const updated = [], size = this.size, margin = HostMenu.margin;
        for (let index = 0; index < this.levels.length; index++) {
            const old = this.levels[index];
            let parentRow = null;
            if (index > 0) {
                const above = this.levels[index - 1];
                const parent = above.selected ?? old.parentRow;
                if (parent === null || !(parent >= 0 && parent < above.rows.length)) break;
                const id = above.rows[parent].item.id;
                const row = items.findIndex(i => i.id.equals(id) && i.children.length !== 0);
                if (row < 0) break;
                parentRow = row;
                items = items[row].children;
            }
            const level = this.measure(items, parentRow);
            const x = Math.max(margin, Math.min(size.width - level.frame.width - margin, this.rightToLeft ? old.frame.maxX - level.frame.width : old.frame.minX));
            level.frame.origin = new CGPoint(x, Math.max(margin, Math.min(size.height - level.frame.height - margin, old.frame.minY)));
            level.scroll = Math.min(old.scroll, level.overflow);
            if (old.selected !== null) {
                const at = items.findIndex(i => i.id.equals(old.rows[old.selected].item.id) && i.entry.enabled);
                level.selected = at < 0 ? null : at;
            } else {
                level.selected = null;
            }
            level.loadedMoreCount = old.rows.length === level.rows.length ? old.loadedMoreCount : null;
            updated.push(level);
        }
        this.levels = updated;
        const active = this.activeSlider;
        if (active !== null) {
            const row = active.level < this.levels.length ? this.levels[active.level].rows.findIndex(r => r.item.id.equals(active.id) && r.item.slider !== null) : -1;
            if (row >= 0) {
                const slider = this.levels[active.level].rows[row].item.slider;
                this.activeSlider = { level: active.level, row, id: active.id, slider, value: active.value };
                this.sliderValues = new Map([[active.id.key, active.value]]);
            } else {
                this.activeSlider = null;
                this.sliderValues = new Map();
                this.latestSlide = null;
            }
        } else {
            this.sliderValues = new Map();
            this.latestSlide = null;
        }
        this.hoveredStrip = null;
        this.hoveredSlider = null;
    }

    finish(value) {
        this.cancelTimers();
        this.activeSlider = null;
        const done = this.done;
        this.done = null;
        done?.(value);
    }

    accessNodes(screen) {
        const out = [];
        this.levels.forEach((level, index) => level.rows.forEach((_, row) => out.push(...this.accessNodes$of$in$for(row, index, screen))));
        return out;
    }

    accessNodes$of$in$for(row, index, screen) {
        const level = this.levels[index], item = level.rows[row].item, entry = item.entry;
        if (entry.separator) return [];
        const { Node, Role, Allowed } = Access;
        const node = (role, label, allowed = 0, tile = 0, choice = null) => new Node(screen.runtime.root, screen, ((tile << 24) | (index << 16) | row) >>> 0, role,
            level.frame$of(row), label, undefined, undefined, undefined, undefined, undefined, undefined, undefined, allowed | Allowed.reveal, undefined, undefined, this,
            (action, value) => this.perform(action, value, item.id, index, row, choice));
        if (item.strip.length !== 0) {
            const rects = this.levels[index].stripTileRects(row, this.rightToLeft), out = [];
            for (let tile = 0; tile < Math.min(item.strip.length, rects.length); tile++) {
                const place = item.strip[tile];
                if (place.id.k === K.null) continue;
                const name = [place.label, place.id.text, place.source].find(s => s.length !== 0) ?? '';
                const button = node(Role.button, name, Allowed.press, tile, place.id);
                button.frame = rects[tile];
                out.push(button);
            }
            return out;
        }
        const slider = item.slider;
        if (slider !== null) {
            const control = node(Role.slider, entry.title, Allowed.adjust | Allowed.edit);
            control.enabled = entry.enabled;
            const shown = this.sliderValue$for$slider(item, slider);
            control.value = slider.spoken(shown);
            control.range = { value: shown, low: slider.min, high: slider.max };
            return [control];
        }
        if (entry.inert) {
            const title = item.follow !== null && this.latestSlide !== null ? Slider.formatTenths(this.latestSlide, item.follow) : entry.title;
            return [node(Role.text, [title, item.detail].filter(s => s.length !== 0).join(', '))];
        }
        const command = node(Role.menuItem, entry.title, entry.picksWithSubmenu ? Allowed.press | Allowed.menu : Allowed.press);
        command.value = item.detail;
        command.help = HostMenu.shortcut(entry.key);
        command.enabled = entry.enabled;
        command.on = this.isChecked(item) ? true : null;
        command.focused = index === this.levels.length - 1 && level.selected === row;
        return [command];
    }

    perform(action, value, id, index, row, choice) {
        if (!(index >= 0 && index < this.levels.length && row >= 0 && row < this.levels[index].rows.length && this.levels[index].rows[row].item.id.equals(id))) return;
        this.cancelTimers();
        const item = this.levels[index].rows[row].item, Action = Access.Action;
        switch (action) {
            case Action.press:
                if (choice !== null) this.finish(choice); else this.activate(index, row, item.entry.picksWithSubmenu);
                break;
            case Action.menu:
                if (item.entry.picksWithSubmenu) this.activate(index, row, false);
                break;
            case Action.reveal: {
                const before = this.levels[index].scroll;
                this.levels[index].reveal(row);
                if (this.levels[index].scroll !== before) this.scrolled(index);
                break;
            }
            case Action.increment: case Action.decrement: case Action.edit: {
                const slider = item.slider;
                if (slider === null || !item.entry.enabled || !(action !== Action.edit || Number.isFinite(value))) return;
                const shown = this.sliderValue$for$slider(item, slider), step = (slider.max - slider.min) / 20;
                const next = Math.min(slider.max, Math.max(slider.min, action === Action.edit ? value : action === Action.increment ? shown + step : shown - step));
                if (next === shown) return;
                this.sliderValues.set(id.key, next);
                this.latestSlide = next;
                this.onSlide?.(item, slider, next, true);
                break;
            }
        }
    }
}

export function install() {
    Object.assign(Painter.prototype, {
        paint$_$over$on(menu, root, canvas) {
            const palette = this.palette;
            const line = palette.ink$_$_(ColorRef.token('separator'), 'separator'), text = palette.ink$_$_(ColorRef.token('text'), 'text');
            const side = HostMenu.inset + HostMenu.side;
            menu.levels.forEach((level, levelIndex) => {
                const frame = level.frame, radii = Radii.init$_(HostMenu.corner).clamped(frame.size);
                if (!this.glassPanel(level, root, canvas)) {
                    canvas.shadow$_$radius$dx$dy$blur$_(frame, radii.tl, 0, 3, 14, new Ink(0, 0, 0, 0.24));
                    canvas.fill$_$_$_$gradient$border$borderInk$dash(frame, radii, palette.ink$_$_(ColorRef.token('card'), 'card').opaque(1), undefined, 0.5, line);
                }
                canvas.clipping(frame.insetBy(0, 1), new Radii(), canvas => {
                    level.rows.forEach((row, index) => {
                        const place = level.frame$of(index);
                        if (!place.intersects(frame)) return;
                        if (row.item.entry.separator) {
                            canvas.fill$_$_(new CGRect(place.minX + side, place.midY - 0.5, place.width - side * 2, 1), line);
                            return;
                        }
                        if (row.item.strip.length !== 0) {
                            this.paintStripRow(menu, level, levelIndex, index, canvas);
                            return;
                        }
                        if (row.item.slider !== null) {
                            this.paintSliderRow(menu, row.item.slider, row.item, level, levelIndex, index, place, canvas);
                            return;
                        }
                        if (row.item.follow !== null) {
                            this.paintFollowRow(menu, row, row.item.follow, place, canvas);
                            return;
                        }
                        const title = row.title;
                        if (title === null) return;
                        if (level.selected === index) canvas.fill$_$_$_$gradient$border$borderInk$dash(place.insetBy(HostMenu.inset, 1), Radii.init$_(7), text.faded(0.1));
                        const x = (from, width) => (menu.rightToLeft ? place.maxX - from - width : place.minX + from);
                        let end = place.width - side;
                        if (row.item.children.length !== 0) {
                            const middle = place.midY, tip = x(end, 0), back = menu.rightToLeft ? 4.0 : -4.0;
                            H.loom_path_begin();
                            canvas.move(tip + back, middle - 4);
                            canvas.line(tip, middle);
                            canvas.line(tip + back, middle + 4);
                            H.loom_path_stroke(u32(text.faded(row.item.entry.enabled ? 0.6 : 0.3).packed), f32(1.5 * canvas.t.magnitude), u32(1), u32(1));
                            end -= 23;
                        }
                        if (menu.isChecked(row.item)) {
                            const middle = place.midY, left = x(end - 9, 9);
                            H.loom_path_begin();
                            canvas.move(left, middle);
                            canvas.line(left + 3, middle + 3.5);
                            canvas.line(left + 9, middle - 4);
                            H.loom_path_stroke(u32(palette.ink$_$_(ColorRef.token('accent'), 'accent').faded(row.item.entry.enabled ? 1 : 0.4).packed), f32(1.5 * canvas.t.magnitude), u32(1), u32(1));
                            end -= 23;
                        }
                        const keyBlock = row.key;
                        if (keyBlock !== null) {
                            canvas.text(keyBlock, x(end - keyBlock.size.width, keyBlock.size.width), place.midY - keyBlock.size.height / 2, keyBlock.size.width, Align.start);
                            end -= keyBlock.size.width + 20;
                        }
                        const accessory = row.item.accessory;
                        if (accessory !== null) {
                            end -= accessory.gap;
                            switch (accessory.kind.$) {
                                case 'text': {
                                    const acc = row.accessoryText;
                                    if (acc !== null) {
                                        const aw = Math.max(16.0, Math.ceil(acc.size.width) + 8);
                                        const box = new CGRect(x(end - aw, aw), place.midY - 8, aw, 16);
                                        canvas.fill$_$_$_$gradient$border$borderInk$dash(box, Radii.init$_(8), palette.ink$_$_(ColorRef.token('accent'), 'accent'));
                                        canvas.text(acc, box.midX - acc.size.width / 2, box.midY - acc.size.height / 2, acc.size.width, Align.start);
                                    }
                                    break;
                                }
                                case 'spinner': {
                                    const color = accessory.kind._0, sz = accessory.kind._1;
                                    const box = new CGRect(x(end - sz.width, sz.width), place.midY - sz.height / 2, sz.width, sz.height);
                                    this.spinnerFins(canvas, box, palette.ink$_$_(color, 'secondary'));
                                    break;
                                }
                            }
                        }
                        let y = place.midY - (title.size.height + (row.detail?.size.height ?? 0)) / 2;
                        const rich = row.richTitle;
                        if (rich !== null) {
                            const rowInk = !row.item.entry.enabled ? palette.ink$_$_(ColorRef.token('secondary'), 'secondary')
                                : row.item.destructive ? palette.ink$_$_(ColorRef.token('red'), 'red') : text;
                            this.draw$_$at$current$on(rich, new CGPoint(x(side, rich.block.size.width), y), rowInk, canvas);
                            y += rich.block.size.height;
                        } else {
                            canvas.text(title, x(side, title.size.width), y, title.size.width, Align.start);
                            y += title.size.height;
                        }
                        const detail = row.detail;
                        if (detail !== null) canvas.text(detail, x(side, detail.size.width), y, detail.size.width, Align.start);
                    });
                });
            });
        },

        paintMenuIcon(name, rect, tint, canvas) {
            if (!name.startsWith('lottie:')) {
                if (this.art?.(name, canvas, rect) === true || this.hosted(name, canvas, rect, new Radii(), 'fit', tint)) return;
                if (this.images.art(name) == null && !name.startsWith('icon.')) {
                    return this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling('lottie:' + name, canvas, rect, new Radii(), 'fit', tint, tint);
                }
            }
            this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(name, canvas, rect, new Radii(), 'fit', tint, tint);
        },

        paintStripRow(menu, level, levelIndex, rowIndex, canvas) {
            const tiles = level.rows[rowIndex].item.strip;
            const cells = level.stripTileRects(rowIndex, menu.rightToLeft);
            const text = this.palette.ink$_$_(ColorRef.token('text'), 'text');
            const count = Math.min(tiles.length, cells.length);
            for (let tileIndex = 0; tileIndex < count; tileIndex++) {
                const tile = tiles[tileIndex], cell = cells[tileIndex];
                const hot = menu.hoveredStrip;
                if (hot !== null && hot.level === levelIndex && hot.row === rowIndex && hot.tile === tileIndex) {
                    canvas.fill$_$_$_$gradient$border$borderInk$dash(cell, Radii.init$_(7), text.faded(0.1));
                }
                const artRect = new CGRect(cell.midX - tile.size / 2, cell.midY - tile.size / 2, tile.size, tile.size);
                switch (tile.kind) {
                    case TileKind.media: this.media$_$_$_$_$mode$tint(tile.source, canvas, artRect, new Radii(), 'fit'); break;
                    case TileKind.image: this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(tile.source, canvas, artRect, new Radii(), 'fit', text, null); break;
                    case TileKind.icon: this.paintMenuIcon(tile.source, artRect, text, canvas); break;
                }
            }
        },

        paintSliderRow(menu, slider, item, level, levelIndex, rowIndex, place, canvas) {
            const palette = this.palette;
            const text = palette.ink$_$_(ColorRef.token('text'), 'text');
            const hot = menu.hoveredSlider;
            if (hot !== null && hot.level === levelIndex && hot.row === rowIndex) {
                canvas.fill$_$_$_$gradient$border$borderInk$dash(place.insetBy(HostMenu.inset, 1), Radii.init$_(7), text.faded(0.1));
            }
            const value = menu.sliderValue$for$slider(item, slider), frac = slider.fraction(value), midFrac = slider.fraction(slider.middle);
            const track = level.sliderTrack(rowIndex, slider, menu.rightToLeft);
            const x = (from, width) => (menu.rightToLeft ? place.maxX - from - width : place.minX + from);
            const trackX = f => (menu.rightToLeft ? track.maxX - f * track.width : track.minX + f * track.width);
            if (slider.isSpeed) {
                const gauge = new CGRect(x(HostMenu.inset + HostMenu.side, 18), place.midY - 9, 18, 18);
                this.paintSpeedGauge(frac, gauge, text, canvas);
                const bar = new CGRect(track.minX, place.midY - 2, track.width, 4);
                canvas.fill$_$_$_$gradient$border$borderInk$dash(bar, Radii.init$_(2), text.faded(0.35));
                const fillW = track.width * frac;
                if (fillW > 0) {
                    const fillRect = new CGRect(menu.rightToLeft ? bar.maxX - fillW : bar.minX, bar.minY, fillW, 4);
                    canvas.fill$_$_$_$gradient$border$borderInk$dash(fillRect, Radii.init$_(2), text);
                }
                canvas.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(trackX(midFrac) - 1, place.midY - 4, 2, 8), Radii.init$_(1), text.faded(0.85));
                canvas.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(trackX(frac) - 6, place.midY - 6, 12, 12), Radii.init$_(6), text);
                const label = Slider.formatTenths(value, 'x');
                const face = new Face(Palette.rounded, 13, Palette.weight('semibold'), true);
                const block = this.type.line(label, face, text);
                const lx = x(place.width - HostMenu.inset - HostMenu.side - 34, 34);
                canvas.text(block, menu.rightToLeft ? lx : lx + 34 - block.size.width, place.midY - block.size.height / 2, block.size.width, Align.start);
            } else {
                const iconRect = new CGRect(x(HostMenu.inset + 11, 18), place.midY - 9, 18, 18);
                const iconName = value > slider.min ? slider.icon : slider.iconOff;
                if (iconName.length !== 0) this.paintMenuIcon(iconName, iconRect, text, canvas);
                const lineInk = palette.ink$_$_(ColorRef.token('separator'), 'separator');
                canvas.fill$_$_(new CGRect(track.minX, place.midY - 1, track.width, 2), lineInk);
                for (const tick of [0.0, midFrac, 1.0]) {
                    canvas.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(trackX(tick) - 1, place.midY - 3, 2, 6), Radii.init$_(1), lineInk);
                }
                canvas.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(trackX(frac) - 3, place.midY - 5, 6, 10), Radii.init$_(3), text);
            }
        },

        paintSpeedGauge(fraction, rect, ink, canvas) {
            const cx = rect.midX, cy = rect.midY, stroke = f32(1.5 * canvas.t.magnitude);
            canvas.fill$_$_$_$gradient$border$borderInk$dash(rect, Radii.init$_(9), null, undefined, 1.5, ink);
            const angle = (fraction * 180 - 90) * Math.PI / 180;
            H.loom_path_begin();
            canvas.move(cx, cy);
            canvas.line(cx + Math.sin(angle) * 6, cy - Math.cos(angle) * 6);
            H.loom_path_stroke(u32(ink.faded(canvas.alpha).packed), stroke, u32(1), u32(1));
            canvas.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(cx - 1.75, cy - 1.75, 3.5, 3.5), Radii.init$_(1.75), ink);
        },

        paintFollowRow(menu, row, suffix, place, canvas) {
            const text = this.palette.ink$_$_(ColorRef.token('text'), 'text');
            let shown;
            if (menu.latestSlide !== null) {
                const face = new Face(Palette.rounded, 13, Palette.weight('semibold'), true);
                shown = this.type.line(Slider.formatTenths(menu.latestSlide, suffix), face, text);
            } else if (row.title !== null) {
                shown = row.title;
            } else {
                return;
            }
            canvas.text(shown, place.midX - shown.size.width / 2, place.midY - shown.size.height / 2, shown.size.width, Align.start);
        },

        glassPanel(level, root, canvas) {
            if (!(this.glass.enabled && Painter.isShift(canvas.t))) return false;
            const palette = this.palette;
            const dark = palette.isDark, frame = level.frame, radii = Radii.init$_(HostMenu.corner).clamped(frame.size);
            const look = new GlassLook();
            look.dark = dark;
            look.keyWindow = this.glass.keyWindow();
            look.radius = radii.tl;
            if (!this.glass.glass([new GlassMember(root, canvas.t.bounds(frame), look)], level.panel, undefined, null, canvas.alpha)) return false;
            canvas.fill$_$_$_$gradient$border$borderInk$dash(frame, radii, palette.ink$_$_(ColorRef.token('background'), 'background').opaque(0.35), undefined, 1, new Ink(1, 1, 1, dark ? 0.1 : 0.5));
            canvas.fill$_$_$_$gradient$border$borderInk$dash(frame.insetBy(-0.5, -0.5), Radii.init$_(radii.tl + 0.5), null, undefined, 0.5, new Ink(0, 0, 0, dark ? 0.85 : 0.2));
            return true;
        },
    });

    Object.defineProperty(Screen.prototype, 'top', {
        configurable: true,
        get() { return this.enclosing?.top ?? this; },
    });
    Object.defineProperty(Screen.prototype, 'hostMenu', {
        configurable: true,
        get() { const m = this.painter.hostMenu; return m instanceof HostMenu ? m : null; },
    });

    function showMenu(values, placement = null, hover = null, slide = null, more = null, picked) {
        const top = this.top;
        const anchor = placement == null ? null : this.menuAnchorRect(placement.trailingAnchor);
        const menu = HostMenu.init$_$from$at$anchor$placement$in$type$clock$hover$slide$more$done(Item.read(values), this, this.placement.apply$_(this.menuPoint),
            anchor, placement, top.viewport, top.type, top.clock, hover, slide, more, value => {
                top.painter.hostMenu = null;
                H.loom_host_redraw();
                picked(value);
            });
        if (menu === null) return false;
        top.present(menu);
        return true;
    }

    Object.assign(Screen.prototype, {
        menuAnchorRect(id) {
            const find = e => {
                if (e.style.hidden) return null;
                if (e.style.id === id) return e;
                for (const c of e.children) {
                    if (!e.hostsChosenAlternative(c)) continue;
                    const hit = find(c);
                    if (hit !== null) return hit;
                }
                return null;
            };
            const target = find(this.runtime.root);
            if (target === null) return null;
            return this.window(target).then(this.placement).bounds(new CGRect(0, 0, target.frame.size.width, target.frame.size.height));
        },

        showMenu$_$placement$hover$slide$more$picked: showMenu,
        showMenu$_$placement$hover: showMenu,

        updateMenu(values) {
            const menu = this.top.hostMenu;
            if (menu === null || menu.opener !== this) return;
            menu.update(Item.read(values));
            H.loom_host_redraw();
        },

        cancelTabs() {
            if (this.painter.tabs?.cancel(this) === true) H.loom_host_redraw();
            for (const child of this.nestedScreens) child.cancelTabs();
        },

        closeStaleMenu() {
            const active = Screen.isWindowActive(), left = this.wasActive && !active;
            this.wasActive = active;
            if (left) {
                this.closeEditMenus();
                this.cancelTabs();
            }
            const menu = this.painter.hostMenu;
            if (menu == null) return;
            const opened = menu.opener == null ? null : this.contains(menu.opener);
            if (!((left && !menu.staysInBackground) || opened !== true)) return;
            menu.finish(null);
        },

        closeEditMenus() {
            if (this.painter.menu != null) {
                this.painter.menu = null;
                H.loom_host_redraw();
            }
            for (const screen of this.nestedScreens) screen.closeEditMenus();
        },

        contains(screen) { return screen === this || this.nestedScreens.some(s => s.contains(screen)); },
    });

    Screen.implementMenu = function (registry) {
        const Kind = LoomFunction.Kind;
        if (registry.function$_$kind('ui.menu', Kind.action) !== null) {
            registry.implementAction('ui.menu', (args, call) => {
                const screen = call.origin instanceof Screen ? call.origin : null;
                if (screen === null || !(args.length > 1)) return;
                const items = args[1].asList;
                if (items === null) return;
                const hoverName = args.length > 2 ? args[2].text : '';
                const options = args.length > 3 ? args[3].fields : null;
                const named = name => {
                    const s = options?.get(name)?.asString ?? null;
                    return s === null || s.length === 0 ? null : s;
                };
                const slideName = named('slide');
                const moreName = named('more');
                const hover = hoverName.length === 0 ? null : value => call.send(hoverName, [value]);
                const slide = (item, slider, value, final) => {
                    if (slideName !== null) {
                        call.send(slideName, [item.id, Value.double(value), Value.bool(final)]);
                    } else if (slider.onChange !== null) {
                        call.send(slider.onChange, [Value.double(value), Value.bool(final)]);
                    }
                };
                const more = moreName === null ? null : value => call.send(moreName, [value]);
                const shown = screen.showMenu$_$placement$hover$slide$more$picked(items, options === null ? null : Placement.parse(options), hover, slide, more, value => {
                    if (value !== null) call.send(args[0].text, [value]);
                    const close = options?.get('close')?.asString ?? null;
                    if (close !== null && close.length !== 0) call.send(close, []);
                });
                const open = options?.get('open')?.asString ?? null;
                if (shown && open !== null && open.length !== 0) call.send(open, []);
            });
        }
        if (registry.function$_$kind('ui.menu', Kind.async) !== null) {
            registry.implementAsync('ui.menu', (args, call) => {
                call.waiveTimeout();
                const screen = call.origin instanceof Screen ? call.origin : null;
                const items = args.length > 0 ? args[0].asList : null;
                if (screen === null || items === null) return call.reply(Value.null);
                const slide = (_, slider, value, final) => {
                    if (slider.onChange !== null) call.send(slider.onChange, [Value.double(value), Value.bool(final)]);
                };
                if (!screen.showMenu$_$placement$hover$slide$more$picked(items, null, null, slide, null, value => call.reply(value ?? Value.null))) return call.reply(Value.null);
            });
        }
        if (registry.function$_$kind('ui.menuUpdate', Kind.action) !== null) {
            registry.implementAction('ui.menuUpdate', (args, call) => {
                const items = args.length > 0 ? args[0].asList : null;
                if (items !== null && call.origin instanceof Screen) call.origin.updateMenu(items);
            });
        }
    };
}
