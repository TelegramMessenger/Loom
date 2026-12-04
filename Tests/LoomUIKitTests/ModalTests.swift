#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ModalTests: XCTestCase {
    private static let page = """
    state name = ""
    VStack { TextField("Name", text: $name).frame(width: 200, height: 30) }
    """

    private static let sheet = """
    VStack(spacing: 0) {
        Rect().frame(width: 200, height: 60).background("#000000").onTap { emit("close") }.id("close")
        Rect().frame(width: 200, height: 60).background("#ffffff")
    }
    """

    private let style = LoomModalView.Style(background: CGColor(gray: 1, alpha: 1), border: CGColor(gray: 0.5, alpha: 0.1))

    override func tearDown() {
        LoomModalView.closeAll()
        super.tearDown()
    }

    private func content() throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(Self.sheet).encoded())
        let view = LoomView(document: doc, theme: LoomTheme.light, frame: CGRect(x: 0, y: 0, width: 200, height: 120))
        view.updateNow()
        return view
    }

    private func focusedField(_ host: LoomHost) throws -> UITextField {
        host.window.makeKeyAndVisible()
        let field = try XCTUnwrap(host.view.descendants.compactMap { $0 as? UITextField }.first)
        XCTAssertTrue(field.becomeFirstResponder())
        return field
    }

    func testTheOverlayCoversTheWindowAndCentresTheDocument() throws {
        let host = try LoomHost(Self.page)
        let sheet = try content()
        let modal = LoomModalView.present(sheet, size: sheet.bounds.size, in: host.window, style: style, animated: false)
        XCTAssertTrue(modal.isPresented(in: host.window))
        XCTAssertTrue(LoomModalView.hasModals(in: host.window))
        XCTAssertEqual(modal.frame, host.window.bounds)
        XCTAssertEqual(modal.containerFrame.size, CGSize(width: 202, height: 122))
        XCTAssertEqual(modal.containerFrame.midX, host.window.bounds.midX, accuracy: 1)
        XCTAssertEqual(modal.containerFrame.midY, host.window.bounds.midY, accuracy: 1)
        XCTAssertTrue(sheet.window === host.window)
        XCTAssertEqual(sheet.frame.size, CGSize(width: 200, height: 120))
        let inside = sheet.convert(CGPoint(x: 100, y: 30), to: host.window)
        XCTAssertTrue(host.window.hitTest(inside, with: nil) === sheet)
        XCTAssertTrue(host.window.hitTest(CGPoint(x: 10, y: 10), with: nil) === modal)
    }

    func testTheDocumentsCloseActionClosesTheModal() throws {
        let host = try LoomHost(Self.page)
        let sheet = try content()
        let modal = LoomModalView.present(sheet, size: sheet.bounds.size, in: host.window, style: style, animated: false)
        var disappeared = 0
        modal.onDisappear = { disappeared += 1 }
        sheet.onEmit = { name, _ in if name == "close" { modal.close(.noneDelayed(0)) } }
        let close = try XCTUnwrap(sheet.element(id: "close"))
        let frame = sheet.absoluteFrame(close)
        let p = CGPoint(x: frame.midX, y: frame.midY)
        let window = sheet.convert(p, to: nil)
        sheet.touchPressBegan(LoomInputEvent(type: .leftMouseDown, locationInWindow: window, timestamp: 1, window: host.window, clickCount: 1))
        sheet.touchPressEnded(LoomInputEvent(type: .leftMouseUp, locationInWindow: window, timestamp: 1.05, window: host.window, clickCount: 1))
        XCTAssertNil(modal.superview)
        XCTAssertNil(sheet.window)
        XCTAssertEqual(disappeared, 1)
        XCTAssertFalse(LoomModalView.hasModals(in: host.window))
    }

    func testATapOnTheBackgroundClosesAClosableModal() throws {
        let host = try LoomHost(Self.page)
        let sheet = try content()
        let modal = LoomModalView.present(sheet, size: sheet.bounds.size, in: host.window, style: style, animated: false)
        let inside = CGPoint(x: modal.containerFrame.midX, y: modal.containerFrame.midY)
        modal.beginPress(at: inside, control: false)
        modal.endPress(at: inside, control: false)
        XCTAssertNotNil(modal.superview)
        let outside = CGPoint(x: 10, y: 10)
        modal.beginPress(at: outside, control: false)
        modal.endPress(at: outside, control: false)
        waitUntil { modal.superview == nil }
        XCTAssertFalse(LoomModalView.hasModals(in: host.window))
    }

    func testABackgroundTapLeavesAModalThatIsNotClosableOpen() throws {
        let host = try LoomHost(Self.page)
        let sheet = try content()
        var fixed = style
        fixed.closable = false
        let modal = LoomModalView.present(sheet, size: sheet.bounds.size, in: host.window, style: fixed, animated: false)
        var backgroundTaps = 0
        let outside = CGPoint(x: 10, y: 10)
        modal.beginPress(at: outside, control: false)
        modal.endPress(at: outside, control: false)
        XCTAssertNotNil(modal.superview)
        modal.onBackgroundClick = { backgroundTaps += 1 }
        modal.beginPress(at: outside, control: false)
        modal.endPress(at: outside, control: false)
        XCTAssertEqual(backgroundTaps, 1)
        XCTAssertNotNil(modal.superview)
    }

    func testClosingRestoresTheFocusedField() throws {
        let host = try LoomHost(Self.page)
        let field = try focusedField(host)
        let sheet = try content()
        let modal = LoomModalView.present(sheet, size: sheet.bounds.size, in: host.window, style: style, animated: false)
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertTrue(modal.isFirstResponder)
        modal.close(.noneDelayed(0))
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertTrue(host.window.firstResponder === field)
    }

    func testResizingKeepsTheScrollOffsetOfScrollViewContent() throws {
        let host = try LoomHost(Self.page)
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 200, height: 120))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = CGSize(width: 200, height: 2000)
        let modal = LoomModalView.present(scroll, size: scroll.bounds.size, in: host.window, style: style, animated: false)
        scroll.contentOffset = CGPoint(x: 0, y: 300)
        modal.resize(CGSize(width: 240, height: 160))
        CATransaction.flush()
        XCTAssertEqual(scroll.bounds.origin, CGPoint(x: 0, y: 300))
        let animation = try XCTUnwrap(scroll.layer.animation(forKey: "bounds") as? CABasicAnimation)
        XCTAssertEqual(animation.fromValue as? NSValue, NSValue(cgRect: CGRect(x: 0, y: 300, width: 200, height: 120)))
        XCTAssertEqual(animation.toValue as? NSValue, NSValue(cgRect: CGRect(x: 0, y: 300, width: 240, height: 160)))
    }

    func testASnapshotOfADocumentOutsideAWindowShowsItsContent() throws {
        let sheet = try content()
        XCTAssertNil(sheet.window)
        let pixels = Pixels(try XCTUnwrap(LoomModalMorph.snapshotImage(sheet)))
        XCTAssertEqual(pixels.width, Int((sheet.bounds.width * sheet.backingScale).rounded()))
        XCTAssertEqual(pixels.color(x: pixels.width / 2, y: pixels.height / 4), .black)
        XCTAssertEqual(pixels.color(x: pixels.width / 2, y: pixels.height * 3 / 4), .white)
    }
}
#endif
