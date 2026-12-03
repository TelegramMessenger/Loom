#if os(iOS)
import AVFoundation
import XCTest
@testable import LoomAudio

final class AudioInterruptionTests: XCTestCase {
    private var engine: LoomAudioEngine!
    private var session: LoomAudioSession!

    override func setUpWithError() throws {
        engine = LoomAudioEngine(offline: false)
        session = LoomAudioSession(engine: engine)
        try XCTSkipUnless(session.attach() && engine.isRunning, "no audio output")
    }

    override func tearDown() {
        session = nil
        engine = nil
        super.tearDown()
    }

    private func interrupt(_ type: AVAudioSession.InterruptionType, options: AVAudioSession.InterruptionOptions = []) {
        var info: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: type.rawValue]
        if type == .ended { info[AVAudioSessionInterruptionOptionKey] = options.rawValue }
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), userInfo: info)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }

    func testAnInterruptionRestartsOnlyWhenItShouldResume() {
        let starts = engine.starts
        engine.engine.stop()
        interrupt(.began)
        XCTAssertFalse(engine.isRunning)
        interrupt(.ended)
        XCTAssertFalse(engine.isRunning)
        XCTAssertEqual(engine.starts, starts)
        interrupt(.ended, options: .shouldResume)
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(engine.starts, starts + 1)
    }

    private func plays(_ node: AVAudioNode) -> Bool {
        let heard = NSLock()
        var sounded = false
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            guard let samples = buffer.floatChannelData?[0] else { return }
            let loud = (0..<Int(buffer.frameLength)).contains { abs(samples[$0]) > 0.01 }
            heard.lock()
            if loud { sounded = true }
            heard.unlock()
        }
        defer { node.removeTap(onBus: 0) }
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            heard.lock()
            let done = sounded
            heard.unlock()
            if done { return true }
        }
        return false
    }

    func testTheNextSoundAfterAnInterruptionWithoutResumeRestartsLoopsAndMusic() throws {
        let tone = [Float](repeating: 0.1, count: 48000)
        XCTAssertTrue(session.play(.mono(name: "loop", samples: tone), key: "loop", loop: true))
        session.playMusic(.stereo(name: "music", left: tone, right: tone), fade: 0)
        let loop = try XCTUnwrap(session.voices.first { $0.active && $0.key == "loop" })
        let deck = session.decks[session.deck]
        XCTAssertTrue(plays(loop.player))
        XCTAssertTrue(plays(deck.player))
        engine.engine.stop()
        interrupt(.began)
        interrupt(.ended)
        XCTAssertFalse(engine.isRunning)
        XCTAssertTrue(session.play(.mono(name: "effect", samples: tone), key: "effect"))
        XCTAssertTrue(engine.isRunning)
        let effect = try XCTUnwrap(session.voices.first { $0.active && $0.key == "effect" })
        XCTAssertTrue(plays(effect.player))
        XCTAssertTrue(loop.active)
        XCTAssertTrue(plays(loop.player))
        XCTAssertTrue(deck.active)
        XCTAssertTrue(plays(deck.player))
        XCTAssertEqual(session.currentMusic, "music")
    }

    func testUnpausingAfterAnInterruptionWithoutResumeRestartsLoopsAndMusic() throws {
        let tone = [Float](repeating: 0.1, count: 48000)
        XCTAssertTrue(session.play(.mono(name: "loop", samples: tone), key: "loop", loop: true))
        session.playMusic(.stereo(name: "music", left: tone, right: tone), fade: 0)
        let loop = try XCTUnwrap(session.voices.first { $0.active && $0.key == "loop" })
        let deck = session.decks[session.deck]
        session.setUserPaused(true)
        engine.engine.stop()
        interrupt(.began)
        interrupt(.ended)
        XCTAssertFalse(engine.isRunning)
        session.setUserPaused(false)
        XCTAssertTrue(engine.isRunning)
        XCTAssertTrue(plays(loop.player))
        XCTAssertTrue(plays(deck.player))
        XCTAssertEqual(session.currentMusic, "music")
    }

    func testAnEngineThatNeverRanStaysStoppedAfterAnInterruption() {
        let idle = LoomAudioEngine(offline: false)
        let listener = LoomAudioSession(engine: idle)
        interrupt(.began)
        interrupt(.ended, options: .shouldResume)
        XCTAssertFalse(idle.isRunning)
        XCTAssertEqual(idle.starts, 0)
        listener.close()
    }

    func testAnIdlePausedEngineStaysPausedAfterAnInterruption() {
        engine.idleStopSeconds = 0
        engine.noteIdle()
        let deadline = Date().addingTimeInterval(2)
        while engine.isRunning, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(engine.isRunning)
        let starts = engine.starts
        interrupt(.began)
        interrupt(.ended, options: .shouldResume)
        XCTAssertFalse(engine.isRunning)
        XCTAssertEqual(engine.starts, starts)
    }
}
#endif
