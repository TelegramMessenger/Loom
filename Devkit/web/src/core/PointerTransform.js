import { CGPoint } from './geometry.js';
import { K, Value } from './Value.js';
import { LoomRecord } from './Record.js';
import { LoomTransform3D } from '../geometry/Transform3D.js';
import { rounded, intTrunc, idiv } from './swift.js';
import { hypot } from './DiscPlacement.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);
const f32 = Math.fround;

const zero3 = () => ({ x: 0, y: 0, z: 0 });
const same3 = (a, b) => a.x === b.x && a.y === b.y && a.z === b.z;
const isZero3 = (a) => a.x === 0 && a.y === 0 && a.z === 0;

let controlFields = null;

export class LoomPointerTransformControls {
    static get fields() { return controlFields ??= new Set(['roll', 'suspended', 'frozen']); }

    constructor(roll = 0, suspended = false, frozen = false) {
        this.roll = roll;
        this.suspended = suspended;
        this.frozen = frozen;
    }

    clone() { return new LoomPointerTransformControls(this.roll, this.suspended, this.frozen); }
    equals(o) { return o instanceof LoomPointerTransformControls && this.roll === o.roll && this.suspended === o.suspended && this.frozen === o.frozen; }

    static split(specification) {
        const fields = LoomPointerTransformControls.fields;
        if (specification.k !== K.record || ![...fields].some(f => specification.v.get(f) !== null)) {
            return { specification, controls: new LoomPointerTransformControls() };
        }
        const record = specification.v;
        const controls = new LoomPointerTransformControls();
        const roll = record.get('roll')?.asDouble ?? null;
        if (roll !== null && Number.isFinite(roll)) controls.roll = smin(Math.PI, smax(-Math.PI, roll));
        controls.suspended = record.get('suspended')?.isTruthy ?? false;
        controls.frozen = record.get('frozen')?.isTruthy ?? false;
        const rest = new Map();
        const keys = record.keys;
        for (let i = 0; i < keys.length; i++) if (!fields.has(keys[i])) rest.set(keys[i], record.values[i]);
        return { specification: Value.record(new LoomRecord(rest)), controls };
    }
}

export class LoomPointerTransformSpec {
    constructor(specification) {
        const record = specification.k === K.record ? specification.v : null;
        const number = (name, fallback, lower, upper) => {
            const n = record?.get(name)?.asDouble ?? null;
            if (n === null || !Number.isFinite(n)) return fallback;
            return smin(upper, smax(lower, n));
        };
        this.pitch = number('pitch', 0, -180, 180) * Math.PI / 180;
        this.yaw = number('yaw', 0, -180, 180) * Math.PI / 180;
        this.perspective = number('perspective', 0, 0, 65536);
        this.depth = number('translateZ', 0, -4096, 4096);
        this.scale = number('scale', 1, 0.01, 16);
        this.parallaxX = number('parallaxX', 0, -4096, 4096);
        this.parallaxY = number('parallaxY', 0, -4096, 4096);
        this.spring = number('returnSpring', 0.3, 0, 4);
        const origin = record?.get('origin') ?? null;
        const items = origin !== null && origin.k === K.list ? origin.v : null;
        const ox = items !== null && items.length === 2 ? items[0].asDouble : null;
        const oy = items !== null && items.length === 2 ? items[1].asDouble : null;
        if (ox !== null && oy !== null && Number.isFinite(ox) && Number.isFinite(oy)) {
            this.origin = new CGPoint(smin(4, smax(-4, ox)), smin(4, smax(-4, oy)));
        } else {
            this.origin = null;
        }
        this.fit = record?.get('fit')?.isTruthy ?? false;
        this.thickness = number('thickness', 0, -4096, 4096);
        this.shift = record?.get('shift')?.isTruthy ?? false;
        const threshold = record?.get('shiftOpacity')?.asDouble ?? null;
        this.shiftOpacity = threshold !== null && Number.isFinite(threshold) ? smax(0, threshold) : null;
        this.rotate = number('rotate', 0, -720, 720) * Math.PI / 180;
        this.raw = record?.get('raw')?.isTruthy ?? false;
        const argument = number('shaderArgument', -1, -1, 8);
        this.shaderArgument = argument >= 0 && argument < 8 && rounded(argument) === argument ? intTrunc(argument) : null;
        const shaderFps = number('shaderFps', 0, 0, 480);
        this.shaderInterval = shaderFps > 0 ? 1 / shaderFps : 0;
        this.colorAxis = number('colorAxis', 0, 0, 1) >= 0.5 ? 1 : 0;
    }

    equals(o) {
        if (!(o instanceof LoomPointerTransformSpec)) return false;
        for (const key of Object.keys(this)) {
            const a = this[key], b = o[key];
            if (a instanceof CGPoint || b instanceof CGPoint) {
                if (a === null || b === null ? a !== b : !a.equals(b)) return false;
            } else if (a !== b) return false;
        }
        return true;
    }

