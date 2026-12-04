#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomUI

final class AssistantContextTests: XCTestCase {
    private final class Provider: AssistantContextProviding {
        let id: String
        weak var view: UIView?

        init(_ id: String, view: UIView) {
            self.id = id
            self.view = view
        }

        func assistantContextTarget(atWindowPoint point: CGPoint) -> AssistantDropTarget? {
            guard let view, view.bounds.contains(view.convert(point, from: nil)) else { return nil }
            return AssistantContextTests.target(id, view: view)
        }
    }

    private final class ProvidingController: UIViewController, AssistantContextProviding {
        func assistantContextTarget(atWindowPoint point: CGPoint) -> AssistantDropTarget? {
            AssistantContextTests.target("controller", view: view)
        }
    }

    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
    private let savedWindowProviders = AssistantContextResolver.windowProviders

    override func tearDown() {
        AssistantContextResolver.windowProviders = savedWindowProviders
        window.isHidden = true
        window.rootViewController = nil
        super.tearDown()
    }

    private static func target(_ id: String, view: UIView?) -> AssistantDropTarget {
        AssistantDropTarget(id: id, zone: .previewElement, chipLabel: id, title: id, highlightRectInWindow: view?.convert(view?.bounds ?? .zero, to: nil) ?? .zero, view: view, contextSummary: { nil })
    }

    private func root() -> UIViewController {
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        root.view.frame = window.bounds
        return root
    }

    func testAProviderOnANestedViewIsFoundAtAPointInsideIt() throws {
        let root = root()
        let outer = UIView(frame: CGRect(x: 20, y: 20, width: 200, height: 200))
        let inner = UIView(frame: CGRect(x: 30, y: 40, width: 60, height: 50))
        outer.addSubview(inner)
        root.view.addSubview(outer)
        let provider = Provider("inner", view: inner)
        inner.assistantContextProvider = provider
        let inside = CGPoint(x: 70, y: 80)
        XCTAssertTrue(window.hitTest(inside, with: nil) === inner)
        let found = try XCTUnwrap(AssistantContextResolver.resolve(in: window, atWindowPoint: inside))
        XCTAssertEqual(found.id, "inner")
        XCTAssertTrue(found.view === inner)
        XCTAssertTrue(found.window === window)
        XCTAssertEqual(found.highlightRectInWindow, CGRect(x: 50, y: 60, width: 60, height: 50))
        XCTAssertNil(AssistantContextResolver.resolve(in: window, atWindowPoint: CGPoint(x: 150, y: 150)))
    }

    func testAViewControllerProvidesThroughTheResponderChainOfItsView() throws {
        let root = root()
        let child = ProvidingController()
        root.addChild(child)
        child.view.frame = CGRect(x: 100, y: 250, width: 120, height: 100)
        root.view.addSubview(child.view)
        child.didMove(toParent: root)
        let plain = UIView(frame: CGRect(x: 10, y: 10, width: 40, height: 40))
        child.view.addSubview(plain)
        let found = try XCTUnwrap(AssistantContextResolver.resolve(in: window, atWindowPoint: CGPoint(x: 120, y: 270)))
        XCTAssertEqual(found.id, "controller")
        XCTAssertTrue(found.view === child.view)
    }

    func testAWindowProviderIsTheFallback() throws {
        let root = root()
        let inner = UIView(frame: CGRect(x: 20, y: 20, width: 60, height: 60))
        root.view.addSubview(inner)
        let provider = Provider("inner", view: inner)
        inner.assistantContextProvider = provider
        var asked: [CGPoint] = []
        AssistantContextResolver.windowProviders = [
            { _, _ in nil },
            { [weak self] window, point in
                guard window === self?.window else { return nil }
                asked.append(point)
                return AssistantContextTests.target("window", view: nil)
            },
        ]
        let outside = CGPoint(x: 200, y: 300)
        XCTAssertEqual(AssistantContextResolver.resolve(in: window, atWindowPoint: outside)?.id, "window")
        XCTAssertEqual(asked, [outside])
        XCTAssertEqual(AssistantContextResolver.resolve(in: window, atWindowPoint: CGPoint(x: 40, y: 40))?.id, "inner")
        XCTAssertEqual(asked, [outside])
    }
}
#endif
