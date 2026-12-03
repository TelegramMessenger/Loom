#if os(iOS)
import LoomPlatform

extension AssistantContextResolver {
    public static func resolve(in window: UIWindow, atWindowPoint point: CGPoint) -> AssistantDropTarget? {
        let content = window.rootViewController?.view
        var current = window.hitTest(point, with: nil)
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
        if let content, let target = resolveInSubtree(content, atWindowPoint: point) {
            return target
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
}
#endif
