import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { characters, clock as swiftClock, parseDouble, rounded } from '../core/swift.js';
import { K, Value } from '../core/Value.js';
import { NodeKind, PropKey } from '../core/Document.js';
import { Align, ColorRef, Insets } from '../core/Style.js';
import { Element } from '../core/Runtime.js';
import { LoomHeaderPins } from '../core/PinnedHeader.js';
import { LoomImageSampling } from '../core/ImageSampling.js';
import { LoomLinearGray } from '../core/LinearGray.js';
import { LoomStrokeCap, LoomStrokeJoin } from '../core/VectorStroke.js';
import { StrokeTrim } from '../core/StrokeTrim.js';
import { Affine, Area } from './Affine.js';
import { Canvas, Gradient, Radii } from './Canvas.js';
import { Face, Ink, Log, Palette } from './Theme.js';
import { Look } from './Look.js';
import { VectorStroke } from './Vector.js';
import { LoomImagePlacement } from '../core/ImagePlacement.js';
import { Typesetter } from './Typesetter.js';
import { FieldLayout, FieldTexts, Field } from './Field.js';
import { Images } from './Images.js';
import { Animations, Moving, Shown, Tone, Turn } from './Animations.js';
import { Cubes } from './Cubes.js';
import { PointerTilts } from './PointerTilts.js';
import { PressScales } from './PressScales.js';
import { PressFades } from './PressFades.js';
import { Ripples } from './Ripples.js';
import { RowSwipes } from './RowSwipes.js';
import { ScrollBar } from './ScrollBar.js';
import { ScrollBend } from './ScrollBend.js';
import { MediaPlayers } from './MediaPlayers.js';
import { GlassRenderer } from './GlassRenderer.js';
import { GlassLabels, GlassClock } from './GlassControls.js';
import { GlassLook } from './Glass.js';
import { BakedGlass } from './GlassBaked.js';
import { Backdrop } from './Backdrop.js';
import { GroupMix } from './Masks.js';
import { ShaderFill } from './ShaderFill.js';
import { EffectShade } from './ShaderEffect.js';
import { Wallpaper } from './Wallpaper.js';
import { Shimmer } from './Shimmer.js';
import { StrokeDash } from './Stroke.js';
import { Specks } from './Specks.js';
import { Dust } from './Spoilers.js';
import { MediaDust } from './MediaDust.js';
import { Particles, ParticleOverlay } from './Particles.js';
import { ShownContent } from './ShownContent.js';
import { Shakes } from './Shakes.js';
import { CodeDigits } from './CodeDigits.js';
import { SwappedChildren } from './SwappedChildren.js';
import { SwitchSlide } from './SwitchSlide.js';
import { SeekBar } from './SeekBar.js';
import { ColorPicker } from './ColorPicker.js';
import { DesktopSpinner } from './Spinner.js';
import { Clock } from './Mock.js';
import { H, u32, bool, f32, boolResult, u32Result } from './host.js';
import { LoomReplicas } from '../core/Replicas.js';
import { LoomShadowPlan } from '../core/ShadowPlan.js';
import { LoomStrokeDash, LoomStrokeOverride } from '../core/StrokeStyle.js';
import { LoomTrust } from '../core/Library.js';
import { PathFrame } from './Animations.js';
import { BoxShadow, BoxEdge } from './BoxLook.js';
import { TabGroup } from './TabGroup.js';
import { TextAlongPath } from './TextAlongPath.js';

const isNull = v => v.k === K.null;
const fieldsOf = v => (v.k === K.record ? v.v : null);
const frameRate = 1.0 / 60;

function deferring(body) {
    const defers = [];
    try {
        return body(defers);
    } finally {
        for (let i = defers.length - 1; i >= 0; i--) defers[i]();
    }
}

function zipStops(places, inks) {
    const out = [];
    for (let i = 0; i < Math.min(places.length, inks.length); i++) out.push({ at: places[i], ink: inks[i] });
    return out;
}

export class ShownChildren {
    constructor(painter, parent, children, isSorted, backwards, cutting) {
        this.cutting = cutting;
        this.painter = painter;
        this.parent = parent;
        this.children = children;
        this.isSorted = isSorted;
        this.pinned = isSorted ? null : painter.pin(parent)?.row ?? null;
        this.chooses = !isSorted && (parent.kind === NodeKind.fits || (parent.kind.isTransparent && parent.layoutParentKind === NodeKind.fits));
        this.step = backwards ? -1 : 1;
        this.index = backwards ? children.length - 1 : 0;
    }

    next() {
        const children = this.children;
        while (this.index >= 0 && this.index < children.length) {
            const child = children[this.index], look = this.painter.look(child);
            this.index += this.step;
            if (this.isSorted || (child !== this.pinned && !(look.skipped && !(this.cutting && look.cuts)) && (!this.chooses || this.parent.hostsChosenAlternative(child)))) {
                return { element: child, look };
            }
        }
        return null;
    }

    [Symbol.iterator]() {
        return { next: () => {
            const value = this.next();
            return value === null ? { done: true, value: undefined } : { done: false, value };
        } };
    }
}

const BendCapture = Object.freeze({ idle: 'idle', active: 'active', cancelled: 'cancelled' });

const pairs = [[0xff885e, 0xff516a], [0xffcd6a, 0xffa85c], [0x82b1ff, 0x665fff], [0xa0de7e, 0x54cb68], [0x53edd6, 0x28c9b7], [0x72d5fd, 0x2a9ef1], [0xe0a2f3, 0xd669ed]];

const Stand = {
    empty: Object.freeze({ $: 'empty' }),
    track: Object.freeze({ $: 'track' }),
    person: (gradient, initials) => ({ $: 'person', _0: gradient, initials }),

    init$_(name) {
        if (!(name.includes('avatar') || name.includes('photo') || name.includes('peer'))) return name.startsWith('icon.') ? Stand.empty : Stand.track;
        let hash = 7;
        for (const scalar of name) hash = (Math.imul(hash, 31) + scalar.codePointAt(0)) >>> 0;
        const pair = pairs[hash % pairs.length];
        const gradient = new Gradient([{ at: 0, ink: Ink.init$rgb$_(pair[0]) }, { at: 1, ink: Ink.init$rgb$_(pair[1]) }], 180);
        const mark = name.indexOf(':');
        if (!(mark >= 0 && name.startsWith('avatar'))) return Stand.person(gradient, '');
        const words = name.slice(mark + 1).split(' ').filter(w => w.length > 0).slice(0, 2);
        return Stand.person(gradient, words.map(w => characters(w)[0]).join('').toUpperCase());
    },
};

const capHeight = 0.7;

export class Painter {
    static BendCapture = BendCapture;
    static Stand = Stand;
    static capHeight = capHeight;
    static pairs = pairs;

    constructor(type, images, clock = new Clock(), document) {
        this.document = document;
        this.clock = clock;
        const uses = keys => document.nodes.some(node => node.props.some(p => keys.includes(p.key)));
        this.hoverColors = uses([PropKey.hoverColor]);
        this.stateContent = uses([PropKey.hoverImage, PropKey.pressImage, PropKey.hoverTint, PropKey.pressTint]);
        this.swipes = new RowSwipes(type, images, clock);
        this.type = type;
        this.images = images;
        this.animations = new Animations(document);
        this.tilts = new PointerTilts(document);
        this.cubes = new Cubes(document);
        this.tabs = TabGroup.make(document);
        this.stacks = uses([PropKey.zIndex]);
        this.usesBlend = uses([PropKey.blend]);
        this.usesMask = uses([PropKey.mask]);
        this.repeats = uses([PropKey.replicate]);
        this.headers = new LoomHeaderPins(document);

        this.scale = 1;
        this._time = 0.0;
        this.isActive = () => boolResult(H.loom_host_active());
        this.active = false;
        this.dustTime = 0.0;
        this.dustLimit = null;
        this.particleOverlays = new Map();
        this.effectClocks = new Map();
        this.shaded = null;
        this.window = CGRect.zero;
        this.screen = CGSize.zero;
        this.wallpapers = new Map();
        this.hovered = null;
        this.focusRing = null;
        this.overlays = null;
        this.pressed = null;
        this.scrub = null;
        this.media = 0.0;
        this.presses = new PressScales();
        this.ripples = new Ripples();
        this.shakes = new Shakes();
        this.field = null;
        this.selection = null;
        this.reorder = null;
        this.liftedCanvas = null;
        this.hidesDividers = false;
        this.isCalm = false;
        this.timeEntry = null;
        this.stepThumbs = new Map();
        this.toggleDrag = null;
        this.toggleChoices = new Map();
        this.texts = new FieldTexts();
        this.chartPointer = CGPoint.zero;
        this.art = null;
        this._menu = null;
        this.closingMenu = null;
        this.leftPress = null;
        this.hoverColored = null;
        this.hoverContent = null;
        this.fades = new PressFades();
        this.hostMenu = null;
        this.segmentStrips = new Map();
        this.scrolled = null;
        this.bar = new ScrollBar();
        this.strips = [];
        this.embed = null;
        this.scene = null;
        this.wake = null;
        this.paced = null;
        this.stands = new Map();
        this.voiceBlobs = 0;
        this.reducesMotion = false;
        this.isFixture = false;
        this.trusted = true;
        this.replicaLimit = LoomReplicas.limit(LoomTrust.app);
        this.silhouetteLimit = 64;
        this.wall = () => swiftClock.now();
        this.fireTimers = [];
        this.mediaPlayers = new MediaPlayers();

        this.followsPointer = false;
        this.changingNodes = [];
        this.swappingNodes = [];
        this.nativeControls = new Set();
        this.turn = 0;
        this.contentSteps = 0;
        this.glass = new GlassRenderer();
        this.glassLabels = new GlassLabels();
        this.swells = new Map();
        this.segmented = new Map();
        this.lenses = new Map();
        this.grouped = new Set();
        this.flatPanels = 0;
        this.showsGuarded = false;
        this.isGuarded = false;

        this.bendCapture = BendCapture.idle;
        this.blurDepth = 0;
        this.maskOwner = null;

        this.entering = null;
        this.goneForeground = null;
        this.drawsGone = false;
    }

    get palette() { return this.type.palette; }

    get time() { return this._time; }
    set time(value) {
        this._time = value;
        this.active = this.isActive();
        if (this.active) this.dustTime = value;
    }

    get menu() { return this._menu; }
    set menu(value) {
        const oldValue = this._menu;
        this._menu = value;
        if (value == null && oldValue != null) this.closingMenu = oldValue;
    }

    again(seconds) { this.wake = Math.min(this.wake ?? seconds, seconds); }

    pace(seconds) {
        if (seconds > 0.05) this.again(seconds);
        else this.paced = Math.min(this.paced ?? seconds, seconds);
    }

