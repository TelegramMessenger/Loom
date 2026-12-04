#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class AccessibilityTests: XCTestCase {
    private final class MediaControl: LoomNativeControl {
        let view = UIView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private static let screen = """
    state taps = 0
    state volume = 50
    ScrollView {
        VStack(spacing: 8) {
            Text("Settings").font(.headline).id("heading")
            Button("Save") { taps += 1 }.id("save")
            Slider(value: $volume, min: 0, max: 100).accessibilityLabel("Volume").frame(width: 200).id("volume")
            Rect().frame(width: 300, height: 1200).background("#eeeeee")
        }
    }
    """

    private func flatten(_ items: [Any]?) -> [NSObject] {
        (items ?? []).compactMap { $0 as? NSObject }.flatMap { [$0] + flatten($0.accessibilityElements) }
    }

    private func element(_ host: LoomHost, _ label: String) throws -> LoomAccessibilityElement {
        let all = flatten(host.view.accessibilityElements).compactMap { $0 as? LoomAccessibilityElement }
        return try XCTUnwrap(all.first { $0.isAccessibilityElement && $0.accessibilityLabel == label }, "no element \(label)")
    }

    func testTheScrollViewIsAContainerOfTheControls() throws {
        let host = try LoomHost(Self.screen)
        let top = try XCTUnwrap(host.view.accessibilityElements)
        XCTAssertEqual(top.count, 1)
        let scroll = try XCTUnwrap(top.first as? LoomAccessibilityElement)
        XCTAssertFalse(scroll.isAccessibilityElement)
        XCTAssertEqual(scroll.accessibilityContainerType, .none)
        let labels = (scroll.accessibilityElements ?? []).compactMap { ($0 as? NSObject)?.accessibilityLabel }
        XCTAssertEqual(labels, ["Settings", "Save", "Volume"])
        XCTAssertTrue(scroll.accessibilityScroll(.up))
        host.view.updateNow()
        let offset = try XCTUnwrap(host.view.firstScroll()).scrollOffset.y
        XCTAssertGreaterThan(offset, 0)
        XCTAssertTrue(scroll.accessibilityScroll(.down))
        host.view.updateNow()
        XCTAssertLessThan(try XCTUnwrap(host.view.firstScroll()).scrollOffset.y, offset)
        XCTAssertFalse(scroll.accessibilityScroll(.left))
    }

    func testRegisteringHostedNativeViewsKeepsAccessibilityContainers() throws {
        let host = try LoomHost("""
        ScrollView {
            VStack(spacing: 8) {
                VStack(spacing: 8) {
                    Media("picture").frame(width: 40, height: 40).id("picture")
                    Button("Save") {}
                    Segments(titles: ["One", "Two"], selected: 0, overlapping: true)
                }.accessibility(label: "Actions", role: "groupWithChildren")
                Rect().frame(width: 300, height: 1200)
            }
        }
        """)
        let view = host.view
        let control = MediaControl()
        control.view.isAccessibilityElement = true
        control.view.accessibilityLabel = "Picture"
        view.media = { _, _ in control }
        view.updateNow()
        let picture = try XCTUnwrap(view.element(id: "picture"))
        var registered: [(UIView, Element)] = []
        let tree = view.collectAccessibilityChildren(registeringNative: { registered.append(($0, $1)) })
        let scroll = try XCTUnwrap(tree.first as? LoomAccessibilityElement)
        let group = try XCTUnwrap(scroll.accessibilityElements?.first as? LoomAccessibilityElement)
        let children = try XCTUnwrap(group.accessibilityElements)
        let button = try XCTUnwrap(children.compactMap { $0 as? LoomAccessibilityElement }.first { $0.accessibilityLabel == "Save" })
        let segments = children.compactMap { $0 as? LoomSegmentAccessibilityItem }

        XCTAssertEqual(registered.count, 1)
        XCTAssertTrue(registered.first?.0 === control.view)
        XCTAssertTrue(registered.first?.1 === picture)
        XCTAssertTrue(children.contains { ($0 as? UIView) === control.view })
        XCTAssertTrue(scroll.accessibilityContainer === view)
        XCTAssertTrue(group.accessibilityContainer === scroll)
        XCTAssertTrue(button.accessibilityContainer === group)
        XCTAssertEqual(segments.map { $0.accessibilityLabel }, ["One", "Two"])
        XCTAssertTrue(segments.allSatisfy { $0.accessibilityContainer === group })
        XCTAssertTrue((view.accessibilityElements?.first as? LoomAccessibilityElement) === scroll)
    }

    func testVoiceOverPagingWithAnOptedInTouchScroll() throws {
        let host = try LoomHost(Self.screen)
        host.view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        host.view.targetForScrollRelease = { _, _, _ in
            XCTFail("VoiceOver paging must not simulate a touch lift")
            return nil
        }
        let area = try XCTUnwrap(host.view.accessibilityElements?.first as? LoomAccessibilityElement)
        XCTAssertTrue(area.accessibilityScroll(.up))
        host.view.updateNow()
        let scroll = try XCTUnwrap(host.view.firstScroll())
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
        XCTAssertNil(host.view.layerScrollMotion.glide.plan)
        XCTAssertTrue(area.accessibilityScroll(.down))
        host.view.updateNow()
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testRolesBecomeTraits() throws {
        let host = try LoomHost(Self.screen)
        let heading = try element(host, "Settings")
        XCTAssertEqual(heading.accessibilityTraits, .staticText)
        let save = try element(host, "Save")
        XCTAssertEqual(save.accessibilityTraits, .button)
        let volume = try element(host, "Volume")
        XCTAssertEqual(volume.accessibilityTraits, .adjustable)
        XCTAssertEqual(volume.accessibilityValue, "50")
        host.view.runtime.set("volume", .int(0))
        host.view.updateNow()
        XCTAssertEqual(try element(host, "Volume").accessibilityValue, "0")
    }

    func testFramesLieInsideTheViewInViewSpace() throws {
        let host = try LoomHost(Self.screen)
        let screenRect = UIAccessibility.convertToScreenCoordinates(host.view.bounds, in: host.view)
        for label in ["Settings", "Save", "Volume"] {
            let frame = try element(host, label).accessibilityFrame
            XCTAssertFalse(frame.isEmpty, label)
            XCTAssertTrue(screenRect.contains(frame), "\(label) \(frame) outside \(screenRect)")
        }
        let save = try host.frame(of: "save")
        let expected = UIAccessibility.convertToScreenCoordinates(host.view.rect(of: try XCTUnwrap(host.view.element(id: "save"))), in: host.view)
        XCTAssertEqual(try element(host, "Save").accessibilityFrame, expected)
        XCTAssertEqual(expected.size, save.size)
    }

    func testIncrementAndDecrementStepTheSlider() throws {
        let host = try LoomHost(Self.screen)
        let volume = try element(host, "Volume")
        volume.accessibilityIncrement()
        host.view.updateNow()
        let raised = try XCTUnwrap(host.view.runtime.value(of: "volume")?.asDouble)
        XCTAssertGreaterThan(raised, 50)
        XCTAssertEqual(try element(host, "Volume").accessibilityValue, NumberFormatter.localizedString(from: NSNumber(value: raised), number: .decimal))
        try element(host, "Volume").accessibilityDecrement()
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "volume")?.asDouble, 50)
        try element(host, "Volume").accessibilityDecrement()
        host.view.updateNow()
        XCTAssertLessThan(try XCTUnwrap(host.view.runtime.value(of: "volume")?.asDouble), 50)
    }

    func testActivatingTheButtonRunsItsTap() throws {
        let host = try LoomHost(Self.screen)
        XCTAssertTrue(try element(host, "Save").accessibilityActivate())
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 1)
        XCTAssertFalse(try element(host, "Settings").accessibilityActivate())
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 1)
    }
}
#endif
