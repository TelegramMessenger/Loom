import { CGRect, CGSize, CGPoint } from './geometry.js';
import { rounded } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomSwipeSpring {
    constructor(value = 0, velocity = 0, target = 0, response = 0.5, damping = 1) {
        this.value = value;
        this.velocity = velocity;
        this.target = target;
        this.response = response;
        this.damping = damping;
    }
    clone() { return Object.assign(Object.create(LoomSwipeSpring.prototype), this); }

    get isAtRest() { return Math.abs(this.value - this.target) < 0.001 && Math.abs(this.velocity) < 0.01; }

    snap(value) {
        this.value = value;
        this.target = value;
        this.velocity = 0;
    }

    advance(dt) {
        if (!(dt > 0 && Number.isFinite(dt))) return;
        if (this.isAtRest) { this.snap(this.target); return; }
        const w = 2 * Math.PI / smax(0.01, this.response);
        const z = smax(0.01, this.damping);
        const y = this.value - this.target, v = this.velocity;
        if (Math.abs(z - 1) < 0.00001) {
            const e = Math.exp(-w * dt), k = v + w * y;
            this.value = this.target + (y + k * dt) * e;
            this.velocity = (v - w * k * dt) * e;
        } else if (z < 1) {
            const a = w * z, b = w * Math.sqrt(1 - z * z);
            const e = Math.exp(-a * dt), c = Math.cos(b * dt), s = Math.sin(b * dt);
            this.value = this.target + e * (y * c + (v + a * y) / b * s);
            this.velocity = e * (v * c - (a * v + w * w * y) / b * s);
        } else {
            const q = Math.sqrt(z * z - 1), r1 = -w * (z - q), r2 = -w * (z + q);
            const a = (v - r2 * y) / (r1 - r2), b = y - a;
            const e1 = Math.exp(r1 * dt), e2 = Math.exp(r2 * dt);
            this.value = this.target + a * e1 + b * e2;
            this.velocity = a * r1 * e1 + b * r2 * e2;
        }
    }
}

export class LoomSwipeParameters {
    constructor(width = 0, buttonWidth = 50, spacing = 10, edgeInset = 10, sideInset = 0, count = 0, isDestructive = false, displayScale = 2) {
        this.width = width;
        this.buttonWidth = buttonWidth;
        this.spacing = spacing;
        this.edgeInset = edgeInset;
        this.sideInset = sideInset;
        this.count = count;
        this.isDestructive = isDestructive;
        this.displayScale = displayScale;
    }
    clone() { return Object.assign(Object.create(LoomSwipeParameters.prototype), this); }

    get openDistance() {
        return this.count === 0 ? 0 : this.sideInset + 2 * this.edgeInset + this.count * this.buttonWidth + (this.count - 1) * this.spacing;
    }

    get confirmationDistance() {
        const distance = this.isDestructive
            ? smax(this.openDistance, this.width - 29)
            : smin(this.width, smax(this.openDistance + 20, this.width * 0.525));
        const scale = smax(1, this.displayScale);
        return rounded(distance * scale) / scale;
    }

    get armedDistance() { return this.isDestructive ? this.confirmationDistance : smax(this.confirmationDistance, this.width * 0.75); }

    get edgeZone() { return this.width >= 414 ? 90 : (this.width === 375 ? 75 : 50); }

    edgeFraction(velocity) {
        return smin(this.width >= 414 ? 0.75 : 0.8, smax(this.width >= 414 ? 0.5 : 0.66, Math.abs(velocity) / 2500));
    }

    resisted(distance, inverse = false) {
        const exponent = inverse ? 1 / 0.7 : 0.7;
        if (distance < 0) return -Math.pow(-distance, exponent);
        const confirmation = this.confirmationDistance;
        if (distance > confirmation) return confirmation + Math.pow(distance - confirmation, exponent);
        return distance;
    }
}

