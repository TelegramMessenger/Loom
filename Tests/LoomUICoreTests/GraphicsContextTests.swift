import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

final class GraphicsContextTests: XCTestCase {
    private func context() -> LoomCGContext {
        #if canImport(QuartzCore)
        CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        #else
        LoomGraphicsContext(width: 40, height: 30)
        #endif
    }

    private func assertMatrix(_ m: CGAffineTransform, _ expected: [CGFloat], file: StaticString = #filePath, line: UInt = #line) {
        for (value, want) in zip([m.a, m.b, m.c, m.d, m.tx, m.ty], expected) {
            XCTAssertEqual(value, want, accuracy: 1e-9, "\(m)", file: file, line: line)
        }
    }

    private func assertRect(_ r: CGRect, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        for (value, want) in zip([r.minX, r.minY, r.width, r.height], [expected.minX, expected.minY, expected.width, expected.height]) {
            XCTAssertEqual(value, want, accuracy: 1e-9, "\(r)", file: file, line: line)
        }
    }

    func testTheTransformCallsApplyInUserSpaceFirst() {
        let ctx = context()
        assertMatrix(ctx.ctm, [1, 0, 0, 1, 0, 0])
        ctx.translateBy(x: 10, y: 5)
        ctx.scaleBy(x: 2, y: 3)
        assertMatrix(ctx.ctm, [2, 0, 0, 3, 10, 5])
        ctx.rotate(by: .pi / 2)
        assertMatrix(ctx.ctm, [0, 3, -2, 0, 10, 5])
        ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 1, ty: 2))
        assertMatrix(ctx.ctm, [0, 3, -2, 0, 6, 8])
    }

    func testATransparencyLayerUndoesTheStateSetInsideIt() {
        let ctx = context()
        ctx.translateBy(x: 4, y: 2)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.translateBy(x: 10, y: 10)
        ctx.clip(to: CGRect(x: 0, y: 0, width: 5, height: 5))
        ctx.endTransparencyLayer()
        assertMatrix(ctx.ctm, [1, 0, 0, 1, 4, 2])
        assertRect(ctx.boundingBoxOfClipPath, CGRect(x: -4, y: -2, width: 40, height: 30))
    }

    func testEndingALayerRestoresTheLastSaveEvenOneMadeInsideIt() {
        let ctx = context()
        ctx.translateBy(x: 4, y: 2)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.translateBy(x: 10, y: 10)
        ctx.clip(to: CGRect(x: 0, y: 0, width: 5, height: 5))
        ctx.saveGState()
        ctx.scaleBy(x: 2, y: 2)
        ctx.endTransparencyLayer()
        assertMatrix(ctx.ctm, [1, 0, 0, 1, 14, 12])
        assertRect(ctx.boundingBoxOfClipPath, CGRect(x: 0, y: 0, width: 5, height: 5))
        ctx.restoreGState()
        assertMatrix(ctx.ctm, [1, 0, 0, 1, 4, 2])
        assertRect(ctx.boundingBoxOfClipPath, CGRect(x: -4, y: -2, width: 40, height: 30))
    }

    func testTheTextMatrixIsNotSavedStateAndThePositionIsItsTranslation() {
        let ctx = context()
        assertMatrix(ctx.textMatrix, [1, 0, 0, 1, 0, 0])
        ctx.textPosition = CGPoint(x: 3, y: 4)
        assertMatrix(ctx.textMatrix, [1, 0, 0, 1, 3, 4])
        ctx.textMatrix = CGAffineTransform(a: 2, b: 0, c: 0, d: 3, tx: 5, ty: 6)
        XCTAssertEqual(ctx.textPosition, CGPoint(x: 5, y: 6))
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 7, ty: 8)
        ctx.setAllowsFontSmoothing(false)
        ctx.setShouldSmoothFonts(false)
        ctx.setAllowsFontSubpixelPositioning(false)
        ctx.setShouldSubpixelPositionFonts(false)
        ctx.setAllowsFontSubpixelQuantization(false)
        ctx.setShouldSubpixelQuantizeFonts(false)
        ctx.restoreGState()
        assertMatrix(ctx.textMatrix, [1, 0, 0, -1, 7, 8])
        ctx.translateBy(x: 10, y: 20)
        assertMatrix(ctx.textMatrix, [1, 0, 0, -1, 7, 8])
    }

    func testRestoringKeepsThePathButNotTheTransformOrClip() {
        let ctx = context()
        assertRect(ctx.boundingBoxOfClipPath, CGRect(x: 0, y: 0, width: 40, height: 30))
        ctx.saveGState()
        ctx.translateBy(x: 5, y: 5)
        ctx.clip(to: CGRect(x: 0, y: 0, width: 10, height: 10))
        assertRect(ctx.boundingBoxOfClipPath, CGRect(x: 0, y: 0, width: 10, height: 10))
        ctx.addRect(CGRect(x: 0, y: 0, width: 2, height: 2))
        ctx.restoreGState()
        assertMatrix(ctx.ctm, [1, 0, 0, 1, 0, 0])
        assertRect(ctx.boundingBoxOfClipPath, CGRect(x: 0, y: 0, width: 40, height: 30))
        XCTAssertFalse(ctx.isPathEmpty)
        assertRect(ctx.boundingBoxOfPath, CGRect(x: 5, y: 5, width: 2, height: 2))
    }

    func testEveryDrawingCallConsumesThePath() {
        let rect = CGRect(x: 1, y: 1, width: 4, height: 4)
        let calls: [(String, (LoomCGContext) -> Void)] = [
            ("fillPath", { $0.fillPath() }),
            ("strokePath", { $0.strokePath() }),
            ("clip", { $0.clip() }),
            ("fill", { $0.fill(rect) }),
            ("fill rects", { $0.fill([rect]) }),
            ("stroke", { $0.stroke(rect) }),
            ("stroke with a width", { $0.stroke(rect, width: 2) }),
            ("fillEllipse", { $0.fillEllipse(in: rect) }),
            ("strokeEllipse", { $0.strokeEllipse(in: rect) }),
            ("strokeLineSegments", { $0.strokeLineSegments(between: [.zero, CGPoint(x: 3, y: 3)]) }),
            ("clear", { $0.clear(rect) }),
            ("clip to a rect", { $0.clip(to: rect) }),
        ]
        for (name, call) in calls {
            let ctx = context()
            ctx.addRect(CGRect(x: 10, y: 10, width: 2, height: 2))
            call(ctx)
            XCTAssertTrue(ctx.isPathEmpty, name)
        }
        let ctx = context()
        ctx.addRect(CGRect(x: 10, y: 10, width: 2, height: 2))
        ctx.saveGState()
        ctx.setFillColor(LoomCGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.restoreGState()
        XCTAssertFalse(ctx.isPathEmpty)
    }

    func testAnEmptyClipChangesNothingAndAClipOutsideIsNull() {
        let ctx = context()
        ctx.clip(to: CGRect(x: 0, y: 0, width: 10, height: 10))
        ctx.clip()
        assertRect(ctx.boundingBoxOfClipPath, CGRect(x: 0, y: 0, width: 10, height: 10))
        ctx.clip(to: CGRect(x: 50, y: 50, width: 5, height: 5))
        XCTAssertTrue(ctx.boundingBoxOfClipPath.isNull)
    }

    func testThePathIsFixedInDeviceSpaceWhenItIsBuilt() {
        let ctx = context()
        ctx.saveGState()
        ctx.scaleBy(x: 2, y: 2)
        ctx.move(to: CGPoint(x: 1, y: 1))
        ctx.addLine(to: CGPoint(x: 3, y: 1))
        XCTAssertEqual(ctx.currentPointOfPath, CGPoint(x: 3, y: 1))
        ctx.restoreGState()
        XCTAssertEqual(ctx.currentPointOfPath, CGPoint(x: 6, y: 2))
        assertRect(ctx.boundingBoxOfPath, CGRect(x: 2, y: 2, width: 4, height: 0))
    }

    func testTheClipBoxIsReadInTheCurrentUserSpace() {
        let ctx = context()
        ctx.scaleBy(x: 2, y: 2)
        ctx.clip(to: CGRect(x: 5, y: 5, width: 10, height: 10))
        assertRect(ctx.boundingBoxOfClipPath, CGRect(x: 5, y: 5, width: 10, height: 10))
        ctx.translateBy(x: 1, y: 1)
        assertRect(ctx.boundingBoxOfClipPath, CGRect(x: 4, y: 4, width: 10, height: 10))
    }

    #if !canImport(QuartzCore)
    func testTheDrawingRecordsDevicePathsAndTheStrokesTransform() {
        let ctx = LoomGraphicsContext(width: 40, height: 30)
        let red = LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        ctx.scaleBy(x: 2, y: 2)
        ctx.setFillColor(red)
        ctx.setAlpha(0.5)
        ctx.fill(CGRect(x: 1, y: 1, width: 2, height: 2))
        ctx.setLineWidth(3)
        ctx.setLineDash(phase: 1, lengths: [2, 4])
        ctx.addRect(CGRect(x: 0, y: 0, width: 5, height: 5))
        ctx.strokePath()
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        ctx.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
        ctx.restoreGState()
        let commands = ctx.drawing().commands
        XCTAssertEqual(commands.count, 5)
        guard commands.count == 5 else { return }
        if case let .fill(path, rule, paint) = commands[0] {
            XCTAssertEqual(path.boundingBoxOfPath, CGRect(x: 2, y: 2, width: 4, height: 4))
            XCTAssertEqual(rule, .winding)
            XCTAssertEqual(paint.color, red)
            XCTAssertEqual(paint.alpha, 0.5)
        } else {
            XCTFail("\(commands[0])")
        }
        if case let .stroke(path, stroke, _) = commands[1] {
            XCTAssertEqual(path.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 10, height: 10))
            XCTAssertEqual(stroke.transform, CGAffineTransform(scaleX: 2, y: 2))
            XCTAssertEqual(stroke.width, 3)
            XCTAssertEqual(stroke.dashes, [2, 4])
            XCTAssertEqual(stroke.dashPhase, 1)
        } else {
            XCTFail("\(commands[1])")
        }
        if case let .clip(path, _) = commands[2] {
            XCTAssertEqual(path.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 8, height: 8))
        } else {
            XCTFail("\(commands[2])")
        }
        if case let .clear(path) = commands[3] {
            XCTAssertEqual(path.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 2, height: 2))
        } else {
            XCTFail("\(commands[3])")
        }
        if case let .unclip(count) = commands[4] {
            XCTAssertEqual(count, 1)
        } else {
            XCTFail("\(commands[4])")
        }
    }
    #endif
}
