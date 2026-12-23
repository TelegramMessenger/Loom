import XCTest
@testable import LoomUI

final class DrawerHostTests: XCTestCase {
    private final class Host: LoomDrawerHost {
        var state = LoomDrawerState()
        var geometry = DrawerGeometry(size: CGSize(width: 800, height: 500), maximumPanelWidth: 304, minimumGap: 36, rightToLeft: false)
        var scrimOpacity: CGFloat = 0.32
        var motionDuration = 0.25
        var log: [String] = []
        var played: [(transition: LoomDrawerTransition, completion: (() -> Void)?)] = []

        func open() { open { log.append(state.isClosing ? "attach closing" : "attach") } }
        func watchKeys(_ watches: Bool) { log.append("keys \(watches)") }
        func play(_ transition: LoomDrawerTransition, completion: (() -> Void)?) {
            log.append(transition.entering ? "enter" : "exit")
            played.append((transition, completion))
        }
        func leave() { log.append("leave") }
    }

    func testOpeningAndClosingRunInOrder() {
        let host = Host()
        host.open()
        host.close()
        host.close()
        XCTAssertEqual(host.log, ["attach", "keys true", "enter", "keys false", "exit"])
        host.played.last?.completion?()
        XCTAssertEqual(host.log.last, "leave")
        host.open()
        XCTAssertEqual(host.log.suffix(3), ["attach", "keys true", "enter"])
    }

    func testTheTransitionSlidesThePanelAndFadesTheScrim() {
        let host = Host()
        host.open()
        host.close()
        let enter = host.played[0].transition, exit = host.played[1].transition
        XCTAssertEqual([enter.slide.start, enter.slide.target], [-304, 0])
        XCTAssertEqual([exit.slide.start, exit.slide.target], [0, -304])
        XCTAssertEqual([enter.scrim.start, enter.scrim.target], [0, 0.32])
        XCTAssertEqual([exit.scrim.start, exit.scrim.target], [0.32, 0])
        XCTAssertEqual(enter.duration, 0.25)
    }

    func testWithoutMotionTheDrawerLeavesAtOnce() {
        let host = Host()
        host.motionDuration = 0
        host.open()
        host.close()
        XCTAssertEqual(host.log.suffix(2), ["exit", "leave"])
        XCTAssertNil(host.played.last?.completion)
    }

    func testAnInterruptedClosingDoesNotRemoveTheDrawer() {
        let host = Host()
        host.open()
        host.close()
        let interrupted = host.played.last?.completion
        host.open()
        interrupted?()
        XCTAssertFalse(host.log.contains("leave"))
        host.close()
        interrupted?()
        XCTAssertFalse(host.log.contains("leave"))
        host.played.last?.completion?()
        XCTAssertEqual(host.log.last, "leave")
    }

    func testKeysAndPresses() {
        let host = Host()
        host.open()
        XCTAssertTrue(host.passesKey(0, hasCommand: false, sameWindow: false))
        XCTAssertTrue(host.passesKey(12, hasCommand: true, sameWindow: true))
        XCTAssertFalse(host.passesKey(0, hasCommand: false, sameWindow: true))
        XCTAssertFalse(host.passesPointer(.down, at: CGPoint(x: 100, y: 100)))
        XCTAssertTrue(host.passesPointer(.dragged, at: CGPoint(x: 600, y: 100)))
        XCTAssertTrue(host.passesPointer(.up, at: CGPoint(x: 600, y: 100)))
        XCTAssertFalse(host.state.isClosing)
        XCTAssertFalse(host.passesPointer(.down, at: CGPoint(x: 600, y: 100)))
        XCTAssertTrue(host.state.isClosing)
        XCTAssertTrue(host.passesKey(0, hasCommand: false, sameWindow: true))
        host.open()
        XCTAssertFalse(host.passesKey(53, hasCommand: false, sameWindow: true))
        XCTAssertTrue(host.state.isClosing)
    }

    func testRemovingAtOnceAndReplacingTheContent() {
        let host = Host()
        host.open()
        XCTAssertEqual(host.state.panel, "panel:0")
        host.state.replaceContent()
        XCTAssertEqual(host.state.panel, "panel:1")
        host.discard()
        XCTAssertEqual(host.log.suffix(2), ["keys false", "leave"])
        XCTAssertTrue(host.state.isClosing)
        host.close()
        XCTAssertEqual(host.log.last, "leave")
    }
}