export class LoomSwipeGeometry {
    constructor(center, width, scale, opacity) {
        this.center = center;
        this.width = width;
        this.scale = scale;
        this.opacity = opacity;
    }
    clone() { return new LoomSwipeGeometry(this.center, this.width, this.scale, this.opacity); }

    static calculate(reveal, expansion, p) {
        const out = [];
        for (let i = 0; i < p.count; i++) out.push(LoomSwipeGeometry.at(i, reveal, expansion, p));
        return out;
    }

    static at(index, reveal, expansion, p) {
        const distance = smax(0, reveal);
        const consolidation = p.isDestructive ? 0 : smin(1, smax(0, expansion));
        const outside = p.sideInset + p.edgeInset + index * (p.buttonWidth + p.spacing);
        const end = outside + p.buttonWidth + p.edgeInset;
        const start = end - p.buttonWidth + 2 * p.spacing;
        let scale = smin(1, smax(0, (distance - start) / smax(1, end - start)));
        let opacity = scale;
        let width = p.buttonWidth;
        let center = outside + width / 2;
        const openDistance = p.openDistance;
        if (index === 0) {
            const stretchedWidth = width + smax(0, distance - openDistance);
            const expandedWidth = smax(width, distance - p.sideInset - 2 * p.edgeInset);
            width = stretchedWidth + (expandedWidth - stretchedWidth) * consolidation;
            center = p.sideInset + p.edgeInset + width / 2;
        }
        if (distance > openDistance + 0.001) {
            if (index === 0) {
                scale = 1;
                opacity = 1;
            } else {
                center += distance - openDistance;
                scale = 1 - consolidation;
                opacity = (1 - smin(1, distance / smax(1, p.confirmationDistance)) * 0.7) * (1 - consolidation);
            }
        }
        return new LoomSwipeGeometry(center, width, scale, opacity < 0.01 ? 0 : opacity);
    }
}

const State = Object.freeze({
    closed: Object.freeze({ $: 'closed' }),
    dragging: Object.freeze({ $: 'dragging' }),
    settling(open) { return { $: 'settling', open }; },
    open: Object.freeze({ $: 'open' }),
    filling: Object.freeze({ $: 'filling' }),
});

function sameState(a, b) { return a.$ === b.$ && (a.$ !== 'settling' || a.open === b.open); }

export class LoomSwipeMotion {
    static State = State;
    static sameState = sameState;

    constructor() {
        this.parameters = new LoomSwipeParameters();
        this.state = State.closed;
        this.isArmed = false;
        this.body = new LoomSwipeSpring();
        this.surface = new LoomSwipeSpring(0, 0, 0, 0.66, 0.95);
        this.surfaceOpacity = new LoomSwipeSpring(0, 0, 0, 0.66, 0.95);
        this.expansion = new LoomSwipeSpring();
        this.scales = [];
        this.opacities = [];
        this.initial = 0.0;
        this.confirmationAdjustment = 0.0;
        this.gestureOriginAdjustment = 0.0;
        this.continuingSpring = false;
        this.lastFingerTarget = null;
    }

    clone() {
        const m = Object.assign(Object.create(LoomSwipeMotion.prototype), this);
        m.parameters = this.parameters.clone();
        m.body = this.body.clone();
        m.surface = this.surface.clone();
        m.surfaceOpacity = this.surfaceOpacity.clone();
        m.expansion = this.expansion.clone();
        m.scales = this.scales.map(s => s.clone());
        m.opacities = this.opacities.map(s => s.clone());
        return m;
    }

    get isAtRest() {
        return this.body.isAtRest && this.surface.isAtRest && this.surfaceOpacity.isAtRest && this.expansion.isAtRest
            && this.scales.every(s => s.isAtRest) && this.opacities.every(s => s.isAtRest);
    }
    get wantsOpen() { return this.state === State.dragging || this.body.target > 0; }
    get isExpanded() { return this.isArmed || this.state === State.filling; }

