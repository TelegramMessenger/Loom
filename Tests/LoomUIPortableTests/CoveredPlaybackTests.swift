#if LOOM_PORTABLE
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class CoveredPlaybackTests: HeldMotionTestCase {
    private final class Player: LoomLayerProvider, LoomHostedPlaybackLayer {
        let nativeContent: LoomHostLayer = SimpleLayer()
        let playsMedia = true, playsInBackgroundWindow: Bool, playbackVisibleAncestorID: String?
        var onPlaybackEvent: ((Value) -> Void)?
        var isPlaying = false

        init(background: Bool = false, ancestor: String? = nil) { (playsInBackgroundWindow, playbackVisibleAncestorID) = (background, ancestor) }
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
        func setPlayable(_ playable: Bool) { isPlaying = playable }
    }

    private let window = LoomViewWindow(size: CGSize(width: 400, height: 300))

    override func tearDown() {
        for modal in LoomDocumentModal.presented { modal.dismiss(.noneDelayed(duration: 0)) }
        super.tearDown()
    }

    private func players(in parent: LoomHostView) throws -> [String: Player] {
        let players = ["clip": Player(), "row": Player(ancestor: "tile"), "call": Player(background: true)]
        let view = LoomView(document: try LoomCompiler.compile("HStack { for name in [\"clip\", \"row\", \"call\"] { Media(name).frame(width: 20, height: 20) } }.id(\"tile\")"),
                            frame: parent.bounds, layers: { players[$0.style.image] }, trust: .app)
        parent.addSubview(view)
        view.updateNow()
        return players
    }

    private func modal(_ fill: String, animated: Bool = false) throws -> (modal: LoomDocumentModal, content: TestModalContent) {
        let chrome = """
        state requested = nil
        state bw = 0
        state bh = 0
        state moves = nil
        state shown = true
        on present(steps, layer) { moves = ["n": 1, "done": "chrome", "chrome": ["duration": 0.2, "opacity": [0, 1]]] }
        on dismiss(kind, layer) { moves = ["n": 2, "done": "chrome", "chrome": ["duration": 0.2, "opacity": [1, 0]]] }
        ZStack {
            if requested != nil { Rect()\(fill).opacity(shown ? 1 : 0).fillWidth().fillHeight() }
            Media("modal:content").frame(width: requested[0], height: requested[1]).id("modal.content")
            Rect().frame(width: 1, height: 1).keyframes(opacity: moves == nil ? [] : moves.chrome.opacity, duration: 0.2, restart: moves == nil ? 0 : moves.n).id("modal.motion.chrome")
        }.frame(width: bw, height: bh)
        """
        let content = TestModalContent(try LoomCompiler.compile(chrome))
        let modal = LoomDocumentModal(content: content, window: window, animated: animated)
        modal.show()
        return (modal, content)
    }

    private func playing(_ players: [String: Player]) -> Set<String> { Set(players.filter(\.value.isPlaying).keys) }

    func testAClipRestsUnderAWindowThatHidesItAndGoesOnWhenThatOneBeginsToClose() throws {
        let under = try players(in: window.root), all: Set = ["clip", "row", "call"]
        XCTAssertEqual(playing(under), all)
        for open in [".background(\"#10101080\")", ".background(\"#101010\").cornerRadius(20)", ""] {
            let (modal, _) = try modal(open)
            XCTAssertEqual(playing(under), all, open)
            modal.dismiss(.noneDelayed(duration: 0))
        }
        let (cover, content) = try modal(".backdrop(material: \"ultraDark\")", animated: true)
        XCTAssertEqual(playing(under), all, "what is under it still shows while it comes in")
        pass(1)
        XCTAssertEqual(playing(under), ["call"])
        let inside = try players(in: content.page), above = try players(in: { $0.frame = window.root.bounds; window.root.addSubview($0); return $0 }(LoomHostView(frame: .zero)))
        XCTAssertEqual([playing(inside), playing(above)], [all, all])
        cover.apply(["shown": .bool(false)])
        XCTAssertEqual(playing(under), all)
        cover.apply(["shown": .bool(true)])
        XCTAssertEqual(playing(under), ["call"])
        cover.dismiss()
        XCTAssertEqual(playing(under), all)
        XCTAssertTrue(content.page.window != nil, "the window is still on its way out")
    }
}
#endif