    get dependsOnSize() { return this.origin !== null || this.fit || this.thickness !== 0 || this.shiftOpacity !== null; }
    get hidesWithoutShift() { return this.shiftOpacity !== null; }
}

export class LoomPointerTransformResult {
    constructor(transform, shiftVisible) {
        this.transform = transform;
        this.shiftVisible = shiftVisible;
    }

    equals(o) {
        return o instanceof LoomPointerTransformResult && this.shiftVisible === o.shiftVisible
            && (this.transform === null || o.transform === null ? this.transform === o.transform : this.transform.equals(o.transform));
    }
}

export class LoomPointerTransformState {
    constructor() {
        this.pose = zero3();
        this.velocity = zero3();
        this.target = zero3();
        this.hostRoll = 0;
        this.documentRoll = 0;
        this.roll = 0;
        this.suspended = false;
        this.frozen = false;
        this.shaderElapsed = 0;
    }

    clone() {
        const s = Object.assign(new LoomPointerTransformState(), this);
        s.pose = { ...this.pose };
        s.velocity = { ...this.velocity };
        s.target = { ...this.target };
        return s;
    }

    equals(o) {
        return o instanceof LoomPointerTransformState && same3(this.pose, o.pose) && same3(this.velocity, o.velocity) && same3(this.target, o.target)
            && this.hostRoll === o.hostRoll && this.documentRoll === o.documentRoll && this.roll === o.roll
            && this.suspended === o.suspended && this.frozen === o.frozen && this.shaderElapsed === o.shaderElapsed;
    }

    get moving() { return !this.frozen && (!same3(this.pose, this.target) || !isZero3(this.velocity)); }

    reset() {
        this.target = zero3();
        this.velocity = zero3();
        this.pose = zero3();
    }

    adopt(other) {
        this.pose = { ...other.pose };
        this.velocity = { ...other.velocity };
    }

    setRoll(value) {
        this.hostRoll = Number.isFinite(value) ? smin(Math.PI, smax(-Math.PI, value)) : 0;
        return this.sumRolls();
    }

    sumRolls() {
        const value = smin(Math.PI, smax(-Math.PI, this.hostRoll + this.documentRoll));
        if (value === this.roll) return false;
        this.roll = value;
        return true;
    }

    apply(controls) {
        const aims = this.suspended !== controls.suspended || this.frozen !== controls.frozen;
        this.suspended = controls.suspended;
        this.frozen = controls.frozen;
        this.documentRoll = controls.roll;
        return { aims, rolls: this.sumRolls() };
    }

    aimNormalized(localPoint, frame) {
        if (!(frame.width > 0 && frame.height > 0 && frame.contains(localPoint))) {
            this.target = zero3();
            return;
        }
        this.target = { x: (localPoint.x - frame.midX) * 2 / frame.width, y: (localPoint.y - frame.midY) * 2 / frame.height, z: 1 };
    }

    shaderDue(spec, throttled) {
        if (!(throttled && spec.shaderInterval > 0 && this.moving)) {
            this.shaderElapsed = 0;
            return true;
        }
        if (!(this.shaderElapsed + 0.001 >= spec.shaderInterval)) return false;
        this.shaderElapsed = smin(this.shaderElapsed - spec.shaderInterval, spec.shaderInterval);
        return true;
    }

    step(spec, dt) {
        this.shaderElapsed += dt;
        const pose = this.pose, target = this.target, velocity = this.velocity;
        const delta = { x: target.x - pose.x, y: target.y - pose.y, z: target.z - pose.z };
        if (target.z === 0 && spec.spring > 0) {
            const omega = 2 * Math.PI / smax(0.01, spec.spring);
            const decay = Math.exp(-omega * dt);
            const slope = { x: velocity.x + omega * pose.x, y: velocity.y + omega * pose.y, z: velocity.z + omega * pose.z };
            const p = { x: (pose.x + slope.x * dt) * decay, y: (pose.y + slope.y * dt) * decay, z: (pose.z + slope.z * dt) * decay };
            const v = {
                x: (velocity.x - omega * slope.x * dt) * decay,
                y: (velocity.y - omega * slope.y * dt) * decay,
                z: (velocity.z - omega * slope.z * dt) * decay,
            };
            this.pose = p;
            this.velocity = v;
            let m = smax(smax(Math.abs(p.x), Math.abs(p.y)), Math.abs(p.z));
            for (const r of [Math.abs(v.x), Math.abs(v.y), Math.abs(v.z)]) if (r >= m) m = r;
            if (m < 0.0005) {
                this.reset();
                return;
            }
        } else {
            const blend = 1 - Math.pow(target.z === 0 ? 0.9 : 0.8, dt * 60);
            this.pose = {
                x: Math.abs(delta.x) < 0.0005 ? target.x : pose.x + delta.x * blend,
                y: Math.abs(delta.y) < 0.0005 ? target.y : pose.y + delta.y * blend,
                z: Math.abs(delta.z) < 0.005 ? target.z : pose.z + delta.z * (1 - Math.pow(0.9, dt * 60)),
            };
            this.velocity = zero3();
        }
    }

