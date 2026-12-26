import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ImageIdentityHandoffTests: XCTestCase {
    private final class Source: LoomImageSource {
        var synchronous: Set<String> = []
        var cancellable = true
        var transforms = false
        var duringLoad: (() -> Void)?
        var held: [String: (CGImage?, Bool) -> Void] = [:]

        func handles(_ name: String) -> Bool { name.hasPrefix("item:") }

        func appliesTransforms(_ name: String) -> Bool { transforms }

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
        return try rendered(document, width: 100, height: 100, images: images)
    }

    func testFlattenedRowDropsTheOldImageWhenItsNameClearsOrItsContainerHides() throws {
        let images = FakeImageSource()
        let view = try rendered("""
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
        """, width: 180, height: 100, images: images)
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
        let view = try rendered("""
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
        """, width: 180, height: 100, images: images)
        let front = try XCTUnwrap(view.element(id: "front")?.renderObject as? ImageLayer)
        let row = try XCTUnwrap(front.superlayer as? FlatLayer)
        view.runtime.set("background", .string("peer:1"))
        view.updateNow()
        let back = try XCTUnwrap(view.element(id: "back")?.renderObject as? ImageLayer)
        XCTAssertEqual(row.sublayers, [back, front])
        XCTAssertEqual(images.loads.map(\.name), ["peer:2", "peer:1"])
    }

    func testKeyedAvatarsRestackWhenTheForegroundBadgeDisappears() throws {
        let images = FakeImageSource()
        let view = try rendered("""
        state peers = ["peer:1", "peer:2", "peer:3"]
        state badge = true
        ScrollView {
            List {
                for i in [1] key i {
                    ZStack {
                        Image("peer:back").frame(width: 40, height: 40).id("peer:back")
                        for peer in peers key peer {
                            Image(peer).frame(width: 36, height: 36).id(peer)
                        }
                        Image("peer:front").frame(width: 12, height: 12).id("peer:front")
                        if badge { Circle().frame(width: 8, height: 8).fill(.accent) }
                    }.frame(width: 40, height: 40).id("row")
                }
            }
        }
        """, width: 180, height: 100, images: images)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? FlatLayer)
        let names = ["peer:back", "peer:1", "peer:2", "peer:3", "peer:front"]
        let layers = try names.map { try XCTUnwrap(view.element(id: $0)?.renderObject as? ImageLayer) }
        for (order, badge) in [([3, 1, 2], false), ([2, 3, 1], false), ([1, 3, 2], true)] {
            view.runtime.set("peers", .list(order.map { .string(names[$0]) }))
            view.runtime.set("badge", .bool(badge))
            view.updateNow()
            let expected = ([0] + order + [4]).map { layers[$0] }
            XCTAssertEqual(row.sublayers?.compactMap { $0 as? ImageLayer }, expected)
            XCTAssertEqual(row.sublayers?.last is FlatLayer, badge)
            for (name, layer) in zip(names, layers) {
                XCTAssertTrue(layer.contents as AnyObject? === FakeImageSource.image(name))
            }
        }
        XCTAssertEqual(images.loads.count, names.count)
        XCTAssertTrue(images.cancelled.isEmpty)
    }

    func testFlatRowClipsAnOversizedAvatarAndOverlayAtTheRowCorners() throws {
        let images = FakeImageSource()
        let view = try rendered("""
        state clipped = true
        state radius = 22
        ScrollView {
            List {
                for i in [1] key i {
                    ZStack(alignment: .topLeading) {
                        Image("peer:1").frame(width: 72, height: 48).id("avatar")
                        Rect().fill(.accent).frame(width: 12, height: 12)
                    }.frame(width: 36, height: 36).cornerRadius(radius).clip(clipped).id("row")
                }
            }
        }
        """, width: 180, height: 100, images: images)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? FlatLayer)
        let avatar = try XCTUnwrap(view.element(id: "avatar")?.renderObject as? ImageLayer)
        let badge = try XCTUnwrap(row.overlays.first ?? nil)
        XCTAssertFalse(row.bounds.contains(avatar.frame))
        XCTAssertTrue(badge.superlayer === row)
        XCTAssertTrue(avatar.superlayer === row)
        XCTAssertTrue(row.masksToBounds)
        XCTAssertEqual(row.cornerRadius, 18)
        view.runtime.set("radius", .int(6))
        view.updateNow()
        XCTAssertEqual(row.cornerRadius, 6)
        view.runtime.set("clipped", .bool(false))
        view.updateNow()
        XCTAssertFalse(row.masksToBounds)
        XCTAssertEqual(row.cornerRadius, 0)
        view.runtime.set("clipped", .bool(true))
        view.runtime.set("radius", .int(0))
        view.updateNow()
        XCTAssertTrue(row.masksToBounds)
        XCTAssertEqual(row.cornerRadius, 0)
        XCTAssertEqual(images.loads.count, 1)
        XCTAssertTrue(avatar.contents as AnyObject? === FakeImageSource.image("peer:1"))
    }

    func testNestedClipContainsTheAvatarWithoutClippingItsSibling() throws {
        let images = FakeImageSource()
        images.synchronous = false
        let view = try rendered("""
        state clipped = false
        ScrollView {
            List {
                for i in [1] key i {
                    HStack {
                        ZStack { Image("peer:1").frame(width: 60, height: 60).id("avatar") }
                            .frame(width: 32, height: 32).cornerRadius(16).clip(clipped).id("mask")
                        Text("Peer").id("name")
                    }.id("row")
                }
            }
        }
        """, width: 180, height: 100, images: images)
        let avatar = try XCTUnwrap(view.element(id: "avatar")?.renderObject as? ImageLayer)
        XCTAssertTrue(avatar.superlayer is FlatLayer)
        let photo = FakeImageSource.image("photo")
        try XCTUnwrap(images.loads.first).update(photo, false)
        view.runtime.set("clipped", .bool(true))
        view.updateNow()
        let mask = try XCTUnwrap(view.element(id: "mask")?.renderObject as? CALayer)
        XCTAssertTrue(mask.masksToBounds)
        XCTAssertEqual(mask.cornerRadius, 16)
        XCTAssertTrue(avatar.superlayer === mask)
        XCTAssertFalse(mask.bounds.contains(avatar.frame))
        let name = try XCTUnwrap(view.element(id: "name")?.renderObject as? CALayer)
        XCTAssertFalse(name.superlayer === mask)
        XCTAssertTrue(avatar.contents as AnyObject? === photo)
        view.runtime.set("clipped", .bool(false))
        view.updateNow()
        XCTAssertTrue(avatar.superlayer is FlatLayer)
        XCTAssertTrue(avatar.contents as AnyObject? === photo)
        XCTAssertEqual(images.loads.count, 1)
        XCTAssertEqual(images.cancelled, [])
    }

    func testAListRowThatIsAnImageStaysAttachedAcrossAnUpdate() throws {
        let images = FakeImageSource()
        let view = try rendered("""
        state name = "peer:1"
        ScrollView {
            List { for i in [1] key i { Image(name).frame(width: 36, height: 36).id("avatar") } }
        }
        """, width: 180, height: 100, images: images)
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
        let view = try rendered("""
        VStack { Image("peer:1").frame(width: 36, height: 36).id("avatar") }
        """, width: 180, height: 100, images: first)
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

    func testBakedBlurRetiresClearPixelsBeforeAskingTheSource() throws {
        let images = Source()
        images.transforms = true
        let view = try rendered("""
        state radius = 0
        VStack {
            Image("item:1").frame(width: 40, height: 40).blur(radius)
        }
        """, width: 100, height: 100, images: images)
        let layer = try XCTUnwrap(imageLayer(view) as? ImageLayer)
        let original = try XCTUnwrap(images.held["item:1"])
        let clear = FakeImageSource.image("clear")
        original(clear, true)
        XCTAssertTrue(layer.contents as AnyObject? === clear)
        XCTAssertNotNil(layer.animation(forKey: "contents"))
        var offered: CGImage?
        images.duringLoad = { offered = LoomImageLoad.shownImage }
        view.runtime.set("radius", .int(8))
        view.updateNow()
        XCTAssertTrue(imageLayer(view) === layer)
        XCTAssertEqual(layer.sourceKey?.options?.blur, 8)
        XCTAssertNil(layer.filters)
        XCTAssertNil(offered)
        XCTAssertNil(layer.contents)
        XCTAssertNil(layer.animation(forKey: "contents"))
        original(clear, false)
        XCTAssertNil(layer.contents)
        let obscured = FakeImageSource.image("obscured")
        try XCTUnwrap(images.held["item:1"])(obscured, false)
        XCTAssertTrue(layer.contents as AnyObject? === obscured)
        view.runtime.set("radius", .int(12))
        view.updateNow()
        XCTAssertTrue(layer.contents as AnyObject? === obscured)
        view.runtime.set("radius", .int(0))
        view.updateNow()
        XCTAssertTrue(layer.contents as AnyObject? === obscured)
    }

    func testARecreatedAliasCannotHandOffClearPixelsToABlurredImage() throws {
        let images = Source()
        images.transforms = true
        images.synchronous = ["item:1@a"]
        let view = try rendered("""
        state hide = false
        VStack {
            if hide {
                Image("item:1@b").frame(width: 40, height: 40).blur(8)
            } else {
                ZStack { Image("item:1@a").frame(width: 40, height: 40) }
            }
        }
        """, width: 100, height: 100, images: images)
        XCTAssertNotNil(imageLayer(view)?.contents)
        view.runtime.set("hide", .bool(true))
        view.updateNow()
        XCTAssertNil(try XCTUnwrap(imageLayer(view)).contents)
        images.synchronous = []
        let obscured = FakeImageSource.image("obscured")
        try XCTUnwrap(images.held["item:1@b"])(obscured, false)
        view.runtime.set("hide", .bool(false))
        view.updateNow()
        XCTAssertTrue(imageLayer(view)?.contents as AnyObject? === obscured)
    }

    func testAvatarRetiresOnlyThePreviousIconsFadeIn() throws {
        var theme = LoomTheme.light
        theme.images = { FakeImageSource.image($0) }
        let images = FakeImageSource()
        images.synchronous = false
        let view = try rendered("""
        state name = ""
        VStack { Image(name).frame(width: 40, height: 40).crossfade() }
        """, width: 100, height: 100, theme: theme, images: images)
        let layer = try XCTUnwrap(imageLayer(view))
        func show(_ name: String) {
            view.runtime.set("name", .string(name))
            view.updateNow()
        }
        show("handoff.appearing")
        XCTAssertNotNil(layer.animation(forKey: "opacity"))
        show("peer:1")
        let avatar = FakeImageSource.image("peer:1")
        try XCTUnwrap(images.loads.last).update(avatar, false)
        XCTAssertTrue(imageLayer(view) === layer)
        XCTAssertTrue(layer.contents as AnyObject? === avatar)
        XCTAssertNil(layer.animation(forKey: "opacity"))
        show("")
        show("handoff.appearing")
        let opacity = CABasicAnimation("opacity", from: Float(0.4), to: Float(1), seconds: 1)
        layer.add(opacity, forKey: "opacity")
        let declared = try XCTUnwrap(layer.animation(forKey: "opacity"))
        show("peer:2")
        XCTAssertTrue(layer.animation(forKey: "opacity") === declared)
    }

    func testPendingAvatarCannotInheritAThemedImageCrossfade() throws {
        var theme = LoomTheme.light
        theme.images = { FakeImageSource.image($0) }
        let images = FakeImageSource()
        images.synchronous = false
        let view = try rendered("""
        state name = "handoff.initial"
        VStack {
            Image(name).frame(width: 40, height: 40).crossfade()
        }
        """, width: 100, height: 100, theme: theme, images: images)
        let layer = try XCTUnwrap(imageLayer(view))
        view.runtime.set("name", .string("handoff.next"))
        view.updateNow()
        XCTAssertNotNil(layer.animation(forKey: "contents"))
        view.runtime.set("name", .string("peer:1"))
        view.updateNow()
        XCTAssertTrue(imageLayer(view) === layer)
        XCTAssertNil(layer.contents)
        XCTAssertNil(layer.animation(forKey: "contents"))
        let avatar = FakeImageSource.image("peer:1")
        try XCTUnwrap(images.loads.last).update(avatar, true)
        XCTAssertTrue(layer.contents as AnyObject? === avatar)
        XCTAssertNotNil(layer.animation(forKey: "contents"))
    }

    func testRecreatedAvatarKeepsPixelsWhileTheNewSizeLoads() throws {
        let images = FakeImageSource()
        let view = try rendered("""
        state large = false
        state name = "peer:1"
        VStack {
            if large {
                Image(name).frame(width: 56, height: 56)
            } else {
                ZStack { Image(name).frame(width: 40, height: 40) }
            }
        }
        """, width: 100, height: 100, images: images)
        let first = try XCTUnwrap(images.loads.first)
        let original = FakeImageSource.image("peer:1")
        XCTAssertTrue(imageLayer(view)?.contents as AnyObject? === original)
        images.synchronous = false
        view.runtime.set("large", .bool(true))
        view.updateNow()
        let resized = try XCTUnwrap(imageLayer(view))
        XCTAssertEqual(images.loads.map { $0.size.width }, [40, 56])
        XCTAssertEqual(images.cancelled, ["peer:1"])
        XCTAssertTrue(resized.contents as AnyObject? === original)
        first.update(FakeImageSource.image("late"), true)
        XCTAssertTrue(resized.contents as AnyObject? === original)
        XCTAssertNil(resized.animation(forKey: "contents"))
        let replacement = FakeImageSource.image("large")
        try XCTUnwrap(images.loads.last).update(replacement, false)
        XCTAssertTrue(resized.contents as AnyObject? === replacement)
        view.runtime.set("name", .string("peer:2"))
        view.runtime.set("large", .bool(false))
        view.updateNow()
        XCTAssertNil(try XCTUnwrap(imageLayer(view)).contents)
        XCTAssertTrue(view.renderer.imageHandoff.isEmpty)
    }

    func testAProviderAliasAndAnImageNamedLikeTheAliasStayIndependent() throws {
        let images = Source()
        images.synchronous = ["item:1@a", "item:1"]
        let view = try rendered("""
        state swap = false
        VStack {
            if swap {
                Image("item:1@b").frame(width: 48, height: 48).id("alias")
                Image("item:1").frame(width: 48, height: 48).id("raw")
            } else {
                Image("item:1@a").frame(width: 32, height: 32)
                Image("item:1").frame(width: 32, height: 32)
            }
        }
        """, width: 100, height: 100, images: images)
        images.synchronous = []
        view.runtime.set("swap", .bool(true))
        view.updateNow()
        XCTAssertTrue((view.element(id: "alias")?.renderObject as? ImageLayer)?.contents as AnyObject? === FakeImageSource.image("item:1@a"))
        XCTAssertTrue((view.element(id: "raw")?.renderObject as? ImageLayer)?.contents as AnyObject? === FakeImageSource.image("item:1"))
    }

    func testRecreatedImageDoesNotOfferClearPixelsForABakedBlur() throws {
        let images = Source()
        images.transforms = true
        images.synchronous = ["item:1"]
        let view = try rendered("""
        state hide = false
        VStack {
            if hide {
                Image("item:1").frame(width: 56, height: 56).blur(8)
            } else {
                ZStack { Image("item:1").frame(width: 40, height: 40) }
            }
        }
        """, width: 100, height: 100, images: images)
        XCTAssertNotNil(imageLayer(view)?.contents)
        images.synchronous = []
        view.runtime.set("hide", .bool(true))
        view.updateNow()
        let blurred = try XCTUnwrap(imageLayer(view) as? ImageLayer)
        XCTAssertEqual(blurred.sourceKey?.options?.blur, 8)
        XCTAssertNil(blurred.contents)
    }

    func testRecreatedAvatarsPreferTheirExactSizeWhenTwoSizesRetireTogether() throws {
        let images = FakeImageSource()
        images.synchronous = false
        let view = try rendered("""
        state swap = false
        VStack {
            if swap {
                Image("peer:1").frame(width: 56, height: 56).id("big")
                Image("peer:1").frame(width: 32, height: 32).id("small")
            } else {
                Image("peer:1").frame(width: 32, height: 32)
                Image("peer:1").frame(width: 56, height: 56)
            }
        }
        """, width: 100, height: 100, images: images)
        let small = FakeImageSource.image("small")
        let big = FakeImageSource.image("big")
        for load in images.loads { load.update(load.size.width == 32 ? small : big, false) }
        view.runtime.set("swap", .bool(true))
        view.updateNow()
        XCTAssertEqual(images.loads.count, 4)
        XCTAssertTrue((view.element(id: "small")?.renderObject as? ImageLayer)?.contents as AnyObject? === small)
        XCTAssertTrue((view.element(id: "big")?.renderObject as? ImageLayer)?.contents as AnyObject? === big)
        XCTAssertTrue(view.renderer.imageHandoff.isEmpty)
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

    func testClearingAnAvatarDuringDeliveryStopsOnlyItsContentsFade() throws {
        let images = Source()
        let view = try view(images)
        let layer = try XCTUnwrap(imageLayer(view))
        let deliver = try XCTUnwrap(images.held["item:1@a"])
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.duration = 1
        layer.add(scale, forKey: "scale")
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        deliver(FakeImageSource.image("preview"), false)
        deliver(FakeImageSource.image("item:1@a"), true)
        LoomFrameCommit.frame {}
        XCTAssertNotNil(layer.animation(forKey: "contents"))
        deliver(nil, true)
        XCTAssertNotNil(layer.contents)
        LoomFrameCommit.frame {}
        XCTAssertNil(layer.contents)
        XCTAssertNil(layer.animation(forKey: "contents"))
        XCTAssertNotNil(layer.animation(forKey: "scale"))
    }

    func testClearingARestoredThumbnailDoesNotFadeTheNextNonanimatedImage() throws {
        let images = Source()
        let view = try view(images)
        let layer = try XCTUnwrap(imageLayer(view) as? ImageLayer)
        let full = FakeImageSource.image("item:1@a")
        let preview = FakeImageSource.image("preview")
        try XCTUnwrap(images.held["item:1@a"])(full, false)
        XCTAssertTrue(layer.releaseContents(showing: full, thumbnail: preview))
        layer.restoreContents()
        XCTAssertTrue(layer.contents as AnyObject? === preview)
        let deliver = try XCTUnwrap(images.held["item:1@a"])
        deliver(nil, false)
        XCTAssertNil(layer.contents)
        deliver(full, false)
        XCTAssertTrue(layer.contents as AnyObject? === full)
        XCTAssertNil(layer.animation(forKey: "contents"))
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
