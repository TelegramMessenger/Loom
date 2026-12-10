import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

private func makeLayer(_ name: Character, frame: CGRect? = nil) -> LoomCoreLayer {
    let layer = LoomCoreLayer()
    layer.name = String(name)
    if let frame { layer.frame = frame }
    return layer
}

private func assign(_ g: LoomLayerGeometry, to layer: LoomCoreLayer) {
    layer.bounds = g.bounds
    layer.position = g.position
    layer.zPosition = g.zPosition
    layer.anchorPoint = g.anchorPoint
    layer.anchorPointZ = g.anchorPointZ
    layer.transform = g.transform
    layer.sublayerTransform = g.sublayerTransform
    layer.isGeometryFlipped = g.isGeometryFlipped
}

private extension LoomCoreLayer {
    var tag: Character { name?.first ?? "?" }
}

final class LayerGeometryTests: XCTestCase {
    private func assertClose(_ a: CGRect, _ b: CGRect, accuracy: CGFloat = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.origin.x, b.origin.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.origin.y, b.origin.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.size.width, b.size.width, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.size.height, b.size.height, accuracy: accuracy, file: file, line: line)
    }

    private func assertClose(_ a: CGPoint, _ b: CGPoint, accuracy: CGFloat = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
    }

    func testFrameSetterUndoesTheAffinePartOnly() {
        let target = CGRect(x: 10, y: 20, width: 100, height: 60)
        func set(_ transform: LoomTransform3D, _ frame: CGRect = target) -> LoomLayerGeometry {
            var geometry = LoomLayerGeometry(bounds: CGRect(x: 3, y: 4, width: 40, height: 30), position: CGPoint(x: 7, y: 9), transform: transform)
            geometry.frame = frame
            XCTAssertEqual(geometry.bounds.origin, CGPoint(x: 3, y: 4))
            return geometry
        }
        let rotated = set(LoomTransform3D(rotationAngle: 0.3, x: 0, y: 0, z: 1))
        XCTAssertEqual(rotated.bounds.size.width, 113.264861312241, accuracy: 1e-9)
        XCTAssertEqual(rotated.bounds.size.height, 27.768168681402415, accuracy: 1e-9)
        XCTAssertEqual(rotated.position, CGPoint(x: 60, y: 50))
        assertClose(rotated.frame, CGRect(x: 1.7939450526650143, y: 20, width: 116.41210989466997, height: 60))
        let sheared = set(LoomTransform3D(affine: CGAffineTransform(a: 1, b: 0.2, c: 0.5, d: 1, tx: 4, ty: 8)))
        XCTAssertEqual(sheared.bounds.size.width, 77.77777777777779, accuracy: 1e-9)
        XCTAssertEqual(sheared.bounds.size.height, 44.44444444444444, accuracy: 1e-9)
        XCTAssertEqual(sheared.position, CGPoint(x: 56, y: 42))
        let flat = set(LoomTransform3D(scaleX: 0, y: 1, z: 1))
        XCTAssertEqual(flat.bounds.size, CGSize(width: 0, height: 60))
        assertClose(flat.frame, CGRect(x: 60, y: 20, width: 0, height: 60))
        var low = LoomLayerGeometry(anchorPoint: CGPoint(x: 0.32085011669190927, y: 1.0718160024416852))
        low.frame = CGRect(x: 17.998263669064684, y: -26.933013449301413, width: 5.903511689200972, height: -7.373267127141062)
        XCTAssertEqual(low.position.x, 19.892406083436867, accuracy: 1e-12)
        XCTAssertEqual(low.position.y, -26.403494879295454, accuracy: 1e-12)
        XCTAssertEqual(low.bounds.size.height, 7.373267127141062, accuracy: 1e-12)
        let negative = set(.identity, CGRect(x: 10, y: 20, width: -100, height: 60))
        XCTAssertEqual(negative.bounds.size, CGSize(width: 100, height: 60))
        XCTAssertEqual(negative.position, CGPoint(x: -40, y: 50))
        assertClose(negative.frame, CGRect(x: -90, y: 20, width: 100, height: 60))
        let tilted = set(LoomTransform3D(rotationAngle: 0.5, x: 0, y: 1, z: 0))
        XCTAssertEqual(tilted.bounds.size, CGSize(width: 100, height: 60))
        XCTAssertEqual(tilted.position, CGPoint(x: 60, y: 50))
        assertClose(tilted.frame, CGRect(x: 16.120871905481366, y: 20, width: 87.75825618903728, height: 60))
        var perspective = LoomTransform3D.identity
        perspective.m34 = -1.0 / 300
        let projected = set(perspective.rotatedBy(angle: 0.5, x: 0, y: 1, z: 0).translatedBy(x: 5, y: 6, z: 7))
        XCTAssertEqual(projected.bounds.size, CGSize(width: 100, height: 60))
        XCTAssertEqual(projected.position, CGPoint(x: 60, y: 50))
    }

    func testSublayerTransformTurnsAboutTheAnchorPointZ() {
        let root = makeLayer("R", frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let child = makeLayer("C", frame: CGRect(x: 20, y: 20, width: 100, height: 100))
        root.addSublayer(child)
        var perspective = LoomTransform3D.identity
        perspective.m34 = -1.0 / 100
        root.sublayerTransform = perspective
        child.anchorPointZ = 10
        assertClose(child.frame, CGRect(x: 20, y: 20, width: 100, height: 100))
        assertClose(child.convert(.zero, to: root), CGPoint(x: 31.81818181818183, y: 31.81818181818183))
        root.anchorPointZ = 10
        assertClose(child.convert(.zero, to: root), CGPoint(x: 41.666666666666664, y: 41.666666666666664))
    }

    func testConversionThroughAFlatLayerAppliesItsMatrix() {
        let root = makeLayer("R", frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let child = makeLayer("C", frame: CGRect(x: 20, y: 20, width: 100, height: 100))
        root.addSublayer(child)
        child.transform = LoomTransform3D(scaleX: 0, y: 1, z: 1)
        XCTAssertEqual(root.convert(CGPoint(x: 50, y: 70), to: child), CGPoint(x: 70, y: 90))
        XCTAssertEqual(child.convert(CGPoint(x: 5, y: 7), to: root), CGPoint(x: 70, y: 27))
    }

    func testHitTestTakesTheNearestPlaneAndCullsBackFaces() {
        let root = makeLayer("R", frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let child = makeLayer("C", frame: CGRect(x: 20, y: 20, width: 100, height: 100))
        let over = makeLayer("O", frame: CGRect(x: 60, y: 20, width: 100, height: 100))
        root.addSublayer(child)
        root.addSublayer(over)
        func scan(from start: Int = 0, through end: Int = 200, step: Int = 5) -> String {
            String(stride(from: start, through: end, by: step).map { root.hitTest(CGPoint(x: CGFloat($0), y: 70))?.tag ?? "-" })
        }
        XCTAssertEqual(scan(), "RRRRCCCCCCCCOOOOOOOOOOOOOOOOOOOORRRRRRRRR")
        child.transform = LoomTransform3D(rotationAngle: 0.3, x: 0, y: 1, z: 0)
        XCTAssertEqual(scan(), "RRRRRCCCCCCCCCOOOOOOOOOOOOOOOOOORRRRRRRRR")
        child.transform = LoomTransform3D(rotationAngle: -0.3, x: 0, y: 1, z: 0)
        XCTAssertEqual(scan(), "RRRRRCCCCCCCOOOCCCCCCCCCOOOOOOOORRRRRRRRR")
        child.transform = LoomTransform3D(translationX: 0, y: 0, z: -5)
        child.zPosition = 6
        XCTAssertEqual(scan(), "RRRRCCCCCCCCCCCCCCCCCCCCOOOOOOOORRRRRRRRR")
        child.zPosition = 4
        XCTAssertEqual(scan(), "RRRRCCCCCCCCOOOOOOOOOOOOOOOOOOOORRRRRRRRR")
        child.zPosition = 6
        child.transform = LoomTransform3D(translationX: 0, y: 0, z: -6)
        XCTAssertEqual(root.hitTest(CGPoint(x: 90, y: 70))?.tag, "O")
        child.transform = .identity
        for (ahead, name) in [(0.00001, "O"), (0.0000101, "C"), (0.0001, "C")] as [(CGFloat, Character)] {
            child.zPosition = ahead
            XCTAssertEqual(root.hitTest(CGPoint(x: 90, y: 70))?.tag, name, "\(ahead)")
        }
        over.zPosition = -0.00005
        child.zPosition = 0
        XCTAssertEqual(root.hitTest(CGPoint(x: 90, y: 70))?.tag, "C")
        over.zPosition = 0
        child.zPosition = 0
        child.transform = .identity
        over.transform = LoomTransform3D(rotationAngle: 0.3, x: 0, y: 1, z: 0)
        XCTAssertEqual(scan(), "RRRRCCCCCCCCCOOOOOOOOOOCOOOOOOOORRRRRRRRR")
        over.transform = .identity
        child.isDoubleSided = false
        let culled = "RRRRRRRRRRRROOOOOOOOOOOOOOOOOOOORRRRRRRRR"
        child.transform = LoomTransform3D(scaleX: -1, y: -1, z: 1)
        XCTAssertEqual(scan(), "RRRRRCCCCCCCOOOOOOOOOOOOOOOOOOOORRRRRRRRR")
        child.transform = LoomTransform3D(scaleX: -1, y: 1, z: 1)
        XCTAssertEqual(scan(), "RRRRRCCCCCCCOOOOOOOOOOOOOOOOOOOORRRRRRRRR")
        child.transform = LoomTransform3D(scaleX: 1, y: 1, z: -1)
        XCTAssertEqual(scan(), culled)
        child.transform = LoomTransform3D(scaleX: 1, y: 1, z: 0)
        XCTAssertEqual(scan(), culled)
        child.transform = LoomTransform3D(rotationAngle: 2, x: 0, y: 1, z: 0).concatenating(LoomTransform3D(scaleX: -1, y: 1, z: 1))
        XCTAssertEqual(scan(), culled)
        child.transform = LoomTransform3D(rotationAngle: 2, x: 1, y: 0, z: 0)
        XCTAssertEqual(scan(), culled)
        child.transform = LoomTransform3D(rotationAngle: 2, x: 0, y: 0, z: 1)
        XCTAssertEqual(scan(), "RRRRCCCCCCCCOOOOOOOOOOOOOOOOOOOORRRRRRRRR")
        child.transform = LoomTransform3D(rotationAngle: 2, x: 0, y: 1, z: 0)
        root.transform = LoomTransform3D(rotationAngle: .pi, x: 0, y: 1, z: 0)
        XCTAssertEqual(scan(through: 300, step: 10), "-RRRRRRRRRRRRRROOOOOOOOOORRRRRR")
        root.transform = .identity
        root.sublayerTransform = LoomTransform3D(rotationAngle: .pi, x: 0, y: 1, z: 0)
        XCTAssertEqual(scan(through: 300, step: 10), "RRRRRRRRRRRRRRROOOOOOOOOCCRRRR-")
        var perspective = LoomTransform3D.identity
        perspective.m34 = -1.0 / 150
        root.sublayerTransform = perspective
        let rows: [(CGFloat, String, String)] = [
            (1.3, "RRCCCCCOOOOOOOOORRRRRRRRRRRRRR-", "RRCCCCCOOOOOOOOORRRRRRRRRRRRRR-"),
            (1.45, "RRRCCCCOOOOOOOOORRRRRRRRRRRRRR-", "RRCCCCCOOOOOOOOORRRRRRRRRRRRRR-"),
            (1.55, "RRRCCCCOOOOOOOOORRRRRRRRRRRRRR-", "RRRCCCCOOOOOOOOORRRRRRRRRRRRRR-"),
            (1.7, "RRRRRCCOOOOOOOOORRRRRRRRRRRRRR-", "RRRRCCCOOOOOOOOORRRRRRRRRRRRRR-"),
        ]
        for (angle, row, shifted) in rows {
            child.transform = LoomTransform3D(rotationAngle: angle, x: 0, y: 1, z: 0)
            XCTAssertEqual(scan(through: 300, step: 10), row, "\(angle)")
            XCTAssertEqual(scan(from: 2, through: 302, step: 10), shifted, "\(angle)")
        }
    }

    func testHitTestSkipsHiddenClippedAndMaskedLayers() {
        let root = makeLayer("R", frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        let child = makeLayer("C", frame: CGRect(x: 10, y: 10, width: 50, height: 50))
        let over = makeLayer("O", frame: CGRect(x: 30, y: 30, width: 50, height: 50))
        let inner = makeLayer("I", frame: CGRect(x: 40, y: 40, width: 30, height: 30))
        root.addSublayer(child)
        root.addSublayer(over)
        child.addSublayer(inner)
        func hit(_ x: CGFloat, _ y: CGFloat) -> Character { root.hitTest(CGPoint(x: x, y: y))?.tag ?? "-" }
        XCTAssertEqual(hit(35, 35), "O")
        over.zPosition = -1
        XCTAssertEqual(hit(35, 35), "C")
        over.zPosition = 0
        over.isHidden = true
        XCTAssertEqual(hit(35, 35), "C")
        over.isHidden = false
        for opacity: Float in [0, -1, .nan] {
            over.opacity = opacity
            XCTAssertEqual(hit(35, 35), "C")
        }
        over.opacity = 0.001
        XCTAssertEqual(hit(35, 35), "O")
        over.opacity = 1
        root.isHidden = true
        XCTAssertEqual(hit(35, 35), "-")
        root.isHidden = false
        XCTAssertEqual(hit(75, 75), "O")
        over.removeFromSuperlayer()
        XCTAssertEqual(hit(65, 65), "I")
        XCTAssertEqual(hit(10, 30), "C")
        XCTAssertEqual(hit(60, 30), "R")
        XCTAssertEqual(hit(250, 250), "-")
        child.masksToBounds = true
        XCTAssertEqual(hit(65, 65), "R")
        XCTAssertEqual(hit(45, 45), "C")
        child.masksToBounds = false
        let mask = makeLayer("M", frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        child.mask = mask
        XCTAssertEqual(hit(65, 65), "R")
        XCTAssertEqual(hit(45, 45), "R")
        XCTAssertEqual(hit(15, 15), "C")
        mask.isHidden = true
        XCTAssertEqual(hit(15, 15), "R")
        mask.isHidden = false
        mask.transform = LoomTransform3D(scaleX: 3, y: 3, z: 1)
        XCTAssertEqual(hit(25, 25), "C")
        child.mask = nil
        child.transform = LoomTransform3D(scaleX: 0, y: 0, z: 1)
        XCTAssertEqual(hit(35, 35), "R")
        child.transform = LoomTransform3D(scaleX: 1, y: 1, z: 0)
        XCTAssertEqual(hit(35, 35), "R")
    }

    func testMaskIsHitInTheLayersSublayerSpace() {
        let root = makeLayer("R", frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let child = makeLayer("C")
        child.bounds = CGRect(x: 20, y: 30, width: 100, height: 100)
        child.position = CGPoint(x: 100, y: 100)
        root.addSublayer(child)
        let mask = makeLayer("M", frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        child.mask = mask
        func grid() -> String {
            stride(from: 51, to: 151, by: 10).map { y in
                String(stride(from: 51, to: 151, by: 10).map { x in root.hitTest(CGPoint(x: CGFloat(x), y: CGFloat(y)))?.tag ?? "-" })
            }.joined(separator: "/")
        }
        let rest = String(repeating: "/RRRRRRRRRR", count: 9)
        XCTAssertEqual(grid(), "CCRRRRRRRR" + rest)
        child.sublayerTransform = LoomTransform3D(translationX: 30, y: 0, z: 0)
        XCTAssertEqual(grid(), "RCCCCRRRRR" + rest)
        child.sublayerTransform = .identity
        mask.bounds.origin = CGPoint(x: 10, y: 0)
        mask.position = CGPoint(x: 20, y: 20)
        XCTAssertEqual(grid(), "CCRRRRRRRR" + rest)
        mask.bounds.origin = .zero
        mask.addSublayer(makeLayer("S", frame: CGRect(x: 60, y: 60, width: 20, height: 20)))
        XCTAssertEqual(grid(), "CCRRRRRRRR/RRRRRRRRRR/RRRRRRRRRR/RRRRCCRRRR/RRRRCCRRRR" + String(repeating: "/RRRRRRRRRR", count: 5))
    }

    func testPointsBehindTheEyeAreNotHit() {
        let root = makeLayer("R", frame: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        let child = makeLayer("C")
        child.bounds = CGRect(x: 0, y: 0, width: 800, height: 800)
        child.position = CGPoint(x: 500, y: 500)
        var perspective = LoomTransform3D.identity
        perspective.m14 = 0.01
        child.transform = perspective
        root.addSublayer(child)
        XCTAssertEqual(root.hitTest(CGPoint(x: 575, y: 500))?.tag, "C")
        XCTAssertEqual(root.hitTest(CGPoint(x: 800, y: 500))?.tag, "R")
        child.addSublayer(makeLayer("G", frame: CGRect(x: 0, y: 0, width: 800, height: 800)))
        XCTAssertEqual(root.hitTest(CGPoint(x: 575, y: 500))?.tag, "G")
        XCTAssertEqual(root.hitTest(CGPoint(x: 800, y: 500))?.tag, "R")
    }

    func testAFlippedLayerFlipsItsOwnSpace() {
        let root = LoomCALayer()
        root.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        let p = LoomCALayer()
        p.bounds = CGRect(x: 0, y: 20, width: 100, height: 100)
        p.position = CGPoint(x: 150, y: 150)
        root.addSublayer(p)
        let c = LoomCALayer()
        c.frame = CGRect(x: 10, y: 30, width: 10, height: 10)
        p.addSublayer(c)
        p.isGeometryFlipped = true
        XCTAssertEqual(root.convert(CGPoint(x: 5, y: 25), from: p), CGPoint(x: 105, y: 195))
        XCTAssertEqual(root.convert(CGPoint(x: 1, y: 1), from: c), CGPoint(x: 111, y: 189))
        XCTAssertEqual(p.convert(CGPoint(x: 1, y: 1), from: c), CGPoint(x: 11, y: 31))
        XCTAssertEqual(c.convert(CGPoint(x: 105, y: 105), from: root), CGPoint(x: -5, y: 85))
        XCTAssertEqual(c.frame, CGRect(x: 10, y: 30, width: 10, height: 10))
        XCTAssertTrue(root.hitTest(CGPoint(x: 111, y: 111)) === p)
        XCTAssertTrue(root.hitTest(CGPoint(x: 111, y: 189)) === c)
        p.anchorPoint = .zero
        XCTAssertEqual(root.convert(CGPoint(x: 5, y: 25), from: p), CGPoint(x: 155, y: 245))
        p.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        c.isGeometryFlipped = true
        let g = LoomCALayer()
        g.frame = CGRect(x: 1, y: 2, width: 3, height: 3)
        c.addSublayer(g)
        XCTAssertEqual(root.convert(.zero, from: g), CGPoint(x: 111, y: 182))
        XCTAssertEqual([p.contentsAreFlipped(), c.contentsAreFlipped(), g.contentsAreFlipped()], [true, false, false])
    }

    #if canImport(QuartzCore)
    private func ca(_ t: LoomTransform3D) -> CATransform3D {
        CATransform3D(m11: t.m11, m12: t.m12, m13: t.m13, m14: t.m14, m21: t.m21, m22: t.m22, m23: t.m23, m24: t.m24,
                      m31: t.m31, m32: t.m32, m33: t.m33, m34: t.m34, m41: t.m41, m42: t.m42, m43: t.m43, m44: t.m44)
    }

    private func apply(_ node: LoomCoreLayer, to layer: CALayer) {
        let g = node.layerGeometry
        layer.bounds = g.bounds
        layer.position = g.position
        layer.zPosition = g.zPosition
        layer.anchorPoint = g.anchorPoint
        layer.anchorPointZ = g.anchorPointZ
        layer.transform = ca(g.transform)
        layer.sublayerTransform = ca(g.sublayerTransform)
        layer.isGeometryFlipped = g.isGeometryFlipped
        layer.isHidden = node.isHidden
        layer.opacity = node.opacity
        layer.masksToBounds = node.masksToBounds
        layer.isDoubleSided = node.isDoubleSided
    }

    private func coreAnimationMultiplies(by w: CGFloat) -> Bool {
        let off = abs(w - 1)
        return off > 1e-12 && off < 1.01e-6
    }

    private func coreAnimationMultipliesInFrame(of g: LoomLayerGeometry) -> Bool {
        (0..<4).contains { corner in
            let x = (CGFloat(corner & 1) - g.anchorPoint.x) * g.bounds.width
            let y = (CGFloat(corner >> 1) - g.anchorPoint.y) * g.bounds.height
            let m = g.transform
            return coreAnimationMultiplies(by: x * m.m14 + y * m.m24 - g.anchorPointZ * m.m34 + m.m44)
        }
    }

    private func coreAnimationMultipliesConverting(_ point: CGPoint, from source: LoomCoreLayer, to target: LoomCoreLayer?) -> Bool {
        for end in [source, target] {
            var node = end
            while let layer = node {
                let p = source.convert(point, to: layer)
                let m = layer.layerGeometry.matrix(under: layer.superlayer?.layerGeometry)
                if coreAnimationMultiplies(by: p.x * m.m14 + p.y * m.m24 + m.m44) { return true }
                node = layer.superlayer
            }
        }
        return false
    }

    func testFrameDividesByAPerspectiveNearOne() {
        for divisor in [1 + 9e-7, 1 - 9e-7, 1 + 1.1e-6, 1 - 1.1e-6] as [CGFloat] {
            var t = LoomTransform3D.identity
            t.m14 = (divisor - 1) / 100
            let geometry = LoomLayerGeometry(bounds: CGRect(x: 0, y: 0, width: 100, height: 100), anchorPoint: .zero, transform: t)
            XCTAssertEqual(geometry.frame.maxX, 100 / divisor, accuracy: 1e-9)
        }
    }

    func testMatchesCoreAnimationOverRandomTrees() {
        var generator = SystemRandomNumberGenerator()
        func random(_ range: ClosedRange<CGFloat>) -> CGFloat { CGFloat.random(in: range, using: &generator) }
        func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &generator) < p }
        func perspective() -> LoomTransform3D {
            var t = LoomTransform3D.identity
            t.m34 = -1 / random(150...800)
            return t
        }
        func transform() -> LoomTransform3D {
            var t = chance(0.15) ? perspective() : .identity
            if chance(0.5) { t = t.translatedBy(x: random(-30...30), y: random(-30...30), z: chance(0.5) ? random(-30...30) : 0) }
            if chance(0.4) { t = t.rotatedBy(angle: random(-3.2...3.2), x: 0, y: 0, z: 1) }
            if chance(0.3) { t = t.rotatedBy(angle: random(-3.2...3.2), x: random(-1...1), y: random(-1...1), z: random(-1...1)) }
            if chance(0.3) { t = t.scaledBy(x: random(-2...2), y: random(-2...2), z: chance(0.2) ? (chance(0.5) ? 0 : -1) : 1) }
            if chance(0.15) { t = t.concatenating(LoomTransform3D(affine: CGAffineTransform(a: 1, b: random(-0.5...0.5), c: random(-0.5...0.5), d: 1, tx: 0, ty: 0))) }
            return chance(0.25) ? .identity : t
        }
        func node(_ name: Character) -> LoomCoreLayer {
            let n = makeLayer(name)
            assign(LoomLayerGeometry(
                bounds: CGRect(x: random(-20...20), y: random(-20...20), width: random(10...150), height: random(10...150)),
                position: CGPoint(x: random(0...200), y: random(0...200)),
                zPosition: chance(0.3) ? random(-20...20) : 0,
                anchorPoint: chance(0.5) ? CGPoint(x: 0.5, y: 0.5) : CGPoint(x: random(-0.2...1.2), y: random(-0.2...1.2)),
                anchorPointZ: chance(0.2) ? random(-20...20) : 0,
                transform: transform(),
                sublayerTransform: chance(0.3) ? perspective().rotatedBy(angle: random(-1...1), x: random(-1...1), y: random(-1...1), z: 0) : .identity,
                isGeometryFlipped: chance(0.25)
            ), to: n)
            n.isHidden = chance(0.08)
            n.opacity = chance(0.08) ? 0 : 1
            n.masksToBounds = chance(0.2)
            n.isDoubleSided = chance(0.7)
            return n
        }
        var frames = 0, setters = 0, conversions = 0, multiplied = 0, hits = 0, misses = 0
        var worstFrame: CGFloat = 0, worstConversion: CGFloat = 0
        func error(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a == b ? 0 : abs(a - b) / max(1, abs(b)) }
        func usable(_ values: CGFloat...) -> Bool { values.allSatisfy { $0.isFinite && abs($0) < 1e6 } }
        for _ in 0..<300 {
            var nodes = [LoomCoreLayer]()
            var layers = [CALayer]()
            let names = Array("ABCDEFGH")
            for index in 0..<names.count {
                let n = node(names[index])
                let layer = CALayer()
                apply(n, to: layer)
                if index > 0 {
                    let parent = Int.random(in: 0..<index, using: &generator)
                    nodes[parent].addSublayer(n)
                    layers[parent].addSublayer(layer)
                }
                if chance(0.1) {
                    let m = makeLayer("m")
                    m.frame = CGRect(x: random(-20...60), y: random(-20...60), width: random(10...80), height: random(10...80))
                    let maskLayer = CALayer()
                    maskLayer.frame = m.frame
                    n.mask = m
                    layer.mask = maskLayer
                }
                nodes.append(n)
                layers.append(layer)
            }
            nodes[0].isHidden = false
            nodes[0].opacity = 1
            layers[0].isHidden = false
            layers[0].opacity = 1
            for (n, layer) in zip(nodes, layers) {
                let ours = n.frame, theirs = layer.frame
                if coreAnimationMultipliesInFrame(of: n.layerGeometry) {
                    multiplied += 1
                } else if usable(ours.minX, ours.minY, ours.maxX, ours.maxY, theirs.minX, theirs.minY, theirs.maxX, theirs.maxY) {
                    frames += 1
                    for (a, b) in [(ours.minX, theirs.minX), (ours.minY, theirs.minY), (ours.maxX, theirs.maxX), (ours.maxY, theirs.maxY)] {
                        worstFrame = max(worstFrame, error(a, b))
                    }
                }
                let target = CGRect(x: random(-50...50), y: random(-50...50), width: random(-20...150), height: random(-20...150))
                var geometry = n.layerGeometry
                geometry.frame = target
                let copy = CALayer()
                apply(n, to: copy)
                copy.frame = target
                setters += 1
                XCTAssertEqual(geometry.bounds.size.width, copy.bounds.size.width, accuracy: 1e-9 * max(1, copy.bounds.size.width))
                XCTAssertEqual(geometry.bounds.size.height, copy.bounds.size.height, accuracy: 1e-9 * max(1, copy.bounds.size.height))
                XCTAssertEqual(geometry.position.x, copy.position.x, accuracy: 1e-9 * max(1, abs(copy.position.x)))
                XCTAssertEqual(geometry.position.y, copy.position.y, accuracy: 1e-9 * max(1, abs(copy.position.y)))
            }
            for (a, la) in zip(nodes, layers) {
                for index in -1..<nodes.count {
                    let b = index < 0 ? nil : nodes[index]
                    let lb = index < 0 ? nil : layers[index]
                    let p = CGPoint(x: random(-100...300), y: random(-100...300))
                    if coreAnimationMultipliesConverting(p, from: a, to: b) {
                        multiplied += 1
                        continue
                    }
                    let ours = a.convert(p, to: b), theirs = la.convert(p, to: lb)
                    guard usable(ours.x, ours.y, theirs.x, theirs.y) else { continue }
                    conversions += 1
                    worstConversion = max(worstConversion, error(ours.x, theirs.x), error(ours.y, theirs.y))
                }
            }
            for _ in 0..<200 {
                let p = CGPoint(x: random(-60...300), y: random(-60...300))
                let ours = nodes[0].hitTest(p).map { node in nodes.firstIndex { $0 === node }! }
                let theirs = layers[0].hitTest(p).map { layer in layers.firstIndex { $0 === layer }! }
                hits += 1
                if ours != theirs { misses += 1 }
            }
        }
        print("layer geometry: \(frames) frames worst \(worstFrame), \(setters) setters, \(conversions) conversions worst \(worstConversion), \(multiplied) skipped where Core Animation multiplies by the perspective, \(hits) hits \(misses) misses")
        XCTAssertLessThanOrEqual(worstFrame, 1e-9)
        XCTAssertLessThanOrEqual(worstConversion, 1e-9)
        XCTAssertEqual(misses, 0)
    }
    #endif
}
