import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class AccessibilityHostHooksTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows.removeAll()
        super.tearDown()
    }

    private func document(_ source: String) throws -> Document {
        try Document(data: LoomCompiler.compile(source).encoded())
    }

    private func makeView(_ source: String, size: CGSize = CGSize(width: 240, height: 200), configure: (LoomView) -> Void = { _ in }) throws -> LoomView {
        let frame = CGRect(origin: .zero, size: size)
        let view = LoomView(document: try document(source), frame: frame, trust: .app, rendersInitially: false)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        configure(view)
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func flatten(_ items: [Any]?) -> [LoomAccessibilityElement] {
        (items ?? []).compactMap { $0 as? LoomAccessibilityElement }.flatMap { [$0] + flatten($0.accessibilityChildren()) }
    }

    func testDefaultsAreUnchangedAndAllocateNoHooksState() throws {
        let view = try makeView(#"Text("Hello").id("hello")"#)
        let hello = try XCTUnwrap(view.element(id: "hello"))
        XCTAssertNil(view.accessibilityHooks)
        XCTAssertNil(view.accessibilityTraitsRaw)
        XCTAssertTrue(view.accessibilityDuplicatePrefix)
        XCTAssertTrue(view.automaticShowMenuAction)
        XCTAssertNil(view.onAccessibilityFocus)
        XCTAssertNil(view.accessibilityScrollHandler)
        XCTAssertTrue(view.postsStructuralLayoutChange)
        XCTAssertNil(view.accessibilityExposureBand)
        XCTAssertFalse(hello.style.accessibilityVerbatim)
        XCTAssertFalse(hello.style.ignoresInvertColors)
        XCTAssertFalse(view.runtime.hasInvertExemptions)
        XCTAssertTrue(view.runtime.invertExemptionElements.isEmpty)

        view.accessibilityTraitsRaw = nil
        view.accessibilityDuplicatePrefix = true
        view.automaticShowMenuAction = true
        view.onAccessibilityFocus = nil
        view.accessibilityScrollHandler = nil
        view.postsStructuralLayoutChange = true
        view.accessibilityExposureBand = nil
        XCTAssertNil(view.accessibilityHooks)
    }

    func testTraitsRawHookCompilesAndPreservesMacOSRole() throws {
        let view = try makeView(#"VStack { Text("Item") }.id("item").accessibility(label: "Item", role: "group")"#)
        let item = try XCTUnwrap(view.element(id: "item"))
        XCTAssertNil(view.accessibilityHooks)
        view.accessibilityTraitsRaw = { $0 === item ? 0x1234 : nil }
        XCTAssertNotNil(view.accessibilityHooks)
        XCTAssertEqual(view.resolvedAccessibilityTraitsRaw(for: item), 0x1234)
        let ax = try XCTUnwrap(flatten(view.accessibilityChildren()).first { $0.element === item })
        XCTAssertEqual(ax.accessibilityRole(), .group)
        view.accessibilityTraitsRaw = nil
        XCTAssertNil(view.resolvedAccessibilityTraitsRaw(for: item))
    }

    func testIgnoresInvertColorsModifierCompilesAndTracksInRuntimeOnMacOS() throws {
        let source = """
        state exempt = true
        state show = true
        VStack(spacing: 4) {
            Rect().frame(width: 34, height: 34).id("plain")
            Rect().frame(width: 34, height: 34).ignoresInvertColors().id("static")
            if show {
                Rect().frame(width: 34, height: 34).ignoresInvertColors(exempt).id("dynamic")
            }
        }
        """
        let view = try makeView(source)
        let plain = try XCTUnwrap(view.element(id: "plain"))
        let staticElement = try XCTUnwrap(view.element(id: "static"))
        let dynamicElement = try XCTUnwrap(view.element(id: "dynamic"))

        XCTAssertTrue(view.runtime.hasInvertExemptions)
        XCTAssertFalse(plain.style.ignoresInvertColors)
        XCTAssertTrue(staticElement.style.ignoresInvertColors)
        XCTAssertTrue(dynamicElement.style.ignoresInvertColors)
        XCTAssertEqual(view.runtime.invertExemptionElements.count, 2)
        XCTAssertNil(view.accessibilityHooks)

        view.runtime.set("exempt", .bool(false))
        view.updateNow()
        XCTAssertFalse(dynamicElement.style.ignoresInvertColors)
        XCTAssertEqual(view.runtime.invertExemptionElements.count, 1)

        view.runtime.set("exempt", .bool(true))
        view.updateNow()
        XCTAssertEqual(view.runtime.invertExemptionElements.count, 2)

        view.runtime.set("show", .bool(false))
        view.updateNow()
        XCTAssertEqual(view.runtime.invertExemptionElements.count, 1)
    }

    func testAccessibilityVerbatimModifierPreservesNewlinesAndChevronsWhileDefaultTrims() throws {
        let source = """
        state verbatim = false
        VStack(spacing: 4) {
            VStack {
                Rect().frame(width: 100, height: 30)
            }.id("defaultRow").accessibility(label: "Go →", role: "group", value: "\\nCaption\\n12:00\\n")
            VStack {
                Rect().frame(width: 100, height: 30)
            }.id("verbatimRow").accessibility(label: "Go →", role: "group", value: "\\nCaption\\n12:00\\n").accessibilityVerbatim()
            VStack {
                Rect().frame(width: 100, height: 30)
            }.id("dynamicRow").accessibility(label: "Go →", role: "group", value: "\\nCaption\\n12:00\\n", verbatim: verbatim)
            Text("\\nLine\\n").id("defaultText")
            Text("\\nLine\\n").accessibilityVerbatim().id("verbatimText")
        }
        """
        let view = try makeView(source)
        let defaultRow = try XCTUnwrap(view.element(id: "defaultRow"))
        let verbatimRow = try XCTUnwrap(view.element(id: "verbatimRow"))
        let dynamicRow = try XCTUnwrap(view.element(id: "dynamicRow"))
        let defaultText = try XCTUnwrap(view.element(id: "defaultText"))
        let verbatimText = try XCTUnwrap(view.element(id: "verbatimText"))

        XCTAssertNil(view.accessibilityHooks)
        XCTAssertFalse(defaultRow.style.accessibilityVerbatim)
        XCTAssertTrue(verbatimRow.style.accessibilityVerbatim)
        XCTAssertFalse(dynamicRow.style.accessibilityVerbatim)

        let items = flatten(view.accessibilityChildren())
        XCTAssertEqual(items.first { $0.element === defaultRow }?.accessibilityLabel(), "Go")
        XCTAssertEqual(items.first { $0.element === defaultRow }?.accessibilityValue() as? String, "Caption\n12:00")
        XCTAssertEqual(items.first { $0.element === verbatimRow }?.accessibilityLabel(), "Go →")
        XCTAssertEqual(items.first { $0.element === verbatimRow }?.accessibilityValue() as? String, "\nCaption\n12:00\n")
        XCTAssertEqual(items.first { $0.element === dynamicRow }?.accessibilityLabel(), "Go")
        XCTAssertEqual(items.first { $0.element === defaultText }?.accessibilityLabel(), "Line")
        XCTAssertEqual(items.first { $0.element === verbatimText }?.accessibilityLabel(), "\nLine\n")

        view.runtime.set("verbatim", .bool(true))
        view.updateNow()
        let updatedItems = flatten(view.accessibilityChildren())
        XCTAssertTrue(dynamicRow.style.accessibilityVerbatim)
        XCTAssertEqual(updatedItems.first { $0.element === dynamicRow }?.accessibilityLabel(), "Go →")
        XCTAssertEqual(updatedItems.first { $0.element === dynamicRow }?.accessibilityValue() as? String, "\nCaption\n12:00\n")
    }

    func testAccessibilityDuplicatePrefixDefaultAndOptOut() throws {
        let source = """
        VStack(spacing: 4) {
            Text("Section")
            VStack { Text("Open") }.id("first").accessibility(label: "Open", role: "button")
            VStack { Text("Open") }.id("second").accessibility(label: "Open", role: "button")
        }
        """
        let view = try makeView(source)
        let first = try XCTUnwrap(view.element(id: "first"))
        let second = try XCTUnwrap(view.element(id: "second"))

        XCTAssertNil(view.accessibilityHooks)
        let defaultElements = flatten(view.accessibilityChildren())
        XCTAssertEqual(defaultElements.first { $0.element === first }?.accessibilityLabel(), "Section, Open")
        XCTAssertEqual(defaultElements.first { $0.element === second }?.accessibilityLabel(), "Open")

        view.accessibilityDuplicatePrefix = false
        let optOutElements = flatten(view.accessibilityChildren())
        XCTAssertEqual(optOutElements.first { $0.element === first }?.accessibilityLabel(), "Open")
        XCTAssertEqual(optOutElements.first { $0.element === second }?.accessibilityLabel(), "Open")
    }

    func testAutomaticShowMenuActionDefaultAndOptOut() throws {
        let source = """
        VStack {
            Rect().frame(width: 120, height: 40).onTap {}.onMenu { emit("menu") }.accessibilityLabel("Card").id("card")
        }
        """
        let view = try makeView(source)
        let card = try XCTUnwrap(view.element(id: "card"))
        let ax = try XCTUnwrap(flatten(view.accessibilityChildren()).first { $0.element === card })
        XCTAssertNil(view.accessibilityHooks)
        XCTAssertTrue(ax.isAccessibilitySelectorAllowed(#selector(LoomAccessibilityElement.accessibilityPerformShowMenu)))

        view.automaticShowMenuAction = false
        XCTAssertFalse(ax.isAccessibilitySelectorAllowed(#selector(LoomAccessibilityElement.accessibilityPerformShowMenu)))
        XCTAssertFalse(ax.accessibilityPerformShowMenu())
    }

    func testOnAccessibilityFocusSuppressesOrFallsBackToReveal() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 200, height: 300)
                Button("Bottom") {}.frame(width: 200, height: 40).id("bottom")
            }
        }
        """
        let view = try makeView(source, size: CGSize(width: 220, height: 120))
        let scroll = try XCTUnwrap(view.firstScroll())
        let bottom = try XCTUnwrap(view.element(id: "bottom"))
        let ax = try XCTUnwrap(flatten(view.accessibilityChildren()).first { $0.element === bottom })

        var focused: [String] = []
        view.onAccessibilityFocus = { element in
            focused.append(element.style.id)
            return true
        }
        ax.setAccessibilityFocused(true)
        XCTAssertEqual(focused, ["bottom"])
        XCTAssertEqual(scroll.scrollOffset.y, 0)

        view.onAccessibilityFocus = { element in
            focused.append(element.style.id)
            return false
        }
        ax.setAccessibilityFocused(true)
        XCTAssertEqual(focused, ["bottom", "bottom"])
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)

        view.scroll(scroll, by: -scroll.scrollOffset.y)
        view.onAccessibilityFocus = nil
        ax.setAccessibilityFocused(true)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
    }

    func testAccessibilityScrollHandlerInterceptsMacOSPageActionsAndPropagatesReturnAndCompletion() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 200, height: 600)
            }
        }
        """
        let view = try makeView(source, size: CGSize(width: 220, height: 120))
        let scroll = try XCTUnwrap(view.firstScroll())
        let area = try XCTUnwrap(view.accessibilityChildren()?.first as? LoomAccessibilityElement)

        var received: [LoomAccessibilityScrollDirection] = []
        view.accessibilityScrollHandler = { target, direction in
            XCTAssertTrue(target === scroll)
            received.append(direction)
            return direction == .up
        }
        area.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollDownByPage"))
        area.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollUpByPage"))
        XCTAssertEqual(received, [.up, .down])
        XCTAssertEqual(scroll.scrollOffset.y, 0)

        var completions: [Bool] = []
        XCTAssertTrue(area.scrollPage(down: true) { completions.append($0) })
        XCTAssertFalse(area.scrollPage(down: false) { completions.append($0) })
        XCTAssertEqual(completions, [true, false])
        XCTAssertEqual(scroll.scrollOffset.y, 0)

        view.accessibilityScrollHandler = nil
        area.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollDownByPage"))
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
    }

    func testPostsStructuralLayoutChangeDefaultAndOptOut() throws {
        let source = """
        state extra = false
        VStack(spacing: 4) {
            Text("First")
            if extra { Text("Second") }
        }
        """
        let view = try makeView(source)
        _ = view.accessibilityChildren()
        var posts = 0
        view.onStructuralLayoutChangePost = { posts += 1 }

        view.runtime.set("extra", .bool(true))
        view.updateNow()
        XCTAssertEqual(posts, 1)

        view.postsStructuralLayoutChange = false
        view.runtime.set("extra", .bool(false))
        view.updateNow()
        XCTAssertEqual(posts, 1)
    }

    func testAccessibilityExposureBandFiltersScrollItemsAndUnclipsFrames() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                VStack { Text("R0") }.frame(width: 200, height: 50).id("r0").accessibility(label: "R0", role: "group")
                VStack { Text("R1") }.frame(width: 200, height: 50).id("r1").accessibility(label: "R1", role: "group")
                VStack { Text("R2") }.frame(width: 200, height: 50).id("r2").accessibility(label: "R2", role: "group")
                VStack { Text("R3") }.frame(width: 200, height: 50).id("r3").accessibility(label: "R3", role: "group")
                VStack { Text("R4") }.frame(width: 200, height: 50).id("r4").accessibility(label: "R4", role: "group")
                VStack { Text("R5") }.frame(width: 200, height: 50).id("r5").accessibility(label: "R5", role: "group")
                VStack { Text("R6") }.frame(width: 200, height: 50).id("r6").accessibility(label: "R6", role: "group")
            }
        }
        """
        let view = try makeView(source, size: CGSize(width: 200, height: 100))
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 25)

        XCTAssertNil(view.accessibilityHooks)
        let defaultElements = flatten(view.accessibilityChildren()).filter { !$0.scrollArea }
        XCTAssertEqual(defaultElements.compactMap { $0.accessibilityLabel() }, ["R0", "R1", "R2", "R3", "R4", "R5", "R6"])
        let defaultR0 = try XCTUnwrap(defaultElements.first { $0.accessibilityLabel() == "R0" })
        let defaultR3 = try XCTUnwrap(defaultElements.first { $0.accessibilityLabel() == "R3" })
        XCTAssertEqual(defaultR0.accessibilityFrame().height, 25, accuracy: 0.5)
        XCTAssertEqual(defaultR3.accessibilityFrame(), .zero)

        view.accessibilityExposureBand = 60
        let bandElements = flatten(view.accessibilityChildren()).filter { !$0.scrollArea }
        XCTAssertEqual(bandElements.compactMap { $0.accessibilityLabel() }, ["R0", "R1", "R2", "R3"])
        let bandR0 = try XCTUnwrap(bandElements.first { $0.accessibilityLabel() == "R0" })
        let bandR3 = try XCTUnwrap(bandElements.first { $0.accessibilityLabel() == "R3" })
        XCTAssertEqual(bandR0.accessibilityFrame().height, 50, accuracy: 0.5)
        XCTAssertEqual(bandR3.accessibilityFrame().height, 50, accuracy: 0.5)

        view.accessibilityExposureBand = -10
        XCTAssertNil(view.accessibilityExposureBand)
    }
}