    configure(parameters) {
        this.parameters = parameters.clone();
        if (this.scales.length !== parameters.count) {
            this.scales = [];
            this.opacities = [];
            for (let i = 0; i < parameters.count; i++) {
                this.scales.push(new LoomSwipeSpring(0, 0, 0, 0.5, 0.7));
                this.opacities.push(new LoomSwipeSpring());
            }
        }
        this.retargetButtons();
    }

    begin(highlightAlpha = 0) {
        let settling;
        if (this.state.$ === 'settling') {
            settling = Math.abs(this.body.value - this.body.target) > 0.5 || Math.abs(this.body.velocity) > 5;
        } else {
            settling = false;
        }
        this.continuingSpring = settling;
        const advance = this.state === State.filling ? 0 : this.parameters.armedDistance - this.parameters.confirmationDistance;
        const trackingPosition = this.body.value - advance * this.expansion.value;
        const trackingTarget = this.body.target - advance * this.expansion.target;
        this.initial = this.parameters.resisted(trackingPosition, true);
        this.gestureOriginAdjustment = settling ? this.parameters.resisted(trackingTarget, true) - this.initial : 0;
        this.confirmationAdjustment = 0;
        this.lastFingerTarget = null;
        this.isArmed = false;
        this.state = State.dragging;
        this.surface.target = 1;
        if (highlightAlpha > this.surfaceOpacity.value) this.surfaceOpacity.snap(highlightAlpha);
        this.surfaceOpacity.target = 1;
    }

    change(translation, velocity, distanceFromCommitEdge, reduceMotion = false) {
        if (this.state !== State.dragging) return;
        let proposed = this.initial + translation + this.gestureOriginAdjustment + this.confirmationAdjustment;
        const confirmation = this.parameters.confirmationDistance;
        let armed = proposed >= confirmation;
        if (!armed && proposed > confirmation * this.parameters.edgeFraction(velocity) && distanceFromCommitEdge < this.parameters.edgeZone) {
            armed = true;
            if (this.confirmationAdjustment === 0) {
                this.confirmationAdjustment = confirmation - proposed;
                proposed = confirmation;
            }
        }
        this.isArmed = armed;
        if (armed && !reduceMotion) this.continuingSpring = true;
        const fingerTarget = this.parameters.resisted(proposed);
        const target = fingerTarget + (armed ? this.parameters.armedDistance - confirmation : 0);
        if ((armed || this.continuingSpring) && !reduceMotion) {
            if (this.lastFingerTarget != null) this.body.value += fingerTarget - this.lastFingerTarget;
            this.body.target = target;
        } else {
            this.body.snap(target);
        }
        this.lastFingerTarget = fingerTarget;
        this.retargetButtons();
        if (reduceMotion) this.snapToTargets();
    }

    end(translation, velocity, cancelled, animated = true) {
        if (this.state !== State.dragging) return false;
        const commit = !cancelled && this.isArmed;
        const open = commit || (Math.abs(velocity) > 50 ? velocity > 50 : this.initial + translation + this.gestureOriginAdjustment > this.parameters.openDistance / 2);
        this.settle(open ? this.parameters.openDistance : 0, velocity, animated);
        return commit;
    }

    settle(target, velocity, animated, filling = false) {
        this.state = filling ? State.filling : State.settling(target > 0);
        this.isArmed = false;
        this.continuingSpring = false;
        this.body.target = target;
        this.body.velocity = LoomSwipeMotion.transferredVelocity(velocity, this.body.value, target);
        this.surface.target = target > 0 ? 1 : 0;
        this.surfaceOpacity.target = this.surface.target;
        this.retargetButtons();
        if (!animated) { this.snapToTargets(); this.didSettle(); }
    }

    static transferredVelocity(velocity, position, target) {
        const remaining = target - position;
        if (!(Math.abs(remaining) > 0.000001)) return 0;
        return smin(100, smax(0, velocity / remaining)) * remaining;
    }

