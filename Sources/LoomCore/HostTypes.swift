import LoomGeometry

public protocol LoomFocusTarget: AnyObject {}

public protocol LoomFocusObserver: LoomFocusTarget {
    func focusChanged(_ focused: Bool)
}

public protocol LoomHost: AnyObject {
    var frame: CGRect { get set }
    var bounds: CGRect { get }
    var isHidden: Bool { get set }
    var childHosts: [LoomHost] { get }
    func removeFromSuperview()
}

public protocol LoomHostWindow: AnyObject {
    var frame: CGRect { get }
    var windowNumber: Int { get }
    var backingScaleFactor: CGFloat { get }
    var isKeyWindow: Bool { get }
    var focusTarget: LoomFocusTarget? { get }
    func convertPoint(toScreen point: CGPoint) -> CGPoint
    func convertPoint(fromScreen point: CGPoint) -> CGPoint
    func makeKeyAndOrderFront(_ sender: Any?)
}

public protocol LoomHostLayer: AnyObject {
    var frame: CGRect { get set }
    var bounds: CGRect { get set }
    var isHidden: Bool { get set }
    func removeFromSuperlayer()
}

package protocol LoomFocusHost: LoomHost, LoomFocusTarget {
    var frameWindow: LoomHostWindow? { get }
    var isHiddenOrHasHiddenAncestor: Bool { get }
    func isInside(_ host: LoomHost) -> Bool
}

package protocol LoomSecretTextHost: LoomHost, LoomFocusTarget {
    var stringValue: String { get set }
}
