import { CGPoint, CGRect } from '../core/geometry.js';
import { eq } from '../core/swift.js';
import { MetalGlassUniforms, MetalGlassElement } from '../core/MetalGlassModel.js';
import { MetalGlassPathSDF } from '../core/MetalGlassPathSDF.js';
import { GlassProgramDrawing } from '../core/GlassProgramDrawing.js';
import { GlassProgramFrame, GlassProgramShape, GlassProgramGlass, GlassProgramPress } from '../core/GlassProgramBuilder.js';
import { GlassSceneLayout } from '../core/GlassSceneLayout.js';
import { GlassHost, GlassSetting, GlassBackend } from './Glass.js';
import { H, boolResult } from './host.js';

const glassBox = r => [r.minX, r.minY, r.width, r.height];
const rectOf = b => new CGRect(b[0], b[1], b[2], b[3]);

export class GlassMember {
    constructor(fields) {
        this.element = null;
        this.rect = CGRect.zero;
        this.look = null;
        this.path = null;
        this.press = null;
        if (fields) Object.assign(this, fields);
    }

    clone() { return new GlassMember({ element: this.element, rect: this.rect, look: this.look.clone(), path: this.path, press: this.press }); }

    sharesPass(other) {
        const shared = this.look.clone();
        shared.radius = other.look.radius;
        const side = Math.min(this.rect.width, this.rect.height), otherSide = Math.min(other.rect.width, other.rect.height);
        return shared.equals(other.look) && Math.abs(side - otherSide) < 0.01 && this.path === null && other.path === null;
    }
}

export class GlassKey {
    constructor(fields) {
        this.numbers = [];
        this.text = [];
        this.paths = [];
        if (fields) Object.assign(this, fields);
    }
    clone() { return new GlassKey({ numbers: this.numbers.slice(), text: this.text.slice(), paths: this.paths.slice() }); }
    equals(o) { return o instanceof GlassKey && eq(this.numbers, o.numbers) && eq(this.text, o.text) && eq(this.paths, o.paths); }
}

export class GlassCacheID {
    constructor(fields) {
        this.element = fields.element;
        this.part = fields.part;
    }
    equals(o) { return o instanceof GlassCacheID && this.element === o.element && this.part === o.part; }
}

export class GlassRenderer {
    static gamma = 2.2;
    static groupLimit = 4096.0;

    constructor() {
        this.send = bytes => bytes.length >= 32 && boolResult(H.loom_glass({ data: bytes, length: bytes.length }));
        this.keyWindow = () => GlassHost.capturing || boolResult(H.loom_host_active());
        this.builds = 0;
        this.paints = 0;
        this.cache = new Map();
        this.frame = 0;
        this.captures = false;
        this.refused = false;
    }

    capture(body) {
        const outer = { captures: this.captures, refused: this.refused };
        this.captures = true;
        this.refused = false;
        body();
        const holds = !this.refused;
        this.captures = outer.captures;
        this.refused = outer.refused || this.refused;
        return holds;
    }

    get enabled() { return GlassSetting.active === GlassBackend.gpui; }

    begin() { this.frame += 1; }

    end() {
        for (const [element, parts] of [...this.cache]) {
            for (const [part, kept] of [...parts]) if (kept.frame !== this.frame) parts.delete(part);
            if (parts.size === 0) this.cache.delete(element);
        }
    }

    draw(id, key, build) {
        if (this.captures) {
            this.refused = true;
            return false;
        }
        key = key.clone();
        key.numbers.push(GlassHost.size.width, GlassHost.size.height, GlassHost.scale);
        let parts = this.cache.get(id.element);
        const kept = parts?.get(id.part);
        let bytes;
        if (kept !== undefined && kept.key.equals(key)) {
            bytes = kept.bytes;
        } else {
            this.builds += 1;
            bytes = build();
        }
        if (parts === undefined) this.cache.set(id.element, parts = new Map());
        parts.set(id.part, { key, bytes, frame: this.frame });
        if (bytes == null) return false;
        if (bytes.length === 0) return true;
        this.paints += 1;
        return this.send(bytes);
    }

