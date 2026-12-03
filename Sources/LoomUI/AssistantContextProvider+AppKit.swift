#if os(macOS)
import LoomPlatform

extension AssistantDropTarget {
    public var highlightRectInScreen: CGRect? {
        guard let window, !highlightRectInWindow.isEmpty else { return nil }
        return window.convertToScreen(highlightRectInWindow)
    }
}

extension AssistantContextResolver {
    public static func resolve(in window: NSWindow, atWindowPoint point: CGPoint) -> AssistantDropTarget? {
        if let content = window.contentView {
            let hitPoint = content.superview.map { $0.convert(point, from: nil) } ?? content.convert(point, from: nil)
            var current = content.hitTest(hitPoint)
            while let view = current {
                if let provider = view as? AssistantContextProviding,
                   let target = provider.assistantContextTarget(atWindowPoint: point) {
                    return target
                }
                if let attached = view.assistantContextProvider,
                   let target = attached.assistantContextTarget(atWindowPoint: point) {
                    return target
                }
                if let responder = view.nextResponder as? AssistantContextProviding,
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
        if let provider = window.windowController as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        if let provider = window.contentViewController as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        if let content = window.contentView, let provider = content as? AssistantContextProviding,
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

    private static func resolveInSubtree(_ view: NSView, atWindowPoint point: CGPoint) -> AssistantDropTarget? {
        guard !view.isHidden, view.alphaValue > 0.01 else { return nil }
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
