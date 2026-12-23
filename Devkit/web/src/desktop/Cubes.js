import { CGPoint, CGRect } from '../core/geometry.js';
import { LoomCubeState } from '../core/CubeState.js';
import { LoomCubeGeometry } from '../core/CubeGeometry.js';
import { LoomCurve, LoomCurveKind } from '../core/Motion.js';
import { PropKey } from '../core/Document.js';
import { Affine } from './Affine.js';
import { Track } from './Animations.js';

class Face {
    constructor(cube, index, container, offset, turn, fade) {
        this.cube = cube;
        this.index = index;
        this.container = container;
        this.offset = offset;
        this.turn = turn;
        this.fade = fade;
    }

    clone() { return new Face(this.cube, this.index, this.container, this.offset, this.turn, this.fade); }

    static init$_(e) {
        const parent = e.layoutParent;
        if (parent == null) return null;
        const cube = LoomCubeState.init$_(parent.style.cube);
        if (cube === null) return null;
        const index = Face.faces(parent).findIndex(f => f === e);
        if (index < 0) return null;
        return new Face(cube, index, parent.frame.size, new CGPoint(e.style.offsetX, e.style.offsetY), cube.progress, cube.progress);
    }

    get opacity() { return Math.fround(this.cube.faceOpacity(this.index, this.fade)); }

    pose(frame) {
        frame = frame.offsetBy(this.offset.x, this.offset.y);
        const cube = this.cube;
        const turned = LoomCubeGeometry.transform$state$face$at$around$in(cube, this.index, this.turn, cube.box ?? frame, cube.box ?? new CGRect(0, 0, this.container.width, this.container.height));
        return Affine.translation(frame.minX, frame.minY).then(Affine.init$flat(turned.flattened(new CGPoint(frame.midX, frame.midY))));
    }

    shows(pose) { return this.opacity > 0 && !pose.isMirrored && pose.inverse !== null; }

    static faces(container) {
        const faces = [];
        const collect = e => {
            for (const child of e.children) {
                if (!(faces.length < 2)) continue;
                if (child.kind.isTransparent) collect(child);
                else faces.push(child);
            }
        };
        collect(container);
        return faces;
    }
}

class Motion {
    constructor(e, progress, paint) {
        this.element = e;
        this.link = e.link;
        this.paint = paint;
        this.turn = new Track(progress);
        this.fade = new Track(progress);
    }
}

let turningCurve = null, fadingCurve = null;

export class Cubes {
    static Face = Face;

    static get turning() { return turningCurve ??= new LoomCurve(LoomCurveKind.timing('easeInOut'), LoomCubeGeometry.settleDuration, 0); }
    static get fading() { return fadingCurve ??= new LoomCurve(LoomCurveKind.timing('easeOut'), LoomCubeGeometry.settleDuration, 0); }

    constructor(document) {
        this.nodes = new Set();
        document.nodes.forEach((node, i) => { if (node.props.some(p => p.key === PropKey.cube)) this.nodes.add(i); });
        this.motions = new Map();
        this.paint = 0;
        this.time = 0.0;
    }

    get isEmpty() { return this.nodes.size === 0; }

    begin(time) {
        if (this.nodes.size === 0) return;
        for (const [id, motion] of this.motions) if (motion.paint !== this.paint) this.motions.delete(id);
        this.paint += 1;
        this.time = time;
    }

    rest(e) {
        const parent = e.layoutParent;
        if (this.nodes.size === 0 || parent == null || !this.nodes.has(parent.node)) return null;
        return Face.init$_(e);
    }

    face(e) {
        const face = this.rest(e), parent = e.layoutParent;
        if (face === null || parent == null) return null;
        const progress = face.turn;
        const motion = this.motions.get(parent);
        if (motion === undefined || motion.element !== parent || motion.link !== parent.link) {
            this.motions.set(parent, new Motion(parent, progress, this.paint));
            return { face, moving: false };
        }
        motion.paint = this.paint;
        const settles = face.cube.shouldSettle(motion.turn.target);
        if (!face.cube.settle && motion.turn.running) {
            motion.turn = new Track(progress);
            motion.fade = new Track(progress);
        }
        face.turn = motion.turn.aim(progress, settles ? Cubes.turning : null, this.time);
        face.fade = motion.fade.aim(progress, settles ? Cubes.fading : null, this.time);
        return { face, moving: motion.turn.running };
    }
}
