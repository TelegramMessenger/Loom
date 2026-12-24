import { K } from './Value.js';
import { NodeKind, PropKey } from './Document.js';
import { LoomGlassTouchPlan } from './GlassTouchPlan.js';

function field(v, name) {
    if (v.k !== K.record) return null;
    return v.v.get(name) ?? null;
}

export class LoomBlendingGlassRole {
    constructor(isBoundary, isBlocked, hasGlass, isInteractive, paintsBetweenMembers) {
        this.isBoundary = isBoundary;
        this.isBlocked = isBlocked;
        this.hasGlass = hasGlass;
        this.isInteractive = isInteractive;
        this.paintsBetweenMembers = paintsBetweenMembers;
    }

    clone() { return new LoomBlendingGlassRole(this.isBoundary, this.isBlocked, this.hasGlass, this.isInteractive, this.paintsBetweenMembers); }

    equals(o) {
        return o instanceof LoomBlendingGlassRole && this.isBoundary === o.isBoundary && this.isBlocked === o.isBlocked
            && this.hasGlass === o.hasGlass && this.isInteractive === o.isInteractive && this.paintsBetweenMembers === o.paintsBetweenMembers;
    }

    static init$_$in$mergesPaths$isRaised(e, document, mergesPaths = false, isRaised) {
        const s = e.style;
        const glass = field(s.backdrop, 'material')?.text === 'glass';
        const clipsGlass = glass && field(s.backdrop, 'clip')?.isTruthy === true;
        const drawnCornersClip = field(s.corners, 'curve')?.text === 'drawn';
        const keyframes = s.keyframes?.values ?? null;
        const hasMotionKeyframes = keyframes !== null
            ? keyframes.has('opacity') || keyframes.has('scale') || keyframes.has('scaleX') || keyframes.has('scaleY')
                || keyframes.has('rotation') || keyframes.has('x') || keyframes.has('y')
            : false;
        const hasBackgroundKeyframes = s.keyframes != null && s.keyframes.colors.has('background');
        const hasBlurKeyframes = keyframes !== null && keyframes.has('blur');
        const hasShadowKeyframes = keyframes !== null && keyframes.has('shadowOpacity');
        let declaresBackground;
        if (document != null && e.node >= 0 && e.node < document.nodes.length) {
            const node = document.nodes[e.node];
            declaresBackground = node.prop(PropKey.background) !== null || node.prop(PropKey.hoverColor) !== null || node.prop(PropKey.pressColor) !== null;
        } else {
            declaresBackground = false;
        }
        const isBlocked = s.hidden || s.clip || drawnCornersClip || clipsGlass ||
            !s.mask.isNull || s.maskContent || !s.shader.isNull ||
            s.opacity < 1 || hasMotionKeyframes ||
            s.scale !== 1 || s.scaleX !== 1 || s.scaleY !== 1 || s.rotation !== 0 ||
            !s.rotation3D.isNull || !s.transform.isNull || !s.anchor.isNull || !s.cube.isNull ||
            declaresBackground || s.background != null || s.hoverColor != null || s.pressColor != null || hasBackgroundKeyframes ||
            !s.gradient.isNull || (!glass && !s.backdrop.isNull) || s.blur !== 0 || hasBlurKeyframes || s.blend.length !== 0 ||
            s.borderWidth !== 0 || !s.borderSides.isNull || !s.dash.isNull || !s.stroke.isNull ||
            s.shadow !== 0 || !s.shadowStyle.isNull || hasShadowKeyframes ||
            !s.rasterize.isNull || !s.particles.isNull || !s.replicate.isNull || (!mergesPaths && s.pathData.length !== 0) ||
            s.aboveNatives || s.belowNatives || isRaised() ||
            !s.physics.isNull || !s.body.isNull ||
            e.kind.isScroll || e.kind === NodeKind.list || e.kind === NodeKind.hlist || s.pager || e.kind === NodeKind.particles;
        let paintsBetweenMembers;
        switch (e.kind) {
            case NodeKind.rect: case NodeKind.circle: case NodeKind.divider: case NodeKind.image: case NodeKind.svg:
                paintsBetweenMembers = true; break;
            default: paintsBetweenMembers = false;
        }
        return new LoomBlendingGlassRole(s.glassGroup >= 0, isBlocked, glass, LoomGlassTouchPlan.isInteractive(e), paintsBetweenMembers);
    }

    get canJoin() { return this.hasGlass && !this.isBlocked; }

    blocksChildren(joined) {
        return this.isBlocked || this.isInteractive || this.paintsBetweenMembers || (this.hasGlass && !joined);
    }

    needsWalk(previous, childrenChanged) {
        return !(previous != null && previous.equals(this)) || (childrenChanged && !this.isBoundary);
    }
}

export class LoomGlassMembership {
    static boundary(e) {
        let parent = e.parent;
        while (parent != null) {
            if (parent.style.glassGroup >= 0) return parent;
            parent = parent.parent;
        }
        return null;
    }

    static isPlainLeaf(e) {
        return !e.kind.isTransparent && e.children.length === 0 && e.style.backdrop.isNull && e.style.glassGroup < 0;
    }

    static walk(elements, blocked = false, role, join) {
        for (const e of elements) {
            const own = role(e);
            if (!(own != null && (e.rendered || e.kind.isTransparent) && !e.style.hidden)) continue;
            const joins = !blocked && own.canJoin && join(e);
            if (own.isBoundary) continue;
            LoomGlassMembership.walk(e.children, blocked || own.blocksChildren(joins), role, join);
        }
    }

    static field(v, name) { return field(v, name); }
}
