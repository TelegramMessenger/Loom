import { CGPoint } from '../core/geometry.js';
import { PropKey } from '../core/Document.js';
import { Value } from '../core/Value.js';
import { ColorRef } from '../core/Style.js';
import { LoomPointerTransformControls, LoomPointerTransformSpec, LoomPointerTransformState } from '../core/PointerTransform.js';
import { Affine } from './Affine.js';
import { Painter } from './Painter.js';
import { PinnedRow } from './PinnedHeaders.js';

class Tilt {
    constructor(matrix, color, visible, moving) {
        this.matrix = matrix;
        this.color = color;
        this.visible = visible;
        this.moving = moving;
    }
    clone() { return new Tilt(this.matrix, this.color, this.visible, this.moving); }
}

class Binding {
    constructor(e) {
        this.element = e;
        this.link = e.link;
        this.reference = null;
        this.value = Value.null;
        this.rest = Value.null;
        this.controls = new LoomPointerTransformControls();
        this.spec = new LoomPointerTransformSpec(Value.null);
        this.state = new LoomPointerTransformState();
        this.colors = [];
        this.generation = -1;
        this.paint = 0;
        this.ran = false;
    }
}

export class PointerTilts {
    static Tilt = Tilt;

    constructor(document) {
        this.nodes = new Set();
        document.nodes.forEach((node, index) => {
            if (node.props.some(p => p.key === PropKey.pointerTransform)) this.nodes.add(index);
        });
        this.bindings = new Map();
        this.targets = new Map();
        this.paint = 0;
        this.time = 0.0;
        this.elapsed = 0.0;
        this.reducesMotion = false;
        this.specifications = 0;
        this.pointer = null;
        this.scale = 1.0;
    }

    get isEmpty() { return this.nodes.size === 0; }

    begin(time, reducesMotion) {
        if (this.nodes.size === 0) return;
        for (const [id, binding] of this.bindings) if (binding.paint !== this.paint) this.bindings.delete(id);
        this.targets.clear();
        this.paint += 1;
        this.elapsed = Math.min(0.1, Math.max(0, time - this.time));
        this.time = time;
        this.reducesMotion = reducesMotion;
    }

    tilt(e, palette, generation) {
        if (this.nodes.size === 0 || !this.nodes.has(e.node)) return null;
        const fields = e.style.pointerTransform.asRecord;
        if (fields === null) return null;
        const reference = PointerTilts.reference(e, fields.get('reference')?.asString ?? null);
        if (reference === null) return null;
        const binding = this.bind(e, reference);
        if (!binding.value.equals(e.style.pointerTransform) || binding.generation !== generation) {
            const { specification: rest, controls } = LoomPointerTransformControls.split(e.style.pointerTransform);
            binding.value = e.style.pointerTransform;
            binding.controls = controls;
            if (!binding.rest.equals(rest) || binding.generation !== generation) {
                binding.rest = rest;
                binding.spec = new LoomPointerTransformSpec(rest);
                binding.colors = PointerTilts.colors(fields.get('colors'), palette);
                binding.generation = generation;
                this.specifications += 1;
            }
        }
        binding.state.apply(binding.controls);
        this.advance(binding, reference);
        const state = binding.state, spec = binding.spec, anchor = e.style.transformAnchor;
        const pose = state.compose(spec, e.frame.size, this.scale);
        const index = state.colorIndex(spec, binding.colors.length);
        return new Tilt(pose.transform == null ? null : PointerTilts.flat(pose.transform, e.frame.size, anchor, spec.rotate !== 0),
            index == null ? null : binding.colors[index],
            pose.shiftVisible || !spec.hidesWithoutShift, state.moving);
    }

    static reference(e, id) {
        if (id === null) return e;
        let node = e;
        while (node != null && node.style.id !== id) node = node.parent;
        return node ?? null;
    }

    static colors(value, palette) {
        const items = value?.asList ?? null;
        if (items === null || items.length > 4096) return [];
        const inks = [];
        for (const item of items) {
            const ref = ColorRef.init$_(item);
            const ink = ref === null ? null : palette.ink$_(ref);
            if (ink !== null) inks.push(ink);
        }
        return inks.length === items.length ? inks : [];
    }

    bind(e, reference) {
        const known = this.bindings.get(e);
        if (known !== undefined && known.element === e && known.link === e.link && known.reference === reference) return known;
        const made = new Binding(e);
        let peer;
        for (const b of this.bindings.values()) {
            if (b.reference === reference) {
                peer = b;
                break;
            }
        }
        if (peer !== undefined) {
            made.state.adopt(peer.state);
            made.ran = peer.ran && peer.paint !== this.paint;
        }
        made.reference = reference;
        this.bindings.set(e, made);
        return made;
    }

    advance(binding, reference) {
        if (binding.paint === this.paint) return;
        binding.paint = this.paint;
        if (this.reducesMotion) {
            binding.state.reset();
        } else {
            binding.state.target = binding.state.suspended ? new LoomPointerTransformState().target : this.target(reference);
            if (binding.ran && binding.state.moving) binding.state.step(binding.spec, this.elapsed);
        }
        binding.ran = binding.state.moving;
    }

    target(reference) {
        const known = this.targets.get(reference);
        if (known !== undefined) return known;
        const state = new LoomPointerTransformState();
        const pointer = this.pointer;
        if (pointer !== null && !reference.style.hidden && !reference.style.disabled) {
            const parent = reference.layoutParent;
            const point = parent != null ? (Painter.content(parent).inverse?.apply$_(pointer) ?? null) : pointer;
            if (point !== null) state.aimNormalized(new CGPoint(point.x, point.y - PinnedRow.shift(reference)), reference.frame);
        }
        this.targets.set(reference, state.target);
        return state.target;
    }

    static flat(m, size, anchor, turns) {
        const w = size.width, h = size.height, ax = w * anchor.x, ay = h * anchor.y;
        const project = (x, y) => {
            const k = Math.max(0.01, x * m.m14 + y * m.m24 + m.m44);
            return { x: (x * m.m11 + y * m.m21 + m.m41) / k, y: (x * m.m12 + y * m.m22 + m.m42) / k };
        };
        if (!(w > 0 && h > 0)) return Affine.translation(m.m41, m.m42);
        const a = project(-ax, -ay), b = project(w - ax, -ay), c = project(-ax, h - ay), d = project(w - ax, h - ay);
        const out = new Affine({ a: (b.x + d.x - a.x - c.x) / (2 * w), b: (b.y + d.y - a.y - c.y) / (2 * w), c: (c.x + d.x - a.x - b.x) / (2 * h), d: (c.y + d.y - a.y - b.y) / (2 * h) });
        if (!turns) {
            out.b = 0;
            out.c = 0;
        }
        const x = w / 2, y = h / 2;
        out.tx = (a.x + b.x + c.x + d.x) / 4 + ax - out.a * x - out.c * y;
        out.ty = (a.y + b.y + c.y + d.y) / 4 + ay - out.b * x - out.d * y;
        return out;
    }
}
