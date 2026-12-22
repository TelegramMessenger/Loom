import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class PortableIconThemeTests: XCTestCase {
    private let square = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d="M0 0h20v20H0z"/></svg>"#
    private let corner = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"8\" viewBox=\"0 0 10 8\"><rect x=\"1\" y=\"1\" width=\"8\" height=\"6\" fill=\"#3366cc\"/></svg>"

    private func vector(_ svg: String) throws -> LoomVector {
        try LoomSVG.compile(svg).vector
    }

    private func table(_ icons: [String: String]) throws -> LoomVectorTable {
        var entries: [LoomVectorTable.Entry] = []
        for (name, svg) in icons.sorted(by: { $0.key < $1.key }) {
            entries.append(LoomVectorTable.Entry(name: name, vector: try vector(svg)))
        }
        return try LoomVectorTable(bytes: LoomVectorTable.encode(entries), limits: .skinIcon)
    }

    func testSolidColorDetectsUniformFillsAndRejectsMixedPaint() throws {
        let solid = try vector(corner)
        XCTAssertEqual(LoomIconRaster.solidColor(solid.content), 0x3366_ccff)
        let mixed = try vector("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"8\" viewBox=\"0 0 10 8\"><rect x=\"0\" y=\"0\" width=\"4\" height=\"8\" fill=\"#ff0000\"/><rect x=\"4\" y=\"0\" width=\"6\" height=\"8\" fill=\"#00ff00\"/></svg>")
        XCTAssertNil(LoomIconRaster.solidColor(mixed.content))
        let clear = try vector("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"8\" viewBox=\"0 0 10 8\"><rect x=\"1\" y=\"1\" width=\"8\" height=\"6\" fill=\"#3366cc00\"/></svg>")
        XCTAssertEqual(LoomIconRaster.solidColor(clear.content), 0x0000_00ff)
    }

    func testPixelSizeRejectsOverflowAndAcceptsTheEdge() {
        XCTAssertNil(LoomIconRaster.pixelSize(size: CGSize(width: CGFloat.infinity, height: 4), scale: 2))
        XCTAssertNil(LoomIconRaster.pixelSize(size: CGSize(width: 2048.01, height: 4), scale: 2))
        XCTAssertNil(LoomIconRaster.pixelSize(size: CGSize(width: 10, height: 8), scale: 0))
        XCTAssertNil(LoomIconRaster.pixelSize(size: CGSize(width: 10, height: 8), scale: 9))
        XCTAssertEqual(LoomIconRaster.pixelSize(size: CGSize(width: 2047.75, height: 4), scale: 2)?.width, 4096)
        XCTAssertEqual(LoomIconRaster.pixelSize(size: CGSize(width: 10, height: 8), scale: 2)?.height, 16)
    }

    func testIconRasterCachesHitsAndHonorsLimits() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector(corner)
        let first = try XCTUnwrap(raster.bitmap(v, scale: 2))
        let again = try XCTUnwrap(raster.bitmap(v, scale: 2))
        XCTAssertEqual(first.image.width, again.image.width)
        XCTAssertEqual(first.image.height, again.image.height)
        XCTAssertTrue(first.isMask)
        XCTAssertEqual(raster.statistics.hits, 1)
        XCTAssertEqual(raster.statistics.misses, 1)
        XCTAssertNotNil(raster.image(v, scale: 2, tint: LoomTheme.rgb(0xff0000)))
        XCTAssertEqual(raster.statistics.misses, 1)
        raster.removeAll()
        XCTAssertEqual(raster.statistics.count, 0)
        XCTAssertEqual(raster.statistics.bytes, 0)
    }

    func testIconRasterDrawsTheShapeAndTintsOnDemand() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector(corner)
        let bitmap = try XCTUnwrap(raster.bitmap(v, scale: 1))
        XCTAssertEqual(bitmap.image.width, 10)
        XCTAssertEqual(bitmap.image.height, 8)
        XCTAssertEqual(bitmap.image.pixels[0], 0)
        let mid = 4 * bitmap.image.bytesPerRow + 5
        XCTAssertGreaterThan(bitmap.image.pixels[mid], 0)
        let colored = try XCTUnwrap(bitmap.colored())
        XCTAssertEqual(colored.bitsPerPixel, 32)
        XCTAssertGreaterThan(colored.pixels[4 * colored.bytesPerRow + 5 * 4 + 3], 0)
    }

    func testIconSetLoadsTablesLooksUpNamesAndKeepsIdentity() throws {
        let first = LoomIconSet(table: try table(["search": square, "gear": corner]))
        let second = LoomIconSet(table: try table(["search": square]))
        XCTAssertNotEqual(first.identity, second.identity)
        XCTAssertEqual(first.names, ["gear", "search"])
        XCTAssertTrue(first.contains("search"))
        XCTAssertFalse(first.contains("missing"))
        XCTAssertNotNil(first.vector(named: "gear"))
        XCTAssertNil(first.vector(named: "missing"))
        XCTAssertEqual(first.cachedImages, 0)
        XCTAssertThrowsError(try LoomIconSet(bytes: Array("LVT2".utf8) + [1, 0, 0, 0]))
        XCTAssertThrowsError(try LoomIconSet(bytes: Array(repeating: 0, count: LoomVectorTable.maxIconSetBytes + 1)))
    }

    func testLinearGrayConvertsChromaticPixelsAndKeepsNeutrals() {
        XCTAssertEqual(LoomLinearGray.decode(0), 0, accuracy: 0.0001)
        XCTAssertEqual(LoomLinearGray.encode(0), 0, accuracy: 0.0001)
        XCTAssertEqual(LoomLinearGray.gray(255, 255, 255, 255), 255)
        XCTAssertEqual(LoomLinearGray.gray(0, 0, 0, 255), 0)
        var bytes: [UInt8] = [
            0, 0, 255, 255,
            10, 10, 10, 255,
            0, 0, 0, 0,
            40, 80, 120, 128,
        ]
        XCTAssertTrue(LoomLinearGray.convert(&bytes, width: 4, height: 1, row: 16))
        XCTAssertEqual(bytes[4], 10)
        XCTAssertEqual(bytes[5], 10)
        XCTAssertEqual(bytes[6], 10)
        XCTAssertEqual(bytes[8], 0)
        XCTAssertEqual(bytes[11], 0)
        XCTAssertEqual(bytes[12], bytes[13])
        XCTAssertEqual(bytes[13], bytes[14])
        XCTAssertEqual(bytes[15], 128)
        XCTAssertFalse(LoomLinearGray.convert(&bytes, width: 4, height: 1, row: 8))
        let image = LoomPixelImage(width: 2, height: 1, bytesPerRow: 8, pixels: [0, 0, 255, 255, 9, 9, 9, 255])!
        let gray = LoomLinearGray.image(image)
        XCTAssertEqual(gray.pixels[4], gray.pixels[5])
        XCTAssertEqual(gray.pixels[5], gray.pixels[6])
        XCTAssertEqual(gray.pixels[7], 255)
    }

    func testLinearProgressParsesOptionsAndPlayback() {
        let options = LoomLinearOptions(.record([
            "align": .string("center"),
            "round": .bool(true),
            "radius": .double(3),
            "minimum": .bool(true),
            "fetching": .double(0.4),
            "preview": .double(0.8),
            "scrubber": .string("knob"),
            "live": .bool(false),
            "scrubUsesControlWidth": .bool(true),
            "ranges": .list([.list([.double(0.1), .double(0.3)]), .list([.double(0.5), .double(0.2)])]),
        ]))
        XCTAssertEqual(options.align, .center)
        XCTAssertTrue(options.round)
        XCTAssertEqual(options.radius, 3)
        XCTAssertTrue(options.minimum)
        XCTAssertEqual(options.fetching, 0.4)
        XCTAssertEqual(options.preview, 0.8)
        XCTAssertEqual(options.scrubber, "knob")
        XCTAssertFalse(options.live)
        XCTAssertTrue(options.scrubUsesControlWidth)
        XCTAssertEqual(options.ranges, [0.1..<0.3])
        XCTAssertNil(LoomLinearOptions.playback(.record(["duration": .int(10), "seek": .double(1e300)]))?.seek)
        XCTAssertEqual(LoomLinearOptions.playback(.record(["duration": .int(10), "seek": .double(2.9)]))?.seek, 2)
        XCTAssertEqual(LoomLinearOptions.playback(.record(["duration": .double(4), "offset": .double(1), "speed": .double(2)]))?.speed, 2)
        XCTAssertNil(LoomLinearOptions.playback(.null))
    }

    func testLinearProgressGeometryHitTestingAndPlaybackDecisions() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 20)
        let insets = Insets(top: 0, leading: 10, bottom: 0, trailing: 10)
        let bottom = LoomLinearLayout.containerFrame(bounds: bounds, insets: insets, height: 4, align: .bottom, scale: 2)
        XCTAssertEqual(bottom, CGRect(x: 10, y: 16, width: 80, height: 4))
        let center = LoomLinearLayout.containerFrame(bounds: bounds, insets: insets, height: 4, align: .center, scale: 2)
        XCTAssertEqual(center.minY, 8)
        XCTAssertEqual(LoomLinearLayout.fraction(atX: 10, bounds: bounds, insets: insets, height: 4, align: .bottom, scale: 2), 0)
        XCTAssertEqual(LoomLinearLayout.fraction(atX: 90, bounds: bounds, insets: insets, height: 4, align: .bottom, scale: 2), 1)
        XCTAssertEqual(LoomLinearLayout.fraction(atX: 50, bounds: bounds, insets: insets, height: 4, align: .bottom, scale: 2), 0.5)
        var options = LoomLinearOptions(.null)
        options.scrubUsesControlWidth = true
        XCTAssertEqual(LoomLinearLayout.scrubFraction(atX: 50, bounds: bounds, insets: insets, height: 4, options: options, scale: 2), 0.5)
        XCTAssertEqual(LoomLinearLayout.floor(1.26, 2), 1)
        XCTAssertEqual(LoomLinearLayout.progressWidth(containerWidth: 80, value: 0.5, height: 4, minimum: true, scale: 2), 40)
        XCTAssertEqual(LoomLinearLayout.progressWidth(containerWidth: 80, value: 0, height: 4, minimum: true, scale: 2), 4)
        XCTAssertTrue(LoomLinearLayout.previewHidden(preview: 0.2, value: 0.4))
        XCTAssertFalse(LoomLinearLayout.previewHidden(preview: 0.8, value: 0.4))
        XCTAssertEqual(LoomLinearLayout.visibleRanges([0.1..<0.3, 0.6..<0.9], value: 0.2), [0.1..<0.3])
        options.ranges = [0.1..<0.3]
        options.preview = 0.5
        XCTAssertFalse(LoomLinearLayout.keepsPlaybackLayout(options: options, from: 0.2, to: 0.4))
        XCTAssertTrue(LoomLinearLayout.keepsPlaybackLayout(options: options, from: 0.6, to: 0.7))
        let applied = LoomLinearLayout.Applied(seek: 1, duration: 10, begin: 0, offset: 0, speed: 1, width: 80, scrubber: .zero)
        let next = LoomLinearLayout.Applied(seek: 1, duration: 10, begin: 0, offset: 0.1, speed: 1, width: 80, scrubber: .zero)
        XCTAssertFalse(LoomLinearLayout.shouldRestart(applied: applied, attached: true, next: next))
        XCTAssertTrue(LoomLinearLayout.finished(applied, now: 10))
        XCTAssertFalse(LoomLinearLayout.finished(applied, now: 9))
    }

    func testThemeLookupShadeMixFilterAndIdentity() {
        var theme = LoomTheme.light
        XCTAssertEqual(theme.color(nil, default: "text").alpha, 1)
        XCTAssertNotNil(theme.colorOrNil(.token("accent")))
        XCTAssertNil(theme.colorOrNil(.token("missing")))
        XCTAssertNotNil(theme.colorOrNil(.token("accent.darker")))
        XCTAssertNotNil(theme.colorOrNil(.token("accent.lighter")))
        let mixed = theme.color(ColorRef(.string("accent+white~0.5")), default: "clear")
        XCTAssertGreaterThan(mixed.red, 0)
        let filtered = LoomColorFilter(saturation: 0, tint: 0xff0000)
        XCTAssertFalse(filtered.isIdentity)
        XCTAssertEqual(filtered.matrix.count, 3)
        let applied = filtered.apply(LoomTheme.rgb(0x00ff00))
        XCTAssertGreaterThan(applied.red, applied.green)
        XCTAssertTrue(LoomColorFilter().isIdentity)
        let before = theme.identity
        theme.colors["accent"] = LoomTheme.rgb(0xff0000)
        XCTAssertNotEqual(theme.identity, before)
        XCTAssertTrue(theme.samePalette(theme))
        XCTAssertFalse(theme.samePalette(.dark))
        XCTAssertEqual(LoomTheme.weight("semibold"), .semibold)
        XCTAssertEqual(LoomTheme.weight("nope"), .regular)
        var styled = LoomTheme.light
        LoomThemeStyle(colors: ["accent": LoomTheme.rgb(0x112233)], fontSizes: ["body": 15]).apply(to: &styled)
        XCTAssertEqual(styled.colors["accent"]?.red ?? 0, CGFloat(0x11) / 255, accuracy: 0.001)
        XCTAssertEqual(styled.fontSizes["body"]?.0, 15)
        XCTAssertEqual(LoomTheme.hsb([1, 0, 0, 1])[0], 0, accuracy: 0.0001)
        XCTAssertEqual(LoomTheme.rgb(hue: 0, saturation: 1, brightness: 1)[0], 1, accuracy: 0.0001)
    }

    func testThemeDocumentTokensAndFontSelection() {
        var theme = LoomTheme.light
        theme.nativeFonts["body"] = LoomFont.systemFont(ofSize: 13)
        let meta = LoomRecord(["tokens": .record(["accent": .string("#ff0000")])])
        XCTAssertTrue(LoomTheme.usesDocumentTokens(meta))
        let applied = theme.applyingDocumentTokens(meta)
        XCTAssertEqual(applied.color(.token("accent"), default: "clear").red, 1, accuracy: 0.001)
        XCTAssertEqual(theme.font(FontSpec(style: "body", size: 13, weight: nil)).pointSize, 13)
        XCTAssertEqual(theme.font(FontSpec(style: "body", size: 400, weight: "bold")).pointSize, 200)
        XCTAssertEqual(LoomFontFamily.current.id, "system")
        XCTAssertEqual(FontSize.text, 13)
        XCTAssertNotNil(LoomTheme.dark.colors["systemBlue"])
    }

    func testThemeImagesCachePrefetchAndDocumentNames() throws {
        let source = """
        VStack(spacing: 4) {
            Image("icon.logo").frame(width: 40, height: 40)
            Image("symbol:a:18:accent")
            Image("symbol:a:18:accent")
            Image("")
        }
        """
        let names = LoomThemeImages.names(in: try LoomCompiler.compile(source))
        XCTAssertEqual(names, ["icon.logo", "symbol:a:18:accent"])
        var calls: [String] = []
        let pixel = LoomPixelImage(width: 2, height: 2, bytesPerRow: 8, pixels: Array(repeating: 255, count: 16))
        let store = LoomThemeImages { name in
            calls.append(name)
            return name.hasPrefix("icon.") || name.hasPrefix("symbol:") ? pixel : nil
        }
        store.prefetch(names)
        for name in names { XCTAssertNotNil(store.image(name)) }
        let before = calls.count
        store.prefetch(names)
        for name in names { XCTAssertNotNil(store.image(name)) }
        XCTAssertEqual(calls.count, before)
        XCTAssertEqual(store.landedCount, 2)
        store.prefetch(["icon.other"])
        XCTAssertNotNil(store.image("icon.other"))
        XCTAssertEqual(store.landedCount, 1)
        XCTAssertNil(store.image("missing"))
    }

    func testThemeReaderComponentsKeysAndListeners() {
        let theme = LoomTheme.light
        XCTAssertEqual(LoomThemeRead.key(theme), .int(theme.identity))
        XCTAssertEqual(LoomThemeRead.backingScale(2), .double(2))
        let text = LoomThemeRead.colorComponents(.string("text"), theme: theme)
        XCTAssertEqual(text.asList?.count, 4)
        XCTAssertEqual(text.asList?.first?.asDouble, 0)
        let pair = LoomThemeRead.colorComponents(.list([.string("accent"), .string("missing")]), theme: theme)
        XCTAssertEqual(pair.asList?.count, 2)
        XCTAssertEqual(pair.asList?.last, .null)
        XCTAssertEqual(LoomThemeRead.colorComponents(.list(Array(repeating: .string("text"), count: 65)), theme: theme), .null)
        XCTAssertEqual(LoomThemeRead.colorComponents(.string("nosuchtoken"), theme: theme), .null)
        let listeners = LoomThemeListeners()
        var hits = 0
        let stop = listeners.observe { hits += 1 }
        listeners.notify()
        XCTAssertEqual(hits, 1)
        stop()
        listeners.notify()
        XCTAssertEqual(hits, 1)
        XCTAssertEqual(listeners.count, 0)
    }
}
