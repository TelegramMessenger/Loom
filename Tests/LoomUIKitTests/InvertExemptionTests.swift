#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class InvertExemptionTests: XCTestCase {
    private final class MediaControl: LoomNativeControl {
        let view = UIView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    override func tearDown() {
        LoomView.invertColorsEnabledOverride = nil
        super.tearDown()
    }

    func testIgnoresInvertColorsDefaultAddsNoExemptionViewsOrObservers() throws {
        let host = try LoomHost("""
        VStack(spacing: 8) {
            Rect().frame(width: 34, height: 34).background("#3366ff").cornerRadius(17).id("avatar")
            Text("Label").id("label")
        }
        """, trust: .app)
        XCTAssertFalse(host.view.runtime.hasInvertExemptions)
        XCTAssertTrue(host.view.runtime.invertExemptionElements.isEmpty)
        XCTAssertNil(host.view.accessibilityHooks)
        XCTAssertTrue(host.view.invertExemptionViews.isEmpty)
        XCTAssertTrue(host.view.invertClipViews.isEmpty)
        XCTAssertFalse(host.view.subviews.contains { $0 is LoomInvertExemptionView || $0 is LoomInvertExemptionClipView })
    }

    func testIgnoresInvertColorsModifierMountsBelowNativesRaisedAndOverlaysAndMirrorsSublayers() throws {
        let host = try LoomHost("""
        state showAvatar = true
        state exempt = true
        ZStack(alignment: .topLeading) {
            VStack(spacing: 8, alignment: .leading) {
                if showAvatar {
                    ZStack {
                        Rect().frame(width: 34, height: 34).background("#3366ff").cornerRadius(17)
                        Rect().frame(width: 12, height: 12).background("#ffffff").cornerRadius(6)
                    }.frame(width: 34, height: 34).cornerRadius(17).ignoresInvertColors(exempt).id("avatar")
                }
                Media("native").frame(width: 40, height: 40).id("native")
                Rect().frame(width: 80, height: 24).background("#111111").aboveNatives().id("raised")
            }
        }
        """, trust: .app)
        let nativeControl = MediaControl()
        host.view.media = { _, _ in nativeControl }
        let menuOverlay = UIView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        host.view.addSubview(menuOverlay)
        host.view.updateNow()

        let avatar = try XCTUnwrap(host.view.element(id: "avatar"))
        let exemption = try XCTUnwrap(host.view.invertExemptionView(for: avatar))
        XCTAssertTrue(exemption.superview === host.view)
        XCTAssertTrue(exemption.accessibilityIgnoresInvertColors)
        XCTAssertFalse(exemption.isUserInteractionEnabled)
        XCTAssertFalse(exemption.isAccessibilityElement)
        XCTAssertEqual(exemption.frame, host.view.rect(of: avatar))
        XCTAssertFalse((host.view.accessibilityElements ?? []).contains { ($0 as? UIView) === exemption })
        XCTAssertTrue(host.view.hitTest(CGPoint(x: exemption.frame.midX, y: exemption.frame.midY), with: nil) === menuOverlay)
        menuOverlay.removeFromSuperview()
        XCTAssertTrue(host.view.hitTest(CGPoint(x: exemption.frame.midX, y: exemption.frame.midY), with: nil) === host.view)
        host.view.addSubview(menuOverlay)
        host.view.updateNow()

        let exemptionIndex = try XCTUnwrap(host.view.subviews.firstIndex(of: exemption))
        let nativeIndex = try XCTUnwrap(host.view.subviews.firstIndex(of: nativeControl.view))
        let raisedView = try XCTUnwrap(host.view.raisedView)
        let raisedIndex = try XCTUnwrap(host.view.subviews.firstIndex(of: raisedView))
        let menuIndex = try XCTUnwrap(host.view.subviews.firstIndex(of: menuOverlay))
        XCTAssertLessThan(exemptionIndex, nativeIndex)
        XCTAssertLessThan(exemptionIndex, raisedIndex)
        XCTAssertLessThan(exemptionIndex, menuIndex)
        XCTAssertNil(host.view.accessibilityHooks?.invertScrollObserverID)

        LoomView.invertColorsEnabledOverride = true
        host.view.syncInvertExemptionsIfNeeded()
        XCTAssertEqual(exemption.layer.cornerRadius, 17, accuracy: 0.5)
        XCTAssertFalse((exemption.layer.sublayers ?? []).isEmpty)

        LoomView.invertColorsEnabledOverride = false
        host.view.syncInvertExemptionsIfNeeded()
        XCTAssertNil(exemption.layer.contents)
        XCTAssertTrue((exemption.layer.sublayers ?? []).isEmpty)

        host.view.runtime.set("showAvatar", .bool(false))
        host.view.updateNow()
        XCTAssertTrue(host.view.invertExemptionViews.isEmpty)
        XCTAssertNil(exemption.superview)
        XCTAssertNil(host.view.accessibilityHooks?.invertObserver)

        host.view.runtime.set("showAvatar", .bool(true))
        host.view.updateNow()
        XCTAssertEqual(host.view.invertExemptionViews.count, 1)

        host.view.runtime.set("exempt", .bool(false))
        host.view.updateNow()
        XCTAssertTrue(host.view.invertExemptionViews.isEmpty)
        XCTAssertNil(host.view.accessibilityHooks?.invertObserver)
    }

    func testIgnoresInvertColorsClipsToNearestScrollAndTracksScrollPosition() throws {
        let host = try LoomHost("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 20).background("#cccccc")
            ScrollView {
                VStack(spacing: 0) {
                    Rect().frame(width: 34, height: 34).background("#3366ff").ignoresInvertColors().id("avatar")
                    Rect().frame(width: 200, height: 400)
                }
            }.frame(width: 200, height: 80).id("scroll")
        }
        """, size: CGSize(width: 200, height: 120), trust: .app)
        let scroll = try XCTUnwrap(host.view.firstScroll())
        let avatar = try XCTUnwrap(host.view.element(id: "avatar"))

        let exemption = try XCTUnwrap(host.view.invertExemptionView(for: avatar))
        let clipView = try XCTUnwrap(exemption.superview as? LoomInvertExemptionClipView)
        XCTAssertTrue(clipView.clipsToBounds)
        XCTAssertFalse(clipView.isUserInteractionEnabled)
        XCTAssertTrue(clipView.accessibilityElementsHidden)
        XCTAssertEqual(clipView.frame, host.view.rect(of: scroll))
        XCTAssertNotNil(host.view.accessibilityHooks?.invertScrollObserverID)

        let before = exemption.frame
        host.view.scroll(scroll, by: 10)
        let after = try XCTUnwrap(host.view.invertExemptionView(for: avatar)).frame
        XCTAssertEqual(after.minY, before.minY - 10, accuracy: 0.5)

        host.view.scroll(scroll, by: 200)
        XCTAssertNil(host.view.invertExemptionView(for: avatar))
        XCTAssertTrue(host.view.invertClipViews.isEmpty)
    }

    func testIgnoresInvertColorsSetsAndRestoresNativeViewFlag() throws {
        let host = try LoomHost("""
        state exempt = true
        VStack {
            Media("picture").frame(width: 40, height: 40).ignoresInvertColors(exempt).id("picture")
        }
        """, trust: .app)
        let control = MediaControl()
        control.view.accessibilityIgnoresInvertColors = false
        host.view.media = { _, _ in control }
        host.view.updateNow()

        XCTAssertTrue(control.view.accessibilityIgnoresInvertColors)
        XCTAssertTrue(host.view.invertExemptionViews.isEmpty)

        host.view.runtime.set("exempt", .bool(false))
        host.view.updateNow()
        XCTAssertFalse(control.view.accessibilityIgnoresInvertColors)
    }
}
#endif
