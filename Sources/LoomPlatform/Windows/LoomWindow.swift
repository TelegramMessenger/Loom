#if os(Windows)
import Foundation
import LoomGeometry
import LoomUICore

public typealias LoomWindow = LoomCoreWindow

package protocol LoomFrameLink: AnyObject {
    func invalidate()
}

package protocol LoomTextInputClient: AnyObject {
    var inputText: String { get }
    var inputAnchor: Int { get }
    var inputHead: Int { get }
    func replaceInput(_ range: NSRange, with text: String, selecting selection: NSRange)
    func selectInput(_ range: NSRange)
    func composeInput(_ range: NSRange?, target: NSRange?)
    func inputBounds(_ range: NSRange?) -> CGRect
}

package struct LoomDropContent {
    package let files: [String]
    package let text: String
    package let hasText: Bool
    package let hasImage: Bool

    package init(files: [String], text: String, hasText: Bool, hasImage: Bool) {
        self.files = files
        self.text = text
        self.hasText = hasText
        self.hasImage = hasImage
    }
}

package protocol LoomDropDestination: AnyObject {
    func dropMoved(_ content: LoomDropContent, at point: CGPoint) -> Bool
    func dropLeft()
    func drop(_ content: LoomDropContent, at point: CGPoint) -> Bool
}

package protocol LoomPopup: AnyObject {
    var popupWindow: LoomCoreWindow { get }
    func place(_ frame: CGRect, body: CGRect)
    func present()
    func close()
}

package struct LoomEditCommands: OptionSet, Hashable {
    package let rawValue: UInt32

    package init(rawValue: UInt32) { self.rawValue = rawValue }

    package static let undo = LoomEditCommands(rawValue: 1 << 0)
    package static let cut = LoomEditCommands(rawValue: 1 << 1)
    package static let copy = LoomEditCommands(rawValue: 1 << 2)
    package static let paste = LoomEditCommands(rawValue: 1 << 3)
    package static let delete = LoomEditCommands(rawValue: 1 << 4)
    package static let selectAll = LoomEditCommands(rawValue: 1 << 5)
}

package protocol LoomTextInputLink: AnyObject {
    func focus(_ client: (any LoomTextInputClient)?)
    func changed()
    func endComposition()
}

open class LoomCoreWindow: LoomResponder {
    public static let didBecomeKeyNotification = Notification.Name("LoomWindowDidBecomeKey")
    public static let didResignKeyNotification = Notification.Name("LoomWindowDidResignKey")
    public static let didChangeOcclusionStateNotification = Notification.Name("LoomWindowDidChangeOcclusionState")
    public static let didMoveNotification = Notification.Name("LoomWindowDidMove")
    package static let didLosePointerNotification = Notification.Name("LoomWindowDidLosePointer")
    package static let didPressFrameNotification = Notification.Name("LoomWindowDidPressFrame")
    public static let willCloseNotification = Notification.Name("LoomWindowWillClose")

    private var storedScale: CGFloat
    private var storedContentView: LoomCoreView?
    private var storedFirstResponder: LoomResponder?
    private var storedKey = false
    private var storedVisible = true
    private var storedResizing = false

    open var frame: CGRect = .zero
    open var mouseLocationOutsideOfEventStream: CGPoint = .zero
    open var currentEvent: LoomInputEvent?
    open var canBecomeKey = true
    open var isMiniaturized = false
    open var maximumFramesPerSecond = 60
    open var pressedMouseButtons = 0
    open var cursor: LoomCursor = .arrow
    package private(set) var isPointerLocked = false
    package var holdPointer: ((Bool) -> Bool)?
    package var showEditMenu: ((LoomEditCommands, CGPoint) -> LoomEditCommands)?
    package var makePopup: (() -> (any LoomPopup)?)?
    package var workArea: ((CGPoint) -> CGRect)?
    package var registerDrops: (() -> Void)?
    package var textInput: (any LoomTextInputLink)?
    package var accessibility: (any LoomAccessibilityLink)?
    package var seeBehind: (() -> Bool)?
    package var showToolTip: ((String) -> Void)?
    package var changeToolTip: ((String) -> Void)?
    private weak var toolTipView: LoomCoreView?
    private var toolTip = LoomToolTip(tag: nil, text: "")
    package var frameLink: ((@escaping (_ timestamp: Double, _ target: Double) -> Void) -> LoomFrameLink)?

