import { CGSize } from './geometry.js';
import { K } from './Value.js';
import { LoomPointerTransformSpec, LoomPointerTransformState } from './PointerTransform.js';

const smin = (x, y) => (y < x ? y : x);

export class LoomPointerTransformBinding {
    constructor(layer, reference, specification, colors = []) {
        this.layer = layer;
        this.reference = reference;
        this.specification = specification;
        this.spec = new LoomPointerTransformSpec(specification);
        this.state = new LoomPointerTransformState();
        this.transform = null;
        this.shiftVisible = false;
        this.colors = colors;
        this.paletteGeneration = null;
        this.lastAppliedBackgroundColor = null;
        this.rollPending = false;
    }

    get hasColors() { return this.colors.length !== 0; }
    get shaderArgument() { return this.spec.shaderArgument; }
    get argument() { return this.state.argument(this.spec); }
    get color() {
        const i = this.state.colorIndex(this.spec, this.colors.length);
        return i === null ? null : this.colors[i];
    }

    replacePalette(colors, generation) {
        this.colors = colors;
        this.paletteGeneration = generation;
    }

    shaderDue(throttled) { return this.state.shaderDue(this.spec, throttled); }

    get referenceId() { return this.reference?.style.id ?? null; }

    compose(size, backingScale) {
        const result = this.state.compose(this.spec, size, backingScale);
        this.shiftVisible = result.shiftVisible;
        this.transform = result.transform;
    }
}

export const LoomPointerTransformHost = Object.freeze({
    protocol: 'LoomPointerTransformHost',
    requirements: Object.freeze(['isAttached', 'input', 'framePeriod', 'startFrames', 'commit', 'contentPoint', 'metrics', 'apply', 'posesChanged']),
});

export class LoomPointerTransformDriver {
    constructor(host, frozen) {
        this.host = host;
        this.bindings = new Map();
        this.stopFrames = null;
        this.point = null;
        this.rolls = new Map();
        this.frozen = frozen;
        this.accessibilityMonitor = host.input.onAccessibilityChange(() => {
            if (!this.host.input.reducesMotion) return;
            this.reset();
        });
    }

    deinit() {
        this.accessibilityMonitor?.cancel();
        this.stopFrames?.();
    }

    get isEmpty() { return this.bindings.size === 0; }

    binding(layer) { return this.bindings.get(layer) ?? null; }

    bind(binding, controls, layer) {
        binding.state.apply(controls);
        const reference = binding.referenceId;
        const previous = this.binding(layer);
        let peer = previous !== null && previous.referenceId === reference ? previous : null;
        if (peer === null) {
            for (const b of this.bindings.values()) {
                if (reference !== null && b.referenceId === reference) { peer = b; break; }
            }
        }
        if (peer !== null) binding.state.adopt(peer.state);
        this.bindings.set(layer, binding);
        if (reference !== null) {
            const roll = this.rolls.get(reference);
            if (roll !== undefined) binding.state.setRoll(roll);
        }
        this.aim(binding);
        this.compose(binding);
        this.startIfNeeded();
        this.host.apply(binding, false);
    }

    update(binding, controls) {
        const changed = binding.state.apply(controls);
        if (changed.aims) {
            this.aim(binding);
            this.startIfNeeded();
        }
        if (changed.rolls) {
            if (this.stopFrames !== null) {
                binding.rollPending = true;
            } else {
                this.compose(binding);
                this.host.apply(binding, false);
                this.host.posesChanged();
            }
        }
        if (binding.spec.dependsOnSize) {
            this.compose(binding);
            this.host.apply(binding, false);
        } else if (binding.hasColors) {
            this.host.apply(binding, false);
        }
    }

    remove(layer) {
        this.bindings.delete(layer);
        if (this.bindings.size === 0) this.stop();
    }

    setRoll(roll, reference) {
        if (roll === 0) this.rolls.delete(reference); else this.rolls.set(reference, roll);
        const changed = [];
        for (const binding of this.bindings.values()) {
            if (binding.referenceId === reference && binding.state.setRoll(roll)) changed.push(binding);
        }
        if (changed.length === 0) return;
        if (this.stopFrames !== null) {
            for (const binding of changed) binding.rollPending = true;
            return;
        }
        this.settle(changed);
    }

    move(point) {
        this.point = point;
        if (this.frozen) return;
        for (const binding of this.bindings.values()) this.aim(binding);
        this.startIfNeeded();
    }

    setFrozen(value) {
        if (this.frozen === value) return;
        this.frozen = value;
        if (value) {
            this.stop();
        } else {
            this.move(this.point);
        }
    }

    reset() {
        this.point = null;
        this.stop();
        this.host.commit(false, () => {
            for (const binding of this.bindings.values()) {
                binding.state.reset();
                this.compose(binding);
                this.host.apply(binding, false);
            }
        });
    }

    aim(binding) {
        binding.state.target = { x: 0, y: 0, z: 0 };
        const point = this.point, reference = binding.reference;
        if (binding.state.suspended || point === null || reference == null) return;
        const style = reference.style;
        if (style.hidden || style.disabled) return;
        let local = point;
        const parent = reference.parent;
        if (parent != null) {
            const converted = this.host.contentPoint(point, parent);
            if (converted == null) return;
            local = converted;
        }
        binding.state.aimNormalized(local, reference.frame);
    }

    compose(binding) {
        const metrics = binding.layer != null ? this.host.metrics(binding.layer) : { size: CGSize.zero, scale: 2 };
        binding.compose(metrics.size, metrics.scale);
    }

    settle(changed) {
        this.host.commit(true, () => {
            for (const binding of changed) {
                binding.rollPending = false;
                this.compose(binding);
                this.host.apply(binding, false);
            }
        });
        this.host.posesChanged();
    }

    startIfNeeded() {
        if (this.frozen || this.stopFrames !== null || !this.host.isAttached) return;
        let anyMoving = false;
        for (const b of this.bindings.values()) if (b.state.moving) { anyMoving = true; break; }
        if (!anyMoving || this.host.input.reducesMotion) return;
        this.stopFrames = this.host.startFrames(dt => this.step(dt));
    }

    stop() {
        const old = this.stopFrames;
        this.stopFrames = null;
        old?.();
        const pending = [...this.bindings.values()].filter(b => b.rollPending);
        if (pending.length === 0) return;
        this.settle(pending);
    }

    step(dt) {
        if (!this.host.isAttached) return this.stop();
        const period = this.host.framePeriod;
        const seconds = smin(0.1, dt > 0 ? dt : period > 0 ? period : 1 / 60);
        let moving = false;
        this.host.commit(true, () => {
            for (const binding of this.bindings.values()) {
                if (!(binding.state.moving || binding.rollPending)) continue;
                binding.rollPending = false;
                if (binding.state.moving) binding.state.step(binding.spec, seconds);
                this.compose(binding);
                this.host.apply(binding, true);
                if (binding.state.moving) moving = true;
            }
        });
        if (!moving) this.stop();
        this.host.posesChanged();
    }
}

export function install() {
    LoomPointerTransformSpec.reference = function (specification, element) {
        if (specification.k !== K.record) return null;
        const id = specification.v.get('reference')?.asString ?? null;
        if (id === null) return element;
        let candidate = element;
        while (candidate != null && candidate.style.id !== id) candidate = candidate.parent;
        return candidate ?? null;
    };
}
