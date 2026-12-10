import LoomUICore
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class DrawingValuesTests: XCTestCase {
    private let blends: [LoomBlendMode] = [.normal, .multiply, .screen, .overlay, .darken, .lighten, .colorDodge, .colorBurn, .softLight, .hardLight, .difference, .exclusion, .hue, .saturation, .color, .luminosity, .clear, .copy, .sourceIn, .sourceOut, .sourceAtop, .destinationOver, .destinationIn, .destinationOut, .destinationAtop, .xor, .plusDarker, .plusLighter]
    private let alphas: [LoomImageAlphaInfo] = [.none, .premultipliedLast, .premultipliedFirst, .last, .first, .noneSkipLast, .noneSkipFirst, .alphaOnly]
    private let bitmaps: [LoomBitmapInfo] = [.alphaInfoMask, .floatInfoMask, .floatComponents, .byteOrderMask, .byteOrderDefault, .byteOrder16Little, .byteOrder32Little, .byteOrder16Big, .byteOrder32Big]

    func testRawValues() {
        XCTAssertEqual([LoomLineJoin.miter, .round, .bevel].map(\.rawValue), [0, 1, 2])
        XCTAssertEqual([LoomLineCap.butt, .round, .square].map(\.rawValue), [0, 1, 2])
        XCTAssertEqual([LoomPathFillRule.winding, .evenOdd].map(\.rawValue), [0, 1])
        XCTAssertEqual(blends.map(\.rawValue), Array(0...27))
        XCTAssertEqual([LoomGradientDrawingOptions.drawsBeforeStartLocation, .drawsAfterEndLocation].map(\.rawValue), [1, 2])
        XCTAssertEqual(alphas.map(\.rawValue), Array(0...7))
        XCTAssertEqual(bitmaps.map(\.rawValue), [0x1F, 0xF00, 0x100, 0x7000, 0, 0x1000, 0x2000, 0x3000, 0x4000])
        XCTAssertEqual(MemoryLayout<LoomCGGlyph>.size, 2)
    }

    func testABitmapFormatCombinesItsAlphaAndByteOrder() {
        let bgra = LoomImageAlphaInfo.premultipliedFirst.rawValue | LoomBitmapInfo.byteOrder32Little.rawValue
        let info = LoomBitmapInfo(rawValue: bgra)
        XCTAssertEqual(LoomImageAlphaInfo(rawValue: info.intersection(.alphaInfoMask).rawValue), .premultipliedFirst)
        XCTAssertEqual(info.intersection(.byteOrderMask), .byteOrder32Little)
    }

    #if canImport(CoreGraphics)
    func testEveryValueIsCoreGraphics() {
        XCTAssertEqual([CGLineJoin.miter, .round, .bevel].map(\.rawValue), [LoomLineJoin.miter, .round, .bevel].map(\.rawValue))
        XCTAssertEqual([CGLineCap.butt, .round, .square].map(\.rawValue), [LoomLineCap.butt, .round, .square].map(\.rawValue))
        XCTAssertEqual([CGPathFillRule.winding, .evenOdd].map(\.rawValue), [LoomPathFillRule.winding, .evenOdd].map(\.rawValue))
        let cgBlends: [CGBlendMode] = [.normal, .multiply, .screen, .overlay, .darken, .lighten, .colorDodge, .colorBurn, .softLight, .hardLight, .difference, .exclusion, .hue, .saturation, .color, .luminosity, .clear, .copy, .sourceIn, .sourceOut, .sourceAtop, .destinationOver, .destinationIn, .destinationOut, .destinationAtop, .xor, .plusDarker, .plusLighter]
        XCTAssertEqual(cgBlends.map(\.rawValue), blends.map(\.rawValue))
        XCTAssertEqual([CGGradientDrawingOptions.drawsBeforeStartLocation, .drawsAfterEndLocation].map(\.rawValue), [LoomGradientDrawingOptions.drawsBeforeStartLocation, .drawsAfterEndLocation].map(\.rawValue))
        let cgAlphas: [CGImageAlphaInfo] = [.none, .premultipliedLast, .premultipliedFirst, .last, .first, .noneSkipLast, .noneSkipFirst, .alphaOnly]
        XCTAssertEqual(cgAlphas.map(\.rawValue), alphas.map(\.rawValue))
        let cgBitmaps: [CGBitmapInfo] = [.alphaInfoMask, .floatInfoMask, .floatComponents, .byteOrderMask, .byteOrderDefault, .byteOrder16Little, .byteOrder32Little, .byteOrder16Big, .byteOrder32Big]
        XCTAssertEqual(cgBitmaps.map(\.rawValue), bitmaps.map(\.rawValue))
        XCTAssertEqual(MemoryLayout<CGGlyph>.size, MemoryLayout<UInt16>.size)
    }
    #endif
}