    retargetButtons() {
        this.expansion.target = this.isExpanded ? 1 : 0;
        for (let i = 0; i < this.scales.length; i++) {
            const g = LoomSwipeGeometry.at(i, this.body.target, this.expansion.target, this.parameters);
            this.scales[i].target = g.scale;
            this.opacities[i].target = g.opacity;
            this.opacities[i].response = this.state === State.dragging ? 0.25 : 0.5;
        }
    }

    snapToTargets() {
        this.body.snap(this.body.target);
        this.surface.snap(this.surface.target);
        this.surfaceOpacity.snap(this.surfaceOpacity.target);
        this.expansion.snap(this.expansion.target);
        for (let i = 0; i < this.scales.length; i++) {
            this.scales[i].snap(this.scales[i].target);
            this.opacities[i].snap(this.opacities[i].target);
        }
    }

    advance(dt) {
        if (this.state !== State.dragging || this.isArmed || this.continuingSpring) this.body.advance(dt);
        this.surface.advance(dt);
        this.surfaceOpacity.advance(dt);
        this.retargetButtons();
        this.expansion.advance(dt);
        for (let i = 0; i < this.scales.length; i++) {
            this.scales[i].advance(dt);
            this.opacities[i].advance(dt);
        }
        if (this.isAtRest) { this.snapToTargets(); this.didSettle(); }
    }

    didSettle() {
        if (this.state.$ === 'settling') this.state = this.state.open ? State.open : State.closed;
    }

    reset() {
        const parameters = this.parameters;
        Object.assign(this, new LoomSwipeMotion());
        this.configure(parameters);
    }
}

export class LoomSwipeMetrics {
    constructor(scale, shapeSize, slotWidth, titleWidth, iconMaxSide, cornerRadius, expandedIconInset, spacing, edgeInset) {
        this.scale = scale;
        this.shapeSize = shapeSize;
        this.slotWidth = slotWidth;
        this.titleWidth = titleWidth;
        this.iconMaxSide = iconMaxSide;
        this.cornerRadius = cornerRadius;
        this.expandedIconInset = expandedIconInset;
        this.spacing = spacing;
        this.edgeInset = edgeInset;
    }
    clone() {
        return new LoomSwipeMetrics(this.scale, this.shapeSize.clone(), this.slotWidth, this.titleWidth, this.iconMaxSide,
            this.cornerRadius, this.expandedIconInset, this.spacing, this.edgeInset);
    }

    get titleSpacing() { return 4 * this.scale; }
    get titleGap() { return 6 * this.scale; }
    get iconlessTitleExpandedHorizontalPadding() { return 8 * this.scale; }

    static metrics(height, hasVisualIcons, scale, titleLineHeight) {
        const side = 50 * scale;
        if (height < side + 4 * scale + titleLineHeight || !hasVisualIcons) {
            return new LoomSwipeMetrics(scale, new CGSize(60 * scale, 32 * scale), 70 * scale, 70 * scale, 24 * scale, 16 * scale, 16 * scale, 10 * scale, 10 * scale);
        }
        return new LoomSwipeMetrics(scale, new CGSize(side, side), 60 * scale, 60 * scale, 40 * scale, 25 * scale, 20 * scale, 10 * scale, 10 * scale);
    }

    static fitting(height, buttons, pills, titleLineHeight) {
        const hasIcons = buttons.some(b => b.icon != null);
        const base = LoomSwipeMetrics.metrics(height, hasIcons, 0.8, titleLineHeight);
        return hasIcons && !pills
            ? base.withTitleWidths(buttons.map(b => b.titleSize.width))
            : base.withGroupTitleWidth(buttons.reduce((acc, b) => smax(acc, b.titleSize.width + (b.icon == null ? 8 * 0.8 : 0)), 0));
    }