    static get canvas() { return [GlassHost.size.width, GlassHost.size.height]; }

    static get visible() { return new CGRect(0, 0, GlassHost.size.width, GlassHost.size.height); }

    static program(plan, build) {
        return GlassProgramDrawing.encode(GlassProgramFrame.window(plan.rootPixels), build);
    }

    glass(members, id, tier = 0, spacing, opacity) {
        members = members.filter(m => m.rect.width >= 1 && m.rect.height >= 1).slice(0, MetalGlassUniforms.maxElements);
        if (members.length === 0 || !(GlassHost.size.width >= 1) || !(GlassHost.size.height >= 1)) return false;
        const key = new GlassKey({ numbers: [spacing ?? -2, opacity], text: [] });
        for (const m of members) {
            key.numbers.push(m.rect.minX, m.rect.minY, m.rect.width, m.rect.height, ...m.look.numbers);
            if (m.press !== null) key.numbers.push(...m.press.pictureNumbers);
            key.paths.push(m.path);
        }
        return this.draw(new GlassCacheID({ element: id, part: spacing == null ? 0 : tier === 0 ? 1 : 3 + tier }), key,
            () => GlassRenderer.build(members, spacing, opacity));
    }

    static radius(m) {
        return Math.max(0, Math.min(m.look.radius * (m.press?.scale ?? 1), Math.min(m.rect.width, m.rect.height) / 2));
    }

    static build(members, spacing, opacity) {
        const look = members[0].look.clone();
        look.contentLensing = false;
        const scale = GlassHost.scale;
        const hasPath = members.some(m => m.path !== null);
        const layout = new GlassSceneLayout(look, spacing ?? -1, members.length === 1);
        for (const member of members) {
            if (member.path !== null) layout.add(member.path.box);
            else layout.add(member.rect, member.look.radius * (member.press?.scale ?? 1));
        }
        const planned = layout.plan(GlassHost.size, scale, GlassRenderer.gamma, members[0].press?.scale ?? 1,
            hasPath ? members.length : 0, look.clip && hasPath, GlassRenderer.groupLimit);
        if (planned == null) return layout.union.insetBy(-64, -64).intersects(GlassRenderer.visible) ? null : [];
        const plan = planned.core, group = planned.group;
        const origin = new CGPoint(plan.canvas[0], plan.canvas[1]);
        let shape;
        if (hasPath && !layout.single) {
            if (group == null) return null;
            const parts = [];
            for (let i = 0; i < Math.min(members.length, group.rects.length); i++) {
                const member = members[i], box = group.rects[i];
                if (member.path !== null) {
                    parts.push({ path: member.path, rect: rectOf(box), rounded: null });
                } else {
                    const element = new MetalGlassElement(glassBox(member.rect), GlassRenderer.radius(member));
                    parts.push({ path: null, rect: plan.localRect(box), rounded: plan.roundedMember(element) });
                }
            }
            const built = GlassProgramDrawing.shape(null, plan.localRect(group.rect), look.dark, parts, layout.smoothness, group.clamp,
                (path, rect) => path?.outline(rect, origin, scale) ?? null);
            if (built == null) return null;
            shape = built;
        } else if (members.length === 1 && members[0].path !== null) {
            const path = members[0].path;
            const image = rectOf(MetalGlassPathSDF.imageRect(glassBox(path.box), look.dark));
            if (!(image.width * scale <= GlassRenderer.groupLimit && image.height * scale <= GlassRenderer.groupLimit)) return null;
            const built = GlassProgramDrawing.shape(path, image, look.dark, [], 0, 0, (p, rect) => p.outline(rect, origin, scale));
            if (built == null) return null;
            shape = built;
        } else {
            shape = GlassProgramShape.analytic;
        }
        const presses = [];
        for (const m of members) if (m.press !== null) presses.push(new GlassProgramPress(m.press, m.rect, GlassRenderer.radius(m), m.look.dark));
        return GlassRenderer.program(plan, b => b.glass(new GlassProgramGlass(plan, shape, null, null, opacity < 1 ? opacity : null, presses)));
    }
}
