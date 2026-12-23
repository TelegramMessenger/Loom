#if os(Linux) || os(Windows)
@testable import LoomDesktop
import Loom3D
import XCTest

final class SceneMediaTests: XCTestCase {
    private let camera = "camera: .ortho(size: 2, position: [0, 0, 10], target: [0, 0, 0]), background: \"#336699\""
    private var folder = URL(fileURLWithPath: "")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGNgYGD4//8/AAYBAv4CsjmuAAAAAElFTkSuQmCC")).write(to: folder.appendingPathComponent("two.png"))
        try DemoGLTF3D.glb().write(to: folder.appendingPathComponent("robot.glb"))
        try Data("glTF".utf8).write(to: folder.appendingPathComponent("broken.glb"))
        try Data(#"{"two": "two.png", "robot.glb": "robot.glb", "broken.glb": "broken.glb", "two.glb": "two.png", "lost.glb": "lost.glb"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func options(_ view: String, _ steps: [String] = []) throws -> Options {
        try Data(view.utf8).write(to: folder.appendingPathComponent("page.loom"))
        return try Options([folder.appendingPathComponent("page.loom").path, "--media", folder.appendingPathComponent("media.json").path, "--size", "64x32", "--scale", "1"] + steps)
    }

    private func shot(_ view: String) throws -> Data {
        let picture = folder.appendingPathComponent("out.png"), options = try options(view, ["--shot", picture.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: picture)
    }

    private func scene(_ nodes: String, _ arguments: String = "") -> String { "Scene3D(\(camera)\(arguments)) { \(nodes) }.frame(width: 64, height: 32)" }

    func testAPictureOfTheMediaLiesOnAGlossySurface() throws {
        let surface = "Light(.ambient, intensity: 1); Mesh(.plane).size([4, 1, 2]).rotation([90, 0, 0]).material(.gloss(\"#ffffff\", texture: [\"asset\": \"two\", \"filter\": \"nearest\"]))"
        XCTAssertEqual(try shot(scene(surface, ", linear: true")),
                       try shot("HStack(spacing: 0) { Rect().fill(\"#000000\").frame(width: 32, height: 32); Rect().fill(\"#ffffff\").frame(width: 32, height: 32) }.frame(width: 64, height: 32)"))
    }

    func testAModelFileOfTheMediaIsDrawn() throws {
        let empty = try shot(scene("Mesh(.box).visible(false)"))
        XCTAssertNotEqual(try shot(scene("Model(\"robot.glb\").position([0, -1, 0])")), empty)
        for name in ["broken.glb", "two.glb", "lost.glb", "unknown.glb"] { XCTAssertEqual(try shot(scene("Model(\"\(name)\")")), empty, name) }
    }

    func testAModelFileAppearsInTheWindowWhenItIsRead() throws {
        let screen = try Screen(options(scene("Model(\"robot.glb\").position([0, -1, 0])"))), size = CGSize(width: 64, height: 32)
        screen.clock.uptime = { 0 }
        func isDrawn() throws -> Bool {
            screen.frame(size, scale: 1, time: 0)
            let pixels = try XCTUnwrap(screen.scenes?.picture(0)).pixels
            return pixels != (0..<64 * 32).flatMap { _ in [0x33, 0x66, 0x99, 255] as [UInt8] }
        }
        let deadline = Date().addingTimeInterval(20)
        while try !isDrawn(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(try isDrawn())
        XCTAssertEqual(screen.scenes?.isRunning, false)
    }
}
#endif