    paint$_$size$background$on(root, size, background, canvas = new Canvas()) {
        this.wake = null;
        this.paced = null;
        this.showsGuarded = false;
        this.isGuarded = false;
        this.strips.length = 0;
        this.presses.removeSettled(this.time);
        this.fades.update(this.pressLook, this.time);
        this.ripples.removeSettled(this.time);
        this.shakes.removeSettled(this.time);
        this.animations.begin(this.time, size, this.followsPointer);
        this.followsPointer = false;
        this.tilts.begin(this.time, this.reducesMotion);
        this.cubes.begin(this.time);
        const reorder = this.reorder;
        this.animations.reordered = reorder !== null && reorder.drag.isActive ? reorder.container : null;
        this.turn += 1;
        this.isCalm = this.tilts.isEmpty && this.cubes.isEmpty && this.swipes.isEmpty && this.presses.isEmpty && this.pressed == null && this.fades.isEmpty && this.reorder == null && this.tabs?.isEmpty !== false;
        this.fireTimers.length = 0;
        this.mediaPlayers.inActiveWindow = this.glass.keyWindow();
        const bounds = new CGRect(CGPoint.zero, size);
        this.window = canvas.place.bounds(bounds);
        this.screen = size;
        canvas.fill$_$_(bounds, background);
        this.beginGlass();
        const look = this.look(root);
        this.liftedCanvas = null;
        if (!look.hidden) this.draw$_$_$_$_$Element(root, look, canvas, canvas.t.area(bounds));
        if (this.reorder !== null && this.liftedCanvas !== null) this.lift(this.reorder, this.liftedCanvas);
        if (this.effectClocks.size > 0) this.effectClocks = new Map([...this.effectClocks].filter(([, v]) => v.isNeeded));
        if ([...this.particleOverlays.values()].some(o => o.turn !== this.turn)) {
            this.particleOverlays = new Map([...this.particleOverlays].filter(([, v]) => v.turn === this.turn));
        }
        if (this.wallpapers.size > 0) this.wallpapers = new Map([...this.wallpapers].filter(([, v]) => v.turn === this.turn));
        const ring = this.focusRing?.() ?? null;
        if (ring !== null) {
            canvas.fill$_$_$_$gradient$border$borderInk$dash(ring.frame, Radii.init$_(ring.radius).clamped(ring.frame.size), null, null, 2,
                this.palette.ink$_$_(ColorRef.token('accent'), 'accent').faded(0.6));
        }
        const next = this.overlays?.(canvas) ?? null;
        if (next !== null) this.again(next);
        this.editMenus(canvas);
        this.hostMenu?.paint(this, root, canvas);
        this.glass.end();
        this.animations.end();
        return this.wake;
    }

    look(e) {
        const kept = e.renderObject;
        const keptLook = kept instanceof Look ? kept : null;
        const known = keptLook;
        if (known !== null && known.stamp === e.styleStamp && known.palette === this.type.generation) return known;
        const made = new Look(e, this.palette, this.type.generation);
        if (kept == null || kept instanceof Look) e.renderObject = made;
        made.checkmark = keptLook?.checkmark ?? null;
        made.slide = keptLook?.slide ?? null;
        if (made.path !== null) made.pathText = keptLook?.pathText ?? null;
        if (SeekBar.isLinear(e)) made.linear = keptLook?.linear ?? null;
        if (e.kind === NodeKind.codeField) made.digits = keptLook?.digits ?? new CodeDigits(e);
        const node = e.node;
        if (node >= 0 && node < this.changingNodes.length && this.changingNodes[node]) made.changes = keptLook?.changes ?? new ShownContent(e);
        if (node >= 0 && node < this.swappingNodes.length && this.swappingNodes[node]) made.children = keptLook?.children ?? new SwappedChildren(e);
        return made;
    }

    showsPlainly(e) {
        if (this.stacks && e.raisesChildren) return false;
        switch (e.kind) {
            case NodeKind.fits: case NodeKind.hscroll: return false;
            case NodeKind.forEach: return e.layoutParentKind !== NodeKind.fits && this.pin(e) == null;
            case NodeKind.conditional: case NodeKind.group: case NodeKind.bind: return e.layoutParentKind !== NodeKind.fits;
            default: return !this.headers.mayPin(e);
        }
    }

    shownChildren(e, backwards = false, cutting = false) {
        const isSorted = e.isPager || (this.stacks && e.raisesChildren);
        return new ShownChildren(this, e, isSorted ? this.ordered(e) : e.children, isSorted, backwards, cutting);
    }

    static pose(e) { return Cubes.Face.init$_(e)?.pose(e.frame) ?? new Turn(e).pose(e.frame); }

    static window(e) {
        let pose = Painter.pose(e), child = e;
        for (let x = child.parent; x != null; x = child.parent) {
            pose = pose.pinned(child, x);
            if (x.kind.isScroll) pose = pose.then(Affine.translation(-x.scrollOffset.x, -x.scrollOffset.y));
            if (!x.kind.isTransparent) pose = pose.then(Painter.pose(x));
            child = x;
        }
        return pose;
    }

    static content(e) {
        return e.kind.isScroll ? Affine.translation(-e.scrollOffset.x, -e.scrollOffset.y).then(Painter.window(e)) : Painter.window(e);
    }

    pose(e) {
        const offset = this.swipes.offset(e);
        return offset === 0 ? Painter.pose(e) : Affine.translation(offset, 0).then(Painter.pose(e));
    }

    gather(e, siblings) {
        const reorder = this.reorder;
        const lifted = reorder !== null && reorder.drag.isActive ? reorder.loop : null, pinned = this.pin(e)?.row ?? null;
        for (const c of e.children) {
            if (!(c !== pinned && !this.look(c).skipped && e.hostsChosenAlternative(c))) continue;
            if (!c.kind.isTransparent || c.style.zIndex !== 0 || c === lifted || e === lifted) siblings.push(c);
            else this.gather(c, siblings);
        }
    }

    ordered(e) {
        let children = [];
        if (e.isPager) children = e.layoutChildren.filter(c => e.pageAttached(c) && !this.look(c).skipped);
        else this.gather(e, children);
        return Element.stackedByDepth(children);
    }

    below(target, e) {
        return target == null ? false : e === target || e.isDescendant(target);
    }

    foreground(e) { return e.effectiveForeground ?? this.goneForeground; }

