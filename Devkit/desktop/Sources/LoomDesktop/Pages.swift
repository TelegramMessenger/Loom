import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
@_spi(LoomDesktop) import LoomNavigation

final class Page {
    private enum Motion {
        case rest, opens
        case starts(LoomPageTurn)
        case turns(LoomPageTurn, since: Double)
        case held(LoomPageTurn.Frame)
    }

    private static let chrome = Result { try LoomCompiler.compile(source) }
    private static let source = #"""
    meta background = "clear"
    state focuses = true
    state page = nil

    ZStack(alignment: .topLeading) {
        if page.moves {
            Media("below").fillWidth().fillHeight().accessibility(role: page.leaves ? "" : "none").id("below")
        }
        ZStack(alignment: .topLeading) {
            Rect().fill(page.surface).fillWidth().fillHeight().pressOpacity(1).accessibility(role: "none").onTap {}.id("backdrop")
            Media("content").fillWidth().frame(height: page.room).margin(top: page.top).takesFocus(focuses)
            if page.edge { Rect().gradient(colors: [page.surface, page.fade], stops: [0.82, 1], angle: 90).fillWidth().frame(height: page.height).pressOpacity(1).accessibility(role: "none").onTap {} }
            ZStack(alignment: .center) {
                Text(page.bar.title).font(size: 14, weight: .medium).color(.text).lineLimit(1).textAlign(.center).id("navigation.title")
            }.padding(leading: page.leading, trailing: page.trailing).fillWidth().frame(height: page.height)
            HStack(spacing: page.gap, alignment: .center) {
                if page.bar.back != nil {
                    ZStack(alignment: .center) {
                        Path(env.rtl ? "M0 0L8 8L0 16" : "M8 0L0 8L8 16").frame(width: 8, height: 16).border(.text, width: 1.6).lineCap("round")
                    }.frame(width: page.button, height: page.button).glass(radius: page.button / 2, interactive: true)
                        .onTap { emit("back") }.accessibility(page.bar.back.label, role: "button").id("navigation.back")
                }
                Spacer()
                for a in page.bar.actions key a.id {
                    ZStack(alignment: .center) {
                        if a.image != "" { Image(a.image) }
                        else { Text(a.title).font(size: 14, weight: a.weight).color(.text).lineLimit(1).opacity(a.loading ? 0 : 1).padding(h: page.padding) }
                        if a.loading { InfiniteProgress(nil, lineWidth: 2).color(.text).frame(width: 18, height: 18) }
                    }.frame(minWidth: page.button, height: page.button).glass(radius: page.button / 2, interactive: true).opacity(a.enabled ? 1 : 0.5).disabled(!a.enabled)
                        .onPress { if pressed && a.menu { emit("action", a.id) } }.onTap { if !a.menu { emit("action", a.id) } }.onAccessibilityPress { emit("action", a.id) }
                        .accessibility(a.label, role: "button").id("navigation.action." + a.id)
                }
            }.padding(h: page.margin).fillWidth().frame(height: page.height)
        }.fillWidth().fillHeight().offset(x: page.away).id("page")
    }.fillWidth().fillHeight()
    """#

    let content: Screen
    let window: Screen
    let goesBack: Bool
    private var bar = PageBar()
    private var motion = Motion.rest
    private var leaves = false
    private var away: CGFloat = 0
    private var look: [String: Value] = [:]

    init?(_ content: Screen, over below: Screen?) throws {
        guard below != nil || PageBar.isDeclared(by: content) else { return nil }
        (self.content, goesBack) = (content, below != nil)
        content.paintsBackground = false
        window = try Screen(document: Self.chrome.get(), title: content.title, size: below?.viewport ?? content.initialSize,
                            state: ["focuses": .bool(content.meta("acceptsFocus")?.isTruthy ?? true)], rightToLeft: content.rightToLeft, images: content.images)
        window.takeTheme(of: content)
        window.embedded = { [weak self] in $0 == "content" ? content : self.flatMap(Desktop.screen(under:)) }
        window.keyScreen = { [weak self, weak content] in self.flatMap { $0.leaves ? Desktop.screen(under: $0) : nil } ?? content }
        window.emitted = { [weak self] name, args in
            guard let self else { return false }
            if name == "back" { return Desktop.goBack() }
            args.first?.asString.map(self.perform)
            return true
        }
    }

    var isMoving: Bool { if case .rest = motion { false } else { true } }
    private var isUnseen: Bool { if case .opens = motion { true } else { false } }
    private var moves: Bool { !PressFades.areInstant && !content.reducesMotion }

    var popoverOpener: Screen {
        let id = window.hit(window.menuPoint, Screen.interactive)?.element.style.id
        return id?.hasPrefix("navigation.") == true ? window : content
    }

    private func perform(_ id: String) {
        guard let action = bar.actions.first(where: { $0.button.id == id }), action.runs, let button = window.elementFrame("navigation.action." + id) else { return }
        content.openMenus(under: button) { content.send(action.event, action.arguments) }
    }

    func takesReturn() -> Bool {
        guard let done = bar.done(of: content) else { return false }
        if done.runs { content.send(done.event) }
        return true
    }

    func open() { if goesBack { motion = .opens } }

    func rest() {
        motion = .rest
        window.painter.poses = [:]
        window.nested["below"] = nil
    }

    func restIfUnseen() { if isUnseen { rest() } }

    func drag(by distance: CGFloat) -> CGFloat {
        let swipe = LoomPageTurn.swipe(by: distance, width: window.viewport.width)
        motion = .held(swipe.frame)
        loom_host_redraw()
        return swipe.travelled
    }

    func returnToRest() {
        guard case let .held(frame) = motion else { return }
        motion = moves ? .starts(LoomPageTurn(returningFrom: frame, width: window.viewport.width, duration: PageBar.motion)) : .rest
        loom_host_redraw()
    }

    func leave(at time: Double) -> Bool {
        guard goesBack, !isUnseen, moves else { return false }
        let turn = LoomPageTurn(isPush: false, width: window.viewport.width, duration: PageBar.motion, shown: isMoving ? frame(at: time) : nil)
        (leaves, away, motion) = (true, turn.frame(at: turn.duration).upperX, .starts(turn))
        return true
    }

    private func frame(at time: Double) -> LoomPageTurn.Frame? {
        switch motion {
        case .rest, .opens: return nil
        case let .held(frame): return frame
        case let .starts(turn): return turn.frame(at: 0)
        case let .turns(turn, start): return turn.frame(at: time - start)
        }
    }

    func rests(in size: CGSize, scale: Double, time: Double) -> Bool {
        let list = content.fitList(in: size, inset: PageBar.inset, scale: scale, time: time).list, top = list == nil ? PageBar.height : 0
        bar.update(from: content)
        if !isUnseen, size.width != window.viewport.width { rest() }
        switch motion {
        case .opens: motion = moves ? .turns(LoomPageTurn(isPush: true, width: size.width, duration: PageBar.motion), since: time) : .rest
        case let .starts(turn): motion = .turns(turn, since: time)
        case let .turns(turn, start) where time - start >= turn.duration:
            motion = .rest
            Desktop.screen(under: self)?.nested["below"] = nil
        default: break
        }
        let shown = frame(at: time), forward: CGFloat = window.rightToLeft ? -1 : 1
        window.painter.poses = shown.map { shown in
            ["below": CardMotion.Pose(x: Double(shown.lowerX * forward)), "backdrop": CardMotion.Pose(opacity: shown.backdrop),
             "page": CardMotion.Pose(x: Double((shown.upperX - away) * forward), opacity: shown.opacity)]
        } ?? [:]
        var look = bar.content(of: content, back: goesBack, in: size.width) { [type = window.type] title, weight in
            type.block(Typesetter.Key(spans: [Span(text: title, face: type.palette.face(FontSpec(size: 14, weight: weight)), ink: Ink(0, 0, 0))], width: .infinity, limit: 1)).size.width.rounded(.up)
        }
        let values: [String: Value] = [
            "moves": .bool(shown != nil), "leaves": .bool(leaves), "away": .double(Double(away)), "surface": Card.hex(content.background), "fade": Card.hex(content.background.opaque(0)),
            "top": .double(Double(top)), "room": .double(Double(max(0, size.height - top))), "edge": .bool(list.map { $0.scrollOffset.y > 0 } == true),
            "height": .double(Double(PageBar.height)), "button": .double(Double(PageBar.button)), "gap": .double(Double(PageBar.gap)), "margin": .double(Double(PageBar.margin)),
            "padding": .double(Double(PageBar.padding)),
        ]
        look.merge(values) { $1 }
        if look != self.look {
            self.look = look
            window.show(["page": .record(look)])
        }
        return !isMoving
    }
}

extension Desktop {
    private(set) static var leaving: Page? {
        get { window.leaving }
        set { window.leaving = newValue }
    }

    static var document: Screen? { layers.last?.page?.content ?? screen }

    static func page(of document: Screen) -> Page? { layers.last { $0.document === document }?.page }

    static var isTurning: Bool { leaving != nil || layers.last?.page?.isMoving == true }

    static func screen(under page: Page) -> Screen? {
        guard page !== leaving else { return layers.last?.screen }
        return layers.firstIndex { $0.page === page }.flatMap { $0 > 0 ? layers[$0 - 1].screen : nil }
    }

    static func settleCoveredPages() {
        let pages = layers.reversed().lazy.compactMap(\.page)
        pages.first?.restIfUnseen()
        for page in pages.dropFirst().prefix(while: \.isMoving) { page.rest() }
    }

    static func goBack() -> Bool { isTurning || close() }

    static func turnBack(from page: Page) -> Bool {
        dropSwipe()
        guard page.leave(at: page.window.clock.advanced) else { return false }
        leaving = page
        screen = page.window
        return true
    }

    static func finishTurn() {
        guard leaving != nil else { return }
        leaving = nil
        layers.last?.screen.parent = nil
        screen = layers.last?.screen
        loom_host_redraw()
    }
}