    pitchAngle(spec) { return -spec.pitch * this.pose.y * this.pose.z; }

    yawAngle(spec) { return spec.yaw * this.pose.x * this.pose.z + (spec.yaw !== 0 ? this.roll : 0); }

    argument(spec) {
        const pose = this.pose;
        const x = spec.raw ? pose.x : pose.x * pose.z;
        const y = spec.raw ? pose.y : pose.y * pose.z;
        return { x: f32(x), y: f32(y), z: f32(pose.z), w: f32(this.roll) };
    }

    colorIndex(spec, count) {
        if (!(count > 0)) return null;
        const arg = this.argument(spec);
        const value = spec.colorAxis === 0 ? arg.x : arg.y;
        const position = rounded(f32(f32(value + 1) * f32(f32(count - 1) / 2)));
        if (!Number.isFinite(position)) return idiv(count, 2);
        return intTrunc(smin(f32(count - 1), smax(0, position)));
    }

    compose(spec, size, backingScale) {
        const pose = this.pose;
        const x = pose.x * pose.z;
        const y = pose.y * pose.z;
        const rolled = spec.yaw !== 0 ? this.roll : 0;
        const angleX = -spec.pitch * y;
        const angleY = spec.yaw * x + rolled;
        let matrix = LoomTransform3D.identity;
        if (spec.perspective > 0) {
            const strength = smax(pose.z, rolled !== 0 ? 1 : 0);
            matrix.m34 = -strength / smax(1, spec.perspective);
            const origin = spec.origin;
            if (origin !== null) {
                matrix.m31 = (origin.x - 0.5) * size.width * matrix.m34;
                matrix.m32 = (origin.y - 0.5) * size.height * matrix.m34;
            }
        }
        if (spec.pitch !== 0) matrix = matrix.rotatedBy(angleX, 1, 0, 0);
        if (spec.yaw !== 0 || rolled !== 0) matrix = matrix.rotatedBy(angleY, 0, 1, 0);
        const px = spec.raw ? pose.x : x;
        const py = spec.raw ? pose.y : y;
        matrix = matrix.translatedBy(px * spec.parallaxX, py * spec.parallaxY, pose.z * spec.depth);
        const zoom = 1 + (spec.scale - 1) * pose.z;
        matrix = matrix.scaledBy(zoom, zoom, 1);
        if (spec.rotate !== 0) matrix = matrix.rotatedBy(spec.rotate * px, 0, 0, 1);
        let shiftVisible;
        if (spec.fit || spec.thickness !== 0) {
            let rotation = LoomTransform3D.identity.rotatedBy(angleX, 1, 0, 0);
            rotation = rotation.rotatedBy(angleY, 0, 1, 0);
            const edge = new CGPoint(-spec.thickness * rotation.m31, -spec.thickness * rotation.m32);
            let fitScale = 1;
            const half = new CGPoint(size.width / 2, size.height / 2);
            if (spec.fit && half.x > 0) {
                let reach = 0;
                for (const corner of [
                    new CGPoint(-half.x, -half.y),
                    new CGPoint(half.x, -half.y),
                    new CGPoint(-half.x, half.y),
                    new CGPoint(half.x, half.y),
                ]) {
                    const w = corner.x * matrix.m14 + corner.y * matrix.m24 + matrix.m44;
                    const projected = (corner.x * matrix.m11 + corner.y * matrix.m21 + matrix.m41) / (Math.abs(w) < 0.0001 ? 0.0001 : w);
                    reach = smax(reach, smax(Math.abs(projected), Math.abs(projected + edge.x)));
                }
                fitScale = reach > half.x ? half.x / reach : 1;
            }
            if (fitScale !== 1) matrix = matrix.concatenating(LoomTransform3D.identity.scaledBy(fitScale, fitScale, 1));
            if (spec.shift) matrix = matrix.concatenating(LoomTransform3D.identity.translatedBy(edge.x * fitScale, edge.y * fitScale, 0));
            shiftVisible = spec.shiftOpacity !== null ? hypot(edge.x, edge.y) * backingScale > spec.shiftOpacity : true;
        } else {
            shiftVisible = spec.shiftOpacity === null;
        }
        return new LoomPointerTransformResult(matrix.isIdentity ? null : matrix, shiftVisible);
    }
}
