import Foundation
import LoomCore

protocol LoomInteractionProxy: AnyObject {
    var isHeld: Bool { get }
    var capturesSnapshot: Bool { get set }
    func place(_ frame: CGRect, cornerRadius: CGFloat)
    func detach()
}

protocol LoomInteractionHost: AnyObject {
    associatedtype Proxy: LoomInteractionProxy

    var interactionRoot: Element { get }
    var interactionBounds: CGRect { get }
    var interactionProxies: [String: Proxy] { get set }
    var interactionHidden: Set<String> { get set }

    func interactionElement(_ id: String) -> Element?
    func interactionFrame(_ element: Element) -> CGRect
    func interactionRadius(_ element: Element) -> CGFloat
    func makeInteractionProxy(_ id: String) -> Proxy
    func attachInteractionProxy(_ proxy: Proxy)
    func concealElement(_ element: Element, _ hidden: Bool)
    func interactionDidChange()
}

extension LoomInteractionHost {
    func interactionProxy(id: String, capturesSnapshot: Bool) -> Proxy? {
        guard let element = interactionElement(id) else {
            dropInteractionProxy(id: id)
            return nil
        }
        let frame = interactionFrame(element)
        guard LoomInteractionRules.hasProxy(frame, in: interactionBounds) else {
            dropInteractionProxy(id: id)
            return nil
        }
        let proxy: Proxy
        if let current = interactionProxies[id] {
            proxy = current
        } else {
            pruneDetachedInteractionProxies()
            proxy = makeInteractionProxy(id)
            interactionProxies[id] = proxy
        }
        proxy.capturesSnapshot = capturesSnapshot
        proxy.place(frame, cornerRadius: LoomInteractionRules.cornerRadius(element.style, layer: interactionRadius(element), size: frame.size))
        attachInteractionProxy(proxy)
        return proxy
    }

    func dropInteractionProxy(id: String) {
        guard let proxy = interactionProxies[id], LoomInteractionRules.canDrop(isHeld: proxy.isHeld, isHidden: interactionHidden.contains(id)) else { return }
        forgetInteractionProxy(proxy, id: id)
    }

    func pruneDetachedInteractionProxies() {
        guard !interactionProxies.isEmpty else { return }
        let live = LoomInteractionRules.liveIDs(under: interactionRoot, among: Set(interactionProxies.keys))
        for id in Array(interactionProxies.keys) where !live.contains(id) { dropInteractionProxy(id: id) }
    }

    func releaseInteraction(id: String) {
        interactionDidChange()
        conceal(false, id: id)
        if let proxy = interactionProxies[id] { forgetInteractionProxy(proxy, id: id) }
        concealElement(false, id: id)
    }

    func holdInteraction(_ held: Bool, id: String) {
        interactionDidChange()
        conceal(held, id: id)
        concealElement(held, id: id)
    }

    func applyInteractionHidden() {
        for id in interactionHidden { concealElement(true, id: id) }
    }

    private func forgetInteractionProxy(_ proxy: Proxy, id: String) {
        proxy.detach()
        interactionProxies[id] = nil
    }

    private func conceal(_ hidden: Bool, id: String) {
        var ids: Set<String> = []
        swap(&ids, &interactionHidden)
        LoomInteractionRules.conceal(id, hidden, in: &ids)
        swap(&ids, &interactionHidden)
    }

    private func concealElement(_ hidden: Bool, id: String) {
        if let element = interactionElement(id) { concealElement(element, hidden) }
    }
}