    public init(backingScaleFactor: CGFloat = 1) {
        storedScale = backingScaleFactor
        super.init()
    }

    open var backingScaleFactor: CGFloat {
        get { storedScale }
        set {
            guard newValue != storedScale else { return }
            storedScale = newValue
            storedContentView?.scaleChanged(newValue)
        }
    }

    open var contentView: LoomCoreView? {
        get { storedContentView }
        set {
            guard newValue !== storedContentView else { return }
            if let old = storedContentView {
                storedContentView = nil
                old.nextResponder = nil
                old.join(nil)
            }
            newValue?.removeFromSuperview()
            storedContentView = newValue
            newValue?.nextResponder = self
            newValue?.join(self)
        }
    }

    open var isKeyWindow: Bool {
        get { storedKey }
        set {
            guard newValue != storedKey else { return }
            storedKey = newValue
            post(newValue ? Self.didBecomeKeyNotification : Self.didResignKeyNotification)
        }
    }

    open var isVisible: Bool {
        get { storedVisible }
        set {
            guard newValue != storedVisible else { return }
            storedVisible = newValue
            post(Self.didChangeOcclusionStateNotification)
        }
    }

    package var inLiveResize: Bool {
        get { storedResizing }
        set {
            guard newValue != storedResizing else { return }
            storedResizing = newValue
            storedContentView?.liveResizeChanged(newValue)
        }
    }

    package func post(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: self)
    }

    open var firstResponder: LoomResponder? { storedFirstResponder ?? self }

    @discardableResult
    open func makeFirstResponder(_ responder: LoomResponder?) -> Bool {
        let target = responder ?? self
        guard target !== firstResponder else { return true }
        if let storedFirstResponder {
            guard storedFirstResponder.resignFirstResponder() else { return false }
        }
        storedFirstResponder = nil
        guard target !== self else { return true }
        guard target.acceptsFirstResponder, target.becomeFirstResponder() else { return false }
        storedFirstResponder = target
        return true
    }

    package func lockPointer() -> Bool {
        guard !isPointerLocked, holdPointer?(true) == true else { return false }
        isPointerLocked = true
        dropToolTip()
        return true
    }

    package func unlockPointer() {
        guard isPointerLocked else { return }
        isPointerLocked = false
        _ = holdPointer?(false)
    }

    package func moveToolTip(to point: CGPoint, over view: LoomCoreView?) {
        var view = view
        while let current = view {
            if let tip = current.toolTip(at: current.convert(point, from: nil)) {
                if current === toolTipView, tip.tag == toolTip.tag {
                    renewToolTip(tip)
                    return
                }
                toolTipView = current
                toolTip = tip
                showToolTip?(tip.text)
                return
            }
            view = current.superview
        }
        dropToolTip()
    }

    package func dropToolTip() {
        guard toolTipView != nil else { return }
        toolTipView = nil
        showToolTip?("")
    }

    private func renewToolTip(_ tip: LoomToolTip) {
        guard tip != toolTip else { return }
        toolTip = tip
        changeToolTip?(tip.text)
    }

    func renewToolTip(of view: LoomCoreView, _ tip: LoomToolTip) {
        if view === toolTipView, tip.tag == toolTip.tag { renewToolTip(tip) }
    }

    func dropToolTip(of view: LoomCoreView) {
        if view === toolTipView { dropToolTip() }
    }

    func dropToolTip(of view: LoomCoreView, tag: LoomCoreView.ToolTipTag?) {
        if view === toolTipView, tag == toolTip.tag { dropToolTip() }
    }

    func resign(_ responder: LoomResponder) {
        guard storedFirstResponder === responder else { return }
        _ = responder.resignFirstResponder()
        storedFirstResponder = nil
    }

    package func hosts(_ responder: LoomResponder) -> Bool {
        if let view = responder as? LoomCoreView { return view.window === self }
        return responder === self
    }

    open func convertPoint(toScreen point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + frame.minX, y: point.y + frame.minY)
    }

    open func convertPoint(fromScreen point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
    }

    open func convertToScreen(_ rect: CGRect) -> CGRect {
        CGRect(origin: convertPoint(toScreen: rect.origin), size: rect.size)
    }

    open func convertFromScreen(_ rect: CGRect) -> CGRect {
        CGRect(origin: convertPoint(fromScreen: rect.origin), size: rect.size)
    }
}
#endif
