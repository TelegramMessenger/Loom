import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI

final class ThemeImagesPortableTests: XCTestCase {
    private final class Provider {
        let pixel: LoomPixelImage = {
            #if canImport(CoreGraphics)
            let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            return ctx.makeImage()!
            #else
            return LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [20, 40, 60, 255])!
            #endif
        }()
        private let lock = NSLock()
        private var recordedCalls: [String] = []
        private var active = 0
        private var overlap = false
        var beforeGenerate: ((String) -> Void)?

        var calls: [String] {
            lock.lock()
            defer { lock.unlock() }
            return recordedCalls
        }

        var overlapped: Bool {
            lock.lock()
            defer { lock.unlock() }
            return overlap
        }

        func image(_ name: String) -> LoomPixelImage? {
            lock.lock()
            recordedCalls.append(name)
            active += 1
            if active > 1 { overlap = true }
            lock.unlock()
            beforeGenerate?(name)
            lock.lock()
            active -= 1
            lock.unlock()
            return name.hasPrefix("missing") ? nil : pixel
        }
    }

    func testNamesPreserveDeclarationOrderAndIgnoreDynamicNames() throws {
        let document = try LoomCompiler.compile("""
        state custom = "icon.dynamic"
        component Option(icon) { Image(icon) }
        VStack {
            Image("icon.logo")
            Option(icon: "icon.option")
            Image("icon.logo")
            Option(icon: "icon.option")
            Image(custom)
            Image("")
        }
        """)
        XCTAssertEqual(LoomThemeImages.names(in: document), ["icon.logo", "icon.option"])
        XCTAssertEqual(LoomThemeImages.names(in: document), ["icon.logo", "icon.option"])
    }

    func testAllImageKeysAndDocumentMutationInvalidateNameCache() {
        var document = Document(nodes: [
            Node(kind: .image, props: [Prop(.image, .constant(.string("first"))), Prop(.checkmark, .constant(.string("selected")))]),
            Node(kind: .image, props: [Prop(.cancelIcon, .constant(.string("cancel"))), Prop(.image, .constant(.string("first")))])
        ])
        XCTAssertEqual(LoomThemeImages.names(in: document), ["first", "selected", "cancel"])
        document.nodes.append(Node(kind: .image, props: [Prop(.image, .constant(.string("last")))]))
        XCTAssertEqual(LoomThemeImages.names(in: document), ["first", "selected", "cancel", "last"])
    }

    func testPrefetchCachesImagesAndMissesUntilTheNextBatch() {
        let provider = Provider()
        let store = LoomThemeImages(provider.image)
        store.prefetch(["icon.a", "missing.a", "icon.a"])
        XCTAssertTrue(store.image("icon.a") === provider.pixel)
        XCTAssertNil(store.image("missing.a"))
        XCTAssertEqual(store.landedCount, 2)
        store.prefetch(["icon.a", "missing.a"])
        XCTAssertTrue(store.image("icon.a") === provider.pixel)
        XCTAssertNil(store.image("missing.a"))
        XCTAssertEqual(provider.calls.sorted(), ["icon.a", "missing.a"])

        store.prefetch(["icon.b"])
        XCTAssertTrue(store.image("icon.b") === provider.pixel)
        XCTAssertEqual(store.landedCount, 1)
        XCTAssertTrue(store.image("icon.a") === provider.pixel)
        XCTAssertEqual(provider.calls.filter { $0 == "icon.a" }.count, 2)
        XCTAssertFalse(provider.overlapped)
    }

    func testVisibleLookupClaimsQueuedWorkAndSerializesProvider() throws {
        let provider = Provider()
        let store = LoomThemeImages(provider.image)
        let names = (0..<20).map { "icon.\($0)" }
        let started = DispatchSemaphore(value: 0)
        provider.beforeGenerate = { [weak store] name in
            if name == names[0] {
                started.signal()
                _ = store?.waitForVisibleWaiter()
            }
        }
        store.prefetch(names)
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(store.image(names[19]) === provider.pixel)
        let index = try XCTUnwrap(provider.calls.firstIndex(of: names[19]))
        XCTAssertLessThanOrEqual(index, 1)
        for name in names { XCTAssertTrue(store.image(name) === provider.pixel) }
        XCTAssertEqual(provider.calls.sorted(), names.sorted())
        XCTAssertFalse(provider.overlapped)
    }
}
