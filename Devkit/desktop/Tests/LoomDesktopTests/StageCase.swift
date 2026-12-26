@testable import LoomDesktop
@testable import LoomRenderer
import LoomCore
import LoomCoreAnimation
import LoomNavigation
import LoomUI
import XCTest

class TextCase: XCTestCase {
    override func setUpWithError() throws { prepareDesktopText() }
}

class StageCase: XCTestCase {
    var window: LoomViewWindow!
    var stage: DesktopStage!

    override func setUpWithError() throws {
        try super.setUpWithError()
        DesktopStage.install()
        HeldClock.catchUp()
    }

    override func tearDown() {
        Desktop.endDocuments()
        LoomView.makeSurface = nil
        HeldClock.letGo()
        LoomHostMotion.onNeedsFrame = nil
        (window, stage) = (nil, nil)
    }

    func open(_ size: CGSize, _ views: LoomHostView...) throws {
        window = LoomViewWindow(size: size)
        views.forEach(window.root.addSubview)
        stage = try DesktopStage(window, title: "Loom")
        stage.show()
    }

    func drawFrames(_ draws: Bool = true) {
        let drew = Desktop.drawsFrames
        addTeardownBlock { Desktop.drawsFrames = drew }
        Desktop.drawsFrames = draws
    }

    func settle() { settle(4) }

    func settle(_ frames: Int) {
        for _ in 0 ..< frames {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            Desktop.ahead += 0.5
            let size = stage.window.root.frame.size
            frame(Float(size.width), Float(size.height), 1, LoomHostClock.now)
        }
    }
}

class TextStageCase: StageCase {
    override func setUpWithError() throws {
        prepareDesktopText()
        try super.setUpWithError()
    }
}
