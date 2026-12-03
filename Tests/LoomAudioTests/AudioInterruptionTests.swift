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