    withTitleWidths(widths) {
        if (widths.length === 0) return this.clone();
        const first = widths[0], last = widths[widths.length - 1];
        let stride = this.shapeSize.width + this.spacing;
        for (let i = 0; i < widths.length - 1; i++) stride = smax(stride, Math.ceil((widths[i] + widths[i + 1]) / 2 + this.titleGap));
        const r = this.clone();
        r.spacing = stride - this.shapeSize.width;
        r.edgeInset = smax(this.edgeInset, Math.ceil((smax(first, last) - this.shapeSize.width) / 2 + this.titleGap / 2));
        return r;
    }

    withGroupTitleWidth(maxTitleWidth) {
        if (maxTitleWidth <= this.shapeSize.width - this.iconlessTitleExpandedHorizontalPadding) return this.clone();
        const w = Math.ceil(maxTitleWidth + this.iconlessTitleExpandedHorizontalPadding);
        const r = this.clone();
        r.slotWidth = w + (this.slotWidth - this.shapeSize.width);
        r.titleWidth = smax(this.titleWidth, w - this.iconlessTitleExpandedHorizontalPadding);
        r.shapeSize = new CGSize(w, this.shapeSize.height);
        return r;
    }
}

export class LoomSwipeButtonFrame {
    constructor(slot, opacity, scale, background, radius, icon, title, titleOpacity) {
        this.slot = slot;
        this.opacity = opacity;
        this.scale = scale;
        this.background = background;
        this.radius = radius;
        this.icon = icon;
        this.title = title;
        this.titleOpacity = titleOpacity;
    }
    clone() {
        return new LoomSwipeButtonFrame(this.slot.clone(), this.opacity, this.scale, this.background.clone(), this.radius,
            this.icon.clone(), this.title.clone(), this.titleOpacity);
    }
}

export class LoomSwipeFrame {
    constructor(offset, strip, buttons, surfaceOpacity) {
        this.offset = offset;
        this.strip = strip;
        this.buttons = buttons;
        this.surfaceOpacity = surfaceOpacity;
    }
    clone() { return new LoomSwipeFrame(this.offset, this.strip.clone(), this.buttons.map(b => b.clone()), this.surfaceOpacity); }
}

class Icon {
    constructor(size, offset = 0, fits = true) {
        this.size = size;
        this.offset = offset;
        this.fits = fits;
    }
    clone() { return new Icon(this.size.clone(), this.offset, this.fits); }
}

class Button {
    constructor(titleSize, icon) {
        this.titleSize = titleSize;
        this.icon = icon;
    }
    clone() { return new Button(this.titleSize.clone(), this.icon?.clone() ?? null); }
}

export class LoomSwipeLayout {
    static Icon = Icon;
    static Button = Button;

    constructor(metrics, buttons, direction, size, scale) {
        this.metrics = metrics;
        this.buttons = buttons;
        this.direction = direction;
        this.size = size;
        this.scale = scale;
    }

    parameters(isDestructive) {
        return new LoomSwipeParameters(this.size.width, this.metrics.shapeSize.width, this.metrics.spacing, this.metrics.edgeInset, 0,
            this.buttons.length, isDestructive, this.scale);
    }

    header(m) {
        const s = this.scale;
        const value = rounded(m.body.value * s) / s;
        const distance = smax(0, value);
        const strip = this.direction > 0
            ? new CGRect(0, 0, distance, this.size.height)
            : new CGRect(this.size.width - distance, 0, distance, this.size.height);
        return { offset: this.direction * value, strip, distance, surfaceOpacity: smin(1, smax(0, m.surfaceOpacity.value)) };
    }

