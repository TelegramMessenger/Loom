import Foundation
import LoomGeometry
@testable import LoomUICore
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class ImageTests: XCTestCase {
    private struct Format {
        let name: String
        let space: String
        let bitsPerPixel: Int
        let info: UInt32
        let bytes: [UInt8]
        let expected: [UInt8]
    }

    private let little32 = LoomBitmapInfo.byteOrder32Little.rawValue

    private var formats: [Format] {
        [
            Format(name: "BGRA premultiplied", space: LoomColorSpace.sRGB, bitsPerPixel: 32, info: LoomImageAlphaInfo.premultipliedFirst.rawValue | little32,
                   bytes: [10, 20, 200, 255, 0, 50, 100, 128, 0, 0, 0, 0, 255, 255, 255, 255],
                   expected: [10, 20, 200, 255, 0, 50, 100, 128, 0, 0, 0, 0, 255, 255, 255, 255]),
            Format(name: "RGBA premultiplied", space: LoomColorSpace.sRGB, bitsPerPixel: 32, info: LoomImageAlphaInfo.premultipliedLast.rawValue,
                   bytes: [200, 20, 10, 255, 100, 50, 0, 128, 0, 0, 0, 0, 255, 255, 255, 255],
                   expected: [10, 20, 200, 255, 0, 50, 100, 128, 0, 0, 0, 0, 255, 255, 255, 255]),
            Format(name: "ARGB straight", space: LoomColorSpace.sRGB, bitsPerPixel: 32, info: LoomImageAlphaInfo.first.rawValue,
                   bytes: [255, 200, 20, 10, 128, 200, 100, 0, 0, 90, 90, 90, 255, 255, 255, 255],
                   expected: [10, 20, 200, 255, 0, 50, 100, 128, 0, 0, 0, 0, 255, 255, 255, 255]),
            Format(name: "RGBX", space: LoomColorSpace.sRGB, bitsPerPixel: 32, info: LoomImageAlphaInfo.noneSkipLast.rawValue,
                   bytes: [200, 20, 10, 0, 100, 50, 0, 7, 0, 0, 0, 0, 255, 255, 255, 9],
                   expected: [10, 20, 200, 255, 0, 50, 100, 255, 0, 0, 0, 255, 255, 255, 255, 255]),
            Format(name: "RGB", space: LoomColorSpace.sRGB, bitsPerPixel: 24, info: LoomImageAlphaInfo.none.rawValue,
                   bytes: [200, 20, 10, 100, 50, 0, 0, 0, 0, 255, 255, 255],
                   expected: [10, 20, 200, 255, 0, 50, 100, 255, 0, 0, 0, 255, 255, 255, 255, 255]),
            Format(name: "gray", space: LoomColorSpace.genericGrayGamma2_2, bitsPerPixel: 8, info: LoomImageAlphaInfo.none.rawValue,
                   bytes: [0, 64, 192, 255],
                   expected: [0, 0, 0, 255, 64, 64, 64, 255, 192, 192, 192, 255, 255, 255, 255, 255]),
            Format(name: "gray and alpha", space: LoomColorSpace.genericGrayGamma2_2, bitsPerPixel: 16, info: LoomImageAlphaInfo.premultipliedLast.rawValue,
                   bytes: [0, 255, 64, 128, 0, 0, 255, 255],
                   expected: [0, 0, 0, 255, 64, 64, 64, 128, 0, 0, 0, 0, 255, 255, 255, 255]),
        ]
    }

    private func image(_ format: Format, rowPadding: Int = 0) -> LoomCoreImage? {
        let row = 2 * format.bitsPerPixel / 8
        var bytes: [UInt8] = []
        for y in 0 ..< 2 {
            bytes += format.bytes[y * row ..< (y + 1) * row]
            bytes += [UInt8](repeating: 0xEE, count: rowPadding)
        }
        return LoomCoreImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: format.bitsPerPixel, bytesPerRow: row + rowPadding, space: LoomColorSpace(name: format.space)!, bitmapInfo: LoomBitmapInfo(rawValue: format.info), provider: LoomDataProvider(data: Data(bytes))!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    func testEveryFormatConvertsToPremultipliedBGRA() throws {
        for format in formats {
            let converted = try XCTUnwrap(image(format)?.premultipliedBGRA(), format.name)
            XCTAssertEqual(converted, format.expected, format.name)
            XCTAssertEqual(image(format, rowPadding: 3)?.premultipliedBGRA(), format.expected, "\(format.name), padded rows")
        }
    }

    func testTheImageKeepsWhatItWasGiven() throws {
        let format = formats[0]
        let made = try XCTUnwrap(image(format, rowPadding: 4))
        XCTAssertEqual([made.width, made.height, made.bitsPerComponent, made.bitsPerPixel, made.bytesPerRow], [2, 2, 8, 32, 12])
        XCTAssertEqual(made.alphaInfo, .premultipliedFirst)
        XCTAssertEqual(made.bitmapInfo.intersection(.byteOrderMask), .byteOrder32Little)
        XCTAssertEqual(made.colorSpace?.name, LoomColorSpace.sRGB)
        XCTAssertEqual(made.dataProvider?.data.count, 24)
    }

    func testDataShorterThanItsRowsIsNotDrawn() throws {
        let made = try XCTUnwrap(LoomCoreImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8, space: LoomColorSpace(name: LoomColorSpace.sRGB)!, bitmapInfo: LoomBitmapInfo(rawValue: LoomImageAlphaInfo.premultipliedLast.rawValue), provider: LoomDataProvider(data: Data(count: 15))!, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
        XCTAssertNil(made.premultipliedBGRA())
    }

    private struct Shape {
        let width: Int
        let bitsPerComponent: Int
        let bitsPerPixel: Int
        let bytesPerRow: Int
        let alpha: LoomImageAlphaInfo
    }

    private let shapes = [
        Shape(width: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8, alpha: .premultipliedLast),
        Shape(width: 0, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8, alpha: .premultipliedLast),
        Shape(width: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 7, alpha: .premultipliedLast),
        Shape(width: 2, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: 8, alpha: .premultipliedLast),
        Shape(width: 2, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: 8, alpha: .none),
        Shape(width: 2, bitsPerComponent: 3, bitsPerPixel: 12, bytesPerRow: 8, alpha: .none),
    ]

    func testTheInitializerRefusesWhatCannotBeRead() {
        let space = LoomColorSpace(name: LoomColorSpace.sRGB)!
        let made = shapes.map { shape in
            LoomCoreImage(width: shape.width, height: 2, bitsPerComponent: shape.bitsPerComponent, bitsPerPixel: shape.bitsPerPixel, bytesPerRow: shape.bytesPerRow, space: space, bitmapInfo: LoomBitmapInfo(rawValue: shape.alpha.rawValue), provider: LoomDataProvider(data: Data(count: 16))!, decode: nil, shouldInterpolate: true, intent: .defaultIntent) != nil
        }
        XCTAssertEqual(made, [true, false, false, false, true, false])
    }

    #if canImport(CoreGraphics)
    func testTheInitializerRefusesWhatCoreGraphicsRefuses() {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let made = shapes.map { shape in
            CGImage(width: shape.width, height: 2, bitsPerComponent: shape.bitsPerComponent, bitsPerPixel: shape.bitsPerPixel, bytesPerRow: shape.bytesPerRow, space: space, bitmapInfo: CGBitmapInfo(rawValue: shape.alpha.rawValue), provider: CGDataProvider(data: Data(count: 16) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent) != nil
        }
        XCTAssertEqual(made, [true, false, false, false, true, false])
    }

    func testEveryFormatDrawsAsCoreGraphicsDrawsIt() throws {
        for format in formats {
            let row = 2 * format.bitsPerPixel / 8
            let space = CGColorSpace(name: format.space as CFString)!
            let source = try XCTUnwrap(CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: format.bitsPerPixel, bytesPerRow: row, space: space, bitmapInfo: CGBitmapInfo(rawValue: format.info), provider: CGDataProvider(data: Data(format.bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent), format.name)
            let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            context.setBlendMode(.copy)
            context.draw(source, in: CGRect(x: 0, y: 0, width: 2, height: 2))
            let drawn = Array(try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data)
            let converted = try XCTUnwrap(image(format)?.premultipliedBGRA(), format.name)
            for (index, (a, b)) in zip(drawn, converted).enumerated() {
                XCTAssertEqual(Int(a), Int(b), accuracy: 1, "\(format.name), byte \(index): \(drawn) against \(converted)")
            }
        }
    }
    #endif

    #if os(Windows)
    private let bitmap = Data([0x42, 0x4D, 62, 0, 0, 0, 0, 0, 0, 0, 54, 0, 0, 0, 40, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 1, 0, 24, 0]
        + [UInt8](repeating: 0, count: 24) + [0, 255, 0, 255, 0, 0, 0, 0])

    func testABitmapFileIsDecoded() throws {
        let image = try XCTUnwrap(LoomCoreImage(encoded: bitmap))
        XCTAssertEqual(image.width, 2)
        XCTAssertEqual(image.height, 1)
        XCTAssertEqual(image.premultipliedBGRA(), [0, 255, 0, 255, 255, 0, 0, 255])
    }

    func testPicturesAreDecodedOnManyThreadsAtOnce() {
        let bitmap = bitmap
        let lock = NSLock()
        var decoded = 0
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            let image = LoomCoreImage(encoded: bitmap)
            lock.lock()
            if image?.premultipliedBGRA() == [0, 255, 0, 255, 255, 0, 0, 255] { decoded += 1 }
            lock.unlock()
        }
        XCTAssertEqual(decoded, 64)
    }

    func testAFileThatIsNotAPictureIsNotDecoded() {
        XCTAssertNil(LoomCoreImage(encoded: Data()))
        XCTAssertNil(LoomCoreImage(encoded: Data("not a picture".utf8)))
        XCTAssertNil(LoomCoreImage(encoded: bitmap.prefix(20)))
    }
    #endif
}
