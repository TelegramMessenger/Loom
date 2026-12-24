import { CompileError } from '../compiler/Syntax.js';
import { AlphaMorphologyPlan } from '../core/AlphaMorphologyPlan.js';
import { DecodeLimits } from '../core/Binary.js';
import { ChartChoice } from '../core/ChartChoice.js';
import { ChartLegendPress } from '../core/ChartLegendPress.js';
import { Document, NodeKind } from '../core/Document.js';
import { LoomDropContents, LoomDropSession } from '../core/DropTargets.js';
import { LoomFieldEditResult } from '../core/FieldEditModel.js';
import { LoomFocusTraversal } from '../core/FocusTraversal.js';
import { LoomGeometryFeedback } from '../core/GeometryPublishing.js';
import { LoomHoverHandler } from '../core/HoverHandler.js';
import { LoomKeyNames } from '../core/InputEvents.js';
import { LoomInputLookup } from '../core/InputLookup.js';
import { LoomLayoutSession } from '../core/LayoutSession.js';
import { LoomLazyAnchor } from '../core/LazyAnchor.js';
import { LoomLibraries, LoomTrust } from '../core/Library.js';
import { LoomLoadMoreTracker } from '../core/LoadMore.js';
import { LoomStandardLibrary } from '../core/LoomStandardLibrary.js';
import { LoomTextEdit } from '../core/LoomTextEdit.js';
import { LoomMenuKeyPress } from '../core/MenuKeyboard.js';
import { OverlayEffectPlan } from '../core/OverlayEffectPlan.js';
import { LoomEventPhase, LoomModifierFlags } from '../core/PointerEvents.js';
import { LoomPressTravel } from '../core/PressTravel.js';
import { ReorderDrag } from '../core/ReorderDrag.js';
import { LoomScreenHeader } from '../core/ScreenHeader.js';
import { LoomScrollRoute } from '../core/ScrollRoute.js';
import { LoomSearchFieldReplacement } from '../core/SearchFieldModel.js';
import { LoomSecretEdit } from '../core/SecretEdit.js';
import { LoomSliderLayout } from '../core/SliderLayout.js';
import { LoomStepSliderGeometry } from '../core/StepSliderGeometry.js';
import { ColorRef, DropKinds } from '../core/Style.js';
import { LoomThemeListeners } from '../core/ThemeListeners.js';
import { LoomTimeValue } from '../core/TimePickerState.js';
import { Value } from '../core/Value.js';
import { LoomWheelGuard } from '../core/WheelGuard.js';
import { CGAffineTransform, CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { Range, characterCount, characters, doubleText, eq, rounded } from '../core/swift.js';
import { Access } from './Access.js';
import { Affine } from './Affine.js';
import { Turn } from './Animations.js';
import { Canvas } from './Canvas.js';
import { ChartLegend, ChartLegendTarget, ChartState } from './Charts.js';
import { ColorPicker } from './ColorPicker.js';
import { compileScreen } from './Compile.js';
import { CursorChecks } from './CursorChecks.js';
import { CursorName } from './CursorName.js';
import { DragGesture } from './DragGesture.js';
import { EditMenu } from './EditMenu.js';
import { ElasticEdge } from './ElasticEdge.js';
import { Field, FieldLayout, FieldSpot, FieldTexts } from './Field.js';
import { FireTimer } from './FireTimer.js';
import { GlassHost, GlassSetting } from './Glass.js';
import { GlassClock } from './GlassControls.js';
import { GlideOwner } from './Glide.js';
import { HeldView } from './HeldView.js';
import { Images } from './Images.js';
import { KeyEntry } from './KeyEntry.js';
import { Clock, Mock, Scenario } from './Mock.js';
import { Failure, Options } from './Options.js';
import { OverlayEffects } from './OverlayEffects.js';
import { Painter } from './Painter.js';
import { ChildScreens } from './ChildScreens.js';
import { DocumentWindowInput } from '../core/DocumentEvents.js';
import { LoomChildDocumentPolicy } from '../core/ChildDocumentPolicy.js';
import { LoomReplicas } from '../core/Replicas.js';
import { PieChart } from './PieChart.js';
import { Environment, Prelude } from './Prelude.js';
import { Reorder } from './Reorder.js';
import { RowSwipes, SwipeOption } from './RowSwipes.js';
import { ScrollActions } from './ScrollActions.js';
import { ScrollBar } from './ScrollBar.js';
import { ScrollAxis, ScrollRouter, ScrollStep, ScrollTarget } from './ScrollRouter.js';
import { SeekBar } from './SeekBar.js';
import { SliderBar, VerticalSlider } from './Slider.js';
import { SystemDisplay } from './SystemDisplay.js';
import { TextSelection } from './TextSelection.js';
import { Ink, Log, Palette, SystemTheme } from './Theme.js';
import { TimeEntry, TimeLayout } from './TimePicker.js';
import { TitleWheel } from './TitleWheel.js';
import { TokenList } from './Tokens.js';
import { Tooltips } from './Tooltips.js';
import { Typesetter } from './Typesetter.js';
import { windowInputButton, windowInputWheel } from './WindowInput.js';
import { FS, H, bool, boolResult, f32, u32 } from './host.js';

const identifiers = new WeakMap();
let nextIdentifier = 0;
export function identifier(e) {
    let id = identifiers.get(e);
    if (id === undefined) {
        id = `ObjectIdentifier(${++nextIdentifier})`;
        identifiers.set(e, id);
    }
    return id;
}

function setScrollX(e, v) {
    const o = e.scrollOffset.clone();
    o.x = v;
    e.scrollOffset = o;
}
function setScrollY(e, v) {
    const o = e.scrollOffset.clone();
    o.y = v;
    e.scrollOffset = o;
}

function sameValue(a, b) {
    if (a == null || b == null) return a == null && b == null;
    return a.equals(b);
}

function debugDescription(s) {
    let out = '"';
    for (const ch of s) {
        switch (ch) {
            case '\\': out += '\\\\'; break;
            case '"': out += '\\"'; break;
            case "'": out += "\\'"; break;
            case '\n': out += '\\n'; break;
            case '\r': out += '\\r'; break;
            case '\t': out += '\\t'; break;
            case '\0': out += '\\0'; break;
            default: {
                const c = ch.codePointAt(0);
                out += c < 0x20 || c === 0x7f ? `\\u{${c.toString(16)}}` : ch;
            }
        }
    }
    return out + '"';
}

function wholeNumberValue(ch) {
    if ([...ch].length !== 1) return null;
    if (/^[0-9]$/.test(ch)) return ch.charCodeAt(0) - 48;
    if (!/^\p{Nd}$/u.test(ch)) return /^\p{N}$/u.test(ch) ? -1 : null;
    const cp = ch.codePointAt(0);
    let start = cp;
    while (start > 0 && /^\p{Nd}$/u.test(String.fromCodePoint(start - 1))) start--;
    return (cp - start) % 10;
}

function* chainOf(e) {
    for (let x = e; x != null; x = x.parent) yield x;
}

function anyNested(screen, test) {
    for (const child of screen.nested.values()) if (test(child)) return true;
    return false;
}

const ZERO = () => CGPoint.zero;

class Fixture {
    constructor(document, scenario, registry, libraries, prepare) {
        this.document = document;
        this.scenario = scenario;
        this.registry = registry;
        this.libraries = libraries;
        this.prepare = prepare;
    }
}

export class Screen {
    static Fixture = Fixture;
    constructor() {
        this.fixture = null;
        this._session = null;
        this.scrollActions = new ScrollActions();
        this.overlayEffects = new OverlayEffects();
        this._focusedFieldSlot = undefined;
        this.document = null;
        this.options = null;
        this.state = null;
        this.libraries = null;
        this.rightToLeft = false;
        this.clock = null;
        this.mock = null;
        this.environment = null;
        this._type = null;
        this.images = null;
        this.painter = null;
        this.laidOutGlass = null;
        this.pressingGlass = null;
        this.segmenting = null;
        this.stepping = null;
        this.hoveredSegments = null;
        this._theme = null;
        this._themeIdentity = undefined;
        this.chosenTheme = null;
        this.tokenState = null;
        this._openingMeta = undefined;
        this.shade = null;
        this.background = Ink.clear;
        this.updates = new Map();
        this.size = CGSize.zero;
        this.pointer = null;
        this.hoverHandler = new LoomHoverHandler(true);
        this.cursorChecks = new CursorChecks();
        this.pressedSpoiler = null;
        this.pressedLink = null;
        this.drops = new LoomDropSession(new LoomDropContents(DropKinds.files));
        this.pressStart = CGPoint.zero;
        this.travel = null;
        this.buttonPressCancelled = false;
        this.pinched = null;
        this.pinchedChild = null;
        this.pinchPoint = CGPoint.zero;
        this.pressedAt = CGPoint.zero;
        this.menuPoint = CGPoint.zero;
        this.wasActive = false;
        this.pressedPoint = CGPoint.zero;
        this.drag = null;
        this.adjusted = null;
        this.scrubbed = null;
        this.knobGrab = null;
        this.scrubHover = null;
        this.gesture = null;
        this.pressing = null;
        this.pressedToken = null;
        this.passed = false;
        this._selecting = false;
        this.cancelDragScroll = () => {};
        this.pressedWord = null;
        this.pressClicks = 1;
        this.hoveredRows = 0;
        this.composed = null;
        this.selectingText = false;
        this.selectionGrew = false;
        this.clearing = false;
        this.legendPress = null;
        this.traced = '';
        this.longPress = null;
        this.tooltips = null;
        this.scrollRouter = new ScrollRouter();
        this.glideOwner = null;
        this.scrollRoute = new LoomScrollRoute();
        this.titleWheel = new TitleWheel();
        this.scrollPoint = CGPoint.zero;
        this.scrollModifiers = 0;
        this.publishedSize = null;
        this.cancelScrollEnd = () => {};
        this.windowScroll = null;
        this.liveScrollRests = false;
        this.pageSwipes = new Map();
        this.slides = new Map();
        this.elasticEdge = null;
        this.landed = false;
        this.documentLiveScroll = null;
        this.documentLiveScrollOffset = 0;
        this.cancelLiveEnd = () => {};
        this.swipePress = false;
        this.shown = false;
        this.drawing = false;
        this.frameRoot = null;
        this.frameNumber = 0;
        this.scale = 1.0;
        this.themeListeners = new LoomThemeListeners();
        this.described = new Map();
        this.loadMore = new LoomLoadMoreTracker();
        this.unrevealed = null;
        this.focused = null;
        this.wantedFocus = null;
        this.wantedShakes = new Map();
        this.leaving = null;
        this.nested = new Map();
        this.parent = null;
        this.hostElement = null;
        this.layoutOriginAtPaint = CGPoint.zero;
        this.hoveredChild = null;
        this.childPointer = CGPoint.zero;
        this.pressedChild = null;
        this.secondaryChild = null;
        this.draggedChild = null;
        this.placement = new Affine();
        this.keyScreen = null;
        this.hasKeyboard = () => true;
        this.paintsBackground = true;
        this.children = new ChildScreens();
        this.sizedBy = null;
        this.isOpen = false;
        this._embedded = null;
        this.emitted = null;
        this.onFieldSync = null;
        this.typed = null;
        this.pressed = null;
        this.submitted = null;
        this.returned = null;
        this.opened = null;
        this.resized = null;
        this.title = '';
        this.initialSize = CGSize.zero;
        this.fixtureSteps = [];
    }

    get session() {
        if (this._session === null) this._session = this.open();
        return this._session;
    }

    get openingMeta() {
        if (this._openingMeta === undefined) this._openingMeta = this.document.openingMeta(this.state, this.environment);
        return this._openingMeta;
    }

    get focusedFieldSlot() {
        if (this._focusedFieldSlot === undefined) this._focusedFieldSlot = this.document.slot('$focusedField');
        return this._focusedFieldSlot;
    }

    get dropTargets() { return this.drops.elements; }

    get files() { return this.drops.contents.files; }
    set files(newValue) { this.drops.contents = new LoomDropContents(DropKinds.files, newValue); }

    get selecting() { return this._selecting; }
    set selecting(value) {
        this._selecting = value;
        if (!value) this.cancelDragScroll();
    }

    static isWindowActive = () => boolResult(H.loom_host_active());

    static sessions = 0;

    get runtime() { return this.session.runtime; }

    static compile(url, prelude, text = null, registry = null) {
        const source = text ?? FS.text(url);
        return compileScreen(source, prelude, FS.standardized(FS.absolute(url)), registry ?? prelude.libraries);
    }

    static init$_$state$host$fixture(options, extra = new Map(), host = null, fixture = null) {
        const s = new Screen();
        const screenURL = options.screen;
        if (screenURL == null) throw new Failure(Options.usage);
        s.options = options;
        const prelude = Prelude.cached(options.prelude);
        s.fixture = fixture;
        const scenario = fixture?.scenario ?? new Scenario(options.mock, options.scenario);
        s.chosenTheme = () => Screen.palette(options, scenario.theme);
        s.theme = Screen.palette(options, scenario.theme);
        s.images = new Images(options.icons, options.media);
        s.environment = new Environment(options.strings);
        for (const [key, value] of scenario.strings) s.environment.strings.set(key, value.text);
        if (fixture === null && FS.pathExtension(screenURL) === 'loomb') {
            s.document = Document.init$data$limits(FS.data(screenURL), DecodeLimits.bundled);
        } else {
            try {
                s.document = fixture?.document ?? Screen.compile(screenURL, prelude);
            } catch (error) {
                if (!(error instanceof CompileError)) throw error;
                throw new Failure(`${error.file ?? FS.standardized(FS.absolute(screenURL))}:${error.line}:${error.column}: ${error.message}`);
            }
        }
        const document = s.document;
        s.clock = new Clock();
        s.tooltips = new Tooltips(s.clock);
        s.mock = new Mock(scenario.libraries, s.clock);
        s._type = new Typesetter(s.theme, s.images);
        s.painter = new Painter(s._type, s.images, s.clock, document);
        s.environment.type = s._type;
        const images = s.images;
        s.environment.sizes = name => images.size(name);
        s.environment.symbols = name => images.drawsSymbol(name);
        images.prepare(document.constantImageNames);
        s.state = new Map(scenario.state);
        for (const [key, value] of extra) s.state.set(key, value);
        s.libraries = fixture?.registry ?? (host ?? s.mock).libraries(prelude.libraries, document);
        s.rightToLeft = scenario.rightToLeft;
        s.updates = options.isFixture ? new Map() : new Map(scenario.update);
        s.shade = options.background ?? document.meta.get('background')?.asString ?? null;
        s.title = options.title ?? (document.title.length === 0 ? FS.lastPathComponent(FS.deletingPathExtension(screenURL)) : document.title);
        s.initialSize = options.size ?? Screen.size$_$_$isFixture(scenario, document, options.isFixture);
        s.size = s.initialSize;
        s.painter.nativeControls = prelude.nativeControls;
        s.painter.isFixture = options.isFixture;
        s.fixtureSteps = options.isFixture ? scenario.steps() : [];
        s.painter.changingNodes = document.contentTransitionNodes;
        s.painter.swappingNodes = document.containerTransitionNodes;
        s.dress(null);
        return s;
    }

    static init$document$title$size$state$rightToLeft(document, title, size, state, rightToLeft = false) {
        const s = new Screen();
        s.theme = new Palette(null, 'Day');
        s.images = new Images(null, null);
        s.environment = new Environment(null);
        s.clock = new Clock();
        s.tooltips = new Tooltips(s.clock);
        s.mock = new Mock(new Map(), s.clock);
        s._type = new Typesetter(s.theme, s.images);
        s.painter = new Painter(s._type, s.images, s.clock, document);
        s.environment.type = s._type;
        s.shade = document.meta.get('background')?.asString ?? null;
        s.document = document;
        s.title = title;
        s.state = state;
        s.libraries = LoomLibraries.standard;
        s.rightToLeft = rightToLeft;
        s.updates = new Map();
        s.size = size;
        s.initialSize = size;
        s.painter.changingNodes = document.contentTransitionNodes;
        s.painter.swappingNodes = document.containerTransitionNodes;
        s.dress(null);
        return s;
    }

    static size$_$_$isFixture(scenario, document, isFixture) {
        const side = (name, chosen, usual) => {
            if (chosen != null) return chosen;
            if (isFixture) {
                const v = document.meta.get(name)?.asDouble ?? null;
                if (v !== null && v >= 1 && v <= 2048) return v;
            }
            return usual;
        };
        return new CGSize(side('width', scenario.width, isFixture ? 400 : 420), side('height', scenario.height, 700));
    }

    change$_$_$Double(animation, body) {
        if (animation > 0) this.runtime.animateNextFlush(animation);
        body(this.runtime);
    }

    setSecretText(text, name) {
        if (name.length === 0 || !this._type.setSecret(text, name)) return;
        const relayout = e => {
            if (e.kind === NodeKind.text && e.style.secretText === name) e.invalidateLayout();
        };
        relayout(this.runtime.root);
        this.runtime.root.forEachDescendant(relayout);
        H.loom_host_redraw();
    }

    count(slot) { return this.runtime.value(slot)?.asList?.length ?? 0; }

    static palette(options, mockTheme) {
        if (SystemTheme.isDark) {
            try {
                return new Palette(options.theme, options.resolvedTheme(mockTheme, true));
            } catch {
            }
        }
        return new Palette(options.theme, options.resolvedTheme(mockTheme));
    }

    followSystemTheme() {
        let palette;
        try {
            palette = this.chosenTheme?.() ?? null;
        } catch {
            return;
        }
        if (palette == null || palette.isDark === this.theme.isDark) return;
        this.wear(palette);
        H.loom_host_redraw();
    }

    takeTheme(other) {
        this.theme = other.theme;
        this.chosenTheme = other.chosenTheme;
        this.dress(this.tokenState);
    }

    repaint(dark) {
        let palette;
        try {
            palette = new Palette(null, dark ? 'Night' : 'Day');
        } catch {
            return;
        }
        this.wear(palette);
    }

    get theme() { return this._theme; }
    set theme(palette) {
        this._theme = palette;
        this._themeIdentity = palette?.identity;
    }

    get themeIdentity() {
        if (this._themeIdentity === undefined) this._themeIdentity = this._theme.identity;
        return this._themeIdentity;
    }

    get embedded() { return this._embedded; }
    set embedded(find) {
        this._embedded = find;
        this._type.measureChild = find == null ? null : (e, offered) => this.measureChild(e, offered);
        if (!this.isOpen) return;
        this.invalidateLayout();
        H.loom_host_redraw();
    }

    wear(palette) {
        const keepsLayout = !this.isOpen || palette.hasFonts(this.theme);
        this.theme = palette;
        this.dress(this.tokenState);
        if (!keepsLayout) this.runtime.invalidateAllLayout();
    }

    follow(scale) {
        if (scale === this.scale) return;
        this.scale = scale;
        this.themeListeners.notify();
    }

    invalidateLayout() {
        this.runtime.invalidateAllLayout();
        const parent = this.sizedBy;
        this.sizedBy = null;
        parent?.invalidateLayout();
    }

    prepare(child, e) {
        if (LoomChildDocumentPolicy.shouldApplyTheme(child.themeIdentity, this.themeIdentity)) child.wear(this.theme);
        this.children.write(e, child);
    }

    measureChild(e, offered) {
        if (ChildScreens.takesOffer(e, offered)) return null;
        const child = this.embedded?.(Painter.source(e)) ?? null;
        if (child === null) return null;
        this.prepare(child, e);
        child.sizedBy = this;
        child.follow(this.scale);
        child.session.engine.scale = this.scale;
        return child.session.size(offered.width);
    }

    dress(state) {
        this.tokenState = state;
        const palette = this.theme.clone();
        palette.apply([this.document.meta.get('tokens') ?? null, state]);
        this._type.palette = palette;
        const shade = this.shade;
        this.background = shade === 'clear' ? palette.ink$_$_(ColorRef.token('background'), 'background')
            : palette.ink$_$_(shade === null ? null : ColorRef.init$string(shade), 'background');
        this.themeListeners.notify();
    }

    open() {
        const images = this.images, clock = this.clock;
        let state = this.state;
        if (this.rightToLeft) {
            state = new Map(state);
            state.set('env.rtl', Value.bool(true));
        }
        const installed = this.overlayEffects.install(this.scrollActions.install(this.libraries, this.document), this.document);
        const made = new LoomLayoutSession(this.document, SystemDisplay.settings.seeded(state, this.document), this._type, this.environment,
            this.fixture?.libraries(installed) ?? installed, LoomTrust.app, true, name => images.size(name));
        made.engine.rightToLeft = this.rightToLeft;
        made.engine.holdsHiddenPages = made.runtime.hasPagers && !made.runtime.hasGeometryBindings;
        made.runtime.actionTimerClock = (kind, seconds, fire) => clock.timer(kind, seconds, fire);
        this.fixture?.prepare(made.runtime);
        made.runtime.delegate = this;
        SystemDisplay.adopt(made.runtime, state);
        const runtime = made.runtime;
        this.painter.swipes.perform = (action, e, args) => runtime.perform(action, e, args);
        this.painter.swipes.reducesMotion = () => this.reducesMotion;
        this.painter.follow(made);
        made.runtime.activateSources();
        this.isOpen = true;
        return made;
    }

    loomRuntime(runtime, name, args) {
        if (this.emitted !== null && this.emitted(name, args)) return;
        Log.note(`event ${name}(${args.map(a => a.text).join(', ')})`);
    }

    loomRuntimeNeedsFlush(runtime) { H.loom_host_redraw(); }

    loomFrames(maxFps, tick) {
        H.loom_host_redraw();
        const clock = this.clock;
        const id = clock.frames.add(maxFps, this.drawing ? clock.advanced : null, tick);
        return () => clock.frames.remove(id);
    }

    loomRuntimeWillScheduleActions(runtime) {}

    frame$_$scale$time$on(size, scale, time, canvas = new Canvas()) {
        this.frame$_$scale$time$on$rootScreen$number(size, scale, time, canvas, this, this.frameNumber + 1);
    }

    frame$_$scale$time$on$rootScreen$number(size, scale, time, canvas, rootScreen, number) {
        const gap = number - this.frameNumber;
        const resumingFrames = this.frameRoot !== rootScreen || gap > 1 || gap < 0;
        this.frameRoot = rootScreen;
        this.frameNumber = number;
        if (!size.equals(this.size) || !this.shown) this.resized?.(size);
        if (!size.equals(this.size)) {
            this.painter.hostMenu?.fit(size);
            const menu = this.painter.menu;
            if (menu != null && (menu.frame.maxX > size.width || menu.frame.maxY > size.height)) this.painter.menu = null;
        }
        canvas = canvas.clone();
        canvas.scale = scale;
        this.size = size;
        this.shown = true;
        this.drawing = true;
        try {
            this.drawFrame(size, scale, time, canvas, rootScreen, number, resumingFrames);
        } finally {
            this.drawing = false;
        }
    }

    drawFrame(size, scale, time, canvas, rootScreen, number, resumingFrames) {
        this.follow(scale);
        const find = this.embedded;
        this.painter.embed = find == null ? null : (name, element, canvas, rect, radii) => {
            const child = find(name);
            if (child == null) return false;
            this.prepare(child, element);
            this.nested.set(name, child);
            child.parent = this;
            child.hostElement = element;
            child.layoutOriginAtPaint = this.window(element).apply$_(CGPoint.zero);
            const shift = Affine.translation(rect.minX, rect.minY);
            child.placement = shift.then(canvas.place);
            canvas.clipping(rect, radii, inner => {
                inner = inner.clone();
                inner.t = shift.then(canvas.t);
                child.frame$_$scale$time$on$rootScreen$number(rect.size, scale, time, inner, rootScreen, number);
            });
            return true;
        };
        const clock = this.clock, painter = this.painter, runtime = this.runtime, session = this.session;
        clock.advance(time, resumingFrames);
        this._type.spoilers.time = time;
        this._type.sweep();
        session.engine.scale = scale;
        painter.dustLimit = runtime.trust === LoomTrust.untrusted ? 300 : null;
        painter.trusted = runtime.trust === LoomTrust.app;
        painter.replicaLimit = LoomReplicas.limit(runtime.trust);
        painter.silhouetteLimit = AlphaMorphologyPlan.limit(64, runtime.trust);
        painter.scale = scale;
        this.takeUpdates();
        if (this.publishedSize === null || !this.publishedSize.equals(size)) {
            this.publishedSize = size;
            runtime.publishViewSize(size);
        }
        this.keepElements();
        const backend = GlassSetting.active;
        if (backend !== this.laidOutGlass) {
            if (this.laidOutGlass !== null) runtime.invalidateAllLayout();
            this.laidOutGlass = backend;
        }
        if (this.parent === null) GlassSetting.report();
        this.stepSlides(time);
        this.stepEdge();
        let root = session.layout(size);
        const scrolling = this.scrollActions.update(this, session, size, time);
        if (this.followBar()) root = session.layout(size);
        const unrevealed = this.unrevealed;
        if (unrevealed !== null) {
            this.unrevealed = null;
            if (unrevealed === (painter.field?.element ?? null) || unrevealed === (painter.timeEntry?.element ?? null) || unrevealed === this.focused) {
                this.reveal$_$_$pages(unrevealed, null, false);
                root = session.layout(size);
            }
        }
        if (this.documentLiveScroll != null) {
            if (this.liveScrollRests) this.endLiveScroll(); else this.followLiveScroll();
            root = runtime.hasPendingChanges ? session.layout(size) : runtime.root;
        }
        for (let i = 0; i < 4; i++) {
            const appeared = session.runAppearanceHandlers(), cleared = this.clearQueries(), measured = runtime.publishGeometry(null, LoomGeometryFeedback.heldUntilSettled);
            if (!(appeared || cleared || measured)) break;
            root = session.layout(size);
        }
        const leaving = this.leaving;
        if (leaving !== null) {
            this.leaving = null;
            if (painter.field === leaving) {
                this.focus$_$notify(null);
                root = session.layout(size);
            }
        }
        const wanted = this.wantedFocus;
        if (wanted !== null && this.hasKeyboard()) {
            this.wantedFocus = null;
            if (this.focusField(wanted.id, wanted.selectAll)) root = session.layout(size);
        }
        if (this.wantedShakes.size > 0) {
            const shakes = this.wantedShakes;
            this.wantedShakes = new Map();
            for (const [id, silent] of shakes) this.shake(id, silent);
            root = session.layout(size);
        }
        if (this.startSlides(time)) root = session.layout(size);
        this.checkReorder();
        if (this.focused !== null && !LoomFocusTraversal.isVisible(this.focused, runtime, false)) this.focused = null;
        const drag = this.drag;
        if (drag !== null && ((drag.parent == null && drag !== root) || drag.style.disabled || this.isBusy(drag))
            && (drag.kind === NodeKind.colorPicker || drag.kind === NodeKind.stepSlider || SeekBar.hasKnob(drag))) this.drag = null;
        this.followSteps(this.drag, time);
        const pressed = painter.pressed;
        if (pressed != null && pressed.kind === NodeKind.button && pressed.style.disabled) {
            this.cancelLongPress();
            painter.pressed = null;
            this.buttonPressCancelled = true;
        }
        const pressTarget = painter.presses.target ?? painter.ripples.target ?? null;
        if (pressTarget !== null && (pressTarget.style.disabled || this.isBusy(pressTarget))) this.endPress();
        const selection = painter.selection;
        if (selection != null) {
            const e = selection.element ?? null;
            if (!this.fieldIsVisible(e) || e?.style.selectable !== true || (e === null ? null : this._type.placed$_(e).text) !== selection.text) painter.selection = null;
        }
        const field = painter.field;
        if (field != null) {
            if ((field.element == null ? null : Field.opens(field.element)) === false || !this.fieldIsVisible(field.element ?? null)) {
                this.focus$_$notify(null);
            } else {
                const changed = field.sync();
                this.reveal$_$always(field, changed);
                if (changed) this.onFieldSync?.(field, false);
            }
        }
        this.adjusted = null;
        const entry = painter.timeEntry;
        if (entry != null) {
            const e = entry.element ?? null;
            if (e !== null && this.isShown(e) && !e.style.disabled) entry.sync(e); else this.focus$_$notify(null);
        }
        const tokensName = this.document.meta.get('tokensState')?.asString ?? null;
        const tokens = tokensName === null ? null : runtime.value(tokensName);
        if (!sameValue(tokens, this.tokenState)) {
            this.dress(tokens);
            if (!this.themeListeners.isEmpty) root = session.layout(size);
        }
        painter.tabs?.sync(this);
        const swiping = painter.swipes.update(root);
        if (this.parent === null) {
            GlassHost.size = size;
            GlassHost.scale = scale;
            GlassClock.frame(time);
        }
        painter.time = time;
        painter.media = clock.media;
        painter.reducesMotion = this.reducesMotion;
        painter.tilts.pointer = this.pointer;
        painter.tilts.scale = scale;
        painter.focusRing = this.focused === null ? null : () => this.focusRing;
        this.overlayEffects.start(OverlayEffectPlan.limit(runtime.trust), this.rightToLeft, this.reducesMotion, id => this.elementFrame(id));
        painter.overlays = this.overlayEffects.count === 0 ? null : c => this.overlayEffects.draw(time, (name, frame, elapsed) => painter.overlay(name, c, frame, elapsed));
        const embeds = this.nested;
        this.nested = new Map();
        painter.settleToggles();
        const wake = painter.paint$_$size$background$on(root, size, this.paintsBackground ? this.background : Ink.clear, canvas);
        if (this.parent === null) this.closeStaleMenu();
        if (this.parent === null && painter.hostMenu == null) {
            const tip = this.tooltip;
            if (tip !== null) painter.paint$tooltip$at$in$on(tip.text, tip.at, size, canvas);
        }
        for (const child of embeds.values()) if (!anyNested(this, c => c === child)) child.cancelScroll();
        const rowsChanged = this.hoveredRows !== session.rowGeneration || this.landed;
        this.hoveredRows = session.rowGeneration;
        this.landed = false;
        const nestedHas = child => anyNested(this, c => c === child);
        if (this.hoveredChild !== null && !nestedHas(this.hoveredChild)) {
            this.exitChild(null);
            this.hoverAfterScroll(this.childPointer);
        } else if (this.pointer !== null) {
            const element = this.hoverHandler.element ?? null;
            if (rowsChanged || (element !== null && this.hoverUnavailable(element))) this.hoverAfterScroll(this.pointer);
        }
        if (this.pinchedChild !== null && !nestedHas(this.pinchedChild)) this.cancelPinch();
        const pressedChild = this.pressedChild;
        if (pressedChild !== null && !nestedHas(pressedChild)) {
            pressedChild.cancelReorder();
            pressedChild.releaseBar();
        }
        if (this.hoveredChild === null && this.pointer !== null) {
            const drawsAgainSoon = swiping || scrolling || this.slides.size > 0 || [wake, painter.paced].some(x => x != null && x <= 1.0 / 30);
            if (this.cursorChecks.isDue(this.pointer, time, drawsAgainSoon)) this.cursor();
        }
        this.publish();
        if (this.parent === null) {
            H.loom_host_shield(bool(this.showsGuarded));
            this.describe();
        }
        for (const e of painter.fireTimers) {
            for (const event of FireTimer.of(e).events(e, painter.wall())) {
                const action = e.style.onChange;
                if (action != null) runtime.perform(action, e, [Value.string(event.rawValue)]);
            }
        }
        for (const { element: e, event } of painter.mediaPlayers.takeEvents()) {
            const action = e.style.onChange;
            if (action != null) runtime.perform(action, e, [event]);
        }
        for (const then of this.overlayEffects.takeFinished()) then();
        this.loadMore.check(runtime, null, id => { runtime.handle('loadMore', [Value.string(id)]); });
        const due = clock.next == null ? null : Math.max(0, clock.next - time);
        const next = [wake, due, swiping || scrolling || this.slides.size > 0 || this.elasticEdge?.isHeld === false ? 1.0 / 60 : null].filter(x => x != null);
        if (next.length > 0) H.loom_host_wake(Math.min(...next));
        if (painter.paced != null) H.loom_host_pace(painter.paced);
    }

    get showsGuarded() { return this.painter.showsGuarded || anyNested(this, c => c.showsGuarded); }

    takeUpdates() {
        for (const [name, value] of this.updates) this.runtime.set$_$_(name, value);
        this.updates = new Map();
    }

    measure(width, limit, inset, scale, time) {
        if (!this.shown) this.clock.advance(time, true);
        this.takeUpdates();
        this.keepElements();
        const session = this.session;
        session.engine.scale = scale;
        session.engine.holdsHiddenPages = false;
        const viewport = new CGSize(width, this.shown ? this.size.height : limit);
        let root = session.layout(viewport);
        const list = this.topList(root);
        if (list !== null && !list.hasStyleContentInsets && list.contentInsetTop !== inset) {
            list.contentInsetTop = inset;
            list.invalidateLayout();
            root = session.layout(viewport);
        }
        return { height: session.engine.size(root, new CGSize(width, Infinity)).height, list };
    }

    topList(e) {
        if (e.style.hidden) return null;
        if (e.kind === NodeKind.scroll) return this.window(e).apply(CGPoint.zero).y < 1 ? e : null;
        for (const child of e.children) {
            if (!e.hostsChosenAlternative(child)) continue;
            const found = this.topList(child);
            if (found !== null) return found;
        }
        return null;
    }

    keepElements() {
        this.gesture?.follow(this.runtime);
        this.pressing?.follow(this.runtime);
        this.session.keptElements = this.keptElements;
    }

    get keptElements() {
        const painter = this.painter;
        return [painter.field?.element, this.focused, painter.selection?.element, painter.timeEntry?.element, this.pinched, painter.pressed,
            this.pressing?.element, this.drag, this.gesture?.element, painter.reorder?.row, painter.bar.held, this.hoverHandler.element, this.scrubbed?.element, this.scrubHover?.element]
            .filter(x => x != null).concat(this.dropTargets, painter.swipes.elements, [...painter.stepThumbs.values()].map(thumb => thumb.element), this.scrollActions.keptTargets);
    }

    isBusy(e) { return this.runtime.hasBusy && e.isInBusySubtree; }

    hit$_$_(p, match) {
        const found = this.hit$_$_$_(this.runtime.root, p, (e, _) => match(e));
        if (found === null || this.isBusy(found.element)) return null;
        return found;
    }

    barHits(p) {
        const hits = new ScrollBar.Hits();
        this.hit$_$_$_(this.runtime.root, p, (e, local) => hits.found(e, local));
        return hits;
    }

    hitChildren(e, p, match) {
        if (this.painter.showsPlainly(e)) {
            for (let i = e.children.length - 1; i >= 0; i--) {
                const child = e.children[i], look = this.painter.look(child);
                if (look.skipped) continue;
                const found = this.hit$_$_$_$_(child, look, p, match);
                if (found !== null) return found;
            }
            return null;
        }
        const pins = this.painter.pins(e);
        for (let i = pins.length - 1; i >= 0; i--) {
            const pin = pins[i];
            const under = pin.content(p);
            const found = this.hit$_$_$_(pin.row, under, match);
            if (found !== null) return found;
            if (this.hit$_$_$_(pin.row, under, (x, local) => this.painter.paints(x, local, pin.row)) !== null) return null;
        }
        for (const { element: child, look } of this.painter.shownChildren(e, true)) {
            const found = this.hit$_$_$_$_(child, look, p, match);
            if (found !== null) return found;
        }
        return null;
    }

    hit$_$_$_(e, p, match) {
        const look = this.painter.look(e);
        return look.hidden ? null : this.hit$_$_$_$_(e, look, p, match);
    }

    hit$_$_$_$_(e, look, p, match) {
        const leaf = !e.hasChildren;
        if (e.kind.isTransparent) return leaf || !this.painter.childrenReach(p, e, look) ? null : this.hitChildren(e, p, match);
        if (look.oneSided && new Turn(e).facesAway) return null;
        const frame = e.frame, side = this.painter.cubes.rest(e);
        let local;
        if (side != null && !side.shows(side.pose(frame))) return null;
        if (side != null || this.painter.swipes.swipe(e) != null || look.moves(e)) {
            const back = this.painter.pose(e).inverse;
            if (back == null) return null;
            local = back.apply$_(p);
        } else {
            local = new CGPoint(p.x - frame.origin.x, p.y - frame.origin.y);
        }
        const x = local.x, y = local.y;
        const inside = x >= 0 && y >= 0 && x < frame.size.width && y < frame.size.height;
        if (!inside && (leaf || look.bounded)) return null;
        if (!leaf && e.kind !== NodeKind.scene3D) {
            const within = e.kind.isScroll ? new CGPoint(x + e.scrollOffset.x, y + e.scrollOffset.y) : local;
            const found = this.painter.childrenReach(within, e, look) ? this.hitChildren(e, within, match) : null;
            if (found !== null) return found;
        }
        if (!inside) return null;
        if (e.style.roundHit) {
            const radius = Math.min(e.frame.width, e.frame.height) / 2;
            if (!(Math.hypot(local.x - e.frame.width / 2, local.y - e.frame.height / 2) <= radius)) return null;
        }
        return match(e, local) ? { element: e, local } : null;
    }

    static interactive(e) {
        if (Field.takes(e)) return Field.opens(e);
        return e.kind === NodeKind.colorPicker || e.kind === NodeKind.timePicker || e.isInteractive;
    }

    static opensMenu(e) { return e.style.onMenu != null && !e.style.disabled; }

    static keepsDoubleClick(e) {
        return Field.takes(e) || [NodeKind.segments, NodeKind.stepSlider, NodeKind.chart, NodeKind.chartPreview, NodeKind.chartLegend].includes(e.kind);
    }

    static modifiers(mask) {
        const names = [[1, 'shift'], [8, 'cmd'], [4, 'option'], [2, 'ctrl']];
        return Value.list(names.filter(([bit]) => (mask & bit) !== 0).map(([, name]) => Value.string(name)));
    }

    static flags(mask) {
        let flags = 0;
        if ((mask & 1) !== 0) flags |= LoomModifierFlags.shift;
        if ((mask & 4) !== 0) flags |= LoomModifierFlags.option;
        if ((mask & 16) !== 0) flags |= LoomModifierFlags.command;
        if ((mask & 2) !== 0 && (mask & 24) !== 16) flags |= LoomModifierFlags.control;
        return flags;
    }

    static draggable(e) { return e.style.onDrag != null && !e.style.disabled; }

    static enabledText(e) { return e.kind === NodeKind.text && !e.style.disabled; }

    static repeatedText = 9;

    static textKeepsPress = true;

    static takesPressFirst(e) {
        switch (e.kind) {
            case NodeKind.colorPicker: case NodeKind.timePicker: case NodeKind.codeField: case NodeKind.keyEntry: case NodeKind.tokenField: case NodeKind.searchField:
                return true;
            default: return false;
        }
    }

    static outranksText(e) { return Screen.takesPressFirst(e) || (e.kind === NodeKind.textField && !e.style.disabled); }

    static scrollable(e) {
        if (e.kind === NodeKind.scroll) return e.maxScrollOffset > 0;
        return e.kind === NodeKind.hscroll && !(e.isPager && e.style.disabled) && e.contentSize.width > e.frame.width;
    }

    takesText(e) {
        return Screen.enabledText(e) || (e.style.id.length !== 0 && e.style.id === (this.document.meta.get('textInteractionOccluder')?.asString ?? null));
    }

    link$_$at(e, local) {
        if (e.kind !== NodeKind.text) return null;
        for (const mark of this._type.marks(e, local, 1)) {
            if (mark.shown > 0 && mark.link != null) return mark.link;
        }
        return null;
    }

    link$at(p) {
        const found = this.hit$_$_(p, e => this.takesText(e));
        if (found === null) return null;
        const target = this.link$_$at(found.element, found.local);
        return target === null ? null : [found.element, target];
    }

    spoiler(p) {
        const found = this.hit$_$_(p, e => this.takesText(e) || Screen.interactive(e));
        if (found === null) return null;
        const { element: e, local } = found;
        if (!(e.kind === NodeKind.text && this._type.marks(e, local).some(m => m.spoiler && m.shown === 0))) return null;
        return e;
    }

    uncover(e) {
        this._type.spoilers.reveal(e);
        for (let x = e; x != null; x = x.parent) {
            const action = x.style.onTextAction;
            if (action != null) {
                this.runtime.perform(action, x, [Value.string('reveal'), Value.string('spoiler'), Value.null, Value.double(0), Value.double(0),
                    Value.double(e.frame.width), Value.double(e.frame.height)]);
                return;
            }
        }
    }

    open$_$_(e, link) {
        for (let x = e; x != null; x = x.parent) {
            const action = x.style.onLink;
            if (action != null) {
                this.runtime.perform(action, x, [Value.string(link)], true);
                return;
            }
        }
        if (this.runtime.handle('link', [Value.string(link)])) return;
        if (this.opened !== null) this.opened(link); else H.loom_host_open_url(link);
    }

    cursor() {
        const p = this.pointer;
        if (p === null) return;
        if (this.painter.menu != null || this.painter.bar.shown != null || this.top.painter.hostMenu != null) return H.loom_cursor(u32(0));
        let firstText = null, firstTextOrInteractive = null, name = '';
        const field = this.hit$_$_$_(this.runtime.root, p, (e, local) => {
            if (Field.takes(e) && Field.opens(e)) return true;
            if (firstText === null && this.takesText(e)) firstText = [e, local];
            if (firstTextOrInteractive === null && (this.takesText(e) || Screen.interactive(e))) firstTextOrInteractive = [e, local];
            if (name.length === 0) name = e.style.cursor;
            if (name.length === 0 && e.kind === NodeKind.chartPreview && !e.style.disabled) name = ChartState.of(e).cursor(local, e.frame.size);
            return false;
        });
        if (field !== null && (this.clears(field.element, field.local) || this.token$_$at(field.element, field.local) !== null)) return H.loom_cursor(u32(0));
        if (field !== null) return H.loom_cursor(u32(2));
        if (firstTextOrInteractive !== null) {
            const [e, local] = firstTextOrInteractive;
            if (!this.isBusy(e) && e.kind === NodeKind.text && this._type.marks(e, local).some(m => m.spoiler && m.shown === 0)) return H.loom_cursor(u32(1));
        }
        if (firstText !== null && this.link$_$at(firstText[0], firstText[1]) !== null) return H.loom_cursor(u32(1));
        if (firstText !== null) {
            const [e, local] = firstText;
            if (name.length === 0 && e.style.selectable && this._type.placed$_(e).covers(local)) return H.loom_cursor(u32(2));
        }
        H.loom_cursor(u32(CursorName.kind(name)));
    }

    hoverUnavailable(target) {
        if (target.style.disabled) return true;
        let element = target;
        while (!element.style.hidden) {
            if (element === this.runtime.root) return false;
            const parent = element.parent;
            if (parent == null) break;
            element = parent;
        }
        return true;
    }

    hover(point, leavingAt = null, cause = LoomHoverHandler.Cause.content) {
        this.pointer = point;
        const barHits = new ScrollBar.Hits();
        const painter = this.painter, runtime = this.runtime;
        const seeksBar = painter.bar.canShow;
        let tooltipHit = null, topHit = null, hoverHit = null;
        const showsTooltip = painter.pressed == null && this.gesture?.active !== true && painter.reorder?.drag.isActive !== true;
        if (point !== null && !painter.bar.isPressed) {
            this.hit$_$_$_(runtime.root, point, (e, local) => {
                const hasBar = !seeksBar || barHits.found(e, local);
                if (showsTooltip && tooltipHit === null && e.style.tooltip.length !== 0) tooltipHit = { element: e, local };
                if (topHit === null && !e.kind.isTransparent) topHit = { element: e, local };
                if (runtime.hoverHandlers && hoverHit === null && e.style.onHover != null && !e.style.disabled) hoverHit = { element: e, local };
                return hasBar && topHit !== null && (!showsTooltip || tooltipHit !== null) && (!runtime.hoverHandlers || hoverHit !== null);
            });
        }
        const p = this.showBar(barHits) ? null : point;
        if (p === null) {
            tooltipHit = null;
            topHit = null;
            hoverHit = null;
        }
        const top = topHit !== null && !this.isBusy(topHit.element) ? topHit : null;
        this.hoverSegments(p, top?.element ?? null);
        this.hoverScrub(p);
        this.tooltips.aim(tooltipHit !== null && !this.isBusy(tooltipHit.element) ? tooltipHit.element : null, p);
        painter.hovered = top?.element ?? null;
        if (top !== null && (top.element.kind === NodeKind.chart || top.element.kind === NodeKind.pieChart)) painter.chartPointer = top.local;
        const found = hoverHit !== null && !this.isBusy(hoverHit.element) ? hoverHit : null;
        this.hoverLooks(p);
        this.hoverHandler.update(found, cause, old => {
            const at = p ?? leavingAt;
            if (at === null || !LoomLazyAnchor.isAttached(old, runtime)) return null;
            return this.window(old).inverse?.apply$_(at) ?? null;
        }, (action, e, args) => runtime.perform(action, e, args), () => { if (point !== null) this.hover(point); });
        H.loom_host_redraw();
    }

    child(p, blocks = e => Screen.interactive(e) || Screen.draggable(e)) {
        if (this.nested.size === 0 || !(this.files.length > 0 || this.painter.bar.target(p, this) == null)) return null;
        const found = this.hit$_$_(p, e => blocks(e) || (e.kind === NodeKind.media && this.nested.get(Painter.source(e)) != null));
        return found === null ? null : this.nested.get(Painter.source(found.element)) ?? null;
    }

    local$_(p) {
        const point = p.clone();
        const parent = this.parent, hostElement = this.hostElement;
        if (parent !== null && hostElement !== null) {
            const origin = parent.window(hostElement).apply$_(CGPoint.zero);
            point.x += this.layoutOriginAtPaint.x - origin.x;
            point.y += this.layoutOriginAtPaint.y - origin.y;
        }
        return this.placement.inverse?.apply$_(parent?.placement.apply$_(point) ?? point) ?? p;
    }

    preparePress(p, button) {
        const target = this.child(p);
        if (button === 0) this.pressedChild = target; else this.secondaryChild = target;
        if (button === 0 && this.painter.bar.target(p, this) != null) return true;
        const childKeepsFocus = target !== null ? target.painter.menu == null && target.preparePress(target.local$_(p), button) : false;
        if (!(button === 0 && this.runtime.declinesFocus)) return childKeepsFocus;
        const found = this.hit$_$_(p, e => e.style.declinesFocus || e.isPointerControl(Screen.interactive)
            || (e.kind === NodeKind.media && this.nested.get(Painter.source(e)) != null));
        if (found === null) return childKeepsFocus;
        const e = found.element;
        return e.style.declinesFocus || (e.kind === NodeKind.media && childKeepsFocus && this.nested.get(Painter.source(e)) === target);
    }

    blur(keepingFocus = false) {
        this.painter.selection = null;
        this.painter.menu = null;
        if (!keepingFocus) this.focus$_$notify(null);
        for (const child of this.nested.values()) child.blur(keepingFocus);
    }

    closeSwipes(child = null) {
        let closed = this.painter.swipes.close();
        for (const other of this.nested.values()) {
            if (other !== child) closed = other.closeSwipes() || closed;
        }
        return closed;
    }

    pressSwipe(p) {
        const e = this.painter.swipes.open?.element ?? null;
        const local = e === null ? null : this.swipePoint(e, p);
        if (local === null) return this.painter.swipes.press(p, false);
        const row = new CGRect(CGPoint.zero, e.frame.size);
        return this.painter.swipes.press(local, row.contains(local) || row.offsetBy(this.painter.swipes.offset(e), 0).contains(local));
    }

    swipePoint(e, p) {
        const local = this.window(e).inverse?.apply$_(p) ?? null;
        return local === null ? null : local.applying(CGAffineTransform.translation(this.painter.swipes.offset(e), 0));
    }

    static reportsLift = true;

    swipe$_$dx$dy$precise(p, dx, dy, precise) {
        const swipes = this.painter.swipes, now = this.clock.now;
        if (precise && (swipes.tracks || this.scrollRouter.isClaimed(now))) {
            this.scrollRouter.claim(now);
            swipes.move(dx);
            return true;
        }
        if (dy !== 0 && Math.abs(dy) >= Math.abs(dx)) swipes.close();
        if (!(precise && Screen.reportsLift && Math.abs(dx) > Math.abs(dy) && this.painter.reorder?.drag.isActive !== true && !this.scrollRouter.isLocked(now))) return false;
        const openRow = swipes.open?.element ?? null;
        let held = null;
        if (openRow !== null) {
            const at = this.swipePoint(openRow, p);
            if (at !== null && new CGRect(CGPoint.zero, openRow.frame.size).contains(at) && RowSwipes.claims(openRow, at.x)) held = openRow;
        }
        const strip = this.hit$_$_(p, e => (e.kind === NodeKind.hscroll && !e.isPager && e.contentSize.width > e.frame.width + 1) || this.painter.scrollsTitles(e))?.element ?? null;
        const row = held ?? this.hit$_$_$_(this.runtime.root, p, (e, local) => {
            if (!RowSwipes.claims(e, local.x)) return false;
            if (strip === null) return true;
            const fields = SwipeOption.fields(e);
            return fields !== null && SwipeOption.drags(fields) === false;
        })?.element ?? null;
        let view;
        if (row !== null && !this.isBusy(row) && swipes.begin(row, dx)) {
            this.tooltips.dismiss();
        } else if ((view = this.hit$_$_(p, e => e.style.onSwipe != null)?.element ?? null) !== null) {
            swipes.beginView(view, dx);
        } else {
            const open = swipes.open?.element ?? null;
            const edged = open !== null && SwipeOption.fields(open)?.get('edge') != null ? open : null;
            const owner = row ?? edged;
            if (!(strip === null && owner !== null && [...chainOf(owner)].some(x => x.isPager))) return false;
        }
        this.cancelGlass();
        this.scrollRouter.claim(now);
        return true;
    }

    lift() {
        this.endScrollGesture(LoomEventPhase.ended);
        const edged = this.releaseEdge();
        if (!this.painter.swipes.tracks) return this.liftScroll() || edged;
        this.titleWheel = new TitleWheel();
        this.painter.swipes.lift();
        this.scrollRouter.reset();
        return true;
    }

    move(p, held, modifiers = 0) {
        if (!this.scrollPoint.equals(p)) {
            this.endWindowScroll(DocumentWindowInput.Phase.ended);
            if (this.scrollRoute.isResolved) this.endScrollRoute(LoomEventPhase.ended);
        }
        this.releaseEdge(p);
        if (!held) {
            this.cancelReorder();
            this.releaseBar();
        }
        const painter = this.painter;
        const hostMenu = painter.hostMenu;
        if (hostMenu != null) {
            hostMenu.move(p);
            H.loom_cursor(u32(0));
            return H.loom_host_redraw();
        }
        painter.bar.isFrozen = held;
        if (painter.bar.isPressed) {
            painter.bar.pointer = p;
            this.followBar();
            return;
        }
        const menu = painter.menu;
        if (menu != null) {
            this.pointer = p;
            if (painter.menu != null) painter.menu.selected = menu.command(p);
            return H.loom_host_redraw();
        }
        const child = held ? this.pressedChild : this.child(p);
        if (child !== null) {
            this.enterChild(child, p);
            return child.move(child.local$_(p), held, modifiers);
        }
        this.exitChild(p);
        if (held && this.swipePress) {
            const e = painter.swipes.open?.element ?? null;
            const local = e === null ? null : this.swipePoint(e, p);
            if (local !== null) painter.swipes.aim(local);
            return;
        }
        if (held) this.pressedPoint = p;
        if (held && painter.tabs?.drag(this, p) === true) return H.loom_host_redraw();
        if (held) this.legendPress?.move(p);
        if (!held) this.cancelGlass();
        if (held && this.dragGlass(p)) return H.loom_host_redraw();
        if (held && painter.pressed != null && painter.pressed.kind === NodeKind.segments) {
            const e = painter.pressed, local = this.window(e).inverse?.apply$_(p) ?? null;
            if (local !== null) painter.dragTitles(e, local);
        }
        if (held && this.drag !== null) {
            const e = this.drag;
            if (e.kind === NodeKind.chartPreview) this.slideChart(e, p);
            else if (e.kind === NodeKind.slider && e.style.vertical) this.dragKnob(e, p);
            else this.slide(e, p);
        }
        if (held && this.selecting && painter.field != null && painter.field.element != null) {
            const field = painter.field, e = field.element;
            if (KeyEntry.holds(e)) {
                const local = this.window(e).inverse?.apply$_(p) ?? null;
                if (local !== null) this.point('drag', e, local, modifiers, true);
            } else {
                this.select$in$_$to(field, e, p);
            }
        }
        if (held && this.selectingText && painter.selection != null && painter.selection.element != null) {
            const selection = painter.selection.clone(), e = selection.element;
            const local = this.window(e).inverse?.apply$_(p) ?? null;
            if (local !== null && Math.hypot(p.x - this.pressStart.x, p.y - this.pressStart.y) > 2) {
                selection.extend(this._type.placed$_(e).offset(local, selection.unit !== TextSelection.Unit.character));
                painter.selection = selection;
                if (!selection.range.isEmpty) {
                    painter.pressed = null;
                    this.pressedLink = null;
                    this.release$at(p);
                }
            }
        }
        if (held) {
            this.travel?.move(p, this.gesture?.element?.style.dragThreshold ?? LoomPressTravel.dragThreshold);
            this.pull(p, modifiers);
            this.dragRow(p);
        }
        const target = painter.presses.target ?? painter.ripples.target ?? null;
        if (target !== null) {
            const inside = held && this.hit$_$_(p, e => e === target) !== null;
            if (held) painter.presses.track(inside, this.clock.now); else painter.presses.end(this.clock.now);
            if (!inside) painter.ripples.end(this.clock.now);
        }
        if (!held) {
            painter.pressed = null;
            this.travel = null;
        } else if (painter.pressed != null) {
            const e = painter.pressed;
            painter.leftPress = this.hit$_$_(p, x => x === e) === null ? e : null;
        }
        this.hover(p, null, LoomHoverHandler.Cause.move);
    }

    get highlighted() { return this.painter.hoverColored; }

    hoverLooks(p) {
        let colored = null, content = null;
        const painter = this.painter;
        if (p !== null && (painter.hoverColors || painter.stateContent)) {
            this.hit$_$_$_(this.runtime.root, p, (e, _) => {
                if (e.style.disabled) return false;
                if (colored === null && painter.hoverColors && e.style.hoverColor != null) colored = e;
                if (content === null && painter.stateContent && painter.changesContent(e)) content = e;
                return (colored !== null || !painter.hoverColors) && (content !== null || !painter.stateContent);
            });
        }
        painter.hoverColored = colored === null || this.isBusy(colored) ? null : colored;
        painter.hoverContent = content === null || this.isBusy(content) ? null : content;
    }

    get reorder() { return this.painter.reorder; }

    pressRow(p) {
        const hitRow = this.hit$_$_(p, _ => true)?.element.reorderableRow ?? null;
        if (hitRow === null) return;
        const { loop, row } = hitRow;
        const control = this.hit$_$_(p, Screen.interactive)?.element ?? null;
        if (control !== null && (Field.takes(control) || [NodeKind.toggle, NodeKind.slider, NodeKind.stepSlider, NodeKind.segments, NodeKind.colorPicker].includes(control.kind))) return;
        const reorder = Reorder.init$_$_$session$at(loop, row, this.session, p);
        if (reorder === null) return;
        this.painter.reorder = reorder;
        if (!reorder.drag.hold) return;
        reorder.cancelHold = this.clock.schedule(Reorder.holdDelay, () => {
            if (this.painter.reorder !== reorder || reorder.drag.isActive) return;
            if (reorder.drag.finishHold()) this.liftRow(reorder); else this.painter.reorder = null;
        });
    }

    liftRow(reorder) {
        if (!reorder.lift()) {
            this.painter.reorder = null;
            return false;
        }
        this.cancelLongPress();
        this.cancelGlass();
        this.gesture = null;
        this.painter.pressed = null;
        this.endPress();
        this.release$at(this.pressedPoint);
        H.loom_host_redraw();
        return true;
    }

    dragRow(p) {
        const reorder = this.painter.reorder;
        if (reorder == null || this.gesture?.active === true) return;
        if (!reorder.drag.isActive) {
            if (!(reorder.startsLift(p) && this.liftRow(reorder))) return;
        }
        if (reorder.drag.phase !== ReorderDrag.Phase.dragging) return;
        this.autoscroll(reorder, p);
        reorder.follow(p, this.clock.now);
        reorder.moveHole(p, this.size, this.clock.now);
    }

    autoscroll(reorder, p) {
        const e = reorder.scroll;
        if (e === null) return;
        const horizontal = reorder.drag.horizontal, past = reorder.drag.autoscroll(p, this.window(e).bounds(new CGRect(CGPoint.zero, e.frame.size)));
        const target = new ScrollTarget('reorder', horizontal ? ScrollAxis.horizontal : ScrollAxis.vertical, horizontal ? e.scrollOffset.x : e.scrollOffset.y,
            horizontal ? e.contentSize.width - e.frame.width : e.maxScrollOffset);
        const router = new ScrollRouter();
        for (const step of router.route([target], horizontal ? -past : 0, horizontal ? 0 : -past, false, this.clock.now).steps) this.apply(step, e);
    }

    dropRow() {
        const reorder = this.painter.reorder;
        if (reorder == null) return false;
        if (reorder.drag.phase !== ReorderDrag.Phase.dragging) {
            this.cancelReorder();
            return false;
        }
        const duration = reorder.drop(this.clock.now);
        if (!(duration > 0)) {
            this.landRow();
            return true;
        }
        this.clock.schedule(duration, () => {
            if (this.painter.reorder === reorder) this.landRow();
        });
        return true;
    }

    landRow() {
        const reorder = this.painter.reorder;
        if (reorder == null) return;
        this.painter.reorder = null;
        if (reorder.drag.hasMoved) this.runtime.performMove(reorder.loop, reorder.drag.from, reorder.drag.hole);
        H.loom_host_redraw();
    }

    cancelReorder() {
        let cancelled = false;
        for (const child of this.nested.values()) if (child.cancelReorder()) cancelled = true;
        if (this.painter.tabs?.cancel(this) === true) {
            H.loom_host_redraw();
            cancelled = true;
        }
        const reorder = this.painter.reorder;
        if (reorder == null || reorder.drag.isLanding) return cancelled;
        this.painter.reorder = null;
        reorder.cancelHold?.();
        if (!reorder.drag.isActive) return cancelled;
        reorder.revert(this.size);
        H.loom_host_redraw();
        return true;
    }

    finishReorder() {
        if (this.painter.reorder?.drag.isLanding !== true) {
            this.cancelReorder();
            return;
        }
        this.landRow();
        this.layOut();
    }

    layOut() { this.session.layout(this.size); }

    checkReorder() {
        const reorder = this.painter.reorder;
        if (reorder == null) return;
        if (!reorder.drag.isLanding && this.isBusy(reorder.row)) {
            this.cancelReorder();
        } else if (reorder.drag.isActive && !reorder.isCurrent) {
            this.painter.reorder = null;
        }
    }

    grab(p) {
        const found = this.hit$_$_(p, Screen.draggable);
        if (found === null || this.yields(found.element, p)) return;
        this.gesture = new DragGesture(new HeldView(found.element, this.runtime), p, found.local, this.clock.now);
    }

    pull(p, modifiers) {
        if (this.gesture === null) return;
        const g = this.gesture.clone();
        const e = g.follow(this.runtime);
        if (e == null) return;
        const action = e.style.onDrag;
        if (action == null) return;
        g.sample(p, this.clock.now);
        g.active = g.active || g.moved(p, e.style.dragThreshold ?? LoomPressTravel.dragThreshold);
        const values = g.active ? g.arguments(e, p, false, this.clock.now, Screen.modifiers(modifiers)) : null;
        this.gesture = g;
        if (values === null) return;
        this.cancelLongPress();
        const reorder = this.painter.reorder;
        if (reorder != null && !reorder.drag.isActive) {
            reorder.cancelHold?.();
            this.painter.reorder = null;
        }
        this.painter.pressed = null;
        this.endPress();
        this.painter.followsPointer = true;
        this.runtime.perform(action, e, values);
    }

    drop(p, modifiers) {
        const g = this.gesture;
        this.gesture = null;
        if (g === null) return false;
        const e = g.follow(this.runtime);
        if (e == null) return false;
        const action = e.style.onDrag;
        if (action == null || !(g.active || (e.style.dragThreshold === 0 && g.moved(p, 0)))) return false;
        if (!(g.last?.equals(p) ?? false)) g.sample(p, this.clock.now);
        this.painter.followsPointer = false;
        this.runtime.perform(action, e, g.arguments(e, p, true, this.clock.now, Screen.modifiers(modifiers)));
        return true;
    }

    yields(e, p, scrollOnly = false) {
        return e.style.yieldsToControls && e.isBelowControl(scrollOnly, Screen.interactive, match => this.hit$_$_(p, match)?.element ?? null);
    }

    get tooltip() {
        const tip = this.tooltips.current(this.runtime.root);
        if (tip != null) return { text: tip.text, at: this.placement.apply$_(tip.at) };
        for (const child of this.nested.values()) {
            const found = child.tooltip;
            if (found !== null) return found;
        }
        return null;
    }

    hideTooltips() {
        this.tooltips.dismiss();
        for (const child of this.nested.values()) child.hideTooltips();
    }

    enterChild(child, p) {
        if (this.hoveredChild !== child) {
            this.exitChild(p);
            this.hover(null, p);
            this.hoveredChild = child;
        }
        this.childPointer = p;
    }

    exitChild(point) {
        const child = this.hoveredChild;
        if (child === null) return;
        this.hoveredChild = null;
        const host = child.hostElement;
        if (point !== null && host !== null && LoomLazyAnchor.isAttached(host, this.runtime)) {
            child.exit(child.local$_(point));
        } else {
            child.exit();
        }
    }

    exit(point = null) {
        this.exitChild(point);
        this.endScrollRoute(LoomEventPhase.cancelled);
        this.scrollRouter.reset();
        this.titleWheel = new TitleWheel();
        this.painter.presses.track(false, this.clock.now);
        this.painter.leftPress = this.painter.pressed;
        this.painter.ripples.end(this.clock.now);
        this.painter.swipes.lift(true);
        this.hover(null, point);
        const menu = this.hostMenu;
        if (menu != null) {
            menu.leave();
            H.loom_host_redraw();
        }
    }

    settlePress() {
        this.cancelLongPress();
        this.cancelGlass();
        this.painter.pressed = null;
        this.endPress();
        this.endGlide();
        this.releaseBar();
        this.release$at(this.pressedPoint);
        const held = this.gesture?.last ?? null;
        if (held !== null) this.drop(held, 0);
        this.drag = null;
        this.pressedSpoiler = null;
        this.selecting = false;
        this.selectingText = false;
        this.selectionGrew = false;
        this.clearing = false;
        this.cancelReorder();
        const scrubbing = this.scrubbed?.element ?? null;
        this.scrubbed = null;
        this.painter.scrub = null;
        this.painter.leftPress = null;
        if (scrubbing !== null) this.scrub(scrubbing, 'end', null);
        const child = this.pressedChild;
        this.pressedChild = null;
        child?.settlePress();
    }

    endPress() {
        this.painter.presses.end(this.clock.now);
        this.painter.ripples.end(this.clock.now);
    }

    cancelLongPress() {
        this.longPress?.();
        this.longPress = null;
    }

    down(p, button, clicks, modifiers, keepingFocus = null) {
        if (button === 0) this.pressedLink = null;
        this.tooltips.dismiss();
        const painter = this.painter;
        const hostMenu = painter.hostMenu;
        if (hostMenu != null) {
            H.loom_host_redraw();
            this.buttonPressCancelled = true;
            if (hostMenu.press$_(p) || button !== 1) return;
        }
        const input = windowInputButton(button, modifiers);
        if (input !== null) this.announce(input, p);
        const menu = painter.menu;
        if (menu != null) {
            this.pressStart = p;
            if (menu.frame.contains(p)) {
                painter.menu.pressedInside = true;
            } else {
                painter.menu = null;
                this.buttonPressCancelled = true;
            }
            return H.loom_host_redraw();
        }
        if (!(this.parent !== null || new CGRect(CGPoint.zero, this.size).contains(p))) return;
        if (button !== 0 && (painter.reorder?.drag.phase === ReorderDrag.Phase.dragging || painter.bar.isPressed || painter.tabs?.isHeld === true)) return;
        this.finishReorder();
        this.cancelGlass();
        this.pressedAt = p;
        this.menuPoint = p;
        if (button === 0 && this.pressBar(p, (modifiers & 4) !== 0)) return;
        this.swipePress = button === 0 && this.pressSwipe(p);
        if (this.swipePress) return;
        const keep = keepingFocus ?? this.preparePress(p, button);
        const resign = () => { if (!keep) this.focus$_$notify(null); };
        const startPress = () => {
            resign();
            this.press$at(p);
        };
        if (button === 0) this.closeSwipes(this.pressedChild);
        const target = button === 0 ? this.pressedChild : this.secondaryChild;
        for (const other of this.nested.values()) if (other !== target) other.blur(keep);
        if (target !== null) {
            resign();
            painter.selection = null;
            this.enterChild(target, p);
            return target.down(target.local$_(p), button, clicks, modifiers, keep);
        }
        this.exitChild(p);
        this.hover(p);
        if (button === 1) return this.menu(p);
        if (button === 2) return this.pasteSelection(p);
        if (button !== 0) return;
        this.cancelLongPress();
        this.travel = null;
        this.buttonPressCancelled = false;
        this.selectingText = false;
        this.selectionGrew = false;
        painter.pressed = null;
        painter.leftPress = null;
        this.legendPress = null;
        this.endPress();
        this.release$at(this.pressedPoint);
        this.pressedPoint = p;
        this.pressStart = p;
        const held = this.gesture?.last ?? null;
        if (held !== null) this.drop(held, modifiers);
        const control = this.hit$_$_(p, Screen.takesPressFirst);
        if (control === null && painter.tabs?.press(this, p) === true) {
            this.press$at(p);
            return H.loom_host_redraw();
        }
        this.pressedSpoiler = control === null ? this.spoiler(p) : null;
        if (this.pressedSpoiler !== null) {
            painter.selection = null;
            return startPress();
        }
        this.pressedLink = control === null ? this.link$at(p) : null;
        if (this.select$_$clicks$extending(p, clicks, (modifiers & 1) !== 0)) return startPress();
        if (control === null && !this.selectingText && this.link$at(p) === null) {
            this.grab(p);
            this.pressRow(p);
        }
        const found = control ?? this.hit$_$_(p, Screen.interactive);
        if (found === null) {
            if (!keep && !this.selectingText && this.pressedLink === null) {
                const field = this.inputNear(p);
                if (field !== null) {
                    if ((painter.field?.element ?? null) !== field) this.focus$_$notify(field);
                    return this.press$at(p);
                }
            }
            startPress();
            return;
        }
        const { element: e, local } = found;
        if (Field.takes(e) && !Field.opens(e)) return;
        if (Screen.textKeepsPress && this.selectingText && (painter.selection?.element ?? null) !== e) return startPress();
        if (e.kind === NodeKind.colorPicker) {
            this.gesture = null;
            if (e.style.disabled) return;
            this.drag = e;
            return this.change$_$_$Element(e, Value.string(ColorPicker.of(e).press(local, e.frame.size)));
        }
        if (e.kind === NodeKind.segments && !e.style.disabled) {
            const control = painter.glassControl(e), at = this.window(e).inverse?.apply$_(p) ?? null;
            if (control != null && at !== null) {
                this.focus$_$notify(null);
                this.gesture = null;
                painter.reorder?.cancelHold?.();
                painter.reorder = null;
                this.segmenting = e;
                control.press(at);
                return H.loom_host_redraw();
            }
        }
        if (e.kind === NodeKind.timePicker) {
            this.gesture = null;
            if (!(!keep || (painter.timeEntry?.element ?? null) === e)) return;
            return this.pick$_$_$CGPoint(e, local);
        }
        painter.pressed = e;
        const lifted = this.liftToggle(e, p);
        if (lifted && e.kind !== NodeKind.toggle) {
            painter.reorder?.cancelHold?.();
            painter.reorder = null;
        }
        if (lifted || Field.takes(e) || [NodeKind.slider, NodeKind.stepSlider, NodeKind.segments, NodeKind.toggle, NodeKind.chartPreview].includes(e.kind)) this.gesture = null;
        this.clearing = this.clears(e, local);
        if (this.clearing) return;
        if (KeyEntry.holds(e)) {
            const wasFocused = (painter.field?.element ?? null) === e;
            if (!(!keep || wasFocused)) return;
            this.focus$_$notify(e);
            this.selecting = true;
            this.pressClicks = clicks;
            return this.point('click', e, local, modifiers, wasFocused);
        }
        if (Field.takes(e)) {
            const token = this.token$_$at(e, local);
            this.pressedToken = token === null ? null : { hit: token, keepsFocus: keep && (painter.field?.element ?? null) !== e };
            if (this.pressedToken !== null) return;
            if (!(!keep || (painter.field?.element ?? null) === e)) return;
            this.focus$_$notify(e, false);
            const field = painter.field;
            if (field != null && field.element === e) {
                this.settle$_$Field(field);
                this.pressClicks = clicks;
                this.pressedWord = clicks > 1 ? field.unit(clicks, this.character(e, field, p)) : null;
                this.selecting = e.kind !== NodeKind.codeField;
                if (e.kind === NodeKind.codeField) {
                    field.place(this.spot(e, field, p));
                } else if (this.pressedWord !== null) {
                    const word = this.pressedWord;
                    field.changeEdit(edit => edit.select(word));
                } else {
                    field.place(this.spot(e, field, p), (modifiers & 1) !== 0);
                    field.since = this.clock.now;
                }
                if (e.kind === NodeKind.tokenField) this.reveal$_$always(field);
                this.publish();
                this.onFieldSync?.(field, true);
            }
            return;
        }
        startPress();
        if (e.kind === NodeKind.slider || e.kind === NodeKind.stepSlider) {
            if (e.kind === NodeKind.stepSlider && !painter.track$_(e).pressArea.contains(local)) return;
            if (clicks === 2 && !e.style.disabled && SeekBar.hasKnob(e)) {
                this.change$_$_$Element(e, Value.double(e.style.origin ?? e.style.minValue));
                return;
            }
            this.drag = e;
            this.scrubbed = null;
            const slider = VerticalSlider.init$_(e);
            if (slider !== null) {
                this.knobGrab = null;
                if (slider.length > 0 && slider.knob(SliderBar.fraction$_(e), painter.scale).contains(local)) this.knobGrab = p;
                return;
            }
            if (SeekBar.takes(e)) {
                this.startScrub(e);
                if (!SeekBar.isLive(e)) {
                    painter.scrub = { element: e, fraction: this.fraction(e, local) };
                    this.scrub(e, 'move', null);
                }
                return;
            }
            if (SeekBar.hasKnob(e)) this.startScrub(e);
            this.slide(e, p);
            this.liftStep(e);
            return;
        }
        if (e.kind === NodeKind.chartPreview) {
            this.drag = e;
            const range = ChartState.of(e).press(local, e.frame.size, clicks);
            if (range != null) this.choose$_$in$dragging(range, e);
            return;
        }
        this.travel = new LoomPressTravel(p);
        if (e.kind === NodeKind.chartLegend) {
            const press = this.pressLegend(e, local, p);
            if (press !== null) {
                this.legendPress = press;
                return press.waitForSolo((delay, work) => this.clock.schedule(delay, work));
            }
        }
        if (e.kind === NodeKind.segments && !e.style.disabled) painter.holdTitles(e, local);
        if (!this.selectingText && this.pressedLink === null) {
            painter.presses.begin(e, this.clock.now, this.reducesMotion);
            painter.ripples.begin(e, local, this.clock.now);
            if (painter.pressed === e) this.pressGlass(e, p);
        }
        const longAction = e.style.onLongPress;
        if (longAction != null && !e.style.disabled && this.pressedLink === null) {
            this.longPress = this.clock.schedule(e.style.longPressDelay ?? 0.35, () => {
                if (this.painter.pressed !== e || e.style.disabled || this.travel?.allowsLongPress(this.pressedPoint) !== true) return;
                this.painter.pressed = null;
                if (e.style.longPressDelay != null && this.painter.below(this.gesture?.element ?? null, e) && this.gesture !== null) this.gesture.active = true;
                this.runtime.perform(longAction, e, [], true);
            });
        }
        if (e.style.tapOnPress && painter.pressed === e) this.activate$_$_$_$_$turning(e, local, p, modifiers);
    }

    get reducesMotion() { return this.fixture !== null || this.runtime.value('env.reduceMotion')?.isTruthy === true || LoomStandardLibrary.reduceMotion; }

    up(p, button, clicks, modifiers) {
        const linkOnPress = this.pressedLink, dragged = this.travel?.isDrag === true;
        if (button === 0) {
            this.pressedLink = null;
            this.travel = null;
        }
        const painter = this.painter;
        if (painter.bar.isPressed) {
            if (button !== 0) return;
            this.releaseBar();
            return this.hover(p);
        }
        painter.bar.isFrozen = false;
        if (button === 0 && (painter.presses.target != null || painter.ripples.target != null)) {
            this.endPress();
            H.loom_host_redraw();
        }
        const hostMenu = painter.hostMenu;
        if (hostMenu != null) {
            hostMenu.release(p);
            return H.loom_host_redraw();
        }
        const menu = painter.menu;
        if (menu != null) {
            if (menu.pressedInside || Math.hypot(p.x - this.pressStart.x, p.y - this.pressStart.y) > 4) {
                const command = menu.command(p);
                if (command != null) this.choose$_(command);
            }
            return;
        }
        if (this.swipePress) {
            this.swipePress = false;
            const e = painter.swipes.open?.element ?? null;
            const local = e === null ? null : this.swipePoint(e, p);
            if (local !== null) painter.swipes.release(local);
            return;
        }
        const child = button === 0 ? this.pressedChild : this.secondaryChild;
        if (child !== null) {
            if (button === 0) this.pressedChild = null; else this.secondaryChild = null;
            child.up(child.local$_(p), button, clicks, modifiers);
            if (this.child(p) !== child) this.hoverAfterScroll(p);
            return;
        }
        this.cancelLongPress();
        if (button === 0) this.release$at(p);
        if (button === 0 && painter.tabs?.release(this, p) === true) return H.loom_host_redraw();
        const toggle = painter.toggleDrag?.element ?? null;
        if (button === 0 && this.releaseGlass(p, modifiers)) return H.loom_host_redraw();
        if (button !== 0) return H.loom_host_redraw();
        if (this.drag !== null && this.drag.kind === NodeKind.colorPicker) {
            const e = this.drag;
            this.drag = null;
            return this.change$_$_$Element(e, Value.string(ColorPicker.of(e).hex));
        }
        if (this.drag !== null && this.drag.kind === NodeKind.stepSlider) this.releaseStep(this.drag);
        const selectsText = Screen.textKeepsPress && (this.selectingText || this.selectionGrew);
        this.offerSelection();
        this.selecting = false;
        this.selectingText = false;
        this.finishScrub(p);
        this.drag = null;
        H.loom_host_redraw();
        if (this.pressedSpoiler !== null) {
            const e = this.pressedSpoiler;
            this.pressedSpoiler = null;
            if (this.spoiler(p) === e) this.uncover(e);
            return;
        }
        const press = this.legendPress;
        if (press !== null) {
            this.legendPress = null;
            if (this.buttonPressCancelled) press.cancel(); else press.release(p);
            painter.pressed = null;
        }
        const pressed = painter.pressed ?? null;
        painter.pressed = null;
        if (this.dropRow()) return;
        if (this.drop(p, modifiers) || this.buttonPressCancelled) return;
        if (this.clearing) {
            this.clearing = false;
            const found = this.hit$_$_(p, Screen.interactive);
            if (found !== null && found.element === pressed && this.clears(found.element, found.local)) this.cancelSearch(found.element);
            return;
        }
        if (linkOnPress !== null) {
            const [e, target] = linkOnPress;
            if (clicks === 1 && Math.hypot(p.x - this.pressStart.x, p.y - this.pressStart.y) < 4 && this.spoiler(p) === null) {
                const now = this.link$at(p);
                if (now !== null && now[0] === e && target === now[1]) this.open$_$_(e, target);
            }
            return;
        }
        if (clicks === 2 && !dragged && !selectsText && !(pressed !== null && Screen.keepsDoubleClick(pressed))) {
            const found = this.hit$_$_(p, x => x.style.onDoubleTap != null && !x.style.disabled);
            const action = found?.element.style.onDoubleTap ?? null;
            if (found !== null && action !== null) {
                this.runtime.perform(action, found.element, [Value.double(found.local.x), Value.double(found.local.y)], true);
            }
        }
        if (pressed !== null && pressed.kind === NodeKind.tokenField) {
            const e = pressed, held = this.pressedToken;
            if (held === null) return;
            const over = this.hit$_$_(p, x => x === e);
            const token = over === null ? null : this.token$_$at(e, over.local);
            if (token === null || token.token.part !== held.hit.token.part) return;
            if (held.hit.clears && token.clears) return this.remove(held.hit.token, e);
            return held.keepsFocus ? undefined : this.choose$_$of(held.hit.token.part, e);
        }
        if (pressed === null || Field.takes(pressed) || pressed.kind === NodeKind.slider || pressed.kind === NodeKind.stepSlider || pressed.kind === NodeKind.chartPreview) return;
        const e = pressed;
        if (e.kind === NodeKind.segments) {
            const at = this.window(e).inverse?.apply$_(p) ?? null;
            const picked = painter.releaseTitles(e, at);
            if (!this.fieldIsVisible(e) || e.style.disabled || e.style.tapOnPress || this.isBusy(e) || picked == null) return;
            return this.pick$_$_$Int(e, picked);
        }
        if (dragged && e.kind !== NodeKind.toggle && e.kind !== NodeKind.chartLegend) return;
        if (e.style.tapOnPress) return;
        const now = this.hit$_$_(p, x => x === e);
        if (now === null || now.element !== e) return;
        this.activate$_$_$_$_$flipping$to(e, now.local, p, modifiers, toggle !== null && painter.below(e, toggle) ? toggle : null);
    }

    offerSelection() {
        try {
            const offer = Screen.offerSelection;
            if (offer === null) return;
            if (this.selectingText || this.selectionGrew) {
                const selection = this.painter.selection;
                if (selection != null && !selection.range.isEmpty) offer(selection.selected);
            } else if (!this.clearing) {
                const field = this.painter.field, e = field?.element ?? null;
                if (field != null && e !== null && e === this.painter.pressed && !Field.secret(e) && !KeyEntry.holds(e) && !field.edit.selection.isEmpty) offer(field.edit.selected);
            }
        } finally {
            this.selectionGrew = false;
        }
    }

    pasteSelection(p) {
        const paste = Screen.pasteSelection;
        if (paste === null) return;
        const found = this.hit$_$_(p, Screen.interactive);
        if (found === null) return;
        const { element: e, local } = found;
        if (!(Field.takes(e) && !e.style.disabled && !this.clears(e, local) && (!e.style.declinesFocus || (this.painter.field?.element ?? null) === e))) return;
        this.painter.selection = null;
        const wasFocused = (this.painter.field?.element ?? null) === e;
        this.focus$_$notify(e, false);
        const field = this.painter.field;
        if (field == null || field.element !== e) return;
        if (KeyEntry.holds(e)) {
            this.pressClicks = 1;
            this.point('click', e, local, 0, wasFocused);
        } else {
            this.settle$_$Field(field);
            field.place(this.spot(e, field, p));
            field.since = this.clock.now;
        }
        this.publish();
        this.onFieldSync?.(field, true);
        paste();
    }

    select$in$_$to(field, e, p) {
        this.cancelDragScroll();
        const local = this.window(e).inverse?.apply$_(p) ?? null;
        if (local === null) return;
        const layout = new FieldLayout(e, this._type, field, this.painter.texts), area = layout.area, scroll = field.scroll, shift = field.shift;
        const shown = new CGPoint(Math.min(Math.max(local.x, area.minX), area.maxX), Math.min(Math.max(local.y, area.minY), area.maxY));
        const moved = (offset, distance, limit) => Math.max(0, Math.min(limit, offset + Math.min(Math.max(distance, -24), 24)));
        if (Field.multiline(e)) {
            field.scroll = moved(field.scroll, local.y - shown.y, layout.overflow);
        } else {
            field.shift = moved(field.shift, local.x - shown.x, Math.max(0, layout.textWidth + 2 - area.width));
        }
        const scrolls = field.scroll !== scroll || field.shift !== shift;
        const reached = this.window(e).apply$_(new CGPoint(field.shift === shift ? local.x : shown.x, shown.y));
        const word = this.pressedWord;
        if (word !== null) {
            const unit = field.unit(this.pressClicks, this.character(e, field, reached));
            field.changeEdit(edit => edit.select(new Range(Math.min(word.lowerBound, unit.lowerBound), Math.max(word.upperBound, unit.upperBound)), unit.lowerBound < word.lowerBound));
        } else {
            field.place(this.spot(e, field, reached), true);
        }
        if (!scrolls) {
            if (area.contains(local)) this.reveal$_$always(field);
            return;
        }
        this.cancelDragScroll = this.clock.schedule(0.05, () => {
            const f = field;
            if (this.painter.field !== f || f.element == null) return;
            this.select$in$_$to(f, f.element, p);
        });
    }

    select$_$clicks$extending(p, clicks, extending) {
        const hit = this.hit$_$_(p, e => this.takesText(e) || Screen.interactive(e));
        const found = hit !== null && hit.element.style.selectable && Screen.enabledText(hit.element) ? hit : null;
        const painter = this.painter;
        if (found === null || this.hit$_$_(p, Screen.outranksText) !== null) {
            painter.selection = null;
            return false;
        }
        const { element: e, local } = found;
        const placed = this._type.placed$_(e);
        if (extending && (painter.selection?.element ?? null) === e) {
            this.pressedLink = null;
            painter.selection.grow(placed.offset(local));
            this.selectionGrew = true;
            return true;
        }
        painter.selection = null;
        if (!placed.covers(local)) return false;
        const unit = clicks < 2 ? TextSelection.Unit.character : clicks === 2 ? (e.style.selectWhole ? TextSelection.Unit.whole : TextSelection.Unit.word) : TextSelection.Unit.paragraph;
        const link = unit === TextSelection.Unit.word ? this._type.marks(e, local, 1).find(m => m.link != null) ?? null : null;
        painter.selection = link !== null ? TextSelection.init$_$_$_$by(e, placed.text, placed.span(link), TextSelection.Unit.word)
            : TextSelection.init$_$_$at$by(e, placed.text, placed.offset(local, clicks > 1), unit);
        this.selectingText = true;
        if (clicks > 1) this.pressedLink = null;
        return clicks > 1;
    }

    get selectedText() {
        const selection = this.painter.selection;
        if (selection != null && !selection.range.isEmpty) return selection.selected;
        for (const child of this.nested.values()) {
            const text = child.selectedText;
            if (text !== null) return text;
        }
        return null;
    }

    inputNear(p) {
        const e = this.hit$_$_(p, _ => true)?.element ?? null;
        if (e === null || e === this.runtime.root) return null;
        return LoomInputLookup.near(e, x => Field.takes(x) && !x.style.disabled && !this.isBusy(x) ? x : null);
    }

    press$at(p) {
        const e = this.hit$_$_(p, x => x.style.onPress != null && !x.style.disabled)?.element ?? null;
        if (e === null || this.yields(e, p)) return;
        this.pressing = new HeldView(e, this.runtime);
        this.press$_$_$at(e, true, p);
    }

    release$at(p) {
        const held = this.pressing;
        if (held === null) return;
        this.pressing = null;
        const e = held.follow(this.runtime);
        if (e != null) this.press$_$_$at(e, false, p);
    }

    press$_$_$at(e, pressed, p) {
        const action = e.style.onPress;
        if (action == null) return;
        const local = this.window(e).inverse?.apply$_(p) ?? CGPoint.zero;
        this.runtime.perform(action, e, [Value.bool(pressed), Value.double(local.x), Value.double(local.y)], true);
    }

    currentValue(style) {
        const slot = style.binding;
        if (slot == null || !(slot >= 0 && slot < this.runtime.slots.length)) return style.value;
        return this.runtime.slots[slot].asDouble ?? 0;
    }

    pick$_$_$Int(e, index) {
        if (index !== Math.trunc(this.currentValue(e.style))) this.change$_$_$Element(e, Value.int(index));
        const action = e.style.onTap;
        if (action != null) this.runtime.perform(action, e, [Value.int(index)], true);
    }

    activate$_$_$_$_$turning(e, local, p, modifiers, side = null) {
        this.menuPoint = p;
        const s = e.style;
        if (e.kind === NodeKind.segments) {
            const index = this.painter.segment(e, local);
            if (index != null) this.pick$_$_$Int(e, index);
            return;
        }
        if (e.kind === NodeKind.chartLegend && !s.disabled) {
            const target = this.legendTarget(e), chip = target.hitChip(local);
            const ids = chip == null ? null : this.legendTarget(e).toggle(chip);
            if (ids != null) this.showSeries(ids, e);
            return;
        }
        if (e.kind === NodeKind.chart && !s.disabled && this.zoomChart(e, local)) return;
        if (e.kind === NodeKind.pieChart && !s.disabled) {
            const id = PieChart.of(e).click(local), action = s.onChange;
            if (id != null && action != null) this.runtime.perform(action, e, [Value.string(id)], true);
            return H.loom_host_redraw();
        }
        if (e.kind === NodeKind.toggle && !s.disabled && !this.setToggle(e, side ?? (this.currentValue(s) === 0))) return;
        const action = s.onTap;
        if (action == null) return;
        const args = s.tapPoint ? [Value.double(local.x), Value.double(local.y), Value.double(p.x), Value.double(p.y), Screen.modifiers(modifiers)] : [];
        this.runtime.perform(action, e, args, true);
    }

    setToggle(e, on) {
        const s = e.style, value = Value.bool(on);
        if (s.binding != null) {
            this.runtime.writeBinding(e, value);
        } else if (s.onChange != null) {
            this.runtime.perform(s.onChange, e, [value], true);
            return false;
        }
        return true;
    }

    legendTarget(e) {
        const legend = ChartLegend.of(e);
        return new ChartLegendTarget(legend, legend.frames(this._type, e.frame.width));
    }

    pressLegend(e, local, p) {
        return ChartLegendPress.init$on$at$windowPoint$find$choose(this.legendTarget(e), local, p, at => {
            if (this.painter.pressed !== e || !this.fieldIsVisible(e) || e.style.disabled || this.isBusy(e)) return null;
            const inside = this.window(e).inverse?.apply$_(at) ?? null;
            if (inside === null) return null;
            return { legend: this.legendTarget(e), point: inside };
        }, ids => this.showSeries(ids, e));
    }

    showSeries(ids, e) {
        const choice = ChartChoice.series(e);
        if (choice.movesSiblings) {
            const near = ChartState.neighbours(e);
            for (const other of [near.chart, near.preview]) if (other != null) ChartState.of(other).select$_(ids);
        }
        if (choice.isReported) this.runtime.writeChartVisible(e, ids);
    }

    slideChart(e, p) {
        if (e.style.disabled) return;
        const local = this.window(e).inverse?.apply$_(p) ?? null;
        if (local === null) return;
        const range = ChartState.of(e).drag(local, e.frame.size);
        if (range == null) return;
        this.choose$_$in$dragging(range, e, true);
    }

    choose$_$in$dragging(range, e, dragging = false) {
        const state = ChartState.of(e), chart = ChartState.neighbours(e).chart ?? null;
        const choice = ChartChoice.range(e, chart, state.zoom != null);
        state.select$_$dragging(range);
        if (choice.movesSiblings && chart !== null) ChartState.of(chart).select$_$dragging(range, dragging);
        if (choice.isReported) this.runtime.writeChartRange(e, range);
        H.loom_host_redraw();
    }

    zoomChart(e, p) {
        const state = ChartState.of(e), near = ChartState.neighbours(e).preview ?? null;
        const preview = near === null ? null : ChartState.of(near);
        const click = state.click(p, e.frame.size);
        switch (click.$) {
            case 'none':
                return false;
            case 'closePie':
                state.leave();
                state.show(null);
                preview?.show(null);
                break;
            case 'zoomOut':
                this.runtime.performChartZoomOut(e);
                break;
            case 'openPie':
                state.leave();
                state.show(click._0);
                preview?.show(click._0);
                break;
            case 'zoom':
                this.runtime.performChartZoom(e, click._0, click._1);
                break;
        }
        return true;
    }

    change$_$_$Element(e, value) {
        const slot = e.style.binding;
        if (slot != null) this.runtime.set$slot$_(slot, value);
        const action = e.style.onChange;
        if (action != null) this.runtime.perform(action, e, [value], true);
        H.loom_host_redraw();
    }

    dragFiles(p) {
        const under = p === null ? null : this.child(p, e => Screen.interactive(e) || this.drops.accepts(e));
        if (this.draggedChild !== under) this.draggedChild?.dragFiles(null);
        this.draggedChild = under;
        if (under !== null && p !== null) {
            under.files = this.files;
            under.dragFiles(under.local$_(p));
        }
        this.drops.move(p === null ? null : this.hit$_$_(p, e => this.drops.accepts(e))?.element ?? null, this.runtime);
        if (p === null) this.files = [];
        H.loom_host_redraw();
    }

    dropFiles(p) {
        this.dragFiles(p);
        const dragged = this.draggedChild;
        let dropped = dragged !== null ? dragged.dropFiles(dragged.local$_(p)) : false;
        if (!dropped) dropped = this.drops.drop(this.hit$_$_(p, e => this.drops.lands(e))?.element ?? null, this.runtime);
        this.dragFiles(null);
        return dropped;
    }

    slide(e, p) {
        if (e.style.disabled) return;
        const local = this.window(e).inverse?.apply$_(p) ?? null;
        if (local === null) return;
        if (e.kind === NodeKind.colorPicker) {
            const color = ColorPicker.of(e).drag(local, e.frame.size);
            if (color != null) this.change$_$_$Element(e, Value.string(color));
            return;
        }
        if (e.kind === NodeKind.stepSlider) {
            this.slideStep(e, local);
            return H.loom_host_redraw();
        }
        const s = e.style, f = this.fraction(e, local), value = s.minValue + f * (s.maxValue - s.minValue);
        if (SeekBar.takes(e)) {
            const preview = this.scrubValue(e, local, f);
            const hovered = this.scrubHover;
            if (hovered !== null && hovered.element === e && hovered.value !== preview) {
                this.scrubHover = { element: e, value: preview };
                this.scrub(e, 'hover', preview);
            }
            if (SeekBar.isLive(e)) return this.change$_$_$Element(e, Value.double(value));
            this.painter.scrub = { element: e, fraction: f };
            this.scrub(e, 'move', preview);
            H.loom_host_redraw();
        } else if (SeekBar.hasKnob(e)) {
            this.change$_$_$Element(e, Value.double(value));
        } else {
            this.step(e, value);
        }
    }

    local$_$in(p, e) { return this.window(e).inverse?.apply$_(p) ?? null; }

    fraction(e, local) {
        const s = e.style;
        let fraction;
        if (SeekBar.isLinear(e)) {
            fraction = SeekBar.geometry(e).fraction(local.x, new CGRect(CGPoint.zero, e.frame.size), 1);
        } else if (e.kind === NodeKind.slider && s.vertical) {
            fraction = SliderBar.fraction$_$atY$scale(e, local.y, Math.max(1, this.painter.scale));
        } else {
            fraction = LoomSliderLayout.fraction$atX$width$knob(local.x - s.padding.leading, e.frame.width - s.padding.horizontal, s.lineWidth == null ? s.knob : null);
        }
        return Math.max(0, Math.min(1, fraction));
    }

    scrubValue(e, local, trackFraction) {
        let fraction;
        if (SeekBar.usesControlWidth(e)) {
            const width = e.frame.width;
            fraction = width > 0 ? Math.max(0, Math.min(1, local.x / width)) : 0;
        } else {
            fraction = trackFraction;
        }
        const s = e.style;
        return s.minValue + fraction * (s.maxValue - s.minValue);
    }

    scrub(e, phase, value) {
        const action = e.style.onScrub;
        if (action == null || e.style.disabled) return;
        this.runtime.perform(action, e, [Value.string(phase), value === null ? Value.null : Value.double(value)]);
    }

    startScrub(e) {
        const action = e.style.onScrub;
        if (action == null || e.style.disabled) return;
        this.scrubbed = { element: e, action };
        this.scrub(e, 'start', null);
    }

    finishScrub(p) {
        const started = this.scrubbed;
        this.scrubbed = null;
        this.painter.scrub = null;
        if (started !== null && (started.element.style.disabled || this.isBusy(started.element))) {
            const { element: e, action } = started;
            if (!(e.style.onScrub === action && LoomLazyAnchor.isAttached(e, this.runtime))) return;
            return this.runtime.perform(action, e, [Value.string('end'), Value.null]);
        }
        const e = this.drag;
        if (e === null || e.style.disabled || this.isBusy(e) || !LoomLazyAnchor.isAttached(e, this.runtime)) return;
        const local = this.local$_$in(p, e);
        if (local === null) return;
        if (SeekBar.hasKnob(e)) {
            this.slide(e, p);
            this.scrub(e, 'end', null);
        } else if (SeekBar.takes(e)) {
            const s = e.style;
            this.scrub(e, 'end', null);
            this.change$_$_$Element(e, Value.double(s.minValue + this.fraction(e, local) * (s.maxValue - s.minValue)));
            if (SeekBar.isLinear(e)) this.scrub(e, 'move', null);
        } else {
            const slider = VerticalSlider.init$_(e);
            if (slider !== null && this.knobGrab === null && new CGRect(CGPoint.zero, e.frame.size).contains(local)) {
                const s = e.style, span = s.maxValue - s.minValue;
                const f = slider.clicked(local.y, s.step, span);
                if (f === null) return this.step(e, s.minValue + this.fraction(e, local) * span);
                this.change$_$_$Element(e, Value.double(s.minValue + f * span));
            }
        }
    }

    dragKnob(e, p) {
        const last = this.knobGrab;
        if (last === null) return;
        const from = this.local$_$in(last, e), to = this.local$_$in(p, e);
        if (from === null || to === null) return;
        this.knobGrab = p;
        this.nudge(e, from.y - to.y);
    }

    nudge(e, points) {
        const slider = this.accepts(e) ? VerticalSlider.init$_(e) : null;
        if (slider === null) return;
        const s = e.style, span = s.maxValue - s.minValue, value = this.currentValue(s);
        const f = span > 0 ? slider.nudged((value - s.minValue) / span, points) : null;
        if (f === null) return;
        const next = s.minValue + f * span;
        if (next !== value) this.change$_$_$Element(e, Value.double(next));
    }

    hoverScrub(p) {
        if (!(this.runtime.scrubHandlers || this.scrubHover !== null)) return;
        const drag = this.drag;
        if (drag !== null && (SeekBar.takes(drag) || SeekBar.hasKnob(drag))) return;
        const found = p === null ? null : this.hit$_$_(p, x => x.kind === NodeKind.slider && x.style.onScrub != null && !x.style.disabled);
        const old = this.scrubHover;
        if (old !== null && old.element !== (found?.element ?? null)) {
            this.scrubHover = null;
            this.scrub(old.element, 'hover', null);
        }
        if (found === null) return;
        const { element: e, local } = found;
        const value = this.scrubValue(e, local, this.fraction(e, local));
        if (this.scrubHover !== null && this.scrubHover.value === value) return;
        this.scrubHover = { element: e, value };
        this.scrub(e, 'hover', value);
    }

    holdDelay(p) {
        if (this.painter.menu != null || this.painter.hostMenu != null) return null;
        const child = this.child(p);
        if (child !== null) return child.holdDelay(child.local$_(p));
        if (!this.onLink(p)) {
            const e = this.hit$_$_(p, Screen.interactive)?.element ?? null;
            if (e !== null && e.style.onLongPress != null && !e.style.disabled) return e.style.longPressDelay ?? 0.35;
        }
        const e = this.hit$_$_(p, x => Screen.opensMenu(x) || (Field.takes(x) && !KeyEntry.holds(x) && !x.style.disabled))?.element ?? null;
        if (e === null || !Screen.opensMenu(e) || this.yields(e, p)) return null;
        return 0.5;
    }

    hold(p) {
        const child = this.child(p);
        if (child !== null) return child.hold(child.local$_(p));
        this.menuPoint = p;
        const e = this.onLink(p) ? null : this.hit$_$_(p, Screen.interactive)?.element ?? null;
        const action = e?.style.onLongPress ?? null;
        if (e === null || action === null || e.style.disabled) return this.menu(p);
        this.runtime.perform(action, e, [], true);
        H.loom_host_redraw();
    }

    onLink(p) {
        const found = this.hit$_$_(p, Screen.enabledText);
        if (found === null) return false;
        return this._type.marks(found.element, found.local, 1).some(m => m.link != null);
    }

    menu(p) {
        const occluder = this.document.meta.get('textInteractionOccluder')?.asString ?? '';
        let covered = false;
        const found = this.hit$_$_(p, e => {
            covered = covered || (e.style.id.length !== 0 && e.style.id === occluder);
            return Screen.opensMenu(e) || (Field.takes(e) && !KeyEntry.holds(e) && !e.style.disabled) || (!covered && this.offersCopy(e));
        });
        if (found === null || this.yields(found.element, p)) return;
        let { element: e, local } = found;
        if (e.kind === NodeKind.text && !Screen.opensMenu(e)) {
            if (this.openCopyMenu(e, local, p)) return;
            const owner = Screen.chain(e).find(Screen.opensMenu) ?? null;
            if (owner === null) return;
            e = owner;
            local = this.window(owner).inverse?.apply$_(p) ?? CGPoint.zero;
        }
        const action = e.style.onMenu;
        if (action == null) return this.editMenu(e, p);
        this.showMenu$_$_$_$_(e, action, local, p);
    }

    openFocusedMenu() {
        this.hideTooltips();
        if (!(this.painter.menu == null && this.painter.hostMenu == null)) return;
        const child = this.keyboardChild;
        if (child !== null) return child.openFocusedMenu();
        const e = this.painter.field?.element ?? this.painter.timeEntry?.element ?? this.focused ?? null;
        if (e === null || this.isBusy(e)) return;
        const field = this.painter.field;
        if (field != null && !KeyEntry.holds(e) && !Screen.opensMenu(e)) {
            const caret = this.caret(field.session, new Range(field.edit.caret, field.edit.caret));
            const at = caret === null ? null : this.placement.inverse?.apply$_(new CGPoint(caret.minX, caret.maxY)) ?? null;
            if (at === null) return;
            return this.editMenu(e, at, false);
        }
        const p = this.window(e).apply$_(new CGPoint(e.frame.width / 2, e.frame.height / 2));
        const owner = Screen.chain(e).find(Screen.opensMenu) ?? null;
        const action = owner?.style.onMenu ?? null;
        if (owner === null || action === null || this.isBusy(owner) || this.yields(owner, p)) return;
        const local = this.window(owner).inverse?.apply$_(p) ?? null;
        if (local === null) return;
        this.showMenu$_$_$_$_(owner, action, local, p);
    }

    showMenu$_$_$_$_(e, action, local, p) {
        this.menuPoint = p;
        let args = [];
        if (e.style.menuPoint) {
            let segment = null;
            if (e.kind === NodeKind.segments) {
                const index = this.painter.segmentFrames(e).findIndex(r => local.x >= r.minX && local.x < r.maxX);
                segment = index < 0 ? null : index;
            }
            args = [Value.double(local.x), Value.double(local.y), Value.double(p.x), Value.double(p.y), Value.int(segment ?? -1)];
        }
        this.runtime.perform(action, e, args, true);
        H.loom_host_redraw();
    }

    copiesAnywhere(e) {
        if (e.style.onLink != null) return true;
        return this._type.content(e).hasLinks && Screen.chain(e).some(x => x.style.onLink != null);
    }

    offersCopy(e) { return e.kind === NodeKind.text && e.style.secretText.length === 0 && (e.style.selectable || this.copiesAnywhere(e)); }

    openCopyMenu(e, local, p) {
        const placed = this._type.placed$_(e), marks = this._type.marks(e, local, 1);
        if (!(local.x >= placed.origin.x && local.x - placed.origin.x <= placed.width && local.y >= placed.origin.y && local.y <= placed.origin.y + placed.block.size.height
            && !marks.some(m => m.spoiler && m.shown === 0))) return false;
        const link = marks.find(m => m.link != null) ?? null;
        let range = null;
        const selection = this.painter.selection;
        if (selection != null && selection.element === e && !selection.range.isEmpty && selection.text === placed.text) {
            range = selection.range;
        } else if (link !== null) {
            range = placed.span(link);
        } else if (this.copiesAnywhere(e)) {
            const word = TextSelection.span(placed.text, placed.offset(local, true), TextSelection.Unit.word);
            range = placed.covers(local) && !/^\s*$/u.test(TextSelection.part(placed.text, word)) ? word : null;
        } else {
            return false;
        }
        this.hideTooltips();
        if (e.style.selectable && range !== null && !range.isEmpty) this.painter.selection = TextSelection.init$_$_$_$by(e, placed.text, range);
        this.pressStart = p;
        this.painter.menu = EditMenu.init$at$copying$link$in(p, link?.link ?? (range !== null ? TextSelection.part(placed.text, range) : placed.text), link !== null, this.size);
        H.loom_host_redraw();
        return true;
    }

    editMenu(e, p, placing = true) {
        this.hideTooltips();
        this.painter.selection = null;
        this.focus$_$notify(e, false);
        const field = this.painter.field;
        if (field == null || field.element !== e) return;
        this.settle$_$Field(field);
        if (placing && !field.edit.selection.contains(this.character(e, field, p))) field.place(this.spot(e, field, p));
        this.onFieldSync?.(field, true);
        const edit = field.edit;
        const C = EditMenu.Command;
        const enabled = new Set([C.paste]);
        if (edit.revertible) enabled.add(C.undo);
        if (edit.canRedo) enabled.add(C.redo);
        if (!edit.selection.isEmpty) for (const c of Field.secret(e) ? [C.delete] : [C.cut, C.copy, C.delete]) enabled.add(c);
        if (edit.selection.count < edit.length) enabled.add(C.selectAll);
        this.pressStart = p;
        this.painter.menu = EditMenu.init$at$commands$enabled$in(p, undefined, enabled, this.size);
        this.publish();
        H.loom_host_redraw();
    }

    choose$_(command) {
        const copied = this.painter.menu?.copied ?? null;
        this.painter.menu = null;
        H.loom_host_redraw();
        if (copied !== null) {
            Screen.copyVisible(copied);
            return;
        }
        const C = EditMenu.Command;
        switch (command) {
            case C.undo: this.key('z', 0); break;
            case C.redo: this.key('z', 1); break;
            case C.cut: this.key('x', 0); break;
            case C.copy: case C.copyLink: this.key('c', 0); break;
            case C.paste: H.loom_host_paste(); break;
            case C.delete: this.key('delete', 0); break;
            case C.selectAll: this.key('a', 0); break;
        }
    }

    scroll(p, dx, dy, precise, isHeldBack = false, modifiers = 0) {
        if (!isHeldBack) this.announce(windowInputWheel(dx, dy, precise, false), p);
        this.tooltips.dismiss();
        this.endGlide();
        this.scrollModifiers = modifiers;
        const painter = this.painter, runtime = this.runtime, clock = this.clock;
        const hostMenu = painter.hostMenu;
        if (hostMenu != null) {
            hostMenu.scroll(p, dy);
            H.loom_host_redraw();
            return true;
        }
        if (painter.menu != null) return true;
        if (precise) {
            const rest = this.pullEdge(p, dx, dy);
            if (rest !== null) {
                if (rest === 0) return false;
                dy = rest;
            }
        }
        if (painter.swipes.tracks && this.swipe$_$dx$dy$precise(p, dx, dy, precise)) return true;
        let topHit = null, actionHit = null, container = null, input = null, inputIsCovered = false;
        const collectTargets = (e, _) => {
            if (container === null && (e.kind === NodeKind.scroll || e.kind === NodeKind.hscroll)) container = e;
            if (input === null && Field.takes(e)) input = e;
            return container !== null && input !== null;
        };
        const needsTop = runtime.hasSwallowsScroll || runtime.hasBlocksPaging;
        this.hit$_$_$_(runtime.root, p, (e, local) => {
            if (needsTop && topHit === null) topHit = { element: e, local };
            if (input === null && Field.takes(e)) inputIsCovered = container !== null || (actionHit !== null && !this.isBusy(actionHit.element));
            if (actionHit === null && e.style.onScroll != null && !e.style.disabled) actionHit = { element: e, local };
            const found = collectTargets(e, local);
            return (!needsTop || topHit !== null) && actionHit !== null && found;
        });
        const handler = actionHit !== null && !this.isBusy(actionHit.element) ? actionHit : null;
        const top = topHit !== null && !this.isBusy(topHit.element) ? topHit.element : null;
        const swallower = top === null ? null : Screen.chain(top).find(x => x.style.swallowsScroll) ?? null;
        let tokens = null;
        if (input !== null) {
            const e = input;
            if (e.kind === NodeKind.tokenField && !inputIsCovered && !e.style.disabled && !this.isBusy(e) && e.maxScrollOffset > 0 && dy !== 0 && Math.abs(dy) >= Math.abs(dx)) {
                tokens = swallower === null || Screen.chain(e).some(x => x === swallower) ? e : null;
            }
        }
        const under = this.child(p);
        const pointerChanged = this.hoveredChild !== under || (under === null ? !(this.pointer?.equals(p) ?? false) : !this.childPointer.equals(p));
        if (under !== null) this.enterChild(under, p);
        const scrolled = this.child(p, x => Screen.interactive(x) || Screen.draggable(x) || Screen.scrollable(x) || x === (handler?.element ?? null));
        if (scrolled !== null && (swallower === null || (scrolled.hostElement == null ? null : this.painter.below(swallower, scrolled.hostElement)) === true)
            && scrolled.scroll(scrolled.local$_(p), dx, dy, precise, false, modifiers)) {
            this.glideOwner = GlideOwner.init$screen(scrolled);
            return true;
        }
        if (tokens === null && swallower !== null) {
            if (pointerChanged) this.hoverAfterScroll(p);
            return true;
        }
        const receiver = tokens === null && handler !== null && !this.yields(handler.element, p, true) ? handler.element : null;
        const viewed = this.scrollView(receiver, p, dx, dy, precise);
        if (viewed != null) {
            this.glideOwner = GlideOwner.init$_$_(viewed, GlideOwner.Kind.action);
            this.hoverAfterScroll(p);
            return true;
        }
        if (tokens !== null) {
            const e = tokens;
            const offset = GlideOwner.step(e.scrollOffset.y, e.maxScrollOffset, dy).offset;
            this.apply(new ScrollStep('', ScrollAxis.vertical, offset, 0), e);
            this.glideOwner = GlideOwner.init$_$_(e, GlideOwner.Kind.scroll);
            this.hoverAfterScroll(p);
            return true;
        }
        const row = painter.swipes.open?.element ?? null;
        const offset = row === null ? null : painter.swipes.offset(row);
        if (this.swipe$_$dx$dy$precise(p, dx, dy, precise)) return true;
        const vertical = this.hit$_$_(p, x => x.kind === NodeKind.slider && x.style.vertical && Screen.interactive(x))?.element ?? null;
        if (vertical !== null) {
            this.nudge(vertical, precise ? dy : dy / Screen.wheelLineHeight);
            if (pointerChanged) this.hoverAfterScroll(p);
            return true;
        }
        if (row !== null && offset !== painter.swipes.offset(row)) {
            container = null;
            input = null;
            this.hit$_$_$_(runtime.root, p, collectTargets);
        }
        let blocksPaging = topHit !== null ? Screen.chain(topHit.element).some(x => x.style.blocksPaging) : false;
        const targets = [];
        const elements = new Map();
        const turnsPages = !LoomWheelGuard.holdsPages(top);
        let node = container;
        while (node != null) {
            const e = node;
            if (e.kind === NodeKind.scroll) {
                const id = identifier(e);
                targets.push(new ScrollTarget(id, ScrollAxis.vertical, e.scrollOffset.y, Math.max(0, e.maxScrollOffset)));
                elements.set(id, e);
            } else if (e.kind === NodeKind.hscroll && (!e.isPager || ((turnsPages || this.pageSwipes.get(e) != null) && !e.style.disabled))) {
                const id = identifier(e);
                if (e.isPager && blocksPaging && !this.scrollRouter.isOwned(id, clock.now)) {
                    node = e.parent;
                    continue;
                }
                const target = new ScrollTarget(id, ScrollAxis.horizontal, e.scrollOffset.x, Math.max(0, e.contentSize.width - e.frame.width));
                target.mapsVerticalWheel = !e.isPager && !e.style.stripWheel;
                if (!e.isPager && target.maxOffset > 0) blocksPaging = true;
                targets.push(target);
                elements.set(id, e);
            }
            node = e.parent;
        }
        let continues = false;
        for (const [id, e] of elements) {
            if (this.pageSwipes.get(e) != null || (this.scrollRouter.ownerID === id && this.scrollRouter.isLocked(clock.now))) continues = true;
        }
        const titles = !continues && (Math.abs(dx) > Math.abs(dy) || precise) ? this.hit$_$_(p, x => painter.scrollsTitles(x))?.element ?? null : null;
        let turnsTitles = false;
        if (precise && Screen.reportsLift && !isHeldBack && titles !== null) {
            const move = this.titleWheel.move(titles, dx, dy, p, clock.now, this.scrollRouter.gestureTimeout);
            if (move == null) {
                if (pointerChanged) this.hoverAfterScroll(p);
                return true;
            }
            turnsTitles = move.axis === ScrollAxis.horizontal;
            if (turnsTitles) {
                dx = move.distance;
                dy = 0;
            } else {
                dx = 0;
                dy = move.distance;
            }
        }
        if (titles !== null) {
            const id = identifier(titles), limit = painter.segmentsLayout(titles).limit, at = painter.strip(titles).offset;
            for (let i = targets.length - 1; i >= 0; i--) if (targets[i].axis === ScrollAxis.horizontal) targets.splice(i, 1);
            targets.splice(0, 0, new ScrollTarget(id, ScrollAxis.horizontal, titles.rightToLeft ? limit - at : at, limit));
            elements.set(id, titles);
        }
        const firstField = input !== null && !this.isBusy(input) ? input : null;
        let editor = null;
        const field = painter.field;
        if (field != null && field.element != null) {
            const e = field.element;
            if (Field.multiline(e) && firstField === e) {
                editor = { field, id: identifier(e), overflow: new FieldLayout(e, this._type, field, painter.texts).overflow };
            }
        }
        if (editor !== null && editor.overflow > 0) {
            targets.splice(0, 0, new ScrollTarget(editor.id, ScrollAxis.vertical, Math.min(editor.field.scroll, editor.overflow), editor.overflow));
        }
        const result = this.scrollRouter.route(targets, dx, dy, precise, clock.now);
        for (const step of result.steps) {
            if (editor !== null && step.targetID === editor.id) {
                editor.field.scroll = step.newOffset;
                continue;
            }
            const e = elements.get(step.targetID);
            if (e === undefined) continue;
            if (e === titles) {
                const offset = step.newOffset;
                painter.scrollTitles(e, e.rightToLeft ? painter.segmentsLayout(e).limit - offset : offset);
                continue;
            }
            this.scrollLive(step, e, precise);
        }
        const moved = result.steps.length > 0 ? result.steps[result.steps.length - 1].targetID : this.scrollRouter.ownerID;
        this.glideOwner = GlideOwner.init$of$in$field(moved, elements, editor !== null && editor.id === moved ? editor.field : null);
        if (precise && this.parent === null && result.lockedAxis === ScrollAxis.vertical && Math.abs(result.unconsumed) > ElasticEdge.smallestPull) this.stretchEdge(p, -result.unconsumed);
        if (result.steps.length > 0 || (this.parent === null && pointerChanged)) this.hoverAfterScroll(p);
        return turnsTitles || result.steps.length > 0;
    }

    hoverAfterScroll(p) {
        const child = this.child(p);
        if (child !== null) {
            this.enterChild(child, p);
            child.hoverAfterScroll(child.local$_(p));
        } else {
            this.exitChild(p);
            this.hover(p);
        }
    }

    apply(step, e, fromAction = false) {
        if (!fromAction) this.scrollActions.cancel(e);
        this.slides.delete(e);
        e.takeRevealAnimation();
        if (step.axis === ScrollAxis.vertical) {
            setScrollY(e, step.newOffset);
            e.sticksToBottom = e.scrollOffset.y >= e.maxScrollOffset - 0.5;
            this.painter.scrolled = { element: e, at: this.clock.now };
        } else if (e.isPager) {
            this.swipe$_$to(e, step.newOffset);
        } else {
            setScrollX(e, step.newOffset);
        }
    }

    get bar() { return this.painter.bar; }

    indicator(e) { return this.painter.indicator(e); }

    showBar(hits) {
        const bar = this.painter.bar;
        if (bar.isPressed) return true;
        const found = bar.target$_$in(hits, this)?.track.element ?? null;
        const old = bar.show(found);
        if (old != null) this.painter.scrolled = { element: old, at: this.clock.now };
        return found !== null;
    }

    pressBar(p, jumps) {
        const pressed = this.painter.bar.press(p, jumps, this);
        if (pressed == null) return false;
        const { element: e, offset } = pressed;
        this.scrollActions.cancel(e);
        this.closeSwipes();
        this.cancelLongPress();
        this.pressedChild = null;
        this.painter.pressed = null;
        this.drag = null;
        this.swipePress = false;
        this.selecting = false;
        this.selectingText = false;
        this.exitChild(p);
        this.painter.bar.show(e);
        this.hover(p);
        if (offset !== e.scrollOffset.y) this.moveBar(e, offset);
        return true;
    }

    moveBar(e, offset) {
        this.apply(new ScrollStep('bar', ScrollAxis.vertical, offset, offset - e.scrollOffset.y), e);
        H.loom_host_redraw();
    }

    followBar() {
        const bar = this.painter.bar;
        const e = bar.held;
        if (e == null) return false;
        const at = this.fieldIsVisible(e) && !this.isBusy(e) && ScrollBar.Track.init$_(e) !== null ? this.window(e).inverse?.apply$_(bar.pointer) ?? null : null;
        if (at === null) {
            bar.letGo();
            return false;
        }
        const offset = bar.offset(at.y);
        if (offset == null) return false;
        this.moveBar(e, offset);
        return true;
    }

    releaseBar() {
        for (const child of this.nested.values()) child.releaseBar();
        if (this.painter.bar.isPressed) this.painter.bar.release();
    }

    cancelPinch() {
        const child = this.pinchedChild;
        if (child !== null) {
            this.pinchedChild = null;
            child.cancelPinch();
        } else if (this.pinched !== null) {
            this.pinch(this.pinchPoint, 0, Pinch.cancelled);
        }
    }

    pinch(p, magnification, phase) {
        if (phase === Pinch.began) {
            const target = this.pointerMagnifier;
            if (target !== null) {
                this.pinchedChild = this.pressedChild;
                this.pinched = this.pinchedChild === null ? target : null;
            } else {
                this.pinchedChild = this.child(p);
                this.pinched = this.pinchedChild === null && this.runtime.pinchHandlers ? this.magnified(p) : null;
            }
        }
        const over = phase === Pinch.ended || phase === Pinch.cancelled;
        const target = this.pinched, child = this.pinchedChild;
        if (over) {
            this.pinched = null;
            this.pinchedChild = null;
        }
        if (child !== null) return child.pinch(child.local$_(p), magnification, phase);
        const e = target, action = e?.style.onMagnify ?? null;
        const local = e === null || action === null ? null : this.window(e).inverse?.apply$_(p) ?? null;
        if (local === null) return;
        this.pinchPoint = p;
        this.painter.followsPointer = true;
        this.runtime.perform(action, e, [Value.double(magnification), Value.bool(over), Value.double(this.logicalX(local.x, e)), Value.double(local.y), Value.bool(phase === Pinch.cancelled)]);
        H.loom_host_redraw();
    }

    get pointerMagnifier() {
        const pressedChild = this.pressedChild;
        if (pressedChild !== null) {
            if (!anyNested(this, c => c === pressedChild)) return null;
            return pressedChild.pointerMagnifier;
        }
        for (const view of [this.gesture?.view, this.pressing]) {
            if (view == null) continue;
            const held = view.clone();
            const e = held.follow(this.runtime);
            if (e != null && !e.style.disabled && !this.isBusy(e) && e.style.onMagnify != null) return e;
        }
        return null;
    }

    magnified(p) {
        const e = this.hit$_$_(p, x => x.style.onMagnify != null && !x.style.disabled)?.element ?? null;
        if (e === null || this.yields(e, p)) return null;
        return e;
    }

    relayout() { this.session.layout(this.size); }

    firePage(pager, position, animated) {
        const action = pager.style.onPage;
        if (action == null) return;
        this.runtime.perform(action, pager, [Value.double(position), Value.bool(animated)]);
    }

    static chain(e) { return [...chainOf(e)]; }

    window(e) {
        const painter = this.painter;
        let pose = painter.pose(e), child = e;
        for (let x = child.parent; x != null; x = child.parent) {
            pose = pose.pinned(child, x);
            if (x.kind.isScroll) pose = pose.then(Affine.translation(-x.scrollOffset.x, -x.scrollOffset.y));
            if (!x.kind.isTransparent) pose = pose.then(painter.pose(x));
            child = x;
        }
        return pose;
    }

    logicalX(x, e) {
        return e.rightToLeft && !this.window(e).isMirrored ? e.frame.width - x : x;
    }

    pick$_$_$CGPoint(e, local) {
        if (e.style.disabled) return;
        const index = new TimeLayout(e, this._type).field(local);
        if (index != null) this.focus$_$field(e, index);
    }

    focus$_$field(e, index) {
        const entry = this.painter.timeEntry;
        if (entry != null && entry.element === e) return entry.select(index);
        this.focus$_$notify(null);
        this.painter.timeEntry = new TimeEntry(e, index, Screen.nextSession());
        this.nameFocusedField(e);
        this.publish();
    }

    nameFocusedField(e) {
        const slot = this.focusedFieldSlot;
        if (slot == null) return;
        this.runtime.set$slot$_(slot, Value.string(e == null ? '' : LoomFocusTraversal.fieldId(e) ?? ''));
    }

    isShown(e) {
        const path = [...chainOf(e)];
        return path[path.length - 1] === this.runtime.root && !path.some(x => x.style.hidden) && !e.isInactiveAlternative;
    }

    static nextSession() {
        Screen.sessions = Screen.sessions === 0xffffffff ? 1 : Screen.sessions + 1;
        return Screen.sessions;
    }

    focus$_$notify(e, notify = true) {
        const painter = this.painter, runtime = this.runtime;
        if (this.focused !== null) {
            this.focused = null;
            H.loom_host_redraw();
        }
        if (painter.timeEntry != null) {
            painter.timeEntry = null;
            this.nameFocusedField(null);
            this.publish();
            H.loom_host_redraw();
        }
        if (!(e === null ? painter.field != null : (painter.field?.element ?? null) !== e)) return;
        this.composed = null;
        painter.menu = null;
        const old = painter.field;
        if (old != null) {
            painter.field = null;
            if (old.changeEditor(editor => editor.endSession()).committed) this.save(old);
            this.nameFocusedField(null);
            const element = old.element ?? null;
            if (element !== null && KeyEntry.holds(element)) this.report$_$_$directInput(element, KeyEntry.focus(false), false);
            if (element !== null && element.style.onFocus != null) {
                runtime.perform(element.style.onFocus, element, [Value.bool(false), Value.bool(false), Value.bool(true)]);
            }
            if (painter.field != null || painter.timeEntry != null) return;
        }
        painter.field = e === null ? null : new Field(e, painter.texts, Screen.nextSession(), this.clock.now);
        if (e !== null) this.nameFocusedField(e);
        if (e !== null && KeyEntry.holds(e)) this.report$_$_$directInput(e, KeyEntry.focus(true), false);
        if (e !== null && e.style.onFocus != null) runtime.perform(e.style.onFocus, e, [Value.bool(true), Value.bool(true), Value.bool(true)]);
        this.publish();
        if (notify) this.onFieldSync?.(painter.field, true);
        H.loom_host_redraw();
    }

    report$_$_$directInput(e, record, directInput = true) {
        const action = e.style.onChange;
        if (action != null) this.runtime.perform(action, e, [record], directInput);
    }

    layoutChanges() {
        if (!this.runtime.hasPendingChanges) return;
        this.keepElements();
        this.session.layout(this.size);
    }

    settleEntry(e) {
        this.layoutChanges();
        return this.fieldIsVisible(e);
    }

    accepts(e) { return this.settleEntry(e) && !e.style.disabled && !this.isBusy(e); }

    enter(e, record) {
        if (this.accepts(e)) this.report$_$_$directInput(e, record);
        H.loom_host_redraw();
    }

    point(kind, e, local, modifiers, wasFocused) {
        this.enter(e, KeyEntry.pointer$_$at$clicks$modifiers$wasFocused(kind, local, this.pressClicks, modifiers, wasFocused));
    }

    entryKey(name, e, modifiers) {
        switch (name) {
            case 'escape': this.focus$_$notify(null); break;
            case 'enter': if (this.accepts(e)) this.submit$_$_(e, e.style.text); break;
            case 'c': case 'x': {
                if (!(name === 'c' ? this.settleEntry(e) : this.accepts(e))) return;
                const selected = KeyEntry.init$_(e).selected;
                if (selected.length === 0 || !Screen.copy(selected)) return;
                if (name === 'x') this.enter(e, KeyEntry.command('cut'));
                break;
            }
            default: {
                const command = KeyEntry.command$_$modifiers(name, modifiers);
                if (command != null) this.enter(e, command);
            }
        }
    }

    imeEntry(session) {
        const field = this.painter.field;
        if (field == null || field.editor.sessionID !== session) return null;
        const e = field.element ?? null;
        return e !== null && KeyEntry.holds(e) ? e : null;
    }

    imeEnter(e, records) {
        this.composed = null;
        for (const record of records) this.enter(e, record);
        this.onFieldSync?.(this.painter.field, false);
        return true;
    }

    imeAct(action, e) {
        const keys = new Map([[101, 'backspace'], [102, 'delete'], [103, 'left'], [104, 'right'], [105, 'home'], [106, 'end']]);
        switch (action) {
            case 2: case 3: case 4: case 6: case 100:
                this.entryKey('enter', e, 0);
                if (action === 6) this.focus$_$notify(null);
                break;
            case 5: case 107: this.tab(false, true); break;
            case 7: case 108: this.tab(true, true); break;
            case 109: this.focus$_$notify(null); break;
            default: {
                const key = keys.get(action);
                if (key === undefined) return false;
                this.entryKey(key, e, 0);
            }
        }
        this.onFieldSync?.(this.painter.field, false);
        return true;
    }

    fieldIsVisible(e, forTab = false) {
        if (e == null) return false;
        return LoomFocusTraversal.isVisible(e, this.runtime, forTab);
    }

    forEachVisibleField(forTab = false, pickers = false, body) {
        const visit = e => {
            if ((Field.takes(e) || ((forTab || pickers) && e.kind === NodeKind.timePicker)) && this.fieldIsVisible(e, forTab)) body(e);
        };
        visit(this.runtime.root);
        this.runtime.root.forEachDescendant(visit);
    }

    static #tabKinds = null;
    static get tabKinds() {
        if (Screen.#tabKinds === null) Screen.#tabKinds = new Set([...Field.kinds, NodeKind.timePicker]);
        return Screen.#tabKinds;
    }

    get fieldCount() {
        let count = 0;
        this.forEachVisibleField(true, false, e => { if (!e.style.disabled) count += 1; });
        return count;
    }

    get hasMultipleFields() {
        if (this.fieldCount > 1) return true;
        this.session.realizeAllRows(Screen.tabKinds);
        return this.fieldCount > 1;
    }

    spot(e, field, p) {
        const inverse = this.window(e).inverse;
        return inverse != null ? new FieldLayout(e, this._type, field, this.painter.texts).spot$_(inverse.apply$_(p)) : new FieldSpot(0, 0);
    }

    character(e, field, p) {
        const inverse = this.window(e).inverse;
        return inverse != null ? new FieldLayout(e, this._type, field, this.painter.texts).character(inverse.apply$_(p)) : 0;
    }

    clears(e, local) {
        const field = this.painter.field != null && this.painter.field.element === e ? this.painter.field : null;
        return e.kind === NodeKind.searchField && new FieldLayout(e, this._type, field, this.painter.texts).search?.cancels(local, this.painter.scale) === true;
    }

    cancelSearch(e) {
        const field = this.painter.field;
        if (field == null || field.element !== e) {
            const made = new Field(e, this.painter.texts, 0, this.clock.now);
            made.edit = new LoomTextEdit();
            return this.save(made);
        }
        if (field.edit.text.length === 0) this.focus$_$notify(null); else this.clear(field);
    }

    clear(field) { this.edited(field, edit => edit.replace(new Range(0, edit.length), '')); }

    escape(field) {
        if (field.element?.kind === NodeKind.searchField) this.clear(field);
        this.focus$_$notify(null);
    }

    refuses(text, field) {
        const edit = field.edit, selection = { location: edit.selection.lowerBound, length: edit.selection.count };
        return field.element?.kind === NodeKind.searchField && !new LoomSearchFieldReplacement(text, selection, edit.text.length === 0).isAccepted;
    }

    edited(field, change) {
        field.token = null;
        field.changeEdit(change);
        if (field.element?.kind === NodeKind.codeField) {
            const digits = Screen.accepted(field.edit.text, field);
            if (digits !== field.edit.text) field.changeEditor(editor => editor.reset(digits));
        }
        this.save(field);
        this.refresh(field);
        this.tellHost(field);
    }

    tellHost(field) {
        if (this.painter.field === field) this.onFieldSync?.(field, false);
    }

    refresh(field) {
        field.since = this.clock.now;
        this.reveal$_$always(field);
        this.publish();
        H.loom_host_redraw();
    }

    save(field) {
        const before = characterCount(field.synced);
        const e = field.element ?? null;
        if (e === null) return;
        const text = field.unsaved();
        if (text === null) return;
        if (e.kind === NodeKind.codeField || e.style.secretField.length !== 0) {
            this.keep(e, text, characterCount(text) < before ? 'delete' : 'type');
            if (e.kind === NodeKind.codeField && characterCount(text) >= before) this.submit$_$_(e, text);
            return;
        }
        const key = FieldTexts.key(e);
        if (key !== null) {
            this.painter.texts.set(key, text);
            this.typed?.(key, text, field.edit.caret);
            return;
        }
        const slot = e.style.binding;
        if (slot != null) {
            this.runtime.set$slot$_(slot, Value.string(text));
            const layout = e.textLayout;
            if (layout instanceof TokenList) layout.typed = text;
        }
        const action = e.style.onChange;
        if (action != null) {
            this.runtime.perform(action, e, [Value.string(text)], true);
            this.takeBoundText(field);
        }
    }

    takeBoundText(field) {
        const e = field.element ?? null;
        if (e === null || FieldTexts.key(e) !== null) return;
        const slot = e.style.binding;
        if (slot == null || field.edit.marked != null || field.editor.batchDepth !== 0) return;
        field.sync$text(this.runtime.slots[slot].text);
    }

    keep(e, text, kind) {
        const key = FieldTexts.key(e);
        if (key !== null) this.painter.texts.set(key, text);
        const slot = e.style.binding;
        if (slot != null) this.runtime.set$slot$_(slot, Value.string(text));
        const action = e.style.onChange;
        if (action != null) {
            const change = e.style.secretField.length === 0 ? Value.record(new Map([['code', Value.string(text)], ['kind', Value.string(kind)]])) : LoomSecretEdit.report(text, Value.string(kind));
            this.runtime.perform(action, e, [change]);
        }
    }

    submit$_$_(e, text) {
        if (e.style.disabled || this.isBusy(e)) return;
        if (!(e.kind !== NodeKind.codeField || characterCount(text) >= Field.limit(e))) return this.shakeEmptyCell(e);
        if (e.style.secretField.length !== 0) this.submitted?.(e.style.secretField, text);
        const action = e.style.onTap;
        if (action != null) this.runtime.perform(action, e, e.style.secretField.length === 0 ? [Value.string(text)] : [], true);
    }

    refuse(e, field) {
        this.painter.shakes.begin(e, Math.min(field.edit.caret, Field.limit(e) - 1), this.clock.now);
        Screen.beep();
        H.loom_host_redraw();
    }

    removes(e, edit) {
        const action = e.style.onRemove;
        if (action == null || !(edit.selection.lowerBound === 0 && edit.selection.upperBound === 0)) return false;
        if (!(e.kind === NodeKind.textField ? edit.length === 0 : e.kind === NodeKind.tokenField && e.style.stepCount === 0)) return false;
        this.runtime.perform(action, e, [Value.null]);
        return true;
    }

    input(key) {
        let found = null;
        this.forEachVisibleField(false, false, e => { if (found === null && (e.style.id === key || e.style.secretField === key)) found = e; });
        return found;
    }

    holds(key) { return this.input(key) !== null; }

    text$_(key) { return this.painter.texts.get(key); }

    setText(key, text, caret = null) {
        this.painter.texts.set(key, text);
        H.loom_host_redraw();
        const field = this.painter.field, e = field?.element ?? null;
        if (field == null || e === null || FieldTexts.key(e) !== key) return;
        field.sync();
        if (caret !== null) field.changeEdit(edit => edit.place(Math.min(Math.max(0, caret), edit.length)));
        this.refresh(field);
    }

    submit$_(key) {
        const e = this.input(key);
        if (e !== null) this.submit$_$_(e, this.painter.texts.text(e));
    }

    focus$on$selectAll(key, selectAll = false) {
        const e = this.input(key);
        if (e === null || e.style.disabled) return false;
        return this.focus$_$selectAll(e, selectAll);
    }

    blurAll() {
        let top = this;
        while (top.parent !== null) top = top.parent;
        top.blur();
    }

    focus$_$selectAll(e, selectAll) {
        if ((this.painter.field?.element ?? null) !== e) {
            this.blurAll();
            this.focus$_$notify(e);
        }
        const field = this.painter.field;
        if (selectAll && field != null && field.element === e && !KeyEntry.holds(e)) this.edited(field, edit => edit.select(new Range(0, edit.length)));
        return true;
    }

    draw(art) { this.painter.art = (name, canvas, rect) => art(name, canvas.unturned, rect); }

    settle$_$Field(field) {
        if (field.edit.marked != null) this.edited(field, edit => edit.unmark());
    }

    static accepted(text, field) {
        return field.element?.kind === NodeKind.codeField ? characters(text).filter(c => /^[0-9]$/.test(c)).join('') : text;
    }

    token$_$at(e, local) {
        return e.kind === NodeKind.tokenField && !e.style.disabled ? this._type.tokens$_(e).hit(local, e) : null;
    }

    token$_(node) {
        if (node.element.kind !== NodeKind.tokenField) return null;
        return this._type.tokens$_(node.element).tokens.find(t => t.part === node.part && t.title === node.label)?.part ?? null;
    }

    choose$_$of(token, e) {
        this.focus$_$notify(e);
        const field = this.painter.field;
        if (field == null || field.element !== e) return;
        this.settle$_$Field(field);
        this.select$_$in(token, field);
    }

    select$_$in(token, field) {
        field.changeEdit(edit => edit.place(token === null ? edit.length : 0));
        field.token = token;
        this.refresh(field);
        this.tellHost(field);
    }

    remove(token, e) {
        this._type.tokens$_(e).removed.add(token.part);
        const action = e.style.onRemove;
        if (action != null) this.runtime.perform(action, e, [Value.int(token.id)], true);
    }

    stepTokens(field, e, key) {
        if (!(e.kind === NodeKind.tokenField && !this.isBusy(e) && field.edit.marked == null && field.edit.selection.isEmpty && field.edit.caret === 0)) return false;
        const step = this._type.tokens$_(e).step(key, field.token, field.edit.text.length !== 0);
        if (step == null) return false;
        switch (step.$) {
            case 'select': this.select$_$in(step._0, field); break;
            case 'remove':
                this.select$_$in(step.next, field);
                this.remove(step._0, e);
                break;
        }
        return true;
    }

    clearQueries() {
        const grown = this._type.grown;
        if (grown.length === 0) return false;
        this._type.grown = [];
        let changed = false;
        for (const item of grown) {
            const e = item.element ?? item[0], untouched = item.untouched ?? item[1], end = item.end ?? item[2];
            if (!this.fieldIsVisible(e)) continue;
            setScrollY(e, end);
            const active = this.painter.field != null && this.painter.field.element === e ? this.painter.field : null;
            const field = active ?? new Field(e, this.painter.texts, 0, this.clock.now);
            active?.sync();
            const newer = e.style.binding != null ? this.runtime.slots[e.style.binding].text !== e.style.text : false;
            if (untouched && !newer && field.edit.text.length !== 0) {
                field.changeEditor(editor => editor.reset(''));
                this.save(field);
                changed = true;
            }
            if (active === null) continue;
            active.token = null;
            this.refresh(active);
            this.tellHost(active);
        }
        return changed;
    }

    finishImeEdit(field, result) {
        if (result.rejected) return false;
        if (result.committed) this.save(field);
        this.refresh(field);
        if (field.editor.batchDepth === 0) this.tellHost(field);
        return true;
    }

    imeField(session) {
        const field = this.painter.field;
        if (field == null || field.element == null || field.editor.sessionID !== session) return null;
        return field;
    }

    imeBatch(begin, session) {
        const field = this.imeField(session);
        if (field === null) return false;
        if (begin) return field.changeEditor(editor => editor.beginBatchEdit(session));
        return this.finishImeEdit(field, field.changeEditor(editor => editor.endBatchEdit(session)));
    }

    imeSetComposingText(text, cursor, session) {
        if (this.imeEntry(session) !== null) {
            this.composed = { text, session };
            this.onFieldSync?.(this.painter.field, false);
            return true;
        }
        const field = this.imeField(session);
        if (field === null) return false;
        return this.finishImeEdit(field, field.changeEditor(editor => editor.setComposingText(Screen.accepted(text, field), cursor, session)));
    }

    imeCommitText(text, cursor, session) {
        const e = this.imeEntry(session);
        if (e !== null) return this.imeEnter(e, text.length === 0 ? [] : [KeyEntry.text('insert', text)]);
        const field = this.imeField(session);
        if (field === null) return false;
        return this.finishImeEdit(field, field.changeEditor(editor => editor.commitText(Screen.accepted(text, field), cursor, session)));
    }

    imeSetComposingRegion(start, end, session) {
        if (this.imeEntry(session) !== null) return false;
        const field = this.imeField(session);
        if (field === null) return false;
        return this.finishImeEdit(field, field.changeEditor(editor => editor.setComposingRegion(start, end, session)));
    }

    imeFinishComposingText(session) {
        const e = this.imeEntry(session);
        if (e !== null) {
            const text = this.composed?.session === session ? this.composed?.text ?? '' : '';
            return this.imeEnter(e, text.length === 0 ? [] : [KeyEntry.text('insert', text)]);
        }
        const field = this.imeField(session);
        if (field === null) return false;
        return this.finishImeEdit(field, field.changeEditor(editor => editor.finishComposingText(session)));
    }

    imeSetSelection(start, end, session) {
        const field = this.imeField(session);
        if (field === null) return false;
        return this.finishImeEdit(field, field.changeEditor(editor => editor.setSelection(start, end, session)));
    }

    imeReplaceText(start, end, text, cursor, session) {
        const e = this.imeEntry(session);
        if (e !== null) return this.imeEnter(e, text.length === 0 ? [] : [KeyEntry.text('insert', text)]);
        const field = this.imeField(session);
        if (field === null) return false;
        return this.finishImeEdit(field, field.changeEditor(editor => editor.replaceText(start, end, Screen.accepted(text, field), cursor, session)));
    }

    imeDeleteSurrounding(before, after, codePoints, session) {
        const entry = this.imeEntry(session);
        if (entry !== null) return this.imeEnter(entry, [...(before > 0 ? [KeyEntry.command('deleteBackward')] : []), ...(after > 0 ? [KeyEntry.command('deleteForward')] : [])]);
        const field = this.painter.field, e = field?.element ?? null;
        if (field == null || e === null || field.editor.sessionID !== session) return false;
        if (before === 1 && after === 0 && this.stepTokens(field, e, 'backspace')) return true;
        const result = codePoints
            ? field.changeEditor(editor => editor.deleteSurroundingTextInCodePoints(before, after, session))
            : field.changeEditor(editor => editor.deleteSurroundingText(before, after, true, session));
        return this.finishImeEdit(field, result);
    }

    imePerformAction(action, session) {
        const entry = this.imeEntry(session);
        if (entry !== null) return this.imeAct(action, entry);
        const field = this.painter.field, e = field?.element ?? null;
        if (field == null || e === null || field.editor.sessionID !== session) return false;
        const edit = field.edit.clone(), selection = edit.selection;
        const move = offset => {
            field.token = null;
            field.changeEdit(x => x.place(offset));
            return this.finishImeEdit(field, new LoomFieldEditResult(false, true));
        };
        const erase = (before, after) => this.finishImeEdit(field, selection.isEmpty
            ? field.changeEditor(editor => editor.deleteSurroundingText(before, after, false, session))
            : field.changeEditor(editor => editor.commitText('', 1, session)));
        switch (action) {
            case 2: case 3: case 4: case 6: case 100: {
                const committed = field.changeEditor(editor => editor.finishComposingText(session)).committed;
                const entered = committed && e.kind === NodeKind.codeField && field.edit.text !== field.synced;
                if (committed) this.save(field);
                const tap = e.style.onTap;
                if (e.kind === NodeKind.codeField || e.style.secretField.length !== 0) {
                    if (!entered) this.submit$_$_(e, field.edit.text);
                } else if (tap != null) {
                    if (!this.isBusy(e)) this.runtime.perform(tap, e, [Value.string(field.edit.text)], true);
                    this.takeBoundText(field);
                } else if (action === 100 && Field.takesLines(e)) {
                    return this.finishImeEdit(field, field.changeEditor(editor => editor.commitText('\n', 1, session)));
                }
                if (action === 6) this.focus$_$notify(null); else return this.finishImeEdit(field, new LoomFieldEditResult());
                break;
            }
            case 5: case 107: this.tab(false, true); break;
            case 7: case 108: this.tab(true, true); break;
            case 101:
                if (!(this.stepTokens(field, e, 'backspace') || this.removes(e, edit))) return erase(1, 0);
                this.takeBoundText(field);
                return this.finishImeEdit(field, new LoomFieldEditResult());
            case 102: return erase(0, 1);
            case 103: return this.stepTokens(field, e, 'left') || move(selection.isEmpty ? edit.before(edit.caret) : selection.lowerBound);
            case 104: return this.stepTokens(field, e, 'right') || move(selection.isEmpty ? edit.after(edit.caret) : selection.upperBound);
            case 105: return move(0);
            case 106: return move(edit.length);
            case 109: this.escape(field); break;
            default: return false;
        }
        return true;
    }

    imeDismissed(session) {
        const field = this.painter.field;
        if (field == null || field.editor.sessionID !== session) return;
        this.focus$_$notify(null);
    }

    reveal$_$always(field, always = true) {
        const e = field.element ?? null;
        if (e === null || e.kind === NodeKind.codeField) return;
        if (always && e.kind === NodeKind.tokenField) this._type.tokens$_(e).reveal(field.token, e);
        const layout = new FieldLayout(e, this._type, field, this.painter.texts);
        if (!(always || !eq(layout.sizes, field.revealed))) return;
        field.revealed = layout.sizes;
        if (Field.multiline(e)) {
            const caret = layout.caret(field.edit.caret), kept = Math.min(field.scroll, layout.overflow);
            const above = caret.minY - Field.margin, below = caret.maxY - layout.area.height + Field.margin;
            field.scroll = Math.max(0, Math.min(layout.overflow, kept + (above < 0 ? above : Math.max(0, below))));
            return;
        }
        const width = layout.area.width, x = layout.caret(field.edit.caret).minX - layout.left;
        field.shift = Math.max(0, Math.min(Math.max(0, layout.textWidth + 2 - width), x < field.shift ? x : Math.max(field.shift, x + 2 - width)));
    }

    publish() {
        const painter = this.painter;
        const entry = painter.timeEntry;
        if (entry != null) return H.loom_host_field(u32(entry.session), '', bool(true), u32(0), u32(0), u32(0xffffffff), u32(0xffffffff), f32(0), f32(0), f32(0), f32(0));
        const field = painter.field;
        if (field == null && (this.parent !== null || anyNested(this, c => c.editing))) return;
        const e = field?.element ?? null, edit = field?.edit ?? null;
        const secure = e !== null ? Field.secret(e) || KeyEntry.holds(e) : false;
        const marked = edit?.marked ?? null, none = 0xffffffff;
        const caret = (field != null ? this.caret(field.session, field.edit.selection) : null) ?? CGRect.zero;
        H.loom_host_field(u32(field?.session ?? 0), secure ? '' : edit?.text ?? '', bool(secure), u32(edit?.anchor ?? 0), u32(edit?.caret ?? 0),
            u32(marked !== null ? marked.lowerBound : none), u32(marked !== null ? marked.upperBound : none),
            f32(caret.minX), f32(caret.minY), f32(caret.width), f32(caret.height));
        if (field == null || edit === null) return;
        if (!Log.verbose) return;
        const line = `field ${field.session} ${secure ? 'secure' : debugDescription(edit.text)} selection ${edit.anchor}..${edit.caret} marked ${marked !== null ? `${marked.lowerBound}..${marked.upperBound}` : 'none'} undo ${edit.undoDepth} caret ${doubleText(caret.minX)} ${doubleText(caret.minY)} ${doubleText(caret.width)} ${doubleText(caret.height)}`;
        if (line !== this.traced) Log.warn(line);
        this.traced = line;
    }

    owner(session) {
        if (this.painter.field?.session === session || this.painter.timeEntry?.session === session) return this;
        for (const child of this.nested.values()) {
            const found = child.owner(session);
            if (found !== null) return found;
        }
        return null;
    }

    edit(sent, session, range, text, selected) {
        const kind = sent === Screen.repeatedText ? 0 : sent;
        const painter = this.painter;
        if (painter.hostMenu != null && [0, 1, 4].includes(kind) && (this.owner(session) ?? this).painter.field?.edit.marked == null) {
            if (kind === 0 && text.length !== 0) {
                painter.hostMenu.type(text);
                H.loom_host_redraw();
            }
            return;
        }
        const owner = this.owner(session);
        if (owner !== null && owner !== this) return owner.edit(kind, session, range, text, selected);
        if (kind === 0 && painter.timeEntry?.session === session) return this.type(text);
        const field = painter.field, e = field?.element ?? null;
        if (field == null || field.session !== session || e === null) return;
        if (!(!Field.secret(e) || kind === 0 || kind === 4)) return;
        this.tooltips.dismiss();
        if (kind === 0 && painter.menu != null) {
            painter.menu.type(text, this.clock.now);
            return H.loom_host_redraw();
        }
        painter.menu = null;
        if (kind === 4) {
            const taken = this.documentTakes$_$pastedInto(text, e);
            if (taken !== null && !(!taken && this.settleField() && painter.field === field)) return;
        }
        if (KeyEntry.holds(e)) {
            if (kind === 4 || (kind === 0 && text.length !== 0)) this.enter(e, KeyEntry.text(kind === 4 ? 'paste' : 'insert', text));
            return;
        }
        if (kind === 4 && e.kind === NodeKind.codeField) return this.pasteCode(text, field, e);
        this.takeBoundText(field);
        if (kind === 0 && e.kind === NodeKind.codeField && range === null && field.edit.marked == null && text.length !== 0) return this.typeCode(text, field, e);
        this.edited(field, edit => {
            switch (kind) {
                case 0: case 4:
                    if (text.length === 0 && range === null) {
                        edit.cancel();
                    } else if (!this.refuses(text, field)) {
                        edit.replace(range, kind === 4 ? edit.pasted(text) : text, kind === 0 ? LoomTextEdit.EditKind.typing : LoomTextEdit.EditKind.other);
                    }
                    break;
                case 1: edit.mark(range, text, selected); break;
                case 2: edit.unmark(); break;
                default: if (range !== null) edit.select(range);
            }
        });
    }

    caret(session, range) {
        const owner = this.owner(session);
        if (owner !== null && owner !== this) return owner.caret(session, range);
        const field = this.painter.field, e = field?.element ?? null;
        if (field == null || field.session !== session || e === null) return null;
        if (KeyEntry.holds(e)) return this.window(e).then(this.placement).bounds(new CGRect(CGPoint.zero, e.frame.size));
        const layout = new FieldLayout(e, this._type, field, this.painter.texts), area = layout.area;
        let rect = layout.caret(range.lowerBound);
        if (e.kind === NodeKind.codeField) return this.window(e).then(this.placement).bounds(rect);
        if (!range.isEmpty) {
            const first = layout.rects(range)[0];
            if (first !== undefined) rect = first;
        }
        const left = Math.min(Math.max(rect.minX, area.minX), area.maxX), top = Math.min(Math.max(rect.minY, area.minY), area.maxY);
        return this.window(e).then(this.placement).bounds(new CGRect(left, top, Math.max(0, Math.min(rect.maxX, area.maxX) - left), Math.max(0, Math.min(rect.maxY, area.maxY) - top)));
    }

    index(session, p) {
        const owner = this.owner(session);
        if (owner !== null && owner !== this) return owner.index(session, owner.placement.inverse?.apply$_(p) ?? p);
        const field = this.painter.field, e = field?.element ?? null;
        if (field == null || field.session !== session || e === null || KeyEntry.holds(e)) return null;
        return this.spot(e, field, p).offset;
    }

    paste(text) {
        const painter = this.painter;
        if (painter.hostMenu != null) return;
        if (painter.field == null) {
            for (const child of this.nested.values()) if (child.editing) return child.paste(text);
        }
        const e = painter.field?.element ?? null;
        if (e !== null) {
            const taken = this.documentTakes$_$pastedInto(text, e);
            if (taken !== null && !(!taken && this.settleField())) return;
        }
        this.type(text);
    }

    type(text) {
        const painter = this.painter;
        if (painter.hostMenu != null) return;
        this.hideTooltips();
        const entry = painter.timeEntry;
        if (entry != null && entry.element != null) {
            const e = entry.element;
            if (!this.isBusy(e)) {
                const time = entry.type(text);
                if (time != null) this.change$_$_$Element(e, time);
            }
            return;
        }
        if (painter.field == null) {
            for (const child of this.nested.values()) if (child.editing) return child.type(text);
        }
        const field = painter.field;
        if (field == null) return;
        this.takeBoundText(field);
        if (this.refuses(text, field)) return;
        const e = field.element ?? null;
        if (e !== null && KeyEntry.holds(e)) return this.enter(e, KeyEntry.text('paste', text));
        if (e !== null && e.kind === NodeKind.codeField) return this.pasteCode(text, field, e);
        this.edited(field, edit => edit.replace(null, edit.pasted(text)));
    }

    pasteCode(text, field, e) {
        if (e.style.disabled || this.isBusy(e)) return;
        const count = Field.limit(e);
        let code = '';
        for (const character of characters(text)) {
            const digit = wholeNumberValue(character);
            if (digit === null) continue;
            if (!(digit >= 0 && digit <= 9 && code.length < count)) return;
            code += String(digit);
        }
        if (code.length !== count) return;
        field.changeEdit(edit => edit.replace(new Range(0, edit.length), code));
        field.unsaved();
        this.keep(e, code, 'paste');
        this.submit$_$_(e, code);
        this.refresh(field);
        this.tellHost(field);
    }

    typeCode(text, field, e) {
        if (e.style.disabled || this.isBusy(e)) return;
        const digits = characters(text).map(wholeNumberValue).filter(digit => digit !== null && digit >= 0 && digit <= 9);
        if (digits.length === 0) return this.refuse(e, field);
        for (const digit of digits) {
            const filled = field.edit.selection, cell = Math.min(filled.lowerBound, Field.limit(e) - 1);
            field.changeEdit(edit => edit.replace(new Range(cell, Math.max(filled.upperBound, Math.min(cell + 1, edit.length))), String(digit)));
            field.unsaved();
            this.keep(e, field.edit.text, 'type');
            if (cell === Field.limit(e) - 1) this.submit$_$_(e, field.edit.text);
        }
        this.refresh(field);
        this.onFieldSync?.(field, false);
    }

    moveInCode(name, field, e) {
        const edit = field.edit.clone(), cell = Math.min(edit.caret, Field.limit(e) - 1);
        switch (name) {
            case 'left': this.edited(field, x => x.place(edit.before(cell))); break;
            case 'right': this.edited(field, x => x.place(edit.after(cell))); break;
            case 'backspace':
                if (!(edit.selection.isEmpty && cell < edit.length)) return false;
                this.edited(field, x => {
                    x.replace(new Range(cell, cell + 1), '');
                    if (cell < x.length) x.place(x.before(cell));
                });
                break;
            default: return false;
        }
        return true;
    }

    static beep = () => {};
    static copy = text => {
        H.loom_host_copy(text);
        return true;
    };

    static offerSelection = null;
    static pasteSelection = null;

    static copyVisible(text) {
        Log.note(`copied ${debugDescription(text)}`);
        return Screen.copy(text);
    }

    static editKeys = ['enter', 'backspace', 'delete', 'left', 'right', 'up', 'down', 'home', 'end', 'tab', 'escape', 'pageup', 'pagedown', 'a', 'c', 'x', 'z', 'space'];
    static keys = [...Screen.editKeys, ...'bdefghijklmnopqrstuwy0123456789'.split(''), 'menu'];
    static documented = new Map([['enter', 'return'], ['backspace', 'delete'], ['delete', 'forwardDelete'], ['left', 'left'], ['right', 'right'], ['up', 'up'], ['down', 'down'],
        ['home', 'home'], ['end', 'end'], ['escape', 'escape'], ['pageup', 'pageUp'], ['pagedown', 'pageDown'], ['space', 'space']]);

    get openMenu() { return this.painter.menu; }
    get closingMenu() { return this.painter.closingMenu; }
    get enclosing() { return this.parent; }
    get viewport() { return this.size; }
    get nestedScreens() { return [...this.nested.values()]; }
    get holdsKeyboard() {
        return this.painter.field?.element != null || this.painter.timeEntry?.element != null || this.focused !== null || anyNested(this, c => c.holdsKeyboard);
    }

    unfocus() {
        this.wantedFocus = null;
        this.focus$_$notify(null);
    }

    get editing() { return this.painter.field?.element != null || this.painter.timeEntry?.element != null || anyNested(this, c => c.editing); }

    show(values) {
        for (const [key, value] of values) this.updates.set(key, value);
        H.loom_host_redraw();
    }

    send(name, args = []) { return this.runtime.handle(name, args); }

    meta(key) { return this.openingMeta.get(key) ?? this.document.meta.get(key) ?? null; }

    localized(key) { return this.environment.localized(key); }

    get unmetNeeds() {
        return LoomScreenHeader.init$id$meta(this.title, this.document.meta).requires
            .filter(need => !new LoomScreenHeader(this.title, [need]).isSatisfied(true, this.state));
    }

    text$_$width(spans, width = Infinity) { return this._type.block$_(new Typesetter.Key(spans, [], width)); }

    ink(name) { return this._type.palette.ink$_$_(ColorRef.token(name), 'text'); }

    face(spec) { return this._type.palette.face(spec); }

    passEvent() { this.passed = true; }

    handles(name) { return this.document.handlers.some(h => h.name === name); }

    offers(name, args) {
        const outer = this.passed;
        try {
            this.passed = false;
            return this.runtime.handle(name, args) && !this.passed;
        } finally {
            this.passed = outer;
        }
    }

    documentID(e, handler) {
        return this.handles(handler) && (e.kind === NodeKind.textField || e.kind === NodeKind.searchField) ? LoomFocusTraversal.fieldId(e) : null;
    }

    offersKey(name, field, send = false, modifiers) {
        const id = field == null ? null : this.documentID(field, 'fieldKey');
        if (id != null && this.offers('fieldKey', [Value.string(name), Value.string(id), Value.bool(send), Screen.modifiers(modifiers)])) return true;
        return this.handles('key') && this.offers('key', [Value.string(name), Screen.modifiers(modifiers), Value.bool((modifiers & 32) !== 0)]);
    }

    documentTakes$_$typedInto$modifiers(name, e, modifiers) {
        const key = name === 'tab' ? name : Screen.documented.get(name);
        if (name === 'space' || key === undefined || this.documentID(e, 'fieldKey') == null) return null;
        return this.offersKey(key, e, name === 'enter' && ((modifiers & 5) === 0 || (modifiers & 16) !== 0), modifiers);
    }

    get keyboardChild() {
        if (!(this.painter.field == null && this.painter.timeEntry == null && this.focused === null)) return null;
        const key = this.keyScreen?.() ?? null;
        if (key !== null) return key;
        for (const child of this.nested.values()) if (child.holdsKeyboard) return child;
        return this.hoveredChild;
    }

    get keepsShortcuts() {
        return this.painter.menu != null || this.painter.hostMenu != null || this.painter.field?.edit.marked != null || anyNested(this, c => c.keepsShortcuts);
    }

    takesShortcut(name, modifiers) {
        const hostMenu = this.painter.hostMenu;
        if (hostMenu != null && characterCount(name) === 1) {
            if ((modifiers & 16) !== 0 && (modifiers & 5) === 0) hostMenu.press$_(LoomMenuKeyPress.init$command(name));
            H.loom_host_redraw();
            return true;
        }
        if (!((modifiers & 30) === 18 && LoomKeyNames.shortcut(0, name, LoomModifierFlags.control) != null && !this.keepsShortcuts)) return false;
        if (this.editing ? ['a', 'c', 'x', 'z'].includes(name) : name === 'c' && this.selectedText !== null) return false;
        const child = this.keyboardChild;
        if (child !== null && child.takesShortcut(name, modifiers)) return true;
        let names = [name];
        if ((modifiers & 1) === 0) {
            if (name === 'f') names = ['search', name];
            if ('rt0123456789'.includes(name)) names = ['cmd' + name.toUpperCase(), name];
        }
        if (!names.some(n => this.offersKey(n, this.painter.field?.element ?? null, false, modifiers))) return false;
        this.hideTooltips();
        H.loom_host_redraw();
        return true;
    }

    documentTakes$_$pastedInto(text, e) {
        const id = this.documentID(e, 'paste');
        return id == null ? null : this.offers('paste', [Value.string(id), Value.string(e.style.secretField.length === 0 ? text : '')]);
    }

    settleField() {
        const changed = this.runtime.hasPendingChanges;
        if (changed) {
            this.keepElements();
            this.session.layout(this.size);
        }
        const field = this.painter.field;
        if (field == null || field.element == null || !Field.opens(field.element) || !this.fieldIsVisible(field.element)) return false;
        if (changed && field.sync()) {
            this.refresh(field);
            this.tellHost(field);
        }
        return true;
    }

    wantFocus(id, selectAll) {
        this.leaving = null;
        if (this.runtime.hasPendingChanges || !this.focusField(id, selectAll)) this.wantedFocus = { id, selectAll };
        H.loom_host_redraw();
    }

    endEditing() {
        this.wantedFocus = null;
        this.leaving = this.painter.field;
        H.loom_host_redraw();
    }

    focusField(id, selectAll) {
        let found = null;
        this.forEachVisibleField(false, true, e => {
            if (found === null && !e.style.disabled && Screen.chain(e).some(x => x.style.id === id)) found = e;
        });
        if (found === null || !this.hasKeyboard()) return false;
        this.unrevealed = found;
        if (found.kind === NodeKind.timePicker) {
            if ((this.painter.timeEntry?.element ?? null) !== found) this.blurAll();
            this.focus$_$field(found, 0);
            return true;
        }
        if (selectAll && (this.painter.field?.element ?? null) === found) this.painter.field?.sync();
        return this.focus$_$selectAll(found, selectAll);
    }

    takes(name, modifiers) {
        const painter = this.painter;
        if (painter.hostMenu != null) {
            this.key(name, modifiers);
            return true;
        }
        if (name === 'escape' && (this.cancelReorder() || this.cancelToggle())) return true;
        if (name === 'escape' && painter.menu == null && this.closeSwipes()) return true;
        if (painter.menu != null) {
            this.key(name, modifiers);
            return true;
        }
        if (this.operate(name)) return true;
        const child = this.keyboardChild;
        if (child !== null && child.takes(name, modifiers)) return true;
        const documented = name === 'tab' && this.document.functions.includes('ui.pass') ? name : Screen.documented.get(name);
        if (documented === undefined) return false;
        this.hideTooltips();
        H.loom_host_redraw();
        this.passed = false;
        return this.runtime.handle('key', [Value.string(documented), Screen.modifiers(modifiers), Value.bool((modifiers & 32) !== 0)]) && !this.passed;
    }

    key(name, modifiers) {
        this.hideTooltips();
        const painter = this.painter, runtime = this.runtime;
        const hostMenu = painter.hostMenu;
        if (hostMenu != null) {
            if (name === 'space') hostMenu.type(' ');
            else hostMenu.press$_(LoomMenuKeyPress.init$key$modifiers$isRepeat(Screen.documented.get(name) ?? null, Screen.flags(modifiers), (modifiers & 32) !== 0));
            return H.loom_host_redraw();
        }
        if (name === 'escape' && (this.cancelReorder() || this.cancelToggle())) return;
        const extending = (modifiers & 1) !== 0, command = (modifiers & 16) !== 0, word = (modifiers & 4) !== 0 || ((modifiers & 2) !== 0 && (modifiers & 16) !== 0);
        H.loom_host_redraw();
        const menuAction = painter.menu?.press(Screen.documented.get(name) ?? null) ?? null;
        if (menuAction !== null) {
            switch (menuAction.$) {
                case 'activate': {
                    const chosen = painter.menu?.rows[menuAction._0].command ?? null;
                    if (chosen !== null) this.choose$_(chosen);
                    break;
                }
                case 'close': painter.menu = null; break;
            }
            return;
        }
        if (name === 'c' && !this.editing) {
            const text = this.selectedText;
            if (text !== null) return void Screen.copyVisible(text);
        }
        if (name === 'escape' && painter.field?.edit.marked == null && this.closeSwipes()) return;
        const entry = painter.timeEntry;
        if (entry != null) {
            if (name === 'escape') this.focus$_$notify(null);
            else if (name === 'tab' || (entry.element == null ? null : this.isBusy(entry.element)) !== true) entry.key(name, extending);
            return;
        }
        const child = this.keyboardChild;
        if (child !== null) return child.key(name, modifiers);
        const addsLine = e => name === 'enter' && (modifiers & 5) !== 0 && !command && (e == null ? null : Field.takesLines(e)) === true;
        {
            const field = painter.field, e = field?.element ?? null;
            if (!addsLine(e) && field != null && e !== null && field.edit.marked == null) {
                const key = FieldTexts.key(e);
                if (key !== null && this.pressed?.(key, name, field.edit.selection) === true) return;
            }
            if (field != null && e !== null && field.edit.marked == null) {
                const taken = this.documentTakes$_$typedInto$modifiers(name, e, modifiers);
                if (taken !== null && !(!taken && this.settleField())) return;
            }
        }
        if (name === 'tab') return this.tab(extending);
        if (this.operate(name)) return;
        const field = painter.field, e = field?.element ?? null;
        if (field == null || e === null) return this.page(name, extending);
        if (KeyEntry.holds(e)) return this.entryKey(name, e, modifiers);
        this.takeBoundText(field);
        const far = command && (modifiers & 8) !== 0;
        if (field.edit.marked != null && name !== 'z') {
            const cancels = ['backspace', 'escape'].includes(name);
            this.edited(field, edit => { if (cancels) edit.cancel(); else edit.unmark(); });
            if (cancels) return;
        }
        if (e.kind === NodeKind.codeField && this.moveInCode(name, field, e)) return;
        if (!word && !command && (!extending || name === 'backspace') && this.stepTokens(field, e, name)) return;
        const edit = field.edit.clone(), selection = edit.selection;
        const layout = new FieldLayout(e, this._type, field, painter.texts);
        const left = () => far ? layout.edge(edit.caret, false).offset : word ? field.word$from$forward(edit.caret, false) : edit.before(edit.caret);
        const right = () => far ? layout.edge(edit.caret, true).offset : word ? field.word$from$forward(edit.caret, true) : edit.after(edit.caret);
        const move = offset => this.edited(field, x => x.place(offset, extending));
        const moveTo = spot => {
            field.place(spot, extending);
            this.refresh(field);
            this.tellHost(field);
        };
        const step = lines => moveTo(layout.step(extending ? edit.caret : lines < 0 ? selection.lowerBound : selection.upperBound, lines));
        const steps = selection.isEmpty || extending || word || far;
        if ((name === 'left' || name === 'right') && !far && layout.isRightToLeft(edit.caret)) name = name === 'left' ? 'right' : 'left';
        switch (name) {
            case 'enter':
                if (addsLine(e)) {
                    this.edited(field, x => x.replace(null, '\n', LoomTextEdit.EditKind.typing));
                    break;
                }
                if (e.kind === NodeKind.codeField || e.style.secretField.length !== 0) return this.submit$_$_(e, edit.text);
                if (e.style.onTap != null) {
                    if (!this.isBusy(e)) runtime.perform(e.style.onTap, e, [Value.string(edit.text)], true);
                    return;
                }
                if (!Field.takesLines(e)) this.returned?.();
                else if (!command) this.edited(field, x => x.replace(null, '\n', LoomTextEdit.EditKind.typing));
                break;
            case 'backspace':
                if (this.removes(e, edit)) return;
                this.edited(field, x => x.replace(selection.isEmpty ? new Range(left(), edit.caret) : selection, '', LoomTextEdit.EditKind.deleting));
                break;
            case 'delete': this.edited(field, x => x.replace(selection.isEmpty ? new Range(edit.caret, right()) : selection, '', LoomTextEdit.EditKind.deleting)); break;
            case 'left': move(steps ? left() : selection.lowerBound); break;
            case 'right': move(steps ? right() : selection.upperBound); break;
            case 'home': case 'up': case 'end': case 'down': {
                const back = name === 'home' || name === 'up';
                if (command) return move(back ? 0 : edit.length);
                if (name === 'up' || name === 'down') return step(back ? -1 : 1);
                moveTo(layout.edge(extending ? edit.caret : back ? selection.lowerBound : selection.upperBound, !back));
                break;
            }
            case 'pageup': step(-layout.page); break;
            case 'pagedown': step(layout.page); break;
            case 'escape': this.escape(field); break;
            case 'a': this.edited(field, x => x.select(new Range(0, edit.length))); break;
            case 'c': case 'x':
                if (Field.secret(e) || selection.isEmpty || !Screen.copyVisible(edit.selected)) return;
                if (name === 'x') this.edited(field, x => x.replace(selection, ''));
                break;
            case 'z': this.edited(field, x => { if (extending) x.redo(); else x.revert(); }); break;
        }
    }

    tab(back, fieldsOnly = false) {
        this.session.realizeAllRows(Screen.tabKinds);
        const painter = this.painter;
        const current = painter.field?.element ?? painter.timeEntry?.element ?? this.focused;
        let stops = [];
        if (fieldsOnly) {
            this.forEachVisibleField(true, false, e => { if (!e.style.disabled || e === current) stops.push(e); });
        } else {
            stops = this.tabStops(current);
        }
        const next = LoomFocusTraversal.next(stops, current, !back);
        if (next == null) return;
        this.focusControl(next);
        const field = painter.field, e = field?.element ?? null;
        if (!fieldsOnly && field != null && e !== null && !KeyEntry.holds(e)) this.edited(field, x => x.select(new Range(0, x.length)));
    }

    focusControl(next) {
        if (next.kind === NodeKind.timePicker) {
            this.focus$_$field(next, 0);
        } else if (Field.takes(next)) {
            this.focus$_$notify(next);
        } else {
            this.focus$_$notify(null);
            this.focused = next;
            H.loom_host_redraw();
        }
        this.unrevealed = next;
    }

    get menuScreen() {
        if (this.painter.hostMenu != null || this.painter.menu != null) return this;
        for (const child of this.nested.values()) {
            const found = child.menuScreen;
            if (found !== null) return found;
        }
        return null;
    }

    get openPanel() {
        const screen = this.top.menuScreen;
        return screen === null ? null : screen.painter.hostMenu ?? screen.painter.menu?.panel ?? null;
    }

    accessNodes() {
        const painter = this.painter;
        const screen = this.menuScreen;
        if (screen !== null) {
            const menuNodes = screen.painter.hostMenu?.accessNodes(screen) ?? screen.painter.menu?.accessNodes(screen) ?? null;
            if (menuNodes != null) return menuNodes;
        }
        const nodes = new Access(this, this._type, painter.field, painter.timeEntry, painter.texts, this.environment.strings, e => this.window(e).then(this.placement),
            e => e.kind === NodeKind.media ? this.nested.get(Painter.source(e)) ?? null : null).nodes(this.runtime.root);
        const focused = this.focused;
        if (focused !== null) {
            const own = [];
            nodes.forEach((node, i) => { if (node.element === focused && node.link == null) own.push(i); });
            const index = own.find(i => nodes[i].on === true) ?? own[0];
            if (index !== undefined) nodes[index].focused = true;
        }
        return nodes;
    }

    release$except(screen) {
        if (screen !== this) this.focus$_$notify(null);
        for (const child of this.nested.values()) child.release$except(screen);
    }

    perform$_$_$value$text(node, action, value, text) {
        const A = Access.Action;
        if (node.panel !== this.openPanel) return;
        if (node.panel != null) {
            if (node.enabled || action === A.reveal) node.act?.(action, value);
            return H.loom_host_redraw();
        }
        const e = node.element, s = e.style, runtime = this.runtime;
        if (!LoomFocusTraversal.isVisible(e, runtime, false) || this.isBusy(e)) return;
        H.loom_host_redraw();
        if (action === A.reveal) {
            if (e.kind === NodeKind.tokenField) {
                const token = this.token$_(node);
                if (!(token !== null || node.part === 0)) return;
                this._type.tokens$_(e).reveal(token, e);
            }
            if (e.kind === NodeKind.segments && node.role === Access.Role.radioButton) {
                if (this.painter.scrollsTitles(e)) this.painter.strip(e).reveal(node.part);
                return this.reveal$_$_$pages(e, this.segmentFrames(e)[node.part] ?? null);
            }
            const links = node.role === Access.Role.link && node.part > 0 ? this._type.links(e).map(l => l.frame) : [], index = node.part - 1;
            return this.reveal$_$_$pages(e, index >= 0 && index < links.length ? links[index] : null);
        }
        if (node.link != null && action === A.press) {
            if (!node.enabled || s.disabled) return;
            return this.open$_$_(e, node.link);
        }
        if (!(!s.disabled || (action === A.press && s.onTap != null))) return;
        if (e.kind === NodeKind.timePicker) return this.adjust(e, node.part - 1, action, value);
        switch (action) {
            case A.press: {
                if (s.onAccessibilityPress != null) return runtime.perform(s.onAccessibilityPress, e, [], true);
                if (!Screen.interactive(e)) return;
                if (e.kind === NodeKind.tokenField && node.part > 0) {
                    const token = this.token$_(node);
                    if (token !== null) this.choose$_$of(token, e);
                    return;
                }
                const center = new CGPoint(node.frame.midX, node.frame.midY), middle = this.placement.inverse?.apply$_(center) ?? center;
                if (e.kind === NodeKind.segments) {
                    if (!(node.role === Access.Role.radioButton && node.part >= 0 && node.part < this.segmentFrames(e).length)) return;
                    this.menuPoint = middle;
                    return this.pick$_$_$Int(e, node.part);
                }
                this.activate$_$_$_$_$flipping$to(e, this.window(e).inverse?.apply$_(middle) ?? CGPoint.zero, middle, 0, e.kind === NodeKind.toggle ? e : null);
                break;
            }
            case A.menu: {
                const menu = s.onMenu;
                if (menu == null) return;
                const area = e.kind === NodeKind.segments ? this.segmentFrames(e)[node.part] ?? null : new CGRect(CGPoint.zero, e.frame.size);
                if (area === null) return;
                const local = new CGPoint(area.midX, area.midY);
                this.showMenu$_$_$_$_(e, menu, local, this.window(e).apply$_(local));
                break;
            }
            case A.increment: case A.decrement: {
                const up = action === A.increment;
                if (s.onAccessibilityAdjust != null) return runtime.perform(s.onAccessibilityAdjust, e, [Value.bool(up)], true);
                if (e.kind === NodeKind.stepSlider) return this.step(e, this.shownStep(e) + (up ? 1 : -1));
                this.step(e, this.currentValue(s) + (up ? 1 : -1) * (s.step != null && s.step > 0 ? s.step : (s.maxValue - s.minValue) / 20));
                break;
            }
            case A.focus: {
                if (Field.takes(e)) this.focus$_$notify(e);
                const field = this.painter.field;
                if (e.kind === NodeKind.tokenField && field != null && field.element === e) {
                    field.token = null;
                    this.reveal$_$always(field);
                }
                break;
            }
            case A.edit: {
                const shown = Number.isFinite(value) ? doubleText(value) : text;
                if (KeyEntry.holds(e)) return this.enter(e, KeyEntry.text('set', shown));
                if (!Field.takes(e)) {
                    if (Number.isFinite(value)) this.step(e, value);
                    return;
                }
                this.focus$_$notify(e);
                const field = this.painter.field;
                if (field != null) this.edited(field, x => { x.select(new Range(0, x.length)); x.replace(null, shown); });
                break;
            }
            case A.named: {
                const moves = this.rowMoves(e), names = Access.names(e), swipes = Access.swipes(e), charts = this.chartSteps(e);
                const all = [...moves.map(m => m.name), ...names.map(n => n.name), ...swipes.map(o => o.title), ...charts.map(c => c.name)];
                const position = Number.isInteger(value) ? value : null;
                if (position === null || !(position >= 0 && position < node.names.length) || !eq(all, node.names)) return;
                if (position < moves.length) return this.moveRow$of$by(e, moves[position].offset);
                const index = position - moves.length;
                if (index < names.length) {
                    const named = s.onAccessibilityAction;
                    if (named == null) return;
                    runtime.perform(named, e, [Value.int(names[index].index)], true);
                } else if (index - names.length < swipes.length) {
                    const row = Access.swipeRow(e), reveal = row?.style.onReveal ?? null;
                    if (reveal == null) return;
                    runtime.perform(reveal, row, [Value.string(swipes[index - names.length].id)], true);
                } else {
                    const step = charts[index - names.length - swipes.length].step;
                    if (step.$ === 'series') {
                        const shown = this.legendTarget(e).toggle(step._0);
                        if (shown != null) this.showSeries(shown, e);
                        return;
                    }
                    const range = ChartState.of(e).range(step);
                    if (range != null) this.choose$_$in$dragging(range, e);
                }
                break;
            }
            case A.reveal: break;
        }
    }

    adjust(e, index, action, value) {
        const fields = LoomTimeValue.init$_(e.style.markers).fields;
        if (!(index >= 0 && index < fields.length)) return;
        if (action === Access.Action.focus) return this.focus$_$field(e, index);
        const entry = [this.painter.timeEntry, this.adjusted].filter(x => x != null).find(x => x.element === e) ?? new TimeEntry(e, index, 0);
        this.adjusted = entry;
        const time = entry.adjust(index, action, value);
        if (time != null) this.change$_$_$Element(e, time);
    }

    step(e, value) {
        const s = e.style;
        if (e.kind === NodeKind.stepSlider) {
            this.chooseStep(value, e);
        } else if (e.kind === NodeKind.slider) {
            let next = Math.max(s.minValue, Math.min(s.maxValue, value));
            const step = s.step;
            if (step != null && step > 0) next = Math.min(s.maxValue, s.minValue + rounded((next - s.minValue) / step) * step);
            if (next !== this.currentValue(s)) this.change$_$_$Element(e, Value.double(next));
        }
    }

    reveal$_$_$pages(e, part = null, pages = true) {
        const step = (low, high, from, to) => low < from ? low - from : high > to ? Math.min(high - to, low - from) : 0;
        for (let scroll = e.parent; scroll != null; scroll = scroll.parent) {
            if (!(scroll.kind.isScroll && (pages || !scroll.isPager))) continue;
            this.land(scroll);
            const back = this.window(scroll).inverse;
            if (back == null) continue;
            const frame = this.window(e).then(back).bounds(part ?? new CGRect(CGPoint.zero, e.frame.size)), size = scroll.frame.size;
            const top = Math.max(0, scroll.contentInsetTop), bottom = size.height - Math.max(0, scroll.contentInsetBottom);
            const room = top < bottom ? { top, bottom } : { top: 0, bottom: size.height };
            if (scroll.kind === NodeKind.hscroll) {
                setScrollX(scroll, Math.max(0, Math.min(scroll.contentSize.width - size.width, scroll.scrollOffset.x + step(frame.minX, frame.maxX, 0, size.width))));
            } else {
                setScrollY(scroll, Math.max(0, Math.min(scroll.maxScrollOffset, scroll.scrollOffset.y + step(frame.minY, frame.maxY, room.top, room.bottom))));
                scroll.sticksToBottom = scroll.scrollOffset.y >= scroll.maxScrollOffset - 0.5;
            }
        }
    }

    scrollForKeys() {
        const scrolls = e => e.kind === NodeKind.scroll && e.maxScrollOffset > 0;
        const hit = this.hit$_$_$_(this.runtime.root, this.pointer ?? new CGPoint(this.size.width / 2, this.size.height / 2), (e, _) => scrolls(e));
        if (hit != null) return hit.element;
        const painter = this.painter;
        const first = e => {
            if (scrolls(e)) return e;
            if (e.isPager) {
                const pages = e.layoutChildren;
                return e.selectedPage >= 0 && e.selectedPage < pages.length ? first(pages[e.selectedPage]) : null;
            }
            for (const { element: child, look } of painter.shownChildren(e)) {
                if (look.hidden) continue;
                const found = first(child);
                if (found !== null) return found;
            }
            return null;
        };
        return painter.look(this.runtime.root).hidden ? null : first(this.runtime.root);
    }

    page(name, back) {
        const e = this.scrollForKeys();
        if (e === null) return;
        const page = e.pageDistance;
        const steps = new Map([['up', -40], ['down', 40], ['pageup', -page], ['pagedown', page], ['space', back ? -page : page], ['home', -Number.MAX_VALUE], ['end', Number.MAX_VALUE]]);
        const step = steps.get(name);
        if (step === undefined) return;
        this.scrollActions.cancel(e);
        setScrollY(e, Math.min(Math.max(0, e.scrollOffset.y + step), e.maxScrollOffset));
        e.sticksToBottom = e.scrollOffset.y >= e.maxScrollOffset - 0.5;
        this.painter.scrolled = { element: e, at: this.clock.now };
    }
}

export const Pinch = Object.freeze({ began: 0, changed: 1, ended: 2, cancelled: 3 });
Screen.Pinch = Pinch;

Screen.describedKey = (id, part) => `${id}:${part}`;
