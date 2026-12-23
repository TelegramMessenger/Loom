import Foundation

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

public struct LoomScreenReport {
    public struct ItemRef: Equatable {
        public let container: Int64
        public let group: Int32
        public let id: Int32

        public init(container: Int64, group: Int32, id: Int32) {
            self.container = container
            self.group = group
            self.id = id
        }
    }

    public var kind: String
    public var title: String?
    public var subjectId: Int64?
    public var visibleItems: [ItemRef]
    public var visibleText: [String]

    public init(kind: String, title: String? = nil, subjectId: Int64? = nil, visibleItems: [ItemRef] = [], visibleText: [String] = []) {
        self.kind = kind
        self.title = title
        self.subjectId = subjectId
        self.visibleItems = visibleItems
        self.visibleText = visibleText
    }

    public static func kind(of controller: AnyObject) -> String {
        kind(forTypeName: String(describing: type(of: controller)))
    }

    static func kind(forTypeName typeName: String) -> String {
        let name = typeName.components(separatedBy: "<").first ?? "screen"
        var words: [String] = []
        var current = ""
        for character in name.replacingOccurrences(of: "LoomScreenHost", with: "").replacingOccurrences(of: "Controller", with: "") {
            if character.isUppercase, !current.isEmpty, current.last?.isUppercase == false {
                words.append(current)
                current = ""
            }
            current.append(character)
        }
        words.append(current)
        return words.filter { !$0.isEmpty }.joined(separator: "_").lowercased()
    }
}

enum AssistantContextPolicy {
    static func chipTitle(_ label: String) -> String {
        "Working with: \(label)"
    }

    static func defaultSymbol(_ symbol: String?, for zone: AssistantContextZone) -> String {
        symbol ?? zone.defaultSymbol
    }

    static func isVisibleAlpha(_ alpha: CGFloat) -> Bool {
        alpha > 0.01
    }

    static func appendVisibleText(_ value: String?, into result: inout [String], seen: inout Set<String>, limit: Int = 120, maxLength: Int = 400) {
        guard result.count < limit, let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, seen.insert(text).inserted else { return }
        result.append(String(text.prefix(maxLength)))
    }
}
