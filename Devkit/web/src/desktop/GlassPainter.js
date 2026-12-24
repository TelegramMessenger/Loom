import { CGPoint, CGRect } from '../core/geometry.js';
import { rounded } from '../core/swift.js';
import { NodeKind } from '../core/Document.js';
import { MetalGlassUniforms } from '../core/MetalGlassModel.js';
import { MetalGlassSegmentSize, MetalGlassSegmentedLayout } from '../core/MetalGlassControls.js';
import { GlassProgramSegmented } from '../core/GlassProgramSegmented.js';
import { LoomGlassTouchPlan } from '../core/GlassTouchPlan.js';
import { LoomGlassTiers } from '../core/GlassTiers.js';
import { LoomGlassMembership, LoomBlendingGlassRole } from '../core/GlassMembership.js';
import { LoomSegmentOption } from '../core/SegmentOptions.js';
import { LoomSegmentSelection } from '../core/SegmentSelection.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Log } from './Theme.js';
import { Painter } from './Painter.js';
import { Turn } from './Animations.js';
import { GlassLook, GlassHost } from './Glass.js';
import { BakedGlass } from './GlassBaked.js';
import { GlassPanel } from './GlassPanel.js';
import { GlassPath } from './GlassOutline.js';
import { GlassMember } from './GlassRenderer.js';
import { GlassClock, SegmentedGlass } from './GlassControls.js';
import { H, u32, bool, f32 } from './host.js';

const field = (v, name) => v.asRecord?.get(name) ?? null;

function keepLive(map) {
    for (const [key, held] of [...map]) if (held.element == null) map.delete(key);
}