    drawChildren$_$_$_$_$_$_(e, look, canvas, bounds, radii, visible) {
        const children = look.children, swap = children?.swap ?? null;
        if (swap === null) return this.drawChildren(e, canvas, visible);
        const wasCalm = this.isCalm;
        this.isCalm = false;
        try {
            const card = swap.card(this.time);
            if (card != null) {
                canvas.clipping(bounds, radii, face => {
                    if (card.showsOld) this.drawOld(children, e, face, visible);
                    else this.drawChildren(e, face, visible);
                    face.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, new Ink(0, 0x3a / 255, 0x80 / 255, card.shade));
                });
                return;
            }
            const { old, new: next } = swap.poses(this.time);
            const width = bounds.width, height = bounds.height, outer = this.entering;
            this.drawOld(children, e, canvas.moved(old.x * width, old.y * height, old.opacity), visible, swap.fades);
            this.entering = swap.fades ? { children: children.entered, opacity: next.opacity } : null;
            this.drawChildren(e, swap.fades ? canvas : canvas.moved(next.x * width, next.y * height, next.opacity), visible);
            this.entering = outer;
        } finally {
            this.isCalm = wasCalm;
        }
    }

    drawOld(children, e, canvas, visible, onlyGone = false) {
        const outerForeground = this.goneForeground, outerGone = this.drawsGone, scrolled = this.strips.length;
        this.goneForeground = this.foreground(e);
        for (const child of children.old) {
            if (!(child.isGone || !onlyGone)) continue;
            const look = this.look(child.element), now = (child.isGone ? null : this.animated(child.element)?.frame.origin ?? null) ?? child.element.frame.origin;
            if (look.skipped) continue;
            this.drawsGone = outerGone || child.isGone;
            this.draw$_$_$_$_$Element(child.element, look, canvas.moved(child.origin.x - now.x, child.origin.y - now.y, 1), visible);
        }
        this.goneForeground = outerForeground;
        this.drawsGone = outerGone;
        this.strips.length = scrolled;
    }

    drawChildren(e, canvas, visible) {
        const tabs = this.tabs;
        if (tabs !== null && e === tabs.group && e === tabs.container) this.drawMarker(tabs, canvas);
        const copies = this.repeats && !e.kind.isTransparent ? LoomReplicas.init$_$limit(e.style.replicate, this.replicaLimit) : null;
        if (copies === null) return this.drawOnce(e, canvas, visible);
        const x = e.frame.width / 2, y = e.frame.height / 2;
        const step = Affine.scale(copies.scale, copies.scale).then(Affine.rotation(copies.rotation)).then(Affine.translation(copies.x, copies.y));
        let place = new Affine();
        for (let copy = 0; copy < copies.count; copy++) {
            const opacity = copies.opacity(copy);
            if (!(opacity > 0)) break;
            const c = canvas.clone();
            c.t = Affine.translation(-x, -y).then(place).then(Affine.translation(x, y)).then(canvas.t);
            c.alpha *= opacity;
            this.animations.repeating(copy * copies.delay, (copies.count - 1) * copies.delay, () => this.drawOnce(e, c, visible));
            place = place.then(step);
        }
    }

    drawOnce(e, canvas, visible) {
        if (this.isCalm && !this.usesBlend && this.showsPlainly(e)) {
            for (const child of e.children) {
                const look = this.look(child);
                if (!look.skipped) this.draw$_$_$_$_$Element(child, look, canvas, visible);
            }
            return;
        }
        const reorder = this.reorder;
        if (reorder !== null && reorder.drag.isActive) {
            if (e === reorder.container) this.gap(reorder, canvas);
            if (e === reorder.loop) return this.drawRows(reorder, canvas, visible);
        }
        try {
            if (!(this.usesBlend && e.children.some(c => this.look(c).cuts))) {
                for (const { element: child, look } of this.shownChildren(e)) this.draw$_$_$_$_$Element(child, look, canvas, visible);
                return;
            }
            const area = canvas.t.area(new CGRect(CGPoint.zero, e.frame.size)).shared(visible);
            if (area.isEmpty) return;
            const paint = cutting => {
                for (const { element: child, look } of this.shownChildren(e, false, cutting)) {
                    if (look.cuts) this.cut(child, look, canvas, visible);
                    else this.draw$_$_$_$_$Element(child, look, canvas, visible);
                }
            };
            const grouped = canvas.grouped(area, true, () => {
                paint(true);
                canvas.finish(GroupMix.over);
            });
            if (!grouped) paint(false);
        } finally {
            for (const pin of this.pins(e)) this.draw$_$_$_$_$Element(pin.row, this.look(pin.row), pin.canvas(canvas, this.animations.scrolled.slide.y), visible);
            const tab = this.tabs?.pickup ?? null;
            if (tab != null && tab.layoutParent === e) this.draw$_$_$_$_$Element(tab, this.look(tab), canvas, visible, true);
        }
    }

    drawRows(reorder, canvas, visible) {
        for (const { element: row, look } of this.shownChildren(reorder.loop)) {
            if (row === reorder.row) {
                this.liftedCanvas = canvas.unturned;
            } else {
                const slid = canvas.clone();
                const shift = reorder.slide$of$at(row, this.time);
                slid.t = canvas.t.moved(shift.x, shift.y);
                this.draw$_$_$_$_$Element(row, look, slid, visible);
            }
        }
    }

    draw$_$_$_$_$Element(e, look, unshaken, visible, raised = false) {
        if (this.hidesDividers && e.kind === NodeKind.divider) return;
        if (e.kind.isTransparent) return this.drawChildren(e, unshaken, visible);
        const canvas = this.shaken(e, null, unshaken);
        if (this.isCalm && look.isPlain && look.children == null && !this.isGuarded && this.swells.size === 0 && !e.rightToLeft && canvas.t.isStraight && this.animations.leaves(e)) {
            const c = canvas.clone();
            const frame = e.frame, leaf = !e.hasChildren;
            c.t = canvas.t.moved(frame.origin.x, frame.origin.y);
            if (look.isFrameOnly) return leaf ? undefined : this.drawChildren(e, c, visible);
            const bounds = new CGRect(CGPoint.zero, frame.size);
            if ((look.clips || leaf) && !c.t.area(bounds).touches(visible, 60)) return;
            return this.paint$_$_$_$_$_$_$resting$_(e, look, null, c, bounds, look.radii(e, frame.size), c.place, visible);
        }
        return deferring(defers => {
            const c = canvas.clone();
            const tabs = this.tabs;
            if (!raised && tabs !== null && tabs.pickup === e) return;
            if (tabs !== null && e === tabs.container && e !== tabs.group) this.drawMarker(tabs, canvas.moved(e.frame.minX, e.frame.minY, 1));
            const shown = this.animated(e), swipe = this.swipes.swipe(e), tab = tabs?.pose$of$at(e, this.time) ?? null;
            if (tab?.moves === true) this.again(1.0 / 60);
            if (look.oneSided && (shown?.turn ?? new Turn(e)).facesAway) return;
            const frame = shown?.frame ?? e.frame, side = this.cubes.face(e), turned = side?.face.pose(frame) ?? null;
            if (side != null && turned !== null) {
                if (side.moving) this.again(frameRate);
                if (!side.face.shows(turned)) return;
            }
            c.alpha *= side?.face.opacity ?? shown?.opacity ?? look.opacity;
            const entering = this.entering;
            if (entering !== null && entering.children.some(child => child === e)) c.alpha *= entering.opacity;
            const tilt = this.tilts.tilt(e, this.palette, this.type.generation);
            if (tilt != null) {
                if (tilt.moving) this.again(frameRate);
                if (!tilt.visible) return;
            }
            const opacity = c.alpha;
            this.dim(e, c);
            if (!(c.alpha > 0.001)) return;
            if (turned !== null || shown !== null || swipe != null || tab !== null || look.moves(e)) {
                const own = turned ?? shown?.turn.pose(frame) ?? Painter.pose(e);
                c.t = (tab !== null ? own.then(tab.pose.affine(e, frame)) : own).then(canvas.t);
            } else {
                c.t = canvas.t.moved(frame.origin.x, frame.origin.y);
            }
            const beside = swipe == null ? null : { swipe, canvas: c.opaque(opacity) };
            if (beside !== null) {
                c.t = Affine.translation(this.swipes.offset(e), 0).then(c.t);
                this.paint$_$under$on$at(beside.swipe, e, beside.canvas, c.t);
            }
            defers.push(() => { if (beside !== null) this.paint$_$_(beside.swipe, beside.canvas); });
            const press = this.presses.current(e, this.time);
            if (press != null) {
                const anchor = e.style.transformAnchor, x = frame.width * anchor.x, y = frame.height * anchor.y;
                c.t = Affine.translation(-x, -y).then(Affine.scale(press.scale, press.scale)).then(Affine.translation(x, y)).then(c.t);
                c.pressFactor *= press.scale;
                if (press.isMoving) this.again(frameRate);
            }
            const matrix = tilt?.matrix ?? null;
            if (matrix !== null) c.t = matrix.then(c.t);
            const resting = c.place;
            if (this.swells.size > 0) {
                const swelling = this.pressState(e);
                if (swelling != null) c.t = Painter.swell(swelling.scale, frame.size).then(c.t);
            }
            const bounds = new CGRect(CGPoint.zero, frame.size);
            const area = c.t.area(bounds), leaf = !e.hasChildren;
            const blur = shown?.blur ?? look.blur;
            if ((look.clips || leaf) && look.path === null && !area.touches(visible, 60 + 3 * blur * c.t.magnitude)) return;
            const wasGuarded = this.isGuarded;
            this.isGuarded = wasGuarded || look.guarded;
            defers.push(() => { this.isGuarded = wasGuarded; });
            if (this.isGuarded && !this.showsGuarded) this.showsGuarded = area.touches(visible);
            const children = look.children;
            if (children != null) {
                children.follow(e, this.turn, this.time);
                if (children.swap != null) this.again(frameRate);
                const card = children.swap?.card(this.time) ?? null;
                if (card != null) c.t = new Turn(card).pose(bounds).then(c.t);
            }
            const radii = e.kind === NodeKind.circle ? look.radii(e, frame.size) : shown?.radii.clamped(frame.size) ?? look.radii(e, frame.size);
            const color = tilt?.color ?? null;
            if (color !== null) c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, color);
            const blurs = blur > 0 && !this.blursItself(e);
            if (blurs) {
                if (this.bendCapture !== BendCapture.idle && area.touches(visible, 3 * blur * c.t.magnitude)) {
                    this.bendCapture = BendCapture.cancelled;
                    return;
                }
                this.blurDepth += 1;
                H.loom_blur_begin();
            }
            defers.push(() => {
                if (blurs) {
                    boolResult(H.loom_blur_end(f32(blur * c.t.magnitude)));
                    this.blurDepth -= 1;
                }
            });
            const seen = this.showsGuarded, scrolled = this.strips.length;
            if (!c.t.isStraight) {
                if (c.turned(visible, (turnedCanvas, turnedVisible) => this.compose(e, look, shown, turnedCanvas, bounds, radii, resting, turnedVisible))) return;
                this.rewind(seen, scrolled);
            }
            if (look.blend !== null && (!leaf || look.draws || e.style.pathData.length !== 0)) {
                const mixed = c.mixed(e, look.blend, inner => this.glass.capture(() => this.compose(e, look, shown, inner, bounds, radii, resting, visible)));
                if (mixed) return;
                this.rewind(seen, scrolled);
            }
            if (c.alpha < canvas.alpha * 0.999 && (!leaf || shown !== null || look.hasParticleOverlay || look.surface.isSeen
                || (look.draws && ![NodeKind.text, NodeKind.image, NodeKind.media, NodeKind.svg].includes(e.kind)))) {
                const faded = c.faded(inner => this.glass.capture(() => this.compose(e, look, shown, inner, bounds, radii, resting, visible)));
                if (faded) return;
                this.rewind(seen, scrolled);
            }
            this.compose(e, look, shown, c, bounds, radii, resting, visible);
        });
    }

    rewind(seen, scrolled) {
        this.showsGuarded = seen;
        if (this.strips.length > scrolled) this.strips.length = scrolled;
    }

    compose(e, look, shown, c, bounds, radii, resting, visible) {
        const shadow = this.shadow(look, shown);
        if (!(shadow !== null && !shadow.plan.usesPath && shadow.ink.a > 0)) {
            return this.draw$_$_$_$_$_$_$resting$_(e, look, shown, c, bounds, radii, resting, visible);
        }
        const plan = shadow.plan;
        c.shaded(plan.offset.width, plan.offset.height, plan.radius, shadow.ink, () => {
            this.draw$_$_$_$_$_$_$resting$_(e, look, shown, c, bounds, radii, resting, visible);
        });
    }

    draw$_$_$_$_$_$_$resting$_(e, look, shown, c, bounds, radii, resting, visibleIn) {
        const shades = EffectShade.layers(e, look, c, bounds, visibleIn, this);
        if (shades.length > 0 && this.bendCapture !== BendCapture.idle && c.t.area(bounds).touches(visibleIn)) {
            this.bendCapture = BendCapture.cancelled;
            return;
        }
        const outside = this.shaded, visible = shades.length > 0 ? shades[shades.length - 1].visible : visibleIn;
        if (shades.length > 0) {
            this.shadow(look, shown)?.paint(c, bounds, this.boxRadii(e, bounds, radii));
            if (visible.isEmpty) return;
            this.shaded = e;
            for (const shade of shades) shade.begin();
        }
        try {
            const reveal = shown?.revealMask ?? null;
            if (reveal != null) {
                reveal.draw(c, visible, (clipped, region) => this.paint$_$_$_$_$_$_$resting$_(e, look, shown, clipped, bounds, radii, resting, region));
                return;
            }
            const hasMask = this.usesMask && look.hasMask;
            const strips = hasMask ? this.maskStrips(e, c, bounds) : null;
            if (hasMask && strips !== null) {
                if (c.t.area(bounds).touches(visible)) this.again(frameRate);
                for (const strip of strips) {
                    if (!strip.area.touches(visible)) continue;
                    c.clipped(strip.area, clipped => {
                        const inner = clipped.clone();
                        inner.alpha *= strip.alpha;
                        this.paint$_$_$_$_$_$_$resting$_(e, look, shown, inner, bounds, radii, resting, visible.shared(strip.area));
                    });
                }
                return;
            }
            const mask = hasMask ? this.mask(e, bounds) : null;
            if (hasMask && mask !== null) {
                if (shown === null && this.fills(mask, e, look, c, bounds, radii) && !mask.isImage) return;
                if (!(mask.isImage && this.fills(mask, e, look, c, bounds, radii))) {
                    return this.masked(e, mask, c, bounds, visible, () => {
                        const outer = this.maskOwner;
                        this.maskOwner = e;
                        this.paint$_$_$_$_$_$_$resting$_(e, look, shown, c, bounds, radii, resting, visible);
                        this.maskOwner = outer;
                    });
                }
            }
            this.paint$_$_$_$_$_$_$resting$_(e, look, shown, c, bounds, radii, resting, visible);
        } finally {
            if (shades.length > 0) {
                this.shaded = outside;
                for (let i = shades.length - 1; i >= 0; i--) if (shades[i].finish(e, this)) this.again(frameRate);
            }
        }
    }

    paint$_$_$_$_$_$_$resting$_(e, look, shown, c, bounds, radii, resting, visible) {
        const leaf = !e.hasChildren;
        let paintBorder = null;
        let plainBorder = null;
        const surface = c.clone();
        surface.blend = c.frame === null && c.mixing !== e ? look.blend : null;
        if (shown !== null) {
            paintBorder = this.box(e, look, surface, bounds, radii, shown, resting, visible);
        } else {
            switch (look.surface.$) {
                case 'none': break;
                case 'plain': {
                    const { _0: ink, border, _2: line } = look.surface;
                    surface.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, ink);
                    if (border > 0) plainBorder = { width: border, ink: line };
                    break;
                }
                case 'custom': {
                    const box = look.surface._0;
                    paintBorder = box != null ? box.paint(surface, bounds, radii, this.palette) : this.box(e, look, surface, bounds, radii, null, resting, visible);
                    break;
                }
            }
        }
        const finishBorder = () => {
            if (plainBorder !== null) c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, null, null, plainBorder.width, plainBorder.ink);
            else paintBorder?.();
        };
        if (look.draws) {
            const padding = shown !== null && Painter.stretches(e) ? shown.padding : look.padding;
            this.content(e, look, c, shown === null ? bounds : this.contentBounds(e, bounds), padding, radii, visible, shown);
        }
        if (look.hasParticleOverlay) {
            if (look.bounded) c.clipping(bounds, radii, inner => this.particleOverlay(e, inner, bounds));
            else this.particleOverlay(e, c, bounds);
        }
        if (!leaf && e.kind !== NodeKind.scene3D) {
            if (look.groups && this.glass.enabled) this.group(e, c);
            const scrolls = e.kind.isScroll;
            if (e.isPager && e.pagerOffset === 0) e.pagerKeep = -1;
            if (e.kind === NodeKind.hscroll) {
                this.strips.push(e.link);
                e.takeRevealAnimation();
            }
            if (look.clips || scrolls) {
                const area = c.t.area(bounds);
                const descend = (clipped, area, source = false) => {
                    const inner = clipped.clone();
                    const outer = this.animations.scrolled;
                    if (scrolls) {
                        if (this.animations.enter(e)) this.again(frameRate);
                        const slide = this.animations.scrolled.slide;
                        inner.t = clipped.t.moved(-(e.scrollOffset.x + slide.x), -(e.scrollOffset.y + slide.y));
                        inner.viewport = c.place;
                    }
                    this.drawChildren$_$_$_$_$_$_(e, look, inner, bounds, radii, source ? area : visible.shared(area));
                    this.animations.scrolled = outer;
                };
                const bend = e.kind === NodeKind.scroll && look.bendsBottom && !e.isPager && this.blurDepth === 0
                    ? ScrollBend.init$_$_$_(bounds.size, c, look.clips ? c.rounding(bounds, radii) : c.clips) : null;
                if (bend != null) {
                    const bent = clipped => {
                        if (!bend.edge.shared(visible).isEmpty) {
                            if (this.bendCapture !== BendCapture.idle) {
                                this.bendCapture = BendCapture.cancelled;
                                return;
                            }
                            let applied = false;
                            clipped.clipped(bend.edge, () => {
                                this.bendCapture = BendCapture.active;
                                H.loom_bend_begin();
                                const whole = c.clone();
                                whole.clips = [];
                                whole.clipped(bend.source, inner => descend(inner, bend.source, true));
                                applied = bend.finish(this.bendCapture === BendCapture.cancelled);
                                this.bendCapture = BendCapture.idle;
                            });
                            if (!applied) {
                                descend(clipped, look.clips ? area : visible);
                                return;
                            }
                        }
                        if (!bend.head.isEmpty && bend.head.touches(visible)) clipped.clipped(bend.head, inner => descend(inner, bend.head));
                    };
                    if (look.clips) c.clipping(bounds, radii, inner => bent(inner));
                    else bent(c);
                } else if (look.clips) {
                    c.clipping(bounds, radii, inner => descend(inner, area));
                } else {
                    descend(c, visible);
                }
                finishBorder();
                if (scrolls) this.scroller(e, c);
                return;
            }
            this.drawChildren$_$_$_$_$_$_(e, look, c, bounds, radii, visible);
        }
        finishBorder();
    }

    particleOverlay(e, c, bounds) {
        let overlay;
        const kept = this.particleOverlays.get(e);
        if (kept !== undefined && kept.owner === e) {
            overlay = kept;
        } else {
            overlay = new ParticleOverlay(e);
            this.particleOverlays.set(e, overlay);
        }
        overlay.turn = this.turn;
        const fields = fieldsOf(e.style.particles);
        if (!(fields !== null && fields.get('style')?.text === 'spoiler')) {
            overlay.dust = null;
            const emitter = overlay.particles ?? new Particles();
            overlay.particles = emitter;
            this.particles(e, c, bounds, emitter);
            return;
        }
        overlay.particles = null;
        const dust = overlay.dust ?? new MediaDust();
        overlay.dust = dust;
        const opacity = dust.update(fields.get('revealed')?.isTruthy === true, this.time);
        if (dust.fading) this.again(frameRate);
        if (!(opacity > 0)) return;
        const stationary = fields.get('stationary')?.isTruthy === true;
        const holes = stationary ? [] : this.dustHoles(e);
        const ink = new Ink(1, 1, 1).faded(opacity);
        const specks = new Specks(c, ink, Area.init$_(MediaDust.area(bounds, stationary)));
        dust.draw(bounds, stationary, this.dustTime, this.dustLimit, holes, (x, y, side, alpha) => specks.add(x, y, side, alpha));
        specks.paint();
        if (this.active) this.again(Dust.frame);
    }

    dustHoles(e) {
        const holes = [];
        const collect = parent => {
            for (const { element: child, look } of this.shownChildren(parent)) {
                if (child.kind.isTransparent) {
                    collect(child);
                } else {
                    const shown = this.animated(child);
                    if (look.oneSided && (shown?.turn ?? new Turn(child)).facesAway) continue;
                    const frame = shown?.frame ?? child.frame;
                    const rect = (shown?.turn.pose(frame) ?? Painter.pose(child)).bounds(new CGRect(CGPoint.zero, frame.size));
                    const radius = shown?.radii.clamped(frame.size) ?? look.radii(child, frame.size);
                    holes.push(new MediaDust.Hole(rect, radius));
                }
            }
        };
        collect(e);
        return holes;
    }

    ripple(e, c, bounds, radii) {
        const color = e.style.ripple;
        if (color == null) return;
        for (const wave of this.ripples.current(e)) {
            const ink = this.palette.ink$_(color);
            if (!(ink != null && ink.a > 0)) return;
            c.circle(wave.center, wave.radius(this.time), bounds, radii, ink.faded(wave.opacity(this.time)));
            if (wave.isMoving(this.time)) this.again(frameRate);
        }
    }

    static background(e) {
        for (let x = e; x != null; x = x.parent) {
            const color = x.style.background;
            if (color != null) return { element: x, color };
        }
        return null;
    }

    card(reorder) {
        for (let x = reorder.container; x != null; x = x.parent) {
            if (x.style.clip && x.style.cornerRadius > 0) {
                const back = Painter.content(reorder.container).inverse;
                if (back === null) return null;
                return { rect: Painter.window(x).then(back).bounds(new CGRect(CGPoint.zero, x.frame.size)), radii: Radii.init$_$_(x.style, x.frame.size) };
            }
        }
        return null;
    }

    gap(reorder, canvas) {
        if (reorder.isMoving(this.time)) this.again(0);
        const own = reorder.hasPlate ? Painter.background(reorder.container) : null;
        if (own === null) return;
        const shift = reorder.gapSlide(this.time), slot = reorder.slot.offsetBy(shift.x, shift.y);
        const ink = this.palette.ink$_$_(Painter.background(own.element.parent)?.color ?? ColorRef.token('background'), 'background');
        const card = this.card(reorder);
        if (card === null) return canvas.fill$_$_(slot, ink);
        canvas.clipping(card.rect, card.radii, inner => inner.fill$_$_(slot, ink));
    }

    lift(reorder, canvasIn) {
        const slot = reorder.slot, at = reorder.position(this.time);
        const canvas = canvasIn.clone();
        canvas.clips = [];
        canvas.t = Affine.translation(at.x - slot.minX, at.y - slot.minY).then(canvas.t);
        const body = inner => {
            if (reorder.hasPlate) inner.fill$_$_(slot, this.palette.ink$_$_(Painter.background(reorder.container)?.color ?? ColorRef.token('background'), 'background'));
            this.hidesDividers = true;
            this.drawChildren(reorder.row, inner, Area.init$_(this.window));
            this.hidesDividers = false;
        };
        canvas.clipping(slot, new Radii(), inner => {
            const card = reorder.hasPlate ? this.card(reorder) : null;
            if (card !== null) inner.clipping(card.rect, card.radii, body);
            else body(inner);
        });
    }

    animated(e) {
        this.animations.follow(e);
        if (!(this.animations.covers(e) && (!this.isFixture || e.style.scrub != null))) return null;
        const rest = new Animations.Rest({ frame: e.frame, stamp: e.styleStamp, palette: this.type.generation, pressed: this.pressLook === e, hovered: this.hoverColored === e });
        if (this.animations.rests(e, rest)) return null;
        const shown = this.shown(e);
        if (!(shown.running || e.style.scrub != null)) {
            this.animations.settle(e, rest);
            return null;
        }
        if (shown.running && !this.animations.stands(e)) this.again(frameRate);
        return new Moving(shown.look);
    }

    shown(e) {
        return this.animations.shown(e, this.model(e), this.palette, this.reducesMotion);
    }

    model(e) {
        const s = e.style, palette = this.palette;
        return new Shown({
            frame: e.frame, padding: Painter.stretches(e) ? s.padding : new Insets(), opacity: Look.opacity(e), turn: new Turn(e), radii: Radii.init$_$_(s, e.frame.size),
            fill: this.fill$_(e), border: s.borderWidth, edge: new Tone({ color: s.borderColor, ink: s.borderWidth > 0 ? palette.ink$_$_(s.borderColor, 'separator') : null }),
            sides: Painter.sides(s), shadow: LoomShadowPlan.init$_(s),
        });
    }

    follow(session) {
        session.runtime.willChange = e => this.record(e);
        session.onAnimatedUpdate = update => {
            for (const place of update.places) if (this.wasShown(place.element)) this.animations.leave(place.element, place.frame);
            for (const scroll of update.scrolls) this.animations.shift(scroll.element, scroll.carried, scroll.slid);
            this.animations.lend(update.curve, update.onlyMoves);
        };
    }

    wasShown(e) {
        if (e.renderObject == null) return false;
        for (let x = e; x != null; x = x.parent) if ((x.renderObject instanceof Look ? x.renderObject.hidden : null) === true) return false;
        return true;
    }

    record(e) {
        if (!e.kind.isTransparent && this.wasShown(e)) this.animations.record(e, this.model(e));
    }

    static stretches(e) {
        switch (e.kind) {
            case NodeKind.image: case NodeKind.svg: case NodeKind.media: case NodeKind.divider: case NodeKind.progress: return true;
            default: return false;
        }
    }

    contentBounds(e, bounds) {
        if (Painter.stretches(e)) return bounds;
        switch (e.kind) {
            case NodeKind.text: {
                const align = e.style.textAlign;
                const x = align === Align.center ? (bounds.width - e.frame.width) / 2 : align === Align.end ? bounds.width - e.frame.width : 0;
                return new CGRect(x, (bounds.height - e.frame.height) / 2, e.frame.width, e.frame.height);
            }
            default: return new CGRect(CGPoint.zero, e.frame.size);
        }
    }

    ink$_(e) { return this.fill$_(e).ink ?? null; }

    fill$_(e) {
        const s = e.style, palette = this.palette;
        if (s.pathData.length === 0 && this.pressLook === e && s.pressColor != null) {
            return new Tone({ color: s.pressColor, ink: palette.ink$_$_(s.pressColor, 'highlight'), state: true });
        }
        if (s.pathData.length === 0 && this.hoverColored === e && !s.disabled && s.hoverColor != null) {
            const ink = palette.ink$_(s.hoverColor);
            if (ink != null) return new Tone({ color: s.hoverColor, ink, state: true });
        }
        switch (e.kind) {
            case NodeKind.circle: case NodeKind.rect: return new Tone({ color: s.background ?? s.foreground, ink: palette.ink$_(s.background ?? s.foreground) });
            case NodeKind.textField:
                return new Tone({ color: s.background, ink: this.nativeControls.has(NodeKind.textField) ? palette.ink$_(s.background) : palette.ink$_$_(s.background, 'surface') });
            case NodeKind.searchField: return new Tone({ color: s.background, ink: palette.ink$_$_(s.background, 'searchField') });
            case NodeKind.divider: case NodeKind.slider: case NodeKind.progress: case NodeKind.toggle: case NodeKind.segments: case NodeKind.stepSlider:
            case NodeKind.radialProgress:
                return new Tone();
            default: return new Tone({ color: s.background, ink: palette.ink$_(s.background) });
        }
    }

    shadow(look, shown) {
        if (shown == null) return look.shadow;
        return BoxShadow.init$_$_$opacity(shown.shadow, this.palette, shown.shadowOpacity);
    }

    boxRadii(e, bounds, radii) {
        if (!radii.isZero) return radii;
        switch (e.kind) {
            case NodeKind.textField: return Radii.init$_(6).clamped(bounds.size);
            case NodeKind.searchField: return Radii.init$_(bounds.height / 2);
            default: return radii;
        }
    }

    box(e, resolved, c, bounds, radiiIn, shown = null, resting, visible) {
        const s = e.style, palette = this.palette;
        if (e.kind === NodeKind.searchField && s.stripWheel) return null;
        const radii = this.boxRadii(e, bounds, radiiIn);
        try {
            if (this.shaded !== e) this.shadow(resolved, shown)?.paint(c, bounds, radii);
            const look = this.glass.enabled && this.glassSegments(e) == null ? this.glassLook(e) : null;
            if (s.pathData.length !== 0) {
                if (look == null) this.flatOutline(e, c, bounds, shown?.pathFrame ?? null);
                this.path(e, c, bounds, shown);
                if (look != null) this.glassPath(e, look, c, resting, bounds, shown);
                return null;
            }
            const maskFields = fieldsOf(s.mask);
            const stencilName = e === this.maskOwner ? null : maskFields?.get('image')?.asString ?? null;
            const stencil = stencilName === null ? null : this.images.picture(stencilName) ?? null;
            const shader = e.kind === NodeKind.rect && stencil === null ? ShaderFill.init$_(s.shader) : null;
            const gradient = shader === null ? Painter.gradient(s.gradient, bounds, palette, shown) : null;
            const wallpaper = shader === null && look == null ? Wallpaper.init$_$_(s.gradient, palette) : null;
            const shimmer = shader === null && look == null ? Shimmer.init$_$_$_(s.gradient, palette, bounds.size) : null;
            const ink = gradient === null && shader === null && wallpaper === null ? (shown?.fill ?? this.fill$_(e)).ink ?? null : null;
            const backdrop = e.kind === NodeKind.segments ? e.glassBackdrop : s.desktopBackdrop;
            const isFlat = look == null && !(e.kind === NodeKind.segments && this.glassSegments(e) != null), baked = isFlat && GlassLook.isBaked(backdrop);
            if (baked) {
                if (ink !== null && stencil === null) c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, ink);
                new BakedGlass(backdrop, palette, s.cornerRadius, bounds.size).paint(c, bounds);
            } else if (!isNull(s.backdrop) && isFlat) {
                const material = Backdrop.init$_$_(s.backdrop, palette);
                const blurred = material === null ? false : c.backdrop(material, bounds, radii);
                if (!blurred && !isNull(backdrop)) this.surface(backdrop, c, bounds, radii);
            }
            if (ink !== null && maskFields !== null && stencil !== null) {
                const scale = Math.max(1, maskFields.get('assetScale')?.asDouble ?? 1);
                this.stencil(stencil, new CGSize(u32Result(H.loom_image_width(u32(stencil))) / scale, u32Result(H.loom_image_height(u32(stencil))) / scale),
                    maskFields.get('slice')?.asString ?? '', c, bounds, ink);
                return null;
            }
            if (e.kind === NodeKind.rect && this.fill$_$_$_$_$_$in(shader, e, c, bounds, radii, visible)) this.again(frameRate);
            if (look != null) {
                this.glassFill(e, look, c, resting, bounds, radii, shown, ink, gradient, 0, Ink.clear);
            } else if (wallpaper !== null) {
                this.paint$_$_$_$_$_$Wallpaper(wallpaper, e, c, bounds, radii);
            } else if (shimmer !== null) {
                shimmer.paint(c, bounds, radii, this.isFixture ? null : this.time - this.animations.lag);
                const next = this.isFixture ? null : shimmer.nextFrame(this.time - this.animations.lag);
                if (!this.isFixture && next != null && !c.t.area(bounds).shared(visible).isEmpty) this.again(next);
            } else {
                c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, baked ? null : ink, gradient);
            }
            const edge = BoxEdge.init$_$_(e, shown);
            if (edge === null) return null;
            const line = shown?.edge.ink ?? palette.ink$_$_(s.borderColor, 'separator');
            return () => edge.paint(c, bounds, radii, line);
        } finally {
            this.ripple(e, c, bounds, radii);
        }
    }

    static sides(s) {
        const sides = fieldsOf(s.borderSides);
        if (sides === null) return new Insets();
        const side = name => Math.max(0, sides.get(name)?.asCoordinate ?? 0);
        return new Insets(side('top'), side('leading'), side('bottom'), side('trailing'));
    }

    static borderIntervals(pattern) {
        if (!pattern.includes(0)) return pattern;
        const intervals = [];
        for (let pass = 0; pass < (pattern.length % 2 === 0 ? 1 : 2); pass++) {
            for (const length of pattern) {
                if (intervals.length >= 2 && intervals[intervals.length - 1] === 0) {
                    intervals.pop();
                    intervals[intervals.length - 1] += length;
                } else {
                    intervals.push(length);
                }
            }
        }
        if (intervals.length === 2) {
            if (intervals[1] === 0) return [];
            if (intervals[0] === 0) return null;
        }
        return intervals;
    }

    static gradient(value, bounds, palette, shown = null) {
        const g = fieldsOf(value);
        if (g === null) return null;
        const colors = g.get('colors');
        if (!(colors != null && colors.k === K.list && colors.v.length > 0)) return null;
        const items = colors.v;
        const inks = (shown?.gradientColors ?? items.map(v => palette.ink$_$_(ColorRef.init$_(v), 'clear'))).slice();
        if (inks.length === 1) inks.push(inks[0]);
        let places = shown?.gradientStops ?? (g.get('stops') ?? g.get('locations'))?.asList?.map(v => v.asDouble).filter(d => d !== null) ?? [];
        if (places.length !== inks.length) places = inks.map((_, i) => i / (inks.length - 1));
        if (g.get('type')?.asString === 'conic') {
            const unit = name => {
                const xy = g.get(name)?.asList ?? null;
                if (xy === null || xy.length !== 2) return null;
                const x = xy[0].asDouble, y = xy[1].asDouble;
                if (x === null || y === null || !Number.isFinite(Math.fround(x)) || !Number.isFinite(Math.fround(y))) return null;
                return new CGPoint(x, y);
            };
            const center = unit('center') ?? unit('start') ?? new CGPoint(0.5, 0.5);
            let angle;
            const end = (shown?.gradientAngle ?? null) === null && g.get('startAngle') === null ? unit('end') : null;
            if (end !== null) {
                angle = Math.atan2(end.y - center.y, end.x - center.x);
            } else {
                const a = shown?.gradientAngle ?? g.get('startAngle')?.asDouble ?? 0;
                angle = Number.isFinite(a) && a % (2 * Math.PI) !== 0 ? Math.atan2(Math.sin(a), Math.cos(a)) : 0;
            }
            return new Gradient(zipStops(places, inks), angle, null, center);
        }
        for (let i = 0; i < inks.length; i++) {
            if (inks[i].a !== 0) continue;
            const near = i - 1 >= 0 && inks[i - 1].a > 0 ? inks[i - 1] : i + 1 < inks.length ? inks[i + 1] : inks[i];
            inks[i] = near.opaque(0);
        }
        const point = name => {
            const xy = g.get(name)?.asList ?? null;
            if (xy === null || xy.length !== 2) return null;
            const x = xy[0].asDouble, y = xy[1].asDouble;
            if (x === null || y === null) return null;
            return new CGPoint(x * bounds.width, y * bounds.height);
        };
        const w = bounds.width, h = bounds.height;
        if (g.get('type')?.asString === 'radial') {
            const center = point('start') ?? new CGPoint(w / 2, h / 2), end = point('end') ?? new CGPoint(w, h);
            return new Gradient(zipStops(places, inks), 0, { center, radius: new CGSize(Math.abs(end.x - center.x), Math.abs(end.y - center.y)) });
        }
        let from = point('start'), to = point('end');
        if (from === null || to === null) {
            const angle = (g.get('angle')?.asDouble ?? 90) * Math.PI / 180;
            from = new CGPoint((0.5 - Math.cos(angle) / 2) * w, (0.5 - Math.sin(angle) / 2) * h);
            to = new CGPoint((0.5 + Math.cos(angle) / 2) * w, (0.5 + Math.sin(angle) / 2) * h);
        }
        return Painter.linear(from, Painter.stretched(from, to, bounds.size), zipStops(places, inks), bounds.size);
    }

    static stretched(from, to, size) {
        const w = size.width, h = size.height;
        if (!(w > 0 && h > 0)) return to;
        const x = (to.x - from.x) / w, y = (to.y - from.y) / h, length = x * x + y * y;
        if (!(length > 0)) return to;
        const dx = x / w / length, dy = y / h / length, reach = dx * dx + dy * dy;
        return new CGPoint(from.x + dx / reach, from.y + dy / reach);
    }

    static linear(from, to, stops, size) {
        if (stops.length === 0) return null;
        const last = stops[stops.length - 1].ink;
        const w = size.width, h = size.height;
        const dx = to.x - from.x, dy = to.y - from.y, length = Math.hypot(dx, dy);
        if (!(length > 0)) return new Gradient([{ at: 0, ink: last }, { at: 1, ink: last }], 180);
        const ux = dx / length, uy = dy / length, span = Math.max(0.001, Math.abs(ux) * w + Math.abs(uy) * h);
        const offset = from.x * ux + from.y * uy - (w / 2 * ux + h / 2 * uy - span / 2);
        return new Gradient(stops.map(s => ({ at: (offset + s.at * length) / span, ink: s.ink })), Math.atan2(dy, dx) * 180 / Math.PI + 90);
    }

    outline(e, c, bounds, frame = null) {
        const s = e.style;
        const vector = this.images.path(s.pathData);
        if (vector == null) return null;
        const node = vector.content.nodes.find(n => !n.group && n.verbCount > 0);
        if (node === undefined) return null;
        const box = vector.content.box(node);
        if (box == null) return null;
        const inner = c.clone();
        if (s.contentMode !== 'original') inner.t = PathFrame.fit(box, bounds.size).then(c.t);
        return [frame?.content ?? vector.content, frame?.node ?? node, inner];
    }

    path(e, c, bounds, shown) {
        const s = e.style, palette = this.palette;
        const outline = this.outline(e, c, bounds, shown?.pathFrame ?? null);
        if (outline === null) return;
        const [vector, node, inner] = outline;
        const ink = shown?.fill.ink ?? palette.ink$_(s.background ?? s.foreground);
        if (ink != null) {
            H.loom_path_begin();
            inner.trace(vector, node);
            H.loom_path_fill(u32(ink.faded(c.alpha).packed), bool(s.fillRule === 'evenOdd'));
        }
        const border = shown?.border ?? s.borderWidth;
        if (!(border > 0)) return;
        H.loom_path_begin();
        const declared = LoomStrokeDash.init$_(s.dash);
        const dash = declared === null ? null : new LoomStrokeDash(declared.pattern, shown?.dashPhase ?? declared.phase);
        inner.traceStroke$_$_$trim$dash$unit(vector, node, shown?.pathStroke ?? StrokeTrim.init$_(s.stroke), dash, c.t.magnitude);
        H.loom_path_stroke(u32((shown?.edge.ink ?? palette.ink$_$_(s.borderColor, 'separator')).faded(c.alpha).packed), f32(border * c.t.magnitude),
            u32(LoomStrokeCap.init$named(s.lineCap).rawValue), u32(LoomStrokeJoin.init$named(s.lineJoin).rawValue));
    }

    content(e, look, c, bounds, padding, radii, visible, shown) {
        const s = e.style, palette = this.palette;
        const inner = new CGRect(padding.leading, padding.top, Math.max(0, bounds.width - padding.horizontal), Math.max(0, bounds.height - padding.top - padding.bottom));
        switch (e.kind) {
            case NodeKind.text: this.text(e, look, c, inner, visible); break;
            case NodeKind.image:
                this.picture(e, look, c, inner, s.clip ? radii : new Radii(), shown?.blur ?? look.blur);
                if (s.checkmark.length !== 0) this.checkmark(e, look, c, inner, this.turn);
                break;
            case NodeKind.svg: {
                const vector = s.vector;
                if (vector != null) {
                    const stroke = VectorStroke.init$_$trim$unit(LoomStrokeOverride.init$_(s), shown?.pathStroke ?? null, c.t.magnitude);
                    c.vector(vector, inner, palette.ink$_$_(this.foreground(e), 'text'), palette.ink$_(s.tint), stroke, true);
                }
                break;
            }
            case NodeKind.media: this.media$_$_$_$_(e, c, inner, radii); break;
            case NodeKind.divider: this.divider(e, c, inner, shown?.dividerInk ?? null); break;
            case NodeKind.toggle: this.toggle(e, look, c, bounds); break;
            case NodeKind.segments: if (!this.drawGlassSegments(e, c)) this.segments(e, c); break;
            case NodeKind.slider:
                if (SeekBar.isLinear(e)) this.linear(e, look, c, bounds, visible);
                else this.slider(e, c, e.style.vertical ? bounds : inner);
                break;
            case NodeKind.stepSlider: this.steps(e, c); break;
            case NodeKind.progress: this.progress(e, c, inner); break;
            case NodeKind.spinner: case NodeKind.infiniteProgress: this.spinner(e, c, inner); break;
            case NodeKind.radialProgress: this.radial(e, c, bounds); break;
            case NodeKind.pieChart: this.pieChart(e, c, bounds); break;
            case NodeKind.fireTimer: this.fireTimer(e, c, bounds); break;
            case NodeKind.textField: case NodeKind.searchField: this.input(e, c, bounds); break;
            case NodeKind.tokenField:
                this.tokens(e, c, bounds, inputCanvas => this.input(e, inputCanvas, bounds));
                this.scroller(e, c);
                break;
            case NodeKind.codeField: this.code(e, c); break;
            case NodeKind.colorPicker: ColorPicker.of(e).paint(c, bounds, s.clip ? radii : null); break;
            case NodeKind.chart: this.chart$_$_$_(e, c, bounds); break;
            case NodeKind.chartPreview: this.chartPreview(e, c, bounds); break;
            case NodeKind.chartLegend: this.chartLegend(e, c, bounds); break;
            case NodeKind.particles: this.particles(e, c, bounds, Particles.of(e)); break;
            case NodeKind.voiceBlob: this.voiceBlob(e, c, bounds, visible); break;
            case NodeKind.timePicker:
                if (look.clips) c.clipping(bounds, new Radii(), clipped => this.timePicker(e, clipped));
                else this.timePicker(e, c);
                break;
            case NodeKind.glassWave: if (this.glassWave(e, c, bounds)) this.again(frameRate); break;
            case NodeKind.scene3D:
                if (this.scene !== null) this.scene(e, c, bounds, s.clip ? radii : new Radii(), visible);
                else Log.note(`no drawing for ${e.kind.name}`);
                break;
            default: break;
        }
    }

    particles(e, c, bounds, particles) {
        const palette = this.palette;
        if (particles.update(e, palette, this.time, bounds.size)) this.again(Particles.frame);
        particles.ranges.forEach((range, cell) => {
            if (range.isEmpty) return;
            const name = particles.names[cell], side = new CGSize(particles.sides[cell], particles.sides[cell]);
            const art = name.length === 0 ? null : this.images.art(name) ?? null, base = name.length === 0 ? side : this.images.size(name) ?? side;
            for (let index = range.lowerBound; index < range.upperBound; index++) {
                const spark = particles.sparks[index];
                const ink = spark.ink.opaque(1), tint = particles.tinted[cell] ? ink : null;
                const size = new CGSize(base.width * spark.scale, base.height * spark.scale);
                const rect = new CGRect(spark.x - size.width / 2, spark.y - size.height / 2, size.width, size.height);
                if (art === null) {
                    c.fill$_$_$_$gradient$border$borderInk$dash(rect, Radii.init$_(Math.min(size.width, size.height) / 2), spark.ink);
                } else if (art.$ === 'vector') {
                    const rotated = c.clone();
                    rotated.alpha *= spark.ink.a;
                    rotated.t = Affine.translation(-spark.x, -spark.y).then(Affine.rotation(spark.turn)).then(Affine.translation(spark.x, spark.y)).then(c.t);
                    const icon = art._1;
                    const iconTint = icon.tint == null ? null : ColorRef.init$string(icon.tint);
                    rotated.vector(art._0, rect, ink, tint ?? (iconTint == null ? null : palette.ink$_$_(iconTint, 'text')));
                } else {
                    const faded = c.clone();
                    faded.alpha *= spark.ink.a;
                    faded.image(art._0, rect, rect, new Radii(), this.time, tint);
                }
            }
        });
    }

    text(e, look, c, inner, visible) {
        const s = e.style, type = this.type, palette = this.palette;
        const text = look.text(e, type, inner.width, s.counter.length === 0 ? this.state(e)?.tint ?? null : null, this.drawsGone), content = text.content, block = text.block;
        const dy = Math.max(0, rounded((inner.height - block.size.height) / 2));
        const y = inner.minY + dy, x = inner.minX;
        const selection = this.selection;
        if (selection != null && selection.element === e) {
            const ink = this.glass.keyWindow() ? palette.colors.get('selection') ?? palette.ink$_$_(ColorRef.token('accent'), 'accent').faded(0.3) : Ink.init$rgb$_(0xaaaaaa);
            for (const rect of type.placed$_(e).rects(selection.range)) c.fill$_$_(rect, ink);
        }
        const placed = new Typesetter.Placed(content, block, s.textAlign, inner.width, new CGPoint(x, y));
        const path = look.path;
        if (path !== null) {
            const run = look.pathText ?? new TextAlongPath();
            look.pathText = run;
            if (run.draw(placed, path, new CGRect(CGPoint.zero, e.frame.size), c, visible, this.animations.clock(e, this.time + this.animations.lag), this.animations.lag,
                this.turn, this.active && !this.isFixture && !this.reducesMotion)) {
                if (run.isMoving && !this.animations.stands(e)) this.again(1.0 / 60);
                return;
            }
        }
        const shown = look.changes;
        if (shown == null) return this.draw$_$_$_(placed, e, c);
        const splits = s.glyphRange.isNull && this.selection?.element !== e;
        if (shown.show$_$_$_$turn$reducesMotion$moves$splits$at(placed, e, type, this.turn, this.reducesMotion, this.animations.moves(e), splits, this.time)) this.contentSteps += 1;
        if (shown.roll != null && s.glyphRange.isNull) {
            c.backgrounds(placed);
            for (const glyph of shown.roll.glyphs(this.time)) if (glyph.pose.opacity > 0) this.draw$_$of$_(glyph, placed, c);
        } else if (shown.morph != null) {
            const morph = shown.morph;
            for (const step of morph.letters.steps(this.time)) {
                this.draw$_$of$in$_(step, step.isNew ? morph.letters.new : morph.letters.old, step.isNew ? placed : morph.old, c);
            }
        } else if (shown.stream != null) {
            this.draw$_$_$_$_$_(shown.stream, placed, e, shown.frame, c);
        } else if (shown.swap != null) {
            const swap = shown.swap;
            for (const { content: old, pose } of swap.leaving(this.time)) {
                this.draw$_$_$_(old.placed, e, c.moved(old.origin.x - shown.frame.minX, old.origin.y - shown.frame.minY + pose.offset * e.frame.height, pose.opacity));
            }
            const pose = swap.entering(this.time);
            if (pose.opacity > 0) this.draw$_$_$_(placed, e, c.moved(0, pose.offset * e.frame.height, pose.opacity));
        } else {
            return this.draw$_$_$_(placed, e, c);
        }
        this.contentSteps += 1;
        this.again(frameRate);
    }

    draw$_$of$in$_(step, text, placed, cIn) {
        const center = text.center(step.letter), x = center.x, y = center.y;
        const c = cIn.moved(step.pose.x, step.pose.y, step.pose.opacity);
        c.t = Affine.translation(-x, -y).then(Affine.scale(step.pose.scale, step.pose.scale)).then(Affine.translation(x, y)).then(c.t);
        c.textPiece(this.type.piece(text.letters[step.letter], placed.block), placed);
    }

    draw$_$of$_(glyph, placed, cIn) {
        const first = placed.content.spans[0], baseline = placed.block.baselines[0];
        if (first === undefined || baseline === undefined) return;
        const span = first.clone();
        span.text = glyph.text;
        const block = this.type.block$_(new Typesetter.Key([span], undefined, Infinity, 1, undefined, undefined, placed.content.lineHeight, undefined, undefined, undefined, placed.content.secret));
        const left = placed.origin.x + placed.block.lead(0, placed.width, placed.align) + glyph.x;
        const x = left + glyph.advance / 2, y = placed.origin.y + baseline - span.face.size * capHeight / 2;
        const c = cIn.moved(0, glyph.pose.offset * (placed.block.ascent + placed.block.descent), glyph.pose.opacity);
        c.t = Affine.translation(-x, -y).then(Affine.scale(glyph.pose.scale, glyph.pose.scale)).then(Affine.translation(x, y)).then(c.t);
        this.drawText(block, c, left, placed.origin.y + baseline - (block.baselines[0] ?? baseline), glyph.advance, Align.start, placed.content.tint);
    }

    drawText(block, c, x, y, width, align, tint) {
        c.text(block, x, y, width, align, tint);
        for (const strike of block.strikes) {
            const left = x + block.lead(strike.line, width, align);
            c.fill$_$_(strike.rect.offsetBy(left, y), tint ?? strike.ink);
        }
    }

    draw$_$_$_(placed, e, c) {
        const block = placed.block, x = placed.origin.x, y = placed.origin.y;
        this.quotes(placed, c);
        c.backgrounds(placed);
        const piece = e.style.glyphRange.isNull ? null : this.type.piece(e.style.glyphRange, placed) ?? null;
        if (piece !== null) {
            c.textPiece(piece, placed);
        } else {
            this.drawText(block, c, x, y, placed.width, placed.align, placed.content.tint);
        }
        this.dust(e, c, placed.content, block, placed.origin, placed.width);
        this.drawAttachments(placed, c, (name, inner, rect) => {
            const face = this.face(e, name);
            if (this.isFixture && this.art === null && this.images.art(face.name) == null) return;
            this.image(e, face, inner, rect, new Radii());
        });
    }

    draw$_$at$current$on(placedIn, origin, current, c) {
        const placed = new Typesetter.Placed(placedIn.content, placedIn.block, placedIn.align, placedIn.width, origin);
        c.backgrounds(placed);
        this.drawText(placed.block, c, origin.x, origin.y, placed.width, placed.align, placed.content.tint);
        this.drawAttachments(placed, c, (name, inner, rect) => {
            if (!(name.length !== 0 && rect.width > 0 && rect.height > 0)) return;
            this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(name, inner, rect, new Radii(), 'fit', current, this.images.takesInk(name) ? current : null);
        });
    }

    drawAttachments(placed, c, picture) {
        const block = placed.block, x = placed.origin.x, y = placed.origin.y;
        block.forEachImageRect(placed.content.marks, line => new CGPoint(block.lead(line, placed.width, placed.align), 0), (name, rect, shown, height) => {
            const inner = c.clone();
            inner.alpha *= shown;
            const tall = height ?? Math.min(rect.width, rect.height * 1.25);
            picture(name, inner, new CGRect(x + rect.minX, y + rect.midY - tall / 2, rect.width, tall));
        });
    }

    dust(e, c, content, block, origin, width) {
        const hidden = content.marks.filter(m => m.spoiler && m.shown < 1);
        if (hidden.length === 0) return;
        const shown = hidden[0].shown;
        const rects = hidden.flatMap(mark => block.rects(mark.start, mark.end, line => new CGPoint(origin.x + block.lead(line, width, e.style.textAlign), origin.y)));
        new Dust(rects, c, this.window).paint(c, this.palette.ink$_$_(this.foreground(e), 'text').faded(1 - shown), this.dustTime);
        if (shown > 0) this.again(frameRate);
        else if (this.active) this.again(Dust.frame);
    }

    blursItself(e) {
        if (!(e.kind === NodeKind.image && this.images.art(e.style.image)?.$ === 'bitmap')) return false;
        return LoomImagePlacement.init$_(e.style.contentMode)?.insets == null;
    }

    picture(e, look, cIn, rectIn, radiiIn, blur) {
        const next = this.face(e, e.style.image);
        const [c, rect, radii] = this.symbolPlace(e, next.name, cIn, rectIn, radiiIn);
        const shown = look.changes;
        if (shown == null) return this.image(e, next, c, rect, radii, blur);
        if (shown.show$_$_$_$turn$at(next, e, this.images, this.turn, this.time)) this.contentSteps += 1;
        const swap = shown.fade;
        if (swap == null) return this.image(e, shown.face ?? next, c, rect, radii, blur);
        for (const { content: old, pose } of swap.leaving(this.time)) this.image(e, old, c.moved(0, 0, pose.opacity), rect, radii, blur);
        const entering = swap.entering(this.time).opacity;
        if (entering > 0) this.image(e, shown.face ?? next, c.moved(0, 0, entering), rect, radii, blur);
        this.contentSteps += 1;
        this.again(frameRate);
    }

    face(e, nameIn) {
        const s = e.style, palette = this.palette;
        const state = this.state(e);
        let name = nameIn, tint = state?.tint ?? palette.ink$_(s.tint);
        if (state !== null && state.image.length !== 0) name = state.image;
        const symbol = fieldsOf(s.symbol);
        if (symbol !== null && Images.isSymbol(name) && this.images.art(name) == null) {
            name = symbol.get('fallback')?.asString ?? '';
            tint = tint ?? palette.ink$_$_(this.foreground(e), 'accent');
        }
        return new ShownContent.Face(name, tint ?? null);
    }

    image(e, face, c, rect, radii, blur = null) {
        const s = e.style, name = face.name, palette = this.palette;
        if (s.checkmark.length !== 0 && !this.images.takesInk(name) && this.images.symbolSize(name, s.symbol) == null) {
            const size = this.images.size(name);
            if (size != null && size.width > 0 && size.height > 0 && !size.equals(rect.size)) {
                const place = LoomImagePlacement.center.rect(size, rect);
                if (s.clip) return c.clipping(rect, radii, inner => this.image(e, face, inner, place, new Radii(), blur));
                return this.image(e, face, c, place, radii, blur);
            }
        }
        const tint = face.tint ?? (this.images.takesInk(name) && !s.originalColors ? palette.ink$_$_(this.foreground(e), 'accent') : null);
        if (!(name.length !== 0 && rect.width > 0 && rect.height > 0)) return;
        if (this.isFixture && this.art === null && this.images.art(name) == null) {
            if (s.symbol.k === K.record) return;
            return this.standIn(c, rect, tint ?? palette.ink$_$_(this.foreground(e), 'accent'));
        }
        this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(name, c, rect, radii, s.contentMode, palette.ink$_$_(this.foreground(e), 'text'), tint,
            blur ?? this.look(e).blur, s.linearGray && tint === null, LoomImageSampling.init$_(s.sampling));
    }

    draw$_$_$_$_$mode$current$tint$blur$gray$sampling(name, c, rect, radii, mode, current, tint, blur = 0, gray = false, sampling = LoomImageSampling.linear) {
        const palette = this.palette;
        if (this.art?.(name, c, rect) === true || this.hosted(name, c, rect, radii, mode, tint)) return;
        const placement = LoomImagePlacement.init$_(mode) ?? LoomImagePlacement.fit;
        const art = (gray ? this.images.gray(name) : this.images.art(name)) ?? null;
        if (art === null) return this.placeholder(name, c, rect, radii);
        if (art.$ === 'vector') {
            const vector = art._0, icon = art._1;
            const ink = i => (gray ? Ink.init$rgba(LoomLinearGray.rgba(i.packed)) : i);
            const size = this.images.size(name) ?? vector.size;
            const body = (cIn, picture) => {
                const inner = cIn.clone();
                let placed = picture;
                const x = picture.width / size.width, y = picture.height / size.height;
                if (size.width > 0 && size.height > 0 && Math.abs(x - y) > 1e-9) {
                    inner.t = Affine.scale(x, y).then(Affine.translation(picture.minX, picture.minY)).then(inner.t);
                    placed = new CGRect(CGPoint.zero, size);
                }
                const base = icon.base;
                if (base != null) {
                    const k = placed.width / base.side, plate = placed.insetBy(k * base.inset, k * base.inset);
                    const radius = base.shape === 'circle' ? plate.width / 2 : base.shape === 'round' ? k * 5 : 0;
                    const plateInk = palette.ink$_(base.color);
                    inner.fill$_$_$_$gradient$border$borderInk$dash(plate, Radii.init$_(radius), plateInk == null ? null : ink(plateInk));
                    placed = new CGRect(placed.midX - vector.size.width * k / 2, placed.midY - vector.size.height * k / 2, vector.size.width * k, vector.size.height * k);
                }
                if (icon.flip === true || icon.mirror === true) {
                    const x = placed.midX, y = placed.midY;
                    inner.t = Affine.translation(-x, -y).then(Affine.scale(icon.mirror === true ? -1 : 1, icon.flip === true ? -1 : 1)).then(Affine.translation(x, y)).then(inner.t);
                }
                const iconTint = icon.tint == null ? null : ColorRef.init$string(icon.tint);
                inner.vector(vector, placed, ink(current), tint ?? (iconTint == null ? null : ink(palette.ink$_$_(iconTint, 'text'))));
            };
            const parts = this.parts(placement, size, rect, c);
            switch (placement.$) {
                case 'fit': case 'stretch': for (const part of parts) body(c, part.picture); break;
                default: c.clipping(rect, radii, clipped => { for (const part of parts) clipped.clipping(part.target, new Radii(), inner => body(inner, part.picture)); });
            }
            return;
        }
        const id = art._0, scale = art.scale;
        const size = new CGSize(u32Result(H.loom_image_width(u32(id))) / scale, u32Result(H.loom_image_height(u32(id))) / scale);
        const parts = this.parts(placement, size, rect, c), sliced = placement.insets != null;
        const soft = blur > 0 && !sliced && c.blurred(id, rect, parts[0].picture, blur, this.time, tint);
        if (sliced && size.width > 0) {
            c.clipping(rect, radii, clipped => { for (const part of parts) clipped.image(id, part.target, part.picture, new Radii(), this.time, tint); });
        } else if (!soft && !c.image(this.sampled(id, sampling, c, parts[0].picture), parts[0].target, parts[0].picture, radii, this.time, tint)) {
            this.placeholder(name, c, rect, radii);
        }
        if (H.loom_image_duration(u32(id)) > 0 && u32Result(H.loom_image_frame_count(u32(id))) > 1) this.pace(frameRate);
    }

    state(e) {
        const s = e.style, palette = this.palette;
        const target = s.hasStateContent ? Painter.stateTarget(e) : null;
        if (target === null || target.style.disabled) return null;
        if (this.pressLook === target) return { image: s.pressImage, tint: s.pressImage.length === 0 ? palette.ink$_(s.pressTint) : null };
        if (this.hoverContent !== target) return null;
        return { image: s.hoverImage, tint: s.hoverImage.length === 0 ? palette.ink$_(s.hoverTint) : null };
    }

    static takesState(e) { return e.kind === NodeKind.button || e.style.onTap != null; }

    static stateTarget(e) {
        for (let x = e; x != null; x = x.parent) if (Painter.takesState(x)) return x;
        return null;
    }

    changesContent(e) {
        const holds = x => {
            if (x.style.hasStateContent) return true;
            for (const { element } of this.shownChildren(x)) if (!Painter.takesState(element) && holds(element)) return true;
            return false;
        };
        return Painter.takesState(e) && holds(e);
    }

    parts(placement, size, rect, c) {
        if (placement.$ !== 'viewport') return placement.parts(size, rect);
        const attached = placement._0;
        const scroll = c.viewport?.inverse ?? null;
        if (scroll === null) return [{ target: rect, picture: rect }];
        const box = c.place.then(scroll).bounds(rect), x = rect.width / box.width, y = rect.height / box.height;
        if (!(box.width > 0 && box.height > 0)) return [{ target: rect, picture: rect }];
        return [{ target: rect, picture: new CGRect(rect.minX - (box.minX - attached.minX) * x, rect.minY - (box.minY - attached.minY) * y, attached.width * x, attached.height * y) }];
    }

    stencil(id, size, mode, c, rect, ink) {
        for (const { target, picture } of (LoomImagePlacement.init$_(mode) ?? LoomImagePlacement.fit).parts(size, rect)) {
            c.image(id, target, picture, new Radii(), this.time, ink);
        }
    }

    stand(name) {
        const known = this.stands.get(name);
        if (known !== undefined) return known;
        if (this.stands.size >= 1024) this.stands.clear();
        const made = Stand.init$_(name);
        this.stands.set(name, made);
        return made;
    }

    standIn(c, rect, ink) {
        const turn = 2 * Math.PI / 180, reach = 0.3;
        const points = [];
        for (let step = 0; step < 180; step++) {
            points.push(new CGPoint(rect.midX + Math.cos(step * turn) * rect.width * reach, rect.midY + Math.sin(step * turn) * rect.height * reach));
        }
        c.fill$_$_(points, ink);
    }

    placeholder(name, c, rect, radii) {
        if (this.isFixture) return;
        const stand = this.stand(name);
        switch (stand.$) {
            case 'empty': break;
            case 'track': c.fill$_$_$_$gradient$border$borderInk$dash(rect, radii, this.palette.ink$_$_(ColorRef.token('track'), 'track').faded(0.6)); break;
            case 'person': {
                const round = Math.abs(rect.width - rect.height) < 1 && radii.isZero ? Radii.init$_(rect.width / 2) : radii;
                c.fill$_$_$_$gradient$border$borderInk$dash(rect, round, null, stand._0);
                if (stand.initials.length === 0) return;
                const face = new Face(Palette.rounded, rounded(rect.height * 0.42), 600);
                const block = this.type.line(stand.initials, face, new Ink(1, 1, 1));
                const top = rect.midY + face.size * capHeight / 2 - (block.baselines[0] ?? 0);
                c.text(block, rect.minX, top, rect.width, Align.center);
                break;
            }
        }
    }

    static source(e) { return e.style.image.length === 0 ? e.style.text : e.style.image; }

    hosted(name, c, rect, radii, mode, tint) {
        const picture = this.images.host?.(name, rect.size) ?? null;
        if (picture === null) return false;
        const size = new CGSize(u32Result(H.loom_image_width(u32(picture.id))), u32Result(H.loom_image_height(u32(picture.id))));
        if (size.width > 0) c.image(picture.id, rect, (LoomImagePlacement.init$_(mode) ?? LoomImagePlacement.fit).rect(size, rect), radii, this.time, tint);
        if (picture.next != null) this.pace(picture.next);
        return true;
    }

    media$_$_$_$_$mode$tint(name, c, rect, radii, mode = 'fit', tint = null) {
        const resolved = this.mediaPicture(name, c, rect, radii, mode, tint)?.name ?? null;
        if (resolved === null) return;
        this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(resolved, c, rect, radii, mode, this.palette.ink$_$_(ColorRef.token('text'), 'text'), tint);
    }

    mediaPicture(name, c, rect, radii, mode, tint, useRegistry = false) {
        if (this.art?.(name, c, rect) === true || this.hosted(name, c, rect, radii, mode, tint)) return null;
        const source = this.mediaPlayers.source(name) ?? null;
        if (useRegistry && source !== null && source.isData && source.kind === 'lottie') {
            const registered = this.images.registeredPicture(source);
            if (registered !== null) return { name, id: registered.image.id, registered };
        } else {
            const id = this.images.picture(name) ?? null;
            if (id !== null) return { name, id, registered: null };
            const identity = source?.identity ?? null;
            if (identity !== null) {
                const found = this.images.picture(identity) ?? null;
                if (found !== null) return { name: identity, id: found, registered: null };
            }
        }
        if (name.startsWith('chat-reaction-emoji:')) {
            const block = this.type.line(characters(name).slice(20).join(''), new Face(Palette.system, rect.height * 0.86, 400), new Ink(0, 0, 0));
            c.text(block, rect.midX - block.size.width / 2, rect.midY - block.size.height / 2, block.size.width, Align.start);
            return null;
        }
        Log.missing('media', name);
        this.placeholder(name, c, rect, radii);
        return null;
    }

    media$_$_$_$_(e, c, rect, radii) {
        const name = Painter.source(e);
        const mode = e.style.contentMode.length === 0 ? 'fill' : e.style.contentMode, tint = this.palette.ink$_(e.style.tint);
        if (this.embed?.(name, e, c, rect, radii) === true) return;
        const resolved = this.mediaPicture(name, c, rect, radii, mode, tint, true);
        if (resolved === null) return;
        const id = resolved.id, registered = resolved.registered;
        const size = new CGSize(u32Result(H.loom_image_width(u32(id))), u32Result(H.loom_image_height(u32(id)))), played = this.mediaPlayers.show(e, name, id, registered?.revision ?? null, this.time) ?? null;
        const picture = (LoomImagePlacement.init$_(mode) ?? LoomImagePlacement.fill).rect(size, rect);
        if (!c.image(this.sampled(id, LoomImageSampling.init$_(e.style.sampling), c, picture, registered?.image ?? null), rect, picture, radii, played?.time ?? this.time, tint)) {
            this.placeholder(name, c, rect, radii);
        }
        if (played?.moves ?? (H.loom_image_duration(u32(id)) > 0 && u32Result(H.loom_image_frame_count(u32(id))) > 1)) this.pace(frameRate);
    }

    divider(e, c, slot, animated) {
        const ink = animated ?? this.palette.ink$_$_(e.style.foreground ?? e.style.background, 'separator');
        const hair = 0.5;
        if (e.layoutParentKind === NodeKind.hstack) {
            c.fill$_$_(new CGRect(slot.minX, slot.minY, Math.min(slot.width, Math.max(hair, slot.width >= 1 && e.style.width != null ? slot.width : hair)), slot.height), ink);
        } else {
            const height = e.style.height ?? hair;
            c.fill$_$_(new CGRect(slot.minX, slot.maxY - Math.min(slot.height, height), slot.width, Math.min(slot.height, height)), ink);
        }
    }

    toggleChoice(e) {
        const choice = this.toggleChoices.get(e);
        if (choice === undefined || choice.toggle !== e) return null;
        return choice.side;
    }

    settleToggles() {
        for (const key of [...this.toggleChoices.keys()]) if (this.toggleChoices.get(key)?.outlivesRender() !== true) this.toggleChoices.delete(key);
    }

    toggle(e, look, cIn, bounds) {
        const palette = this.palette;
        const dragging = this.toggleDrag;
        const drag = dragging != null && dragging.element === e && dragging.motion.isDragged ? dragging.motion : null;
        const on = drag?.side ?? this.toggleChoice(e) ?? (e.style.value !== 0);
        const k = Math.max(0, Math.min(bounds.width / 44, bounds.height / 24));
        const disabled = e.style.disabled;
        const slide = look.slide ?? new SwitchSlide();
        look.slide = slide;
        slide.update(e, on, this.toggleDrag?.element === e && !disabled, drag?.offset ?? 0, this.turn, this.time, this.reducesMotion || PressFades.areInstant);
        if (slide.isMoving) this.again(frameRate);
        const place = slide.place, lift = slide.lift;
        const track = new CGRect(bounds.midX - 22 * k, bounds.midY - 10 * k, 44 * k, 20 * k);
        const ink = disabled ? palette.ink$_$_(e.style.disabledTint, 'disabledTrack')
            : palette.ink$_$_(e.style.offTint, 'toggleOff').mixed(palette.ink$_$_(e.style.tint, 'accent').switchTrack, Math.min(1, Math.max(0, slide.place)));
        cIn.fill$_$_$_$gradient$border$borderInk$dash(track, Radii.init$_(track.height / 2), ink);
        const knob = new CGRect(track.minX + (2 + 14 * place - 7 * lift) * k + slide.offset, track.minY + (2 - 4 * lift) * k, (26 + 14 * lift) * k, (16 + 8 * lift) * k);
        const c = cIn.clone();
        const lens = this.liveLens(e) ?? null;
        if (lens !== null && this.drawLens(lens, e, c, new CGPoint(knob.midX, knob.midY))) {
            if (lens.lifted) return;
            c.alpha *= 1 - slide.lift;
        }
        c.shadow$_$radius$dx$dy$blur$_(knob, knob.height / 2, 0, 0.5, 1, new Ink(0, 0, 0, 0.2));
        c.fill$_$_$_$gradient$border$borderInk$dash(knob, Radii.init$_(knob.height / 2), new Ink(1, 1, 1, disabled ? 0.6 : 1));
    }

    static fraction(e) {
        const s = e.style;
        const low = s.minValue, high = s.maxValue;
        if (!(high > low)) return Math.max(0, Math.min(1, s.progress ?? s.value));
        return Math.max(0, Math.min(1, ((s.progress ?? s.value) - low) / (high - low)));
    }

    progress(e, c, rect) {
        const radii = Radii.init$_(rect.height / 2);
        c.fill$_$_$_$gradient$border$borderInk$dash(rect, radii, this.palette.ink$_$_(e.style.background, 'track'));
        c.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(rect.minX, rect.minY, rect.width * Painter.fraction(e), rect.height), radii,
            this.palette.ink$_$_(e.style.tint ?? e.style.foreground, 'accent'));
    }

    static progressArc(e, side) {
        const s = e.style;
        const width = s.lineWidth != null ? s.lineWidth : Math.max(1.6, 2.25 * side / 50);
        const inset = s.inset + (s.lineWidth == null ? 5 : 0);
        const fraction = Math.max(0, Math.min(1, s.progress ?? 0.8));
        return { radius: Math.max(0, side - width - inset) / 2, width, sweep: 2 * Math.PI * fraction };
    }

    spinner(e, c, rect) {
        if (e.kind === NodeKind.spinner) {
            this.spinnerFins(c, rect, this.palette.ink$_$_(DesktopSpinner.colorRef(e), 'text'));
            return;
        }
        const arc = Painter.progressArc(e, Math.min(rect.width, rect.height));
        if (!(arc.radius > 0 && arc.width > 0 && arc.sweep > 0)) return;
        this.spin(c, rect, arc.radius, arc.width, arc.sweep, this.palette.ink$_$_(e.style.foreground ?? e.style.tint, 'accent'));
    }

    spin(c, rect, radius, width, sweep, ink) {
        const from = ((this.time - this.animations.lag) % 1) * 2 * Math.PI;
        c.arc(new CGPoint(rect.midX, rect.midY), radius, from, from + sweep, width, ink);
        if (sweep < 2 * Math.PI) this.again(frameRate);
    }

    input(e, cIn, bounds) {
        const palette = this.palette;
        const active = this.field?.element === e ? this.field : null;
        const layout = new FieldLayout(e, this.type, active, this.texts);
        const c = cIn.clone();
        if (layout.search != null) {
            const shift = this.search(e, layout.search, layout.block, c);
            c.t = Affine.translation(shift, 0).then(c.t);
        }
        c.clipping(layout.area, new Radii(), inner => {
            if (active?.edit != null) {
                for (const rect of layout.rects(active.edit.selection)) inner.fill$_$_(rect, palette.ink$_$_(ColorRef.token('accent'), 'accent').faded(0.3));
            }
            if (layout.search?.model.hasText !== false) inner.text(layout.block, layout.left, layout.top, layout.area.width, layout.align);
            if (active === null) return;
            const edit = active.edit, phase = Math.max(0, this.time - active.since);
            for (const rect of layout.rects(edit.marked ?? { lowerBound: 0, upperBound: 0, isEmpty: true, count: 0 })) {
                inner.fill$_$_(new CGRect(rect.minX, rect.maxY - 1, rect.width, 1), palette.ink$_$_(this.foreground(e), 'text'));
            }
            if (!edit.selection.isEmpty) return;
            if (phase % 1 < 0.5) inner.fill$_$_(layout.caret(edit.caret), palette.ink$_$_(e.style.caretColor, 'accent'));
            this.again(0.5 - phase % 0.5 + 0.01);
        });
    }

    static scrollIndicator(e) { return ScrollBar.Track.init$_(e)?.knob ?? null; }

    indicator(e) {
        if (this.bar.shown === e) return 1;
        const scrolled = this.scrolled;
        if (scrolled === null || scrolled.element !== e) return 0;
        return Math.max(0, Math.min(1, (1.2 - (this.time - scrolled.at)) / 0.3));
    }

    scroller(e, c) {
        const strength = this.indicator(e);
        let knob = strength > 0 ? Painter.scrollIndicator(e) : null;
        if (knob === null) return;
        const ink = this.palette.ink$_$_(ColorRef.token('text'), 'text').faded(0.35 * strength);
        if (this.bar.shown === e) {
            knob = new CGRect(knob.minX - 2, knob.minY, knob.width + 2, knob.height);
        } else if (this.scrolled !== null) {
            const age = this.time - this.scrolled.at;
            this.again(age < 0.9 ? 0.9 - age : frameRate);
        }
        c.fill$_$_$_$gradient$border$borderInk$dash(knob, Radii.init$_(knob.width / 2), ink);
    }
}
