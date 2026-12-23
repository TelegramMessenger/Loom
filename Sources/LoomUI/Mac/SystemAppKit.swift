import AppKit
import LoomCore
import LoomCoreAnimationCA

public extension NSColor {
    static var loomSeparator: NSColor {
        if #available(macOS 10.14, *) { return separatorColor }
        return gridColor
    }

    static var loomIndigo: NSColor {
        if #available(macOS 10.15, *) { return systemIndigo }
        return NSColor(srgbRed: 88 / 255, green: 86 / 255, blue: 214 / 255, alpha: 1)
    }

    static var loomAccent: NSColor {
        if #available(macOS 10.14, *) { return controlAccentColor }
        return selectedControlColor
    }
}

extension NSColor {
    public var loomSRGBHex: String {
        loomSRGBHex(uppercase: true)
    }

    public func loomHex(in colorSpace: NSColorSpace, uppercase: Bool = true) -> String? {
        guard colorSpace.colorSpaceModel == .rgb, let converted = usingColorSpace(colorSpace) else { return nil }
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        converted.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return loomFormatRGBAHex(red: red, green: green, blue: blue, alpha: alpha, uppercase: uppercase)
    }

    public func loomSRGBHex(uppercase: Bool = true, fallback: String = "#00000000") -> String {
        loomHex(in: .sRGB, uppercase: uppercase) ?? fallback
    }

    public func loomDeviceRGBHex(uppercase: Bool = true, fallback: String = "#00000000") -> String {
        loomHex(in: .deviceRGB, uppercase: uppercase) ?? fallback
    }
}

public extension NSScreen {
    var loomMaximumFramesPerSecond: Int {
        LoomFrameClock.benchRate ?? frameRate
    }
}

public extension WindowColorSpace {
    static func apply(to window: NSWindow) {
        if usesSRGB { window.colorSpace = .sRGB }
    }
}

public extension NSTextField {
    func setCursorToEnd() {
        let end = NSRange(location: stringValue.utf16.count, length: 0)
        textView?.setSelectedRange(end)
    }

    var textView: NSTextView? {
        let textView = window?.fieldEditor(true, for: self) as? NSTextView
        textView?.backgroundColor = .clear
        textView?.drawsBackground = true
        return textView
    }
}

extension LoomHapticKind {
    var feedbackPattern: NSHapticFeedbackManager.FeedbackPattern {
        switch self {
        case .generic: return .generic
        case .alignment: return .alignment
        case .levelChange: return .levelChange
        }
    }
}

extension LoomHapticTiming {
    var performanceTime: NSHapticFeedbackManager.PerformanceTime {
        switch self {
        case .now: return .now
        case .drawCompleted: return .drawCompleted
        }
    }
}

public final class LoomSystemHapticPerformer: LoomHapticPerformer {
    public init() {}

    public func perform(_ kind: LoomHapticKind, timing: LoomHapticTiming) {
        NSHapticFeedbackManager.defaultPerformer.perform(kind.feedbackPattern, performanceTime: timing.performanceTime)
    }
}

extension NSView: GlassMountView {}

public final class AssistantContextAttachmentBox: NSObject {
    weak var provider: (any AssistantContextProviding)?

    init(_ provider: any AssistantContextProviding) {
        self.provider = provider
    }
}

private var assistantContextProviderAssociationKey: UInt8 = 0

public extension NSView {
    var assistantContextProvider: (any AssistantContextProviding)? {
        get {
            (objc_getAssociatedObject(self, &assistantContextProviderAssociationKey) as? AssistantContextAttachmentBox)?.provider
        }
        set {
            objc_setAssociatedObject(
                self,
                &assistantContextProviderAssociationKey,
                newValue.map(AssistantContextAttachmentBox.init),
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
    }
}

public extension AssistantDropTarget {
    var view: NSView? {
        get { host as? NSView }
        set { host = newValue }
    }

    var window: NSWindow? {
        get { hostWindow as? NSWindow }
        set { hostWindow = newValue }
    }
}

extension NSView: AssistantContextView {
    var contextParent: AssistantContextView? { superview }
    var contextChildren: [AssistantContextView] { subviews }
    var attachedContext: AssistantContextProviding? { assistantContextProvider }
    var controllerContext: AssistantContextProviding? { nextResponder as? AssistantContextProviding }

    var hidesContextText: Bool {
        if self is NSSecureTextField || (self as? NSTextField)?.cell is NSSecureTextFieldCell { return true }
        if let owner = (self as? NSTextView)?.delegate as? NSView, owner !== self, owner.hidesContextText { return true }
        return accessibilitySubrole() == .secureTextField
    }

    var contextText: String? {
        switch self {
        case let label as LoomAttributedText: return label.displayedText
        case let document as LoomView: return AssistantContextPolicy.sharedText(of: document.runtime, trust: document.trust)
        case let field as NSTextField: return field.stringValue
        case let input as NSTextView: return input.string
        default: return nil
        }
    }

    func contextView(atWindowPoint point: CGPoint) -> AssistantContextView? { hitTest((superview ?? self).convert(point, from: nil)) }
    func contextPoint(fromWindow point: CGPoint) -> CGPoint { convert(point, from: nil) }
    func contextBounds(in root: AssistantContextView) -> CGRect { convert(bounds, to: root as? NSView) }
}

extension NSWindow: AssistantContextWindow {
    var contextRoot: AssistantContextView? { contentView }
    var contextOwners: [AnyObject?] { [windowController, contentViewController] }
}

public enum AssistantContextResolver {
    public static var windowProviders: [(NSWindow, NSPoint) -> AssistantDropTarget?] = []

    public static func resolve(in window: NSWindow, atWindowPoint point: NSPoint) -> AssistantDropTarget? {
        if let target = AssistantContextPolicy.target(in: window, at: point) { return target }
        for provider in windowProviders {
            if let target = provider(window, point) { return target }
        }
        return nil
    }
}

public extension LoomScreenReport {
    static func visibleTexts(in root: NSView, skipping: [NSView] = [], limit: Int = 120) -> [String] {
        AssistantContextPolicy.visibleTexts(in: root, skipping: skipping, limit: limit)
    }
}
