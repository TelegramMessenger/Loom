#if os(Windows)
import Foundation

public struct LoomAccessibilityRole: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let button = LoomAccessibilityRole(rawValue: "button")
    public static let checkBox = LoomAccessibilityRole(rawValue: "checkBox")
    public static let radioButton = LoomAccessibilityRole(rawValue: "radioButton")
    public static let radioGroup = LoomAccessibilityRole(rawValue: "radioGroup")
    public static let link = LoomAccessibilityRole(rawValue: "link")
    public static let image = LoomAccessibilityRole(rawValue: "image")
    public static let levelIndicator = LoomAccessibilityRole(rawValue: "levelIndicator")
    public static let slider = LoomAccessibilityRole(rawValue: "slider")
    public static let textField = LoomAccessibilityRole(rawValue: "textField")
    public static let staticText = LoomAccessibilityRole(rawValue: "staticText")
    public static let group = LoomAccessibilityRole(rawValue: "group")
    public static let list = LoomAccessibilityRole(rawValue: "list")
    public static let row = LoomAccessibilityRole(rawValue: "row")
    public static let table = LoomAccessibilityRole(rawValue: "table")
    public static let cell = LoomAccessibilityRole(rawValue: "cell")
    public static let progressIndicator = LoomAccessibilityRole(rawValue: "progressIndicator")
    public static let incrementor = LoomAccessibilityRole(rawValue: "incrementor")
    public static let popUpButton = LoomAccessibilityRole(rawValue: "popUpButton")
    public static let menuButton = LoomAccessibilityRole(rawValue: "menuButton")
    public static let menuItem = LoomAccessibilityRole(rawValue: "menuItem")
    public static let menu = LoomAccessibilityRole(rawValue: "menu")
    public static let heading = LoomAccessibilityRole(rawValue: "heading")
    public static let tabGroup = LoomAccessibilityRole(rawValue: "tabGroup")
    public static let tab = LoomAccessibilityRole(rawValue: "tab")
    public static let toolbar = LoomAccessibilityRole(rawValue: "toolbar")
    public static let disclosureTriangle = LoomAccessibilityRole(rawValue: "disclosureTriangle")
    public static let textArea = LoomAccessibilityRole(rawValue: "textArea")
    public static let comboBox = LoomAccessibilityRole(rawValue: "comboBox")
    public static let outline = LoomAccessibilityRole(rawValue: "outline")
    public static let column = LoomAccessibilityRole(rawValue: "column")
    public static let scrollArea = LoomAccessibilityRole(rawValue: "scrollArea")
    public static let window = LoomAccessibilityRole(rawValue: "window")
}

open class LoomPlatformAccessibilityElement: NSObject {
    private static var lastID: Int64 = 0

    package let accessibleID: Int64
    private weak var parent: AnyObject?

    public override init() {
        Self.lastID += 1
        accessibleID = Self.lastID
        super.init()
    }

    package func setAccessibilityParent(_ parent: Any?) {
        self.parent = parent.map { $0 as AnyObject }
    }

    package func accessibilityParent() -> Any? { parent }
}

public final class LoomPlatformAccessibilityCustomAction {
    public let name: String
    public let handler: () -> Bool

    public init(name: String, handler: @escaping () -> Bool) {
        self.name = name
        self.handler = handler
    }
}
#endif
