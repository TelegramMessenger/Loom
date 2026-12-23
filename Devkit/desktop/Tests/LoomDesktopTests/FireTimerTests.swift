@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class FireTimerTests: XCTestCase {
    private let size = CGSize(width: 50, height: 50)
    private var wall = 1000.0
    private var events: [String] = []

    private func open(_ arguments: String, deadline: String = "1010", timeout: String = "20") throws -> (screen: Screen, timer: FireTimer) {
        let source = """
        state deadline = \(deadline)
        state paused = false
        on hold(value) { paused = value }
        on restart() { deadline = 1030 }
        VStack { FireTimer(deadline: deadline, timeout: \(timeout), paused: paused\(arguments)).onChange { emit("timer", newValue) } }
        """
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { [weak self] _, args in
            self?.events.append(contentsOf: args.map(\.text))
            return true
        }
        screen.painter.wall = { [unowned self] in wall }
        screen.frame(size, scale: 2, time: 0)
        return (screen, FireTimer.of(try XCTUnwrap(screen.runtime.root.firstTimer)))
    }

    private func frame(_ screen: Screen, at wall: Double) {
        self.wall = wall
        screen.frame(size, scale: 2, time: wall - 1000)
    }

    func testSendsHalfAndTimeoutOnce() throws {
        let (screen, timer) = try open("")
        XCTAssertEqual(timer.state.remaining(at: wall), 10)
        XCTAssertEqual(events, ["half"])
        frame(screen, at: 1005)
        XCTAssertEqual(events, ["half"])
        frame(screen, at: 1010)
        frame(screen, at: 1011)
        XCTAssertEqual(events, ["half", "timeout"])
        _ = screen.runtime.handle("restart", [])
        frame(screen, at: 1012)
        XCTAssertEqual(timer.state.remaining(at: wall), 18)
        XCTAssertEqual(events, ["half", "timeout"])
        frame(screen, at: 1020)
        XCTAssertEqual(events, ["half", "timeout", "half"])
    }

    func testVeryLongTimersAreDrawn() throws {
        let long = "1" + String(repeating: "0", count: 30)
        for (deadline, timeout) in [("1010", long), (long, long), (long, "20"), ("1010", "0.000000001")] {
            for arguments in ["", ", colors: [\"#000000\", \"#FFFFFF\"], sparksWhilePaused: true"] {
                let (screen, timer) = try open(arguments, deadline: deadline, timeout: timeout)
                frame(screen, at: 1001)
                XCTAssertTrue(timer.state.counting, "\(deadline) \(timeout)")
            }
        }
    }

    func testPauseHoldsTheRing() throws {
        let (screen, timer) = try open("")
        _ = screen.runtime.handle("hold", [.bool(true)])
        frame(screen, at: 1002)
        frame(screen, at: 1015)
        XCTAssertEqual(timer.state.remaining(at: wall), 8)
        XCTAssertEqual(events, ["half"])
        _ = screen.runtime.handle("hold", [.bool(false)])
        frame(screen, at: 1016)
        XCTAssertEqual(timer.state.remaining(at: 1018), 6)
    }

    func testColorsBlendOverThePeriod() throws {
        let (screen, timer) = try open(", colors: [\"#000000\", \"#FFFFFF\"]")
        XCTAssertEqual(timer.ink(at: 1000), Ink(0.5, 0.5, 0.5))
        XCTAssertEqual(timer.ink(at: 1010), Ink(1, 1, 1))
        frame(screen, at: 1001)
        XCTAssertEqual(try open("").timer.inks.count, 1)
    }

    func testSparksKeepComingWhilePausedOnlyWhenAsked() throws {
        let (screen, timer) = try open(", sparksWhilePaused: true")
        _ = screen.runtime.handle("hold", [.bool(true)])
        for step in 1...30 { frame(screen, at: 1000 + Double(step) / 60) }
        XCTAssertGreaterThan(try XCTUnwrap(timer.overlay).particles.count, 10)
        let plain = try open("")
        XCTAssertNil(plain.timer.overlay)
        frame(screen, at: 1040)
        _ = screen.runtime.handle("hold", [.bool(false)])
        frame(screen, at: 1041)
        frame(screen, at: 1060)
        XCTAssertNil(timer.overlay)
    }
}

private extension Element {
    var firstTimer: Element? { kind == .fireTimer ? self : children.lazy.compactMap(\.firstTimer).first }
}
