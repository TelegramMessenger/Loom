#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public struct InteractionContentAnchor {
    public struct Region {
        public let view: LoomPlatformView
        public let rect: CGRect

        public init(view: LoomPlatformView, rect: CGRect) { (self.view, self.rect) = (view, rect) }

        public init(host: LoomHost, rect: CGRect) { self.init(view: host.hostView ?? LoomPlatformView(), rect: rect) }
    }

    public struct Resolved {
        public let screenFrame: CGRect

        public func frame(in target: LoomPlatformView) -> CGRect? {
            InteractionContentAnchor.frame(in: target.window) { window in
                target.convert(CGRect(origin: window.convertPoint(fromScreen: screenFrame.origin), size: screenFrame.size), from: nil)
            }
        }
    }

    private let source: () -> (view: LoomPlatformView, region: CGRect?)?

    public init(view: LoomPlatformView) { source = { [weak view] in view.map { ($0, nil) } } }

    public init(host: LoomHost) { self.init(view: host.hostView ?? LoomPlatformView()) }

    public init(region: @escaping () -> Region?) { source = { region().map { ($0.view, $0.rect) } } }

    public func child(_ index: Int) -> InteractionContentAnchor? {
        source().flatMap { Self.child(index, in: $0.view.subviews) }.map(Self.init(view:))
    }

    public var isAttached: Bool { source()?.view.window != nil }

    public func resolve() -> Resolved? {
        guard let source = source(), let screenFrame = Self.resolve(in: source.view.window, rect: source.region ?? source.view.bounds, convert: { window, rect in
            let shown = source.view.convert(rect, to: nil)
            return CGRect(origin: window.convertPoint(toScreen: shown.origin), size: shown.size)
        }) else { return nil }
        return Resolved(screenFrame: screenFrame)
    }
}

public enum LoomModalMorphContext {
    private static let sources = ModalContextPolicy<AnyObject>()
    private static let regions = ModalContextPolicy<InteractionContentAnchor.Region>()

    public static var currentRegion: (() -> InteractionContentAnchor.Region?)? { regions.current }

    public static func withRegion<Result>(_ region: (() -> InteractionContentAnchor.Region?)?, perform action: () throws -> Result) rethrows -> Result {
        try regions.withSource(region, perform: action)
    }

    public static func withSource<Result>(_ source: (() -> AnyObject?)?, perform action: () throws -> Result) rethrows -> Result {
        try sources.withSource(source, perform: action)
    }

    public static func withSource<Result>(host: AnyObject?, perform action: () throws -> Result) rethrows -> Result {
        try sources.withSource(host: host as? LoomHost, perform: action)
    }
}
#endif