export function install() {
    Object.assign(Painter, {
        glassFrame: 1.0 / 120,

        isShift(t) { return Math.abs(t.a - 1) < 1e-6 && Math.abs(t.d - 1) < 1e-6 && Math.abs(t.b) < 1e-6 && Math.abs(t.c) < 1e-6; },

        follows(t, factor) { return Math.abs(t.a - factor) < 1e-6 && Math.abs(t.d - factor) < 1e-6 && Math.abs(t.b) < 1e-6 && Math.abs(t.c) < 1e-6; },

        swell(scale, size) {
            const w = size.width / 2, h = size.height / 2;
            return Affine.translation(-w, -h).then(Affine.scale(scale, scale)).then(Affine.translation(w, h));
        },
    });

    Object.assign(Painter.prototype, {
        beginGlass() {
            this.glass.begin();
            this.grouped = new Set();
            this.flatPanels = 0;
            keepLive(this.swells);
            keepLive(this.segmented);
            keepLive(this.lenses);
            keepLive(this.segmentStrips);
        },

        glassFill(e, look, c, resting, bounds, radii, shown, ink, gradient, border, borderInk) {
            c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, ink, gradient);
            if (!this.grouped.has(e) && !this.single(e, look, c, resting, bounds, shown?.radii.tl ?? null)) this.surface(e.style.backdrop, c, bounds, radii);
            if (border > 0) c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, null, null, border, borderInk);
        },

        glassPath(e, look, c, resting, bounds, shown) {
            if (!this.grouped.has(e) && !this.single(e, look, c, resting, bounds, shown?.radii.tl ?? null, shown?.pathFrame ?? null)) {
                this.flatOutline(e, c, bounds, shown?.pathFrame ?? null);
            }
        },

        flatOutline(e, c, bounds, frame) {
            const backdrop = e.style.desktopBackdrop;
            if (!GlassPanel.covers(backdrop)) return;
            const outlined = this.outline(e, c, bounds, frame);
            if (outlined == null) return;
            const [vector, node, inner] = outlined;
            const flat = GlassLook.isBaked(backdrop) ? null : this.panel(backdrop);
            H.loom_path_begin();
            inner.trace(vector, node);
            H.loom_path_fill(u32((flat?.fill ?? new BakedGlass(backdrop, this.palette, 0, bounds.size).inside).faded(c.alpha).packed), bool(e.style.fillRule === 'evenOdd'));
            const line = flat?.line ?? null;
            if (line === null) return;
            H.loom_path_begin();
            inner.trace(vector, node);
            H.loom_path_stroke(u32(line.faded(c.alpha).packed), f32(0.5 * c.t.magnitude), u32(0), u32(0));
        },

        glassLook(e) {
            const look = GlassLook.of(e, this.palette, this.glass.keyWindow(), this.swells.get(e)?.press.pressed === true);
            if (look === null) return null;
            if (look.contentLensing) {
                Log.note('contentLensing is not drawn here, the children are drawn as they are');
                look.contentLensing = false;
            }
            return look;
        },

        pressState(e) {
            const held = this.glass.enabled ? this.swells.get(e) : undefined;
            if (held === undefined || held.element !== e) return null;
            const { state, moving } = held.state(GlassClock.now());
            if (moving) this.again(Painter.glassFrame);
            if (!state.active && !held.press.pressed) {
                this.swells.delete(e);
                return null;
            }
            return state;
        },

        answersWithGlass(e) {
            return this.glass.enabled && (this.lenses.has(e) || LoomGlassTouchPlan.target(e) != null);
        },

        member(e, look, base, bounds, factor, corner, frame = null) {
            if (!Painter.follows(base, factor)) return null;
            look = look.clone();
            const backdrop = e.style.backdrop;
            if (corner != null && corner > 0 && field(backdrop, 'radius') === null && field(backdrop, 'cornerRadius') === null) {
                look.radius = Math.min(corner, Math.min(bounds.width, bounds.height) / 2);
            }
            look.radius *= factor;
            const press = this.swells.has(e) ? this.pressState(e) : null;
            const shown = press !== null ? Painter.swell(press.scale, bounds.size).then(base) : base;
            const rect = shown.bounds(bounds);
            const made = new GlassMember({ element: e, rect, look, press });
            const data = e.style.pathData;
            if (data !== '') {
                const vector = this.images.path(data);
                const node = vector?.content.nodes.find(n => !n.group && n.verbCount > 0) ?? null;
                const path = node === null ? null : GlassPath.init$_$_$into$frame(vector.content, node, rect, frame);
                if (path === null) return null;
                made.path = path;
            }
            return made;
        },

        single(e, look, c, resting, bounds, corner, frame = null) {
            const made = this.member(e, look, resting, bounds, c.pressFactor, corner, frame);
            if (made === null) return false;
            const paint = () => this.glass.glass([made], e, 0, null, c.alpha);
            if (!(look.clip && made.path === null)) return paint();
            let drawn = false;
            c.clipping(bounds, new Radii(), () => { drawn = paint(); });
            return drawn;
        },

        group(container, c) {
            const apart = container.style.glassGroup === 0;
            const members = [];
            const tiers = new LoomGlassTiers();
            const cover = (e, t) => {
                if (!apart || e.style.hidden) return;
                if (e.kind.isTransparent) {
                    for (const child of e.children) cover(child, t);
                    return;
                }
                const shown = this.animations.covers(e) ? this.shown(e).look : null, frame = shown?.frame ?? e.frame;
                const resting = Affine.translation(this.swipes.offset(e), 0).then(shown?.turn.pose(frame) ?? Painter.pose(e)).then(t);
                tiers.cover(resting.bounds(new CGRect(0, 0, frame.size.width, frame.size.height)));
                if (!e.style.clip && !e.kind.isScroll) for (const child of e.children) cover(child, resting);
            };
            const join = (made, role) => {
                if (!apart) {
                    members.push(made);
                    return true;
                }
                return !role.isInteractive && tiers.add(made, made.rect, MetalGlassUniforms.maxElements, m => m.sharesPass(made));
            };
            const collect = (e, t, factor) => {
                for (const child of this.ordered(e)) {
                    const s = child.style;
                    if (s.hidden) continue;
                    let local = t;
                    const reorder = this.reorder;
                    if (reorder != null && reorder.drag.isActive) {
                        if (child === reorder.row) continue;
                        if (child.parent === reorder.loop) {
                            const shift = reorder.slide$of$at(child, this.time);
                            local = local.moved(shift.x, shift.y);
                        }
                    }
                    if (child.kind.isTransparent) {
                        collect(child, local, factor);
                        continue;
                    }
                    if (LoomGlassMembership.isPlainLeaf(child)) {
                        cover(child, local);
                        continue;
                    }
                    const role = LoomBlendingGlassRole.init$_$in$mergesPaths$isRaised(child, this.document, true, () => false);
                    const shown = role.isBlocked ? null : this.animated(child);
                    const opaque = (shown?.opacity ?? s.opacity) > 0.999;
                    if (role.isBlocked || !opaque || s.hidesBackface && (shown?.turn ?? new Turn(child)).facesAway || this.cubes.rest(child) != null) {
                        cover(child, local);
                        continue;
                    }
                    const frame = shown?.frame ?? child.frame, bounds = new CGRect(0, 0, frame.size.width, frame.size.height);
                    let resting = Affine.translation(this.swipes.offset(child), 0).then(shown?.turn.pose(frame) ?? Painter.pose(child)).then(local), scaled = factor;
                    const press = this.presses.current(child, this.time);
                    if (press != null) {
                        const x = frame.width * s.transformAnchor.x, y = frame.height * s.transformAnchor.y;
                        resting = Affine.translation(-x, -y).then(Affine.scale(press.scale, press.scale)).then(Affine.translation(x, y)).then(resting);
                        scaled *= press.scale;
                    }
                    let joined = false;
                    if (role.canJoin) {
                        const look = this.glassLook(child);
                        if (look !== null && this.glassSegments(child) === null) {
                            const made = this.member(child, look, resting, bounds, scaled, shown?.radii.tl ?? null, shown?.pathFrame ?? null);
                            if (made !== null) joined = join(made, role);
                        }
                    }
                    if (role.isBoundary || role.blocksChildren(joined)) {
                        cover(child, local);
                        continue;
                    }
                    collect(child, resting, scaled);
                }
                for (const pin of this.pins(e)) collect(pin.row, t.moved(0, pin.dy + this.animations.scrolled.slide.y), factor);
            };
            if (container.kind.isScroll) {
                const outer = this.animations.scrolled;
                if (this.animations.enter(container)) this.again(1.0 / 60);
                const slide = this.animations.scrolled.slide;
                collect(container, Affine.translation(-(container.scrollOffset.x + slide.x), -(container.scrollOffset.y + slide.y)).then(c.place), c.pressFactor);
                this.animations.scrolled = outer;
            } else {
                collect(container, c.place, c.pressFactor);
            }
            const passes = apart ? tiers.tiers : [members.slice(0, MetalGlassUniforms.maxElements)];
            for (let tier = 0; tier < passes.length; tier++) {
                const drawn = passes[tier];
                if (drawn.length === 0) continue;
                if (!this.glass.glass(drawn, container, tier, container.style.glassGroup, c.alpha)) return;
                for (const m of drawn) this.grouped.add(m.element);
            }
        },

        glassSegments(e) {
            if (!(this.glass.enabled && e.kind === NodeKind.segments && e.style.glassSize !== '' && !e.style.disabled && e.style.opacity >= 1)) return null;
            return MetalGlassSegmentSize.init$name(e.style.glassSize);
        },

        glassControl(e) {
            const held = this.segmented.get(e);
            return held !== undefined && held.element === e ? held : null;
        },

        drawGlassSegments(e, c) {
            const size = this.glassSegments(e);
            if (size === null || !Painter.isShift(c.place) || !(c.alpha > 0.999)) {
                this.segmented.delete(e);
                return false;
            }
            const titles = LoomSegmentOption.read(e.style.steps).map(o => o.title);
            if (titles.length === 0) return false;
            const scale = GlassHost.scale;
            const layout = () => new MetalGlassSegmentedLayout(titles, titles.map(t => this.glassLabels.advance(t, scale)), size);
            const selected = LoomSegmentSelection.nearestIndex(e.style.value, titles.length);
            const control = this.glassControl(e) ?? new SegmentedGlass(e, layout(), selected);
            control.configure(titles, size, selected, layout);
            control.origin = control.model.layout.origin(new CGRect(CGPoint.zero, e.frame.size));
            const state = control.model.state(GlassClock.now());
            const dark = GlassLook.appearance(e.style.backdrop, this.palette);
            const frame = new GlassProgramSegmented(control.model.layout, state, dark, this.glass.keyWindow(),
                new CGPoint(c.t.tx + control.origin.x, c.t.ty + control.origin.y));
            if (!this.glass.segmented(e, frame, this.glassLabels)) {
                this.segmented.delete(e);
                return false;
            }
            this.segmented.set(e, control);
            if (state.animating) this.again(Painter.glassFrame);
            return true;
        },

        segmentFrames(e) {
            const control = this.glassControl(e);
            if (control !== null) return control.model.layout.pillFrames.map(f => f.offsetBy(control.origin.x, control.origin.y));
            return this.segmentsLayout(e).slots;
        },

        liveLens(e) {
            const lens = this.glass.enabled ? this.lenses.get(e) : undefined;
            if (lens === undefined || lens.element !== e) return null;
            if (lens.resting(GlassClock.now())) {
                this.lenses.delete(e);
                return null;
            }
            if (lens.moving(GlassClock.now())) this.again(Painter.glassFrame);
            return lens;
        },

        drawLens(lens, e, c, center) {
            const { progress, size } = lens.shown(GlassClock.now());
            if (!(Painter.isShift(c.place) && c.alpha > 0.999 && (lens.lifted || progress > 0.001) && size.width >= 2 && size.height >= 2)) return false;
            const rect = c.t.bounds(new CGRect(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height));
            return this.glass.lens(e, rect, progress, false);
        },

        drawGlassStep(e, c, knob) {
            const lens = this.liveLens(e);
            if (lens === null) return false;
            return this.drawLens(lens, e, c, new CGPoint(knob.midX, knob.midY)) && lens.lifted;
        },
    });
}
