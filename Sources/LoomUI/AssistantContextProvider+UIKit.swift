#if os(iOS)
import LoomPlatform

extension AssistantDropTarget {
    public var highlightRectInScreen: CGRect? {
        guard let window, !highlightRectInWindow.isEmpty else { return nil }
        return window.convert(highlightRectInWindow, to: window.screen.coordinateSpace)
    }
}

extension AssistantContextResolver {
    public static func resolve(in window: UIWindow, atWindowPoint point: CGPoint) -> AssistantDropTarget? {
        let content = window.rootViewController?.view
        if let content {
            var current = content.hitTest(content.convert(point, from: nil), with: nil)
            while let view = current {
                if let provider = view as? AssistantContextProviding,
                   let target = provider.assistantContextTarget(atWindowPoint: point) {
                    return target
                }
                if let attached = view.assistantContextProvider,
                   let target = attached.assistantContextTarget(atWindowPoint: point) {
                    return target
                }
                if let responder = view.next as? AssistantContextProviding,
                   let target = responder.assistantContextTarget(atWindowPoint: point) {
                    return target
                }
                current = view.superview
            }
            if let target = resolveInSubtree(content, atWindowPoint: point) {
                return target
            }
        }
        if let provider = window as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        if let provider = window.rootViewController as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        if let provider = content as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        for provider in windowProviders {
            if let target = provider(window, point) {
                return target
            }
        }
        return nil
    }

    private static func resolveInSubtree(_ view: UIView, atWindowPoint point: CGPoint) -> AssistantDropTarget? {
        guard !view.isHidden, view.alpha > 0.01 else { return nil }
        let local = view.convert(point, from: nil)
        guard view.bounds.contains(local) else { return nil }
        for child in view.subviews.reversed() {
            if let found = resolveInSubtree(child, atWindowPoint: point) {
                return found
            }
        }
        if let provider = view as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        if let attached = view.assistantContextProvider,
           let target = attached.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        return nil
    }
}
#endif
