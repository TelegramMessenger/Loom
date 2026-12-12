import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ImageIdentityHandoffTests: XCTestCase {
    private final class Source: LoomImageSource {
        var synchronous: Set<String> = []
        var cancellable = true
        var duringLoad: (() -> Void)?
        var held: [String: (CGImage?, Bool) -> Void] = [:]

        func handles(_ name: String) -> Bool { name.hasPrefix("item:") }

        func contentIdentity(_ name: String) -> String { String(name.split(separator: "@").first ?? "") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            duringLoad?()
            if synchronous.contains(name) {
                update(FakeImageSource.image(name), false)
                return nil
            }
            held[name] = update
            return cancellable ? LoomImageRequest {} : nil
        }
    }

    private let document = """
    state still = false
    state name = "item:1@a"
    VStack {
        if still {
            Image(name).frame(width: 40, height: 40)
        } else {
            ZStack(alignment: .topLeading) {
                Image(name).frame(width: 40, height: 40)
                Rect().background("#00000066").frame(width: 10, height: 10)
            }.frame(width: 40, height: 40).clip()
        }
    }
    """

    private func imageLayer(_ view: LoomView) -> CALayer? {
        var found: CALayer?
        view.runtime.root.forEachDescendant { element in
            if found == nil, element.kind == .image { found = element.renderObject as? CALayer }
        }
        return found
    }

    private func view(_ images: Source) throws -> LoomView {
        _ = NSApplication.shared
        let view = LoomView(document: try LoomCompiler.compile(document), frame: NSRect(x: 0, y: 0, width: 100, height: 100), images: images)
        view.updateNow()
        return view
    }

    func testFlattenedRowDropsTheOldImageWhenItsNameClearsOrItsContainerHides() throws {
        let images = FakeImageSource()
        let doc = try LoomCompiler.compile("""
        state name = "peer:1"
        state hide = false
        ScrollView {
            List {
                for i in [1] key i {
                    HStack {
                        VStack {
                            Image(name).frame(width: 36, height: 36).id("avatar")
                        }.hidden(hide)
                        Image("peer:2").frame(width: 36, height: 36).id("other")
                    }.frame(height: 44).fillWidth()
                }
            }
        }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 180, height: 100), images: images)
        view.updateNow()
        let avatar = try XCTUnwrap(view.element(id: "avatar"))
        let layer = try XCTUnwrap(avatar.renderObject as? ImageLayer)
        let row = try XCTUnwrap(layer.superlayer as? FlatLayer)
        let other = try XCTUnwrap(view.element(id: "other")?.renderObject as? ImageLayer)
        let first = try XCTUnwrap(images.loads.first { $0.name == "peer:1" })
        XCTAssertTrue(layer.contents as AnyObject? === FakeImageSource.image("peer:1"))
        view.runtime.set("name", .string(""))
        view.updateNow()
        XCTAssertNil(layer.superlayer)
        XCTAssertNil(avatar.renderObject)
        XCTAssertEqual(images.live, 1)
        XCTAssertEqual(images.cancelled, ["peer:1"])
        view.runtime.set("name", .string("peer:3"))
        view.updateNow()
        let replacement = try XCTUnwrap(avatar.renderObject as? ImageLayer)
        first.update(FakeImageSource.image("peer:1"), true)
        XCTAssertTrue(replacement.contents as AnyObject? === FakeImageSource.image("peer:3"))
        view.runtime.set("hide", .bool(true))
        view.updateNow()
        XCTAssertNil(replacement.superlayer)
        XCTAssertNil(avatar.renderObject)
        XCTAssertEqual(images.live, 1)
        XCTAssertTrue(other.superlayer === row)
        XCTAssertTrue(other.contents as AnyObject? === FakeImageSource.image("peer:2"))
        view.runtime.set("hide", .bool(false))
        view.updateNow()
        XCTAssertTrue((avatar.renderObject as? ImageLayer)?.contents as AnyObject? === FakeImageSource.image("peer:3"))
        XCTAssertEqual(images.loads.filter { $0.name == "peer:2" }.count, 1)
    }

    func testNewlyLoadedImageStaysBehindTheExistingForegroundInAFlattenedRow() throws {
        let images = FakeImageSource()
        let doc = try LoomCompiler.compile("""
        state background = ""
        ScrollView {
            List {
                for i in [1] key i {
                    ZStack {
                        Image(background).frame(width: 40, height: 40).id("back")
                        Image("peer:2").frame(width: 16, height: 16).id("front")
                    }.frame(width: 40, height: 40)
                }
            }
        }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 180, height: 100), images: images)
        view.updateNow()
        let front = try XCTUnwrap(view.element(id: "front")?.renderObject as? ImageLayer)
        let row = try XCTUnwrap(front.superlayer as? FlatLayer)
        view.runtime.set("background", .string("peer:1"))
        view.updateNow()
        let back = try XCTUnwrap(view.element(id: "back")?.renderObject as? ImageLayer)
        XCTAssertEqual(row.sublayers, [back, front])
        XCTAssertEqual(images.loads.map(\.name), ["peer:2", "peer:1"])
    }

    func testAListRowThatIsAnImageStaysAttachedAcrossAnUpdate() throws {
        let images = FakeImageSource()
        let doc = try LoomCompiler.compile("""
        state name = "peer:1"
        ScrollView {
            List { for i in [1] key i { Image(name).frame(width: 36, height: 36).id("avatar") } }
        }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 180, height: 100), images: images)
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "avatar")?.renderObject as? ImageLayer)
        XCTAssertNotNil(layer.superlayer?.superlayer)
        view.runtime.set("name", .string("peer:2"))
        view.updateNow()
        XCTAssertTrue(view.element(id: "avatar")?.renderObject === layer)
        XCTAssertTrue(layer.contents as AnyObject? === FakeImageSource.image("peer:2"))
        XCTAssertNotNil(layer.superlayer?.superlayer)
    }

    func testChangingProviderDoesNotOfferThePreviousProvidersAvatar() throws {
        let first = FakeImageSource()
        let second = FakeImageSource()
        second.synchronous = false
        second.keepsShown = true
        let doc = try LoomCompiler.compile("""
        VStack { Image("peer:1").frame(width: 36, height: 36).id("avatar") }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 180, height: 100), images: first)
        view.updateNow()
        let previous = try XCTUnwrap(first.loads.first)
        XCTAssertTrue((view.element(id: "avatar")?.renderObject as? ImageLayer)?.contents as AnyObject? === FakeImageSource.image("peer:1"))
        view.images = second
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "avatar")?.renderObject as? ImageLayer)
        XCTAssertEqual(first.cancelled, ["peer:1"])
        XCTAssertEqual(second.loads.count, 1)
        XCTAssertNil(second.shown.first ?? nil)
        XCTAssertNil(layer.contents)
        previous.update(FakeImageSource.image("late"), true)
        XCTAssertNil(layer.contents)
        let image = FakeImageSource.image("replacement")
        try XCTUnwrap(second.loads.first).update(image, false)
        XCTAssertTrue(layer.contents as AnyObject? === image)
    }

    func testAViewCreatedDuringAnImageLoadCannotTakeTheOuterViewsHandoff() throws {
        let outerSource = Source()
        outerSource.synchronous = ["item:1@a"]
        let outer = try view(outerSource)
        let innerSource = Source()
        let doc = try LoomCompiler.compile(document)
        var inner: LoomView?
        outerSource.duringLoad = {
            let nested = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 100, height: 100), images: innerSource)
            nested.updateNow()
            inner = nested
        }
        outer.runtime.set("still", .bool(true))
        outer.runtime.set("name", .string("item:2@a"))
        outer.updateNow()
        let nested = try XCTUnwrap(inner)
        let layer = try XCTUnwrap(imageLayer(nested))
        XCTAssertNil(layer.contents)
        let actual = FakeImageSource.image("nested")
        try XCTUnwrap(innerSource.held["item:1@a"])(actual, false)
        XCTAssertTrue(layer.contents as AnyObject? === actual)
        XCTAssertNil(imageLayer(outer)?.contents)
    }

    func testARecreatedImageKeepsTheSameContentUntilItsNewNameLoads() throws {
        let images = Source()
        images.synchronous = ["item:1@a"]
        let view = try view(images)
        let before = try XCTUnwrap(imageLayer(view))
        XCTAssertTrue(before.contents as! CGImage === FakeImageSource.image("item:1@a"))

        view.runtime.set("still", .bool(true))
        view.runtime.set("name", .string("item:1@b"))
        view.updateNow()
        let after = try XCTUnwrap(imageLayer(view))
        XCTAssertTrue(after.contents as! CGImage === FakeImageSource.image("item:1@a"), "no blank frame while the same content reloads under its new name")
        XCTAssertTrue(view.renderer.imageHandoff.isEmpty)

        try XCTUnwrap(images.held["item:1@b"])(FakeImageSource.image("item:1@b"), false)
        XCTAssertTrue(after.contents as! CGImage === FakeImageSource.image("item:1@b"))
    }

    func testARecreatedImageOfOtherContentStartsEmpty() throws {
        let images = Source()
        images.synchronous = ["item:1@a"]
        let view = try view(images)
        XCTAssertNotNil(imageLayer(view)?.contents)

        view.runtime.set("still", .bool(true))
        view.runtime.set("name", .string("item:2@a"))
        view.updateNow()
        let after = try XCTUnwrap(imageLayer(view))
        XCTAssertNil(after.contents)
        try XCTUnwrap(images.held["item:2@a"])(FakeImageSource.image("item:2@a"), false)
        XCTAssertTrue(after.contents as! CGImage === FakeImageSource.image("item:2@a"))
    }

    func testAnAvatarFadeStopsWhenTheLayerChangesPeer() throws {
        let images = Source()
        let view = try view(images)
        let layer = try XCTUnwrap(imageLayer(view))
        let deliver = try XCTUnwrap(images.held["item:1@a"])
        deliver(FakeImageSource.image("preview"), false)
        deliver(FakeImageSource.image("item:1@a"), true)
        XCTAssertNotNil(layer.animation(forKey: "contents"))
        view.runtime.set("name", .string("item:1@b"))
        view.updateNow()
        XCTAssertNotNil(layer.animation(forKey: "contents"))
        view.runtime.set("name", .string("item:2@a"))
        view.updateNow()
        XCTAssertTrue(imageLayer(view) === layer)
        XCTAssertNil(layer.contents)
        XCTAssertNil(layer.animation(forKey: "contents"))
        try XCTUnwrap(images.held["item:2@a"])(FakeImageSource.image("item:2@a"), false)
        XCTAssertTrue(layer.contents as AnyObject? === FakeImageSource.image("item:2@a"))
    }

    func testClearingAnAvatarStopsItsFadeAndAllowsTheSameNameToReload() throws {
        let images = Source()
        let view = try view(images)
        let layer = try XCTUnwrap(imageLayer(view))
        let deliver = try XCTUnwrap(images.held.removeValue(forKey: "item:1@a"))
        deliver(FakeImageSource.image("item:1@a"), true)
        XCTAssertNotNil(layer.animation(forKey: "contents"))
        view.runtime.set("name", .string(""))
        view.updateNow()
        XCTAssertNil(layer.contents)
        XCTAssertNil(layer.animation(forKey: "contents"))
        view.runtime.set("name", .string("item:1@a"))
        view.updateNow()
        deliver(FakeImageSource.image("preview"), false)
        XCTAssertNil(layer.contents)
        try XCTUnwrap(images.held["item:1@a"])(FakeImageSource.image("item:1@a"), false)
        XCTAssertTrue(layer.contents as AnyObject? === FakeImageSource.image("item:1@a"))
    }

    func testQueuedAvatarCannotReappearAfterSwitchingToAnEmptyImage() throws {
        let images = Source()
        images.cancellable = false
        let view = try view(images)
        let layer = try XCTUnwrap(imageLayer(view))
        let deliver = try XCTUnwrap(images.held["item:1@a"])
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        deliver(FakeImageSource.image("item:1@a"), true)
        XCTAssertTrue(LoomFrameCommit.hasPending)
        view.runtime.set("name", .string(""))
        view.updateNow()
        XCTAssertTrue(imageLayer(view) === layer)
        XCTAssertNil(layer.contents)
        LoomFrameCommit.frame {
            XCTAssertNil(layer.contents)
            XCTAssertNil(layer.animation(forKey: "contents"))
        }
        deliver(FakeImageSource.image("item:1@a"), false)
        LoomFrameCommit.frame {
            XCTAssertNil(layer.contents)
        }
    }
}
