import AppKit
import XCTest
@testable import Loom3D
import LoomCompiler
import LoomCore

final class WetSheenTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    func testWetSheenNeverWashesAFaceToWhite() throws {
        func scene(_ lightZ: Int, _ color: String) -> String {
            """
            Scene3D(camera: .perspective(fov: 30, position: [0, 4, -4], target: [0, 0, 0]), background: "#000000", shadows: false, wetness: 1) {
                Light(.ambient, intensity: 0.35)
                Light(.directional, color: "#ffffff", intensity: 1.6, direction: [0, -1, \(lightZ)])
                Mesh(.plane).size([6, 1, 6]).material(.glyphs("\(color)", alphabet: "#", scale: 2, fill: 0.4))
            }.frame(width: 200, height: 150)
            """
        }
        for color in ["#8a8a8a", "#c8c8c8", "#404040"] {
            guard let away = try Ascii3DTests.render(scene(1, color), size: CGSize(width: 200, height: 150)),
                  let mirror = try Ascii3DTests.render(scene(-1, color), size: CGSize(width: 200, height: 150)) else { throw XCTSkip("Metal unavailable") }
            var brighter = 0, worst = 0.0, white = 0
            for i in 0..<(away.width * away.height) {
                let d = Double(Int(away.pixels[i * 4]) + Int(away.pixels[i * 4 + 1]) + Int(away.pixels[i * 4 + 2]))
                let w = Double(Int(mirror.pixels[i * 4]) + Int(mirror.pixels[i * 4 + 1]) + Int(mirror.pixels[i * 4 + 2]))
                guard d > 30 else { continue }
                if w > d * 1.05 { brighter += 1 }
                worst = max(worst, w / d)
                if mirror.pixels[i * 4] > 250 && mirror.pixels[i * 4 + 1] > 250 && mirror.pixels[i * 4 + 2] > 250 && away.pixels[i * 4] < 230 { white += 1 }
            }
            XCTAssertGreaterThan(brighter, 200, "\(color): a wet face facing the sun's reflection still catches it")
            XCTAssertLessThan(worst, 1.36, "\(color): the sheen stays within about 30% of the lit colour")
            XCTAssertEqual(white, 0, "\(color): no pixel turns white only because of the sheen")
        }
    }
}
