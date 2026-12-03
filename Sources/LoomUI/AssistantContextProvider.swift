import LoomPlatform
import ObjectiveC

public enum AssistantContextZone: String, Equatable, Hashable, CaseIterable {
    case editor
    case previewElement
    case sidebarPlugin
    case testResult
    case loomScreen
    case settings
    case chat
    case window

    public var defaultSymbol: String {
        switch self {
        case .editor: return "doc.text"
        case .previewElement: return "viewfinder"
        case .sidebarPlugin: return "puzzlepiece.extension"
        case .testResult: return "checkmark.diamond"
        case .loomScreen: return "rectangle.stack"
        case .settings: return "gearshape"
        case .chat: return "bubble.left"
        case .window: return "macwindow"
        }
    }

    public var placeTitle: String {
        switch self {
        case .editor: return "Loom Editor"
        case .previewElement: return "Loom Preview"
        case .sidebarPlugin: return "Loom Plugin"
        case .testResult: return "Loom Tests"
        case .loomScreen: return "Loom Screen"
        case .settings: return "Settings"
        case .chat: return "Chat"
        case .window: return "Window"
        }
    }
}

public struct AssistantDropTarget {
    public let id: String
    public let zone: AssistantContextZone
    public let chipLabel: String
    public let title: String
    public let symbol: String
    public let highlightRectInWindow: CGRect
    public let cornerRadius: CGFloat
    public weak var view: LoomPlatformView?
    public weak var window: LoomWindow?
    public let conversationKey: String?
    public let contextSummary: () -> String?
    public let metadata: [String: String]

    public var chipTitle: String {
        "Working with: \(chipLabel)"
    }

    public init(
        id: String,
        zone: AssistantContextZone,
        chipLabel: String,
        title: String,
        symbol: String? = nil,
        highlightRectInWindow: CGRect,
        cornerRadius: CGFloat = 10,
        view: LoomPlatformView?,
        window: LoomWindow? = nil,
        conversationKey: String? = nil,
        metadata: [String: String] = [:],
        contextSummary: @escaping () -> String?
    ) {
        self.id = id
        self.zone = zone
        self.chipLabel = chipLabel
        self.title = title
        self.symbol = symbol ?? zone.defaultSymbol
        self.highlightRectInWindow = highlightRectInWindow
        self.cornerRadius = cornerRadius
        self.view = view
        self.window = window ?? view?.window
        self.conversationKey = conversationKey
        self.metadata = metadata
        self.contextSummary = contextSummary
    }
}

public protocol AssistantContextProviding: AnyObject {
    func assistantContextTarget(atWindowPoint point: CGPoint) -> AssistantDropTarget?
    func assistantDefaultContextTarget() -> AssistantDropTarget?
}

public extension AssistantContextProviding {
    func assistantDefaultContextTarget() -> AssistantDropTarget? {
        nil
    }
}

public final class AssistantContextAttachmentBox: NSObject {
    weak var provider: (any AssistantContextProviding)?

    init(_ provider: any AssistantContextProviding) {
        self.provider = provider
    }
}

private var assistantContextProviderAssociationKey: UInt8 = 0

public extension LoomPlatformView {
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

public enum AssistantContextResolver {
    public static var windowProviders: [(LoomWindow, CGPoint) -> AssistantDropTarget?] = []
}