    buttonFrame(m, index, distance) {
        const s = this.scale;
        const isLeft = this.direction > 0;
        const order = isLeft ? index : this.buttons.length - 1 - index;
        if (!(order < m.parameters.count && order < m.scales.length)) {
            return new LoomSwipeButtonFrame(CGRect.zero, 0, 0, CGRect.zero, 0, CGRect.zero, CGRect.zero, 0);
        }
        const g = LoomSwipeGeometry.at(order, m.body.value, m.expansion.value, m.parameters);
        const isPrimary = order === 0;
        const stretched = isPrimary && g.width > this.metrics.shapeSize.width + 0.001;
        const center = isLeft ? g.center : distance - g.center;
        const viewWidth = rounded((stretched ? g.width : this.metrics.slotWidth) * s) / s;
        const slot = new CGRect(rounded((center - viewWidth / 2) * s) / s, 0, viewWidth, this.size.height);
        const expanded = isPrimary ? smin(1, smax(0, m.expansion.value)) : 0;
        return this.place(this.buttons[index], slot, isLeft, isPrimary, expanded, stretched, m.scales[order].value, m.opacities[order].value);
    }

    frame(m) {
        const h = this.header(m);
        return new LoomSwipeFrame(h.offset, h.strip, this.buttons.map((_, i) => this.buttonFrame(m, i, h.distance)), h.surfaceOpacity);
    }

    floorPx(v) { return Math.floor(v * this.scale) / this.scale; }

    place(b, slot, isLeft, isPrimary, expanded, stretched, motionScale, motionOpacity) {
        const bounds = new CGRect(CGPoint.zero, slot.size);
        const m = this.metrics;
        const pill = m.shapeSize;
        const titleSize = b.titleSize;
        const inside = b.icon == null;
        const shapeY = inside
            ? this.floorPx((bounds.height - pill.height) / 2)
            : this.floorPx((bounds.height - (pill.height + m.titleSpacing + titleSize.height)) / 2);
        const shapeX = stretched ? (isLeft ? 0 : bounds.width - pill.width) : this.floorPx((m.slotWidth - pill.width) / 2);
        const shape = new CGRect(shapeX, shapeY, pill.width, pill.height);
        const background = stretched ? new CGRect(0, shapeY, bounds.width, pill.height) : shape;
        const contentScale = smax(0.0001, motionScale);
        const contentOpacity = smax(0, smin(1, motionOpacity));
        const centered = isPrimary ? background.midX : shape.midX;
        let iconX = centered;
        if (isPrimary && expanded > 0) {
            const target = isLeft ? background.maxX - m.cornerRadius : background.minX + m.cornerRadius;
            iconX = centered + (target - centered) * expanded;
        }
        let icon = CGRect.zero;
        const art = b.icon;
        if (art != null) {
            let fitted = art.size;
            const maxSide = smax(fitted.width, fitted.height);
            if (art.fits && maxSide > m.iconMaxSide) {
                const k = m.iconMaxSide / maxSide;
                fitted = new CGSize(this.floorPx(fitted.width * k), this.floorPx(fitted.height * k));
            }
            icon = new CGRect(this.floorPx(iconX - fitted.width / 2), this.floorPx(background.midY - fitted.height / 2) + art.offset,
                fitted.width, fitted.height).offsetBy(-background.minX, -background.minY);
        }
        const titleOpacity = isPrimary && !inside ? 1 - expanded : 1;
        let title;
        if (inside) {
            let titleX = background.midX;
            if (isPrimary && expanded > 0) {
                const inset = smax(m.expandedIconInset, titleSize.width / 2 + m.iconlessTitleExpandedHorizontalPadding);
                const target = isLeft ? background.maxX - inset : background.minX + inset;
                titleX = background.midX + (target - background.midX) * expanded;
            }
            title = new CGRect(this.floorPx(titleX - titleSize.width / 2), this.floorPx(background.midY - titleSize.height / 2), titleSize.width, titleSize.height);
        } else {
            title = new CGRect(this.floorPx(iconX - titleSize.width / 2), this.floorPx(shape.maxY + m.titleSpacing), titleSize.width, titleSize.height);
        }
        return new LoomSwipeButtonFrame(slot, contentOpacity, contentScale, background, m.cornerRadius, icon, title, titleOpacity);
    }
}
