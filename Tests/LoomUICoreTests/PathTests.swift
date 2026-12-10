import LoomGeometry
import LoomUICore
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class PathTests: XCTestCase {
    private func flat(_ path: LoomPath) -> [Double] {
        path.elements.flatMap { e in [Double(e.type.rawValue)] + e.points.flatMap { [Double($0.x), Double($0.y)] } }
    }

    private func assertFlat(_ path: LoomPath, _ expected: [Double], accuracy: Double = 0.0001, file: StaticString = #filePath, line: UInt = #line) {
        let actual = flat(path)
        XCTAssertEqual(actual.count, expected.count, "\(actual)", file: file, line: line)
        for (a, e) in zip(actual, expected) {
            XCTAssertEqual(a, e, accuracy: accuracy, "\(actual)", file: file, line: line)
        }
    }

    private func assertRect(_ r: CGRect, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r.minX, x, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(r.minY, y, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(r.width, w, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(r.height, h, accuracy: 0.0001, file: file, line: line)
    }

    func testShapesHaveCoreGraphicsElements() {
        assertFlat(LoomPath(rect: CGRect(x: 1, y: 2, width: 10, height: 20), transform: nil), [0, 1, 2, 1, 11, 2, 1, 11, 22, 1, 1, 22, 4])
        assertFlat(LoomPath(ellipseIn: CGRect(x: 0, y: 0, width: 20, height: 10), transform: nil),
                   [0, 20, 5, 3, 20, 7.7614, 15.5228, 10, 10, 10, 3, 4.4772, 10, 0, 7.7614, 0, 5,
                    3, 0, 2.2386, 4.4772, 0, 10, 0, 3, 15.5228, 0, 20, 2.2386, 20, 5, 4])
        assertFlat(LoomPath(roundedRect: CGRect(x: 0, y: 0, width: 20, height: 10), cornerWidth: 3, cornerHeight: 2, transform: nil),
                   [0, 20, 5, 1, 20, 8, 3, 20, 9.1046, 18.6569, 10, 17, 10, 1, 3, 10, 3, 1.3431, 10, 0, 9.1046, 0, 8,
                    1, 0, 2, 3, 0, 0.8954, 1.3431, 0, 3, 0, 1, 17, 0, 3, 18.6569, 0, 20, 0.8954, 20, 2, 4])
        assertFlat(LoomPath(roundedRect: CGRect(x: 0, y: 0, width: 20, height: 10), cornerWidth: 0, cornerHeight: 0, transform: nil), [0, 0, 0, 1, 20, 0, 1, 20, 10, 1, 0, 10, 4])
    }

    func testArcsAreQuarterTurnsFromTheStart() {
        let ccw = LoomMutablePath()
        ccw.addArc(center: .zero, radius: 10, startAngle: 0, endAngle: 2.5, clockwise: false)
        assertFlat(ccw, [0, 10, 0, 3, 10, 5.5228, 5.5228, 10, 0, 10, 3, -3.1543, 10, -6.1237, 8.5118, -8.0114, 5.9847])
        let cw = LoomMutablePath()
        cw.addArc(center: .zero, radius: 10, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        XCTAssertEqual(cw.elements.count, 4)
        let full = LoomMutablePath()
        full.addArc(center: .zero, radius: 10, startAngle: 0, endAngle: 3 * .pi, clockwise: false)
        XCTAssertEqual(full.elements.count, 7)
        let none = LoomMutablePath()
        none.addArc(center: .zero, radius: 10, startAngle: 0.3, endAngle: 0.3, clockwise: false)
        XCTAssertEqual(none.elements.map(\.type), [.moveToPoint])
        let joined = LoomMutablePath()
        joined.move(to: CGPoint(x: 5, y: 5))
        joined.addArc(center: .zero, radius: 10, startAngle: 0, endAngle: 1, clockwise: false)
        assertFlat(joined, [0, 5, 5, 1, 10, 0, 3, 10, 3.4046, 8.2679, 6.5752, 5.4030, 8.4147])
    }

    func testTangentArcs() {
        let corner = LoomMutablePath()
        corner.move(to: .zero)
        corner.addArc(tangent1End: CGPoint(x: 10, y: 0), tangent2End: CGPoint(x: 10, y: 10), radius: 3)
        assertFlat(corner, [0, 0, 0, 1, 7, 0, 3, 8.6569, 0, 10, 1.3431, 10, 3])
        let straight = LoomMutablePath()
        straight.move(to: .zero)
        straight.addArc(tangent1End: CGPoint(x: 10, y: 0), tangent2End: CGPoint(x: 20, y: 0), radius: 3)
        assertFlat(straight, [0, 0, 0, 1, 10, 0])
        let sharp = LoomMutablePath()
        sharp.move(to: .zero)
        sharp.addArc(tangent1End: CGPoint(x: 10, y: 0), tangent2End: CGPoint(x: 0, y: 3), radius: 0)
        assertFlat(sharp, [0, 0, 0, 1, 10, 0, 3, 10, 0, 10, 0, 10, 0, 3, 10, 0, 10, 0, 10, 0])
    }

    func testBuildingRules() {
        let lone = LoomMutablePath()
        lone.addLine(to: CGPoint(x: 3, y: 3))
        XCTAssertTrue(lone.isEmpty)
        XCTAssertEqual(lone.boundingBox, .null)
        let moves = LoomMutablePath()
        moves.move(to: CGPoint(x: 1, y: 1))
        moves.move(to: CGPoint(x: 2, y: 2))
        assertFlat(moves, [0, 2, 2])
        let reopened = LoomMutablePath()
        reopened.move(to: CGPoint(x: 1, y: 1))
        reopened.addLine(to: CGPoint(x: 3, y: 3))
        reopened.closeSubpath()
        XCTAssertEqual(reopened.currentPoint, CGPoint(x: 1, y: 1))
        reopened.addLine(to: CGPoint(x: 5, y: 1))
        assertFlat(reopened, [0, 1, 1, 1, 3, 3, 4, 1, 5, 1])
        let t = CGAffineTransform(a: 2, b: 0.5, c: 0, d: 1, tx: 3, ty: 4)
        let added = LoomMutablePath()
        added.addPath(LoomPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: nil), transform: t)
        assertFlat(added, [0, 3, 4, 1, 5, 4.5, 1, 5, 5.5, 1, 3, 5, 4])
        var shift = CGAffineTransform(translationX: 3, y: 4)
        assertFlat(LoomPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: nil).copy(using: &shift)!, [0, 3, 4, 1, 4, 4, 1, 4, 5, 1, 3, 5, 4])
        XCTAssertEqual(LoomPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: nil), LoomPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: nil))
    }

    func testBoundingBoxes() {
        let curves = LoomMutablePath()
        curves.move(to: .zero)
        curves.addCurve(to: CGPoint(x: 10, y: 0), control1: CGPoint(x: 0, y: 10), control2: CGPoint(x: 10, y: 10))
        curves.addQuadCurve(to: CGPoint(x: 20, y: 0), control: CGPoint(x: 15, y: -10))
        assertRect(curves.boundingBox, 0, -10, 20, 20)
        assertRect(curves.boundingBoxOfPath, 0, -5, 20, 12.5)
        XCTAssertEqual(LoomMutablePath().boundingBoxOfPath, .null)
    }

    func testContainsIncludesTheEdgeAndClosesOpenPaths() {
        let rings = LoomMutablePath()
        rings.addRect(CGRect(x: 0, y: 0, width: 10, height: 10))
        rings.addRect(CGRect(x: 2, y: 2, width: 6, height: 6))
        XCTAssertTrue(rings.contains(CGPoint(x: 5, y: 5)))
        XCTAssertFalse(rings.contains(CGPoint(x: 5, y: 5), using: .evenOdd))
        XCTAssertTrue(rings.contains(CGPoint(x: 1, y: 1)))
        XCTAssertFalse(rings.contains(CGPoint(x: 11, y: 1)))
        for edge in [CGPoint(x: 0, y: 5), CGPoint(x: 10, y: 5), CGPoint(x: 5, y: 0), CGPoint(x: 5, y: 10)] {
            XCTAssertTrue(rings.contains(edge), "\(edge)")
        }
        let open = LoomMutablePath()
        open.addLines(between: [.zero, CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)])
        XCTAssertTrue(open.contains(CGPoint(x: 8, y: 2)))
        XCTAssertFalse(open.contains(CGPoint(x: 2, y: 8)))
    }

    #if canImport(CoreGraphics)
    private func flat(_ path: CGPath) -> [Double] {
        var out: [Double] = []
        path.applyWithBlock { e in
            let n: Int
            switch e.pointee.type {
            case .moveToPoint, .addLineToPoint: n = 1
            case .addQuadCurveToPoint: n = 2
            case .addCurveToPoint: n = 3
            default: n = 0
            }
            out.append(Double(e.pointee.type.rawValue))
            for i in 0 ..< n {
                out.append(Double(e.pointee.points[i].x))
                out.append(Double(e.pointee.points[i].y))
            }
        }
        return out
    }

    private func build(_ steps: (LoomMutablePath) -> Void, _ cgSteps: (CGMutablePath) -> Void) -> (LoomPath, CGPath) {
        let loom = LoomMutablePath(), cg = CGMutablePath()
        steps(loom)
        cgSteps(cg)
        return (loom, cg)
    }

    private func assertSame(_ loom: LoomPath, _ cg: CGPath, _ label: String, transformedCurves: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let a = flat(loom), e = flat(cg)
        XCTAssertEqual(a.count, e.count, "\(label): \(a) vs \(e)", file: file, line: line)
        for (x, y) in zip(a, e) where abs(x - y) > 1e-6 {
            return XCTFail("\(label): \(a) vs \(e)", file: file, line: line)
        }
        let boxes = [(loom.boundingBox, cg.boundingBox), (loom.boundingBoxOfPath, cg.boundingBoxOfPath)]
        if transformedCurves {
            for (r, s) in boxes {
                XCTAssertTrue(s.insetBy(dx: -1e-6, dy: -1e-6).contains(r), "\(label): \(r) vs \(s)", file: file, line: line)
            }
            XCTAssertTrue(loom.boundingBox.insetBy(dx: -1e-6, dy: -1e-6).contains(loom.boundingBoxOfPath), label, file: file, line: line)
        }
        for (r, s) in transformedCurves ? [] : boxes {
            if r.isNull || s.isNull {
                XCTAssertEqual(r.isNull, s.isNull, label, file: file, line: line)
            } else {
                XCTAssertEqual(r.minX, s.minX, accuracy: 1e-6, label, file: file, line: line)
                XCTAssertEqual(r.minY, s.minY, accuracy: 1e-6, label, file: file, line: line)
                XCTAssertEqual(r.maxX, s.maxX, accuracy: 1e-6, label, file: file, line: line)
                XCTAssertEqual(r.maxY, s.maxY, accuracy: 1e-6, label, file: file, line: line)
            }
        }
        XCTAssertEqual(loom.currentPoint.x, cg.currentPoint.x, accuracy: 1e-6, label, file: file, line: line)
        XCTAssertEqual(loom.currentPoint.y, cg.currentPoint.y, accuracy: 1e-6, label, file: file, line: line)
    }

    func testArcsMatchCoreGraphics() {
        let angles: [CGFloat] = [-7, -3.5, -1.2, 0, 0.3, 1, .pi / 2, 2.5, .pi, 4, 2 * .pi, 7.5]
        let t = CGAffineTransform(a: 2, b: 0.5, c: -0.3, d: 1, tx: 3, ty: 4)
        for start in angles {
            for end in angles {
                for clockwise in [false, true] where !(clockwise && start == 0 && end == 2 * .pi) {
                    for transform in [CGAffineTransform.identity, t] {
                        let (loom, cg) = build({ $0.addArc(center: CGPoint(x: 1, y: 2), radius: 7, startAngle: start, endAngle: end, clockwise: clockwise, transform: transform) },
                                               { $0.addArc(center: CGPoint(x: 1, y: 2), radius: 7, startAngle: start, endAngle: end, clockwise: clockwise, transform: transform) })
                        assertSame(loom, cg, "arc \(start) \(end) \(clockwise) \(transform)", transformedCurves: transform != .identity)
                    }
                }
            }
        }
    }

    func testTangentArcsMatchCoreGraphics() {
        let corners: [(CGPoint, CGPoint)] = [(CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)), (CGPoint(x: 10, y: 0), CGPoint(x: 10, y: -10)),
                                             (CGPoint(x: 10, y: 0), CGPoint(x: 0, y: 3)), (CGPoint(x: 10, y: 0), CGPoint(x: 25, y: 4)),
                                             (CGPoint(x: -4, y: 6), CGPoint(x: 3, y: 9)), (CGPoint(x: 10, y: 0), CGPoint(x: 20, y: 0))]
        for (p1, p2) in corners {
            for radius: CGFloat in [0, 1, 3] {
                let (loom, cg) = build({ $0.move(to: .zero); $0.addArc(tangent1End: p1, tangent2End: p2, radius: radius) },
                                       { $0.move(to: .zero); $0.addArc(tangent1End: p1, tangent2End: p2, radius: radius) })
                assertSame(loom, cg, "tangent \(p1) \(p2) \(radius)")
            }
        }
    }

    func testShapesMatchCoreGraphics() {
        let t = CGAffineTransform(a: 1, b: 0.2, c: 0.4, d: 1.5, tx: -2, ty: 6)
        let rects = [CGRect(x: 1, y: 2, width: 10, height: 20), CGRect(x: 5, y: 5, width: -4, height: -3), CGRect(x: 0, y: 0, width: 30, height: 8)]
        for r in rects {
            for transform in [CGAffineTransform.identity, t] {
                var l = build({ $0.addRect(r, transform: transform) }, { $0.addRect(r, transform: transform) })
                assertSame(l.0, l.1, "rect \(r)")
                l = build({ $0.addEllipse(in: r, transform: transform) }, { $0.addEllipse(in: r, transform: transform) })
                assertSame(l.0, l.1, "ellipse \(r)", transformedCurves: transform != .identity)
                l = build({ $0.addRoundedRect(in: r, cornerWidth: 1.5, cornerHeight: 1, transform: transform) }, { $0.addRoundedRect(in: r, cornerWidth: 1.5, cornerHeight: 1, transform: transform) })
                assertSame(l.0, l.1, "rounded \(r)", transformedCurves: transform != .identity)
            }
            assertSame(LoomPath(roundedRect: r, cornerWidth: 1, cornerHeight: 1, transform: nil), CGPath(roundedRect: r, cornerWidth: 1, cornerHeight: 1, transform: nil), "init rounded \(r)")
            assertSame(LoomPath(ellipseIn: r, transform: nil), CGPath(ellipseIn: r, transform: nil), "init ellipse \(r)")
        }
        let curves = build({
            $0.move(to: CGPoint(x: 3, y: -1))
            $0.addCurve(to: CGPoint(x: 10, y: 4), control1: CGPoint(x: -6, y: 12), control2: CGPoint(x: 15, y: -9))
            $0.addQuadCurve(to: CGPoint(x: 2, y: 2), control: CGPoint(x: 9, y: 14))
            $0.closeSubpath()
            $0.addLine(to: CGPoint(x: 7, y: 7))
        }, {
            $0.move(to: CGPoint(x: 3, y: -1))
            $0.addCurve(to: CGPoint(x: 10, y: 4), control1: CGPoint(x: -6, y: 12), control2: CGPoint(x: 15, y: -9))
            $0.addQuadCurve(to: CGPoint(x: 2, y: 2), control: CGPoint(x: 9, y: 14))
            $0.closeSubpath()
            $0.addLine(to: CGPoint(x: 7, y: 7))
        })
        assertSame(curves.0, curves.1, "curves")
    }

    func testContainsMatchesCoreGraphicsAwayFromTheEdge() {
        let shapes: [(LoomPath, CGPath)] = [
            build({ $0.addEllipse(in: CGRect(x: 0, y: 0, width: 20, height: 12)); $0.addRect(CGRect(x: 5, y: 3, width: 8, height: 4)) },
                  { $0.addEllipse(in: CGRect(x: 0, y: 0, width: 20, height: 12)); $0.addRect(CGRect(x: 5, y: 3, width: 8, height: 4)) }),
            build({ $0.addRoundedRect(in: CGRect(x: 1, y: 1, width: 18, height: 10), cornerWidth: 4, cornerHeight: 4) },
                  { $0.addRoundedRect(in: CGRect(x: 1, y: 1, width: 18, height: 10), cornerWidth: 4, cornerHeight: 4) }),
            build({ $0.move(to: CGPoint(x: 0, y: 0)); $0.addCurve(to: CGPoint(x: 20, y: 0), control1: CGPoint(x: 5, y: 25), control2: CGPoint(x: 15, y: -15)); $0.addQuadCurve(to: CGPoint(x: 0, y: 0), control: CGPoint(x: 10, y: 12)) },
                  { $0.move(to: CGPoint(x: 0, y: 0)); $0.addCurve(to: CGPoint(x: 20, y: 0), control1: CGPoint(x: 5, y: 25), control2: CGPoint(x: 15, y: -15)); $0.addQuadCurve(to: CGPoint(x: 0, y: 0), control: CGPoint(x: 10, y: 12)) }),
        ]
        var compared = 0
        for (loom, cg) in shapes {
            for rule in [LoomPathFillRule.winding, .evenOdd] {
                let cgRule: CGPathFillRule = rule == .winding ? .winding : .evenOdd
                for i in 0 ... 60 {
                    for j in 0 ... 40 {
                        let p = CGPoint(x: -2 + CGFloat(i) * 0.4 + 0.013, y: -8 + CGFloat(j) * 0.55 + 0.007)
                        let near = [-0.05, 0.05].contains { dx in [-0.05, 0.05].contains { dy in
                            cg.contains(CGPoint(x: p.x + dx, y: p.y + dy), using: cgRule) != cg.contains(p, using: cgRule)
                        } }
                        if near { continue }
                        XCTAssertEqual(loom.contains(p, using: rule), cg.contains(p, using: cgRule), "\(p) \(rule)")
                        compared += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(compared, 10_000)
    }
    #endif
}
